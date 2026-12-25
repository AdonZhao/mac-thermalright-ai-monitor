// LYProtocol.swift — LY Bulk protocol for Thermalright LCD
//
// Implements handshake and chunked JPEG frame transfer.
// Direct port from Python trcc_mac.py.
//
// Protocol reference:
//   https://github.com/Lexonight1/thermalright-trcc-linux
//   src/trcc/adapters/device/ly.py

import Foundation
import Synchronization

// MARK: - Device Info

struct DeviceInfo: Sendable {
    let pm: Int
    let sub: Int
    let fbl: Int
    let width: Int
    let height: Int
    let usesJPEG: Bool
    let needsRotation: Bool
    let pid: UInt16
}

// MARK: - Constants

private let handshakeHeader: [UInt8] = [
    0x02, 0xFF, 0x00, 0x00, 0x00, 0x00, 0x00, 0x00,
    0x01, 0x00, 0x00, 0x00, 0x00, 0x00, 0x00, 0x00,
]

private let chunkSize = 512
private let chunkHeaderSize = 16
private let chunkDataSize = 496  // 512 - 16
private let usbWriteSize = 262_144
private let maxJPEGSize = 650_000

// PM → FBL overrides
private let pmToFBL: [Int: Int] = [
    65: 192, 66: 192, 68: 192, 69: 192,
    64: 114, 63: 114,
]

// FBL → (width, height, jpeg, rotate)
private let fblProfiles: [Int: (Int, Int, Bool, Bool)] = [
    192: (1920, 480, true, true),  // 제품 사양 기준 (프로토콜 기본값 462는 무시)
    114: (1600, 720, true, true),
    128: (1280, 480, true, true),
]

// FBL 192: PM-based resolution disambiguation
private let fbl192ByPM: [Int: (Int, Int)] = [
    68: (1280, 480),
    69: (1920, 440),
]

// MARK: - LYProtocol

enum LYProtocol {

    /// True when the panel answers with a valid header whose status byte says
    /// it is still booting ("not ready") and worth retrying shortly.
    static func isNotReadyReply(_ bytes: [UInt8]) -> Bool {
        bytes.count > 8 && bytes[0] == 0x03 && bytes[1] == 0xFF && bytes[8] == 0x02
    }

