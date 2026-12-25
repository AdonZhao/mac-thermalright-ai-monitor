// HardwareJPEGEncoder.swift — Apple Silicon Media Engine JPEG encoder via VideoToolbox.
//
// Accepts an IOSurface-backed CVPixelBuffer (e.g. written directly by Metal)
// so encoding happens with zero extra CPU pixel copies. Uses
// `RequireHardwareAcceleratedVideoEncoder` so initialization returns nil on
// Macs without hardware JPEG encoding, allowing callers to fall back cleanly
// to ImageIO (`JPEGEncoder.encodePreprocessed`).
//
// Externally serialized by `MonitorRenderer.renderMutex`.

import CoreMedia
import CoreVideo
import Foundation
import VideoToolbox

final class HardwareJPEGEncoder: @unchecked Sendable {

    let width: Int
    let height: Int

    private var session: VTCompressionSession?
    private var currentQuality: Double = -1
    private var frameIndex: Int64 = 0

    private final class FrameCapture: @unchecked Sendable {
        var data: Data?
        var status: OSStatus = noErr
        let sem = DispatchSemaphore(value: 0)
    }

    init?(width: Int, height: Int) {
        self.width = width
        self.height = height
        guard let created = Self.makeSession(width: width, height: height) else {
            return nil
        }
        self.session = created
        self.currentQuality = 0.9
        log("[VideoToolbox] Hardware JPEG encoder initialized (\(width)x\(height))")
    }

    deinit {
        invalidateSession()
    }

    private func invalidateSession() {
        if let sess = session {
            VTCompressionSessionInvalidate(sess)
            session = nil
            currentQuality = -1
        }
    }

    private static func makeSession(width: Int, height: Int) -> VTCompressionSession? {
        let spec: [CFString: Any] = [
            kVTVideoEncoderSpecification_RequireHardwareAcceleratedVideoEncoder: true
        ]
        var created: VTCompressionSession?
        let createStatus = VTCompressionSessionCreate(
            allocator: kCFAllocatorDefault,
            width: Int32(width),
            height: Int32(height),
            codecType: kCMVideoCodecType_JPEG,
            encoderSpecification: spec as CFDictionary,
            imageBufferAttributes: nil,
            compressedDataAllocator: nil,
            outputCallback: nil,
            refcon: nil,
            compressionSessionOut: &created)
        guard createStatus == noErr, let sess = created else {
            return nil
        }

        VTSessionSetProperty(sess, key: kVTCompressionPropertyKey_RealTime, value: kCFBooleanTrue)
        let qStatus = VTSessionSetProperty(sess, key: kVTCompressionPropertyKey_Quality,
                                           value: NSNumber(value: 0.9))
        guard qStatus == noErr, VTCompressionSessionPrepareToEncodeFrames(sess) == noErr else {
            VTCompressionSessionInvalidate(sess)
            return nil
        }
        return sess
    }

    private func recreateSession() -> Bool {
        invalidateSession()
        guard let created = Self.makeSession(width: width, height: height) else {
            log("[VideoToolbox] Hardware JPEG session recovery failed")
            return false
        }
        session = created
        currentQuality = 0.9
        log("[VideoToolbox] Hardware JPEG session recreated")
        return true
    }

    /// Encode a CVPixelBuffer to baseline JPEG, starting at `startQuality` and
    /// stepping down toward 0.3 if the encoded size exceeds `maxBytes`
    /// (mirrors `JPEGEncoder.encodePreprocessed`).
    func encode(_ pixelBuffer: CVPixelBuffer, quality startQuality: Double = 0.9,
                maxBytes: Int = 650_000) -> Data? {
        var quality = max(0.3, min(1.0, startQuality))
        var lastData: Data?
        while quality >= 0.3 - 1e-6 {
            let clamped = max(0.3, quality)
            guard let data = encodeOnceWithRecovery(pixelBuffer, quality: clamped) else {
                return nil
            }
            lastData = data
            if data.count <= maxBytes || clamped <= 0.3 {
                return data
            }
            quality -= 0.05
        }
        return lastData
    }

    private func encodeOnceWithRecovery(_ pixelBuffer: CVPixelBuffer, quality: Double) -> Data? {
        if let data = encodeOnce(pixelBuffer, quality: quality) {
            return data
        }
        // Sleep/wake can invalidate the active VTCompressionSession; recreate once and retry.
        guard recreateSession() else { return nil }
        return encodeOnce(pixelBuffer, quality: quality)
    }

    private func encodeOnce(_ pixelBuffer: CVPixelBuffer, quality: Double) -> Data? {
        guard let sess = session else { return nil }
        if abs(currentQuality - quality) > 1e-6 {
            let status = VTSessionSetProperty(sess, key: kVTCompressionPropertyKey_Quality,
                                              value: NSNumber(value: quality))
            guard status == noErr else { return nil }
            currentQuality = quality
        }

        frameIndex &+= 1
        let pts = CMTime(value: frameIndex, timescale: 30)
        let capture = FrameCapture()
        var infoFlags = VTEncodeInfoFlags()

        let encodeStatus = VTCompressionSessionEncodeFrame(
            sess,
            imageBuffer: pixelBuffer,
            presentationTimeStamp: pts,
            duration: .invalid,
            frameProperties: nil,
            infoFlagsOut: &infoFlags
        ) { status, _, sampleBuffer in
            capture.status = status
            if status == noErr,
               let sb = sampleBuffer,
               let block = CMSampleBufferGetDataBuffer(sb) {
                var len = 0
                var ptr: UnsafeMutablePointer<Int8>?
                if CMBlockBufferGetDataPointer(
                    block, atOffset: 0, lengthAtOffsetOut: nil,
                    totalLengthOut: &len, dataPointerOut: &ptr) == kCMBlockBufferNoErr,
                   let p = ptr, len > 0 {
                    capture.data = Data(bytes: p, count: len)
                }
            }
            capture.sem.signal()
        }
        guard encodeStatus == noErr else { return nil }

        let completeStatus = VTCompressionSessionCompleteFrames(sess, untilPresentationTimeStamp: .invalid)
        guard completeStatus == noErr else { return nil }
        capture.sem.wait()

        guard capture.status == noErr else { return nil }
        return capture.data
    }
}