    /// Send handshake, retrying while the panel reports "not ready" (boot/wake).
    static func handshake(device: USBDevice) throws -> DeviceInfo {
        let maxAttempts = 5
        let notReadyDelay: TimeInterval = 0.2

        // Build 2048-byte handshake payload
        var payload = Data(count: 2048)
        for (i, byte) in handshakeHeader.enumerated() {
            payload[i] = byte
        }

        // Drain any stale buffered reply left behind if the previous process exited mid-frame.
        if let stale = try? device.bulkRead(size: 512, timeout: 50), !stale.isEmpty {
            log("[LY] Drained \(stale.count) stale bytes before handshake")
        }

        var resp = Data()
        var bytes: [UInt8] = []
        var succeeded = false
        for attempt in 1...maxAttempts {
            do {
                _ = try device.bulkWrite(payload, timeout: 1000)
                if attempt == 1 {
                    log("[LY] Handshake sent (2048 bytes)")
                }

                resp = try device.bulkRead(size: 512, timeout: 1000)
                bytes = [UInt8](resp)
            } catch {
                log("[LY] Handshake transfer error (attempt \(attempt)/\(maxAttempts)): \(error)")
                guard attempt < maxAttempts else {
                    throw LYError.handshakeFailed
                }
                device.clearHalts()
                _ = try? device.bulkRead(size: 512, timeout: 50)
                Thread.sleep(forTimeInterval: notReadyDelay)
                continue
            }

            if isNotReadyReply(bytes) {
                guard attempt < maxAttempts else {
                    log("[LY] Device still not ready after \(attempt) attempts")
                    throw LYError.handshakeFailed
                }
                log("[LY] Device not ready (attempt \(attempt)/\(maxAttempts)), retrying")
                Thread.sleep(forTimeInterval: notReadyDelay)
                continue
            }

            log("[LY] Response: \(resp.count) bytes")
            log("[LY] Hex (first 48): \(resp.prefix(48).map { String(format: "%02x", $0) }.joined(separator: " "))")

            if bytes.count >= 37,
               bytes[0] == 3,
               bytes[1] == 0xFF,
               bytes[8] == 1
            {
                succeeded = true
                break
            }

            let b0 = bytes.count > 0 ? String(format: "%02x", bytes[0]) : "??"
            let b1 = bytes.count > 1 ? String(format: "%02x", bytes[1]) : "??"
            let b8 = bytes.count > 8 ? String(format: "%02x", bytes[8]) : "??"
            log("[ERROR] Handshake validation failed (attempt \(attempt)/\(maxAttempts)): len=\(bytes.count) [0]=\(b0) [1]=\(b1) [8]=\(b8)")
            guard attempt < maxAttempts else {
                throw LYError.handshakeFailed
            }
            device.clearHalts()
            _ = try? device.bulkRead(size: 512, timeout: 50)
            Thread.sleep(forTimeInterval: notReadyDelay)
        }

        guard succeeded else {
            throw LYError.handshakeFailed
        }

        // Extract PM and SUB
        let pm: Int
        let sub: Int
        let pid = device.pid

        if pid == 0x5408 {  // LY type
            var rawPM = Int(resp[20])
            if rawPM <= 3 { rawPM = 1 }
            pm = 64 + rawPM
            sub = resp.count > 22 ? Int(resp[22]) + 1 : 0
        } else {  // LY1 type
            pm = 50 + Int(resp[36])
            sub = resp.count > 22 ? Int(resp[22]) : 0
        }

        // PM → FBL → resolution
        let fbl = pmToFBL[pm] ?? pm
        let width: Int
        let height: Int
        let usesJPEG: Bool
        let needsRotation: Bool

        if let profile = fblProfiles[fbl] {
            var w = profile.0
            var h = profile.1
            usesJPEG = profile.2
            needsRotation = profile.3
            // PM-based disambiguation for FBL 192
            if fbl == 192, let override = fbl192ByPM[pm] {
                w = override.0
                h = override.1
            }
            width = w
            height = h
        } else {
            width = 1920
            height = 462
            usesJPEG = true
            needsRotation = true
        }

        let info = DeviceInfo(
            pm: pm, sub: sub, fbl: fbl,
            width: width, height: height,
            usesJPEG: usesJPEG, needsRotation: needsRotation,
            pid: pid)

        print("[OK] Handshake successful!")
        print("     PM=\(pm), SUB=\(sub), FBL=\(fbl)")
        print("     Resolution: \(width)x\(height)")
        print("     JPEG mode: \(usesJPEG), Rotate: \(needsRotation)")

        return info
    }

    /// Send one JPEG frame using LY chunked bulk protocol.
    /// How many 512-byte chunks a frame needs and how much payload the last
    /// one carries. `totalSize / 496 + 1` used to add an EMPTY chunk whenever
    /// the JPEG was an exact multiple of 496. An empty frame keeps the
    /// historical single empty chunk (the device treats it as a frame marker).
    static func chunkLayout(totalSize: Int) -> (count: Int, lastDataLen: Int) {
        guard totalSize > 0 else { return (1, 0) }
        let count = (totalSize + chunkDataSize - 1) / chunkDataSize
        let remainder = totalSize % chunkDataSize
        return (count, remainder == 0 ? chunkDataSize : remainder)
    }

    /// Reusable packet buffer so each frame avoids allocating/zeroing ~200 KB
    /// and slicing it into dozens of `Data` copies.
    private static let sendBuffer = Mutex<[UInt8]>([])

    /// Pack a JPEG payload into LY 512-byte bulk chunks inside `buffer`,
    /// reusing its allocation and explicitly zeroing all padding bytes so no
    /// stale data from a previous larger frame can leak onto the wire.
    /// Returns the total byte count to transmit.
    static func packFrame(jpegData: Data, pid: UInt16, into buffer: inout [UInt8]) -> Int {
        let chunkCmd: UInt8 = (pid == 0x5408) ? 0x01 : 0x02
        let totalSize = jpegData.count
        let (numChunks, lastChunkData) = chunkLayout(totalSize: totalSize)

        let padMultiple = (pid == 0x5408) ? 4 : 1
        var paddedChunks = numChunks
        let remainder = paddedChunks % padMultiple
        if remainder != 0 {
            paddedChunks += padMultiple - remainder
        }
        let totalBytes = paddedChunks * chunkSize

        if buffer.count < totalBytes {
            buffer.reserveCapacity(max(totalBytes, usbWriteSize))
            buffer.append(contentsOf: repeatElement(0, count: totalBytes - buffer.count))
        }

        buffer.withUnsafeMutableBytes { dstRaw in
            let dst = dstRaw.baseAddress!.assumingMemoryBound(to: UInt8.self)
            jpegData.withUnsafeBytes { srcRaw in
                let srcBase = srcRaw.baseAddress?.assumingMemoryBound(to: UInt8.self)
                let totalSizeLE = UInt32(totalSize).littleEndian
                let numChunksLE = UInt16(numChunks).littleEndian

                for i in 0..<numChunks {
                    let offset = i * chunkSize
                    let isLast = (i == numChunks - 1)
                    let dataLen = isLast ? lastChunkData : chunkDataSize

                    // 16-byte header (little-endian)
                    dst[offset] = 0x01
                    dst[offset + 1] = 0xFF
                    dstRaw.storeBytes(of: totalSizeLE, toByteOffset: offset + 2, as: UInt32.self)
                    dstRaw.storeBytes(of: UInt16(dataLen).littleEndian,
                                      toByteOffset: offset + 6, as: UInt16.self)
                    dst[offset + 8] = chunkCmd
                    dstRaw.storeBytes(of: numChunksLE, toByteOffset: offset + 9, as: UInt16.self)
                    dstRaw.storeBytes(of: UInt16(i).littleEndian,
                                      toByteOffset: offset + 11, as: UInt16.self)
                    // Always zero padding bytes [13:16] when reusing buffer
                    dst[offset + 13] = 0
                    dst[offset + 14] = 0
                    dst[offset + 15] = 0

                    let destOffset = offset + chunkHeaderSize
                    if dataLen > 0, let srcBase {
                        memcpy(dst + destOffset, srcBase + i * chunkDataSize, dataLen)
                    }
                    if dataLen < chunkDataSize {
                        memset(dst + destOffset + dataLen, 0, chunkDataSize - dataLen)
                    }
                }

                // Explicitly zero trailing alignment chunks
                let usedBytes = numChunks * chunkSize
                if totalBytes > usedBytes {
                    memset(dst + usedBytes, 0, totalBytes - usedBytes)
                }
            }
        }

        return totalBytes
    }

    static func sendFrame(device: USBDevice, jpegData: Data) throws {
        guard jpegData.count <= maxJPEGSize else {
            throw LYError.frameTooLarge(jpegData.count)
        }
        try sendBuffer.withLock { buffer in
            let totalBytes = packFrame(jpegData: jpegData, pid: device.pid, into: &buffer)
            try buffer.withUnsafeBufferPointer { raw in
                guard let base = raw.baseAddress else { return }
                var pos = 0
                while pos < totalBytes {
                    let writeSize = min(usbWriteSize, totalBytes - pos)
                    let written = try device.bulkWrite(base + pos, count: writeSize, timeout: 5000)
                    guard written > 0 else {
                        throw LYError.writeStalled(offset: pos)
                    }
                    pos += written
                }
            }
        }

        // Read ACK
        _ = try device.bulkRead(size: 512, timeout: 1000)
    }
}

// MARK: - LYError

enum LYError: Error, CustomStringConvertible {
    case handshakeFailed
    case frameTooLarge(Int)
    case writeStalled(offset: Int)

    var description: String {
        switch self {
        case .handshakeFailed: "Handshake validation failed"
        case .frameTooLarge(let size): "JPEG frame too large: \(size) bytes (max \(maxJPEGSize))"
        case .writeStalled(let offset): "Bulk write stalled at byte offset \(offset)"
        }
    }
}
