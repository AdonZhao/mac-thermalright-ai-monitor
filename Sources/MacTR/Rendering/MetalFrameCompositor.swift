// MetalFrameCompositor.swift — GPU compute compositor for the 1920×480 LCD.
//
// Combines staticBase, animated agent tints (SDF rounded rects), columnsImage,
// Pikachu + lightning bolts (SDF segments), pre-rendered Bongo Cat states,
// 1Hz cached clock texture, 256-entry sRGB brightness LUT, and 180° rotation
// into a single Metal compute pass writing directly into an IOSurface-backed
// BGRA `CVPixelBuffer` (`MTLPixelFormat.bgra8Unorm`) for zero-copy hardware
// JPEG encoding via VideoToolbox (with transparent ImageIO fallback).
//
// Serialized externally by `MonitorRenderer.renderMutex`.

import AppKit
import CoreGraphics
import CoreVideo
import Foundation
import Metal

// MARK: - Shared 16-byte-aligned Uniforms (must match MSL layout exactly)

struct TintUniform: Sendable {
    var rect: SIMD4<Float> = .zero        // x, y, w, h
    var fillColor: SIMD4<Float> = .zero   // r, g, b, a
    var borderColor: SIMD4<Float> = .zero // r, g, b, a
    var params: SIMD4<Float> = .zero      // cornerRadius, borderWidth, 0, 0
}

struct BoltSegmentUniform: Sendable {
    var pts: SIMD4<Float> = .zero    // x0, y0, x1, y1
    var params: SIMD4<Float> = .zero // halfWidth, 0, 0, 0
}

struct CompositeUniforms: Sendable {
    var canvas: SIMD4<Int32> = .zero      // width, height, rotate180, applyBrightness
    var counts: SIMD4<Int32> = .zero      // tintCount, hasColumns, hasPikachu, boltCount
    var flags: SIMD4<Int32> = .zero       // hasBongo, bongoState, hasClock, pikachuFlipX
    var pikachuRect: SIMD4<Float> = .zero // x, y, w, h
    var pikachuBBox: SIMD4<Float> = .zero // minX, minY, maxX, maxY
    var bongoRect: SIMD4<Float> = .zero   // originX, originY, width, height
    var clockRect: SIMD4<Float> = .zero   // originX, originY, width, height
    var tints: (TintUniform, TintUniform) = (TintUniform(), TintUniform())
    var bolts: (
        BoltSegmentUniform, BoltSegmentUniform, BoltSegmentUniform, BoltSegmentUniform,
        BoltSegmentUniform, BoltSegmentUniform, BoltSegmentUniform, BoltSegmentUniform,
        BoltSegmentUniform, BoltSegmentUniform, BoltSegmentUniform, BoltSegmentUniform,
        BoltSegmentUniform, BoltSegmentUniform, BoltSegmentUniform, BoltSegmentUniform,
        BoltSegmentUniform, BoltSegmentUniform, BoltSegmentUniform, BoltSegmentUniform,
        BoltSegmentUniform, BoltSegmentUniform, BoltSegmentUniform, BoltSegmentUniform
    ) = (
        BoltSegmentUniform(), BoltSegmentUniform(), BoltSegmentUniform(), BoltSegmentUniform(),
        BoltSegmentUniform(), BoltSegmentUniform(), BoltSegmentUniform(), BoltSegmentUniform(),
        BoltSegmentUniform(), BoltSegmentUniform(), BoltSegmentUniform(), BoltSegmentUniform(),
        BoltSegmentUniform(), BoltSegmentUniform(), BoltSegmentUniform(), BoltSegmentUniform(),
        BoltSegmentUniform(), BoltSegmentUniform(), BoltSegmentUniform(), BoltSegmentUniform(),
        BoltSegmentUniform(), BoltSegmentUniform(), BoltSegmentUniform(), BoltSegmentUniform()
    )

    static let maxTints = 2
    static let maxBolts = 24

    mutating func setTint(at index: Int, _ value: TintUniform) {
        switch index {
        case 0: tints.0 = value
        case 1: tints.1 = value
        default: break
        }
    }

    mutating func setBolt(at index: Int, _ value: BoltSegmentUniform) {
        guard index >= 0, index < Self.maxBolts else { return }
        withUnsafeMutablePointer(to: &bolts) { ptr in
            ptr.withMemoryRebound(to: BoltSegmentUniform.self, capacity: Self.maxBolts) { arr in
                arr[index] = value
            }
        }
    }
}

// MARK: - Metal Compositor

final class MetalFrameCompositor: @unchecked Sendable {

    static let bongoWidth = 200
    static let bongoHeight = 140
    static let bongoAnchorCX = 100
    static let bongoAnchorBaseY = 130

    static let clockWidth = 400
    static let clockHeight = 110

    private let device: MTLDevice
    private let commandQueue: MTLCommandQueue
    private let pipeline: MTLComputePipelineState

    private let staticTex: MTLTexture
    private let columnsTex: MTLTexture
    private let pikachuTex: MTLTexture
    private let bongoIdleTex: MTLTexture
    private let bongoTapATex: MTLTexture
    private let bongoTapBTex: MTLTexture
    private let clockTex: MTLTexture

    private let outputPixelBuffer: CVPixelBuffer
    private let outputTexture: MTLTexture
    private let outputBytesPerRow: Int
    private let hardwareJPEG: HardwareJPEGEncoder?
    private var lutBuffers: [Int: MTLBuffer] = [:]
    private let colorSpace = CGColorSpaceCreateDeviceRGB()

    var usesHardwareJPEG: Bool { hardwareJPEG != nil }

    // Small reusable CGContext for the 1Hz clock overlay
    private var clockCtx: CGContext?
    private var cachedClockKey: (second: Int, fontSize: CGFloat)?

    private static let shaderSource = #"""
    #include <metal_stdlib>
    using namespace metal;

    struct TintUniform {
        float4 rect;        // x, y, w, h
        float4 fillColor;   // r, g, b, a
        float4 borderColor; // r, g, b, a
        float4 params;      // cornerRadius, borderWidth, 0, 0
    };

    struct BoltSegmentUniform {
        float4 pts;    // x0, y0, x1, y1
        float4 params; // halfWidth, 0, 0, 0
    };

    struct CompositeUniforms {
        int4 canvas;       // width, height, rotate180, applyBrightness
        int4 counts;       // tintCount, hasColumns, hasPikachu, boltCount
        int4 flags;        // hasBongo, bongoState, hasClock, pikachuFlipX
        float4 pikachuRect;
        float4 pikachuBBox;
        float4 bongoRect;
        float4 clockRect;
        TintUniform tints[2];
        BoltSegmentUniform bolts[24];
    };

    static inline float sdRoundedBox(float2 p, float2 b, float r) {
        float2 q = abs(p) - b + r;
        return length(max(q, 0.0f)) + min(max(q.x, q.y), 0.0f) - r;
    }

    static inline float sdSegment(float2 p, float2 a, float2 b) {
        float2 pa = p - a;
        float2 ba = b - a;
        float denom = max(dot(ba, ba), 1e-6f);
        float h = clamp(dot(pa, ba) / denom, 0.0f, 1.0f);
        return length(pa - ba * h);
    }

    kernel void compositeFrame(
        texture2d<float, access::read>   staticTex   [[texture(0)]],
        texture2d<float, access::read>   columnsTex  [[texture(1)]],
        texture2d<float, access::sample> pikachuTex  [[texture(2)]],
        texture2d<float, access::read>   bongoIdle   [[texture(3)]],
        texture2d<float, access::read>   bongoTapA   [[texture(4)]],
        texture2d<float, access::read>   bongoTapB   [[texture(5)]],
        texture2d<float, access::read>   clockTex    [[texture(6)]],
        texture2d<float, access::write>  outTex      [[texture(7)]],
        constant CompositeUniforms&      u           [[buffer(0)]],
        constant uchar*                  lut         [[buffer(1)]],
        uint2                            gid         [[thread_position_in_grid]])
    {
        uint w = uint(u.canvas.x);
        uint h = uint(u.canvas.y);
        if (gid.x >= w || gid.y >= h) { return; }

        uint2 src = (u.canvas.z != 0) ? uint2(w - 1 - gid.x, h - 1 - gid.y) : gid;
        float2 p = float2(src) + 0.5f;

        // 1. Static base (opaque)
        float3 rgb = staticTex.read(src).rgb;

        // 2. Agent animated rounded-rect tints (under columns text)
        for (int i = 0; i < u.counts.x; i++) {
            TintUniform t = u.tints[i];
            float2 halfSize = t.rect.zw * 0.5f;
            float2 center = t.rect.xy + halfSize;
            float d = sdRoundedBox(p - center, halfSize, t.params.x);
            float fillCov = clamp(0.5f - d, 0.0f, 1.0f);
            if (fillCov > 0.0f && t.fillColor.a > 0.0f) {
                rgb = mix(rgb, t.fillColor.rgb, t.fillColor.a * fillCov);
            }
            float bw = t.params.y;
            if (bw > 0.0f && t.borderColor.a > 0.0f) {
                float strokeCov = clamp(0.5f - (abs(d) - bw * 0.5f), 0.0f, 1.0f);
                if (strokeCov > 0.0f) {
                    rgb = mix(rgb, t.borderColor.rgb, t.borderColor.a * strokeCov);
                }
            }
        }

        // 3. Cached transparent agent columns layer (premultiplied RGBA)
        if (u.counts.y != 0) {
            float4 c = columnsTex.read(src);
            if (c.a > 0.0f) {
                rgb = c.rgb + rgb * (1.0f - c.a);
            }
        }

        // 4. Pikachu + lightning bolts (bolts drawn underneath Pikachu)
        if (u.counts.z != 0 &&
            p.x >= u.pikachuBBox.x && p.x <= u.pikachuBBox.z &&
            p.y >= u.pikachuBBox.y && p.y <= u.pikachuBBox.w) {
            float boltCov = 0.0f;
            for (int b = 0; b < u.counts.w; b++) {
                BoltSegmentUniform seg = u.bolts[b];
                float d = sdSegment(p, seg.pts.xy, seg.pts.zw) - seg.params.x;
                boltCov = max(boltCov, clamp(0.5f - d, 0.0f, 1.0f));
            }
            if (boltCov > 0.0f) {
                rgb = mix(rgb, float3(1.0f, 0.9f, 0.15f), boltCov);
            }

            if (p.x >= u.pikachuRect.x && p.x < u.pikachuRect.x + u.pikachuRect.z &&
                p.y >= u.pikachuRect.y && p.y < u.pikachuRect.y + u.pikachuRect.w) {
                constexpr sampler linearSampler(coord::normalized,
                                                filter::linear,
                                                address::clamp_to_edge);
                float2 uv = (p - u.pikachuRect.xy) / u.pikachuRect.zw;
                if (u.flags.w != 0) { uv.x = 1.0f - uv.x; }
                float4 s = pikachuTex.sample(linearSampler, uv);
                if (s.a > 0.0f) {
                    rgb = s.rgb + rgb * (1.0f - s.a);
                }
            }
        }

        // 5. Bongo Cat sprite (pre-rendered idle / tapA / tapB)
        if (u.flags.x != 0) {
            int2 local = int2(src) - int2(u.bongoRect.xy);
            if (local.x >= 0 && local.y >= 0 &&
                local.x < int(u.bongoRect.z) && local.y < int(u.bongoRect.w)) {
                uint2 lcoord = uint2(local);
                float4 s;
                if (u.flags.y == 1) {
                    s = bongoTapA.read(lcoord);
                } else if (u.flags.y == 2) {
                    s = bongoTapB.read(lcoord);
                } else {
                    s = bongoIdle.read(lcoord);
                }
                if (s.a > 0.0f) {
                    rgb = s.rgb + rgb * (1.0f - s.a);
                }
            }
        }

        // 6. Cached 1Hz clock overlay
        if (u.flags.z != 0) {
            int2 local = int2(src) - int2(u.clockRect.xy);
            if (local.x >= 0 && local.y >= 0 &&
                local.x < int(u.clockRect.z) && local.y < int(u.clockRect.w)) {
                float4 s = clockTex.read(uint2(local));
                if (s.a > 0.0f) {
                    rgb = s.rgb + rgb * (1.0f - s.a);
                }
            }
        }

        // 7. Quantize, apply exact sRGB brightness LUT, write opaque BGRA via IOSurface texture
        uchar r = uchar(clamp(rint(rgb.r * 255.0f), 0.0f, 255.0f));
        uchar g = uchar(clamp(rint(rgb.g * 255.0f), 0.0f, 255.0f));
        uchar b = uchar(clamp(rint(rgb.b * 255.0f), 0.0f, 255.0f));
        if (u.canvas.w != 0) {
            r = lut[r];
            g = lut[g];
            b = lut[b];
        }
        outTex.write(float4(float(r) / 255.0f, float(g) / 255.0f, float(b) / 255.0f, 1.0f), gid);
    }
    """#

    init?(bongoDrawer: (CGContext, Int, Int, Bool, Bool) -> Void) {
        guard let device = MTLCreateSystemDefaultDevice(),
              let queue = device.makeCommandQueue(),
              let library = try? device.makeLibrary(source: Self.shaderSource, options: nil),
              let fn = library.makeFunction(name: "compositeFrame"),
              let pipeline = try? device.makeComputePipelineState(function: fn)
        else { return nil }

        let w = Layout.width, h = Layout.height
        self.device = device
        self.commandQueue = queue
        self.pipeline = pipeline

        guard let staticTex = Self.makeTexture(device: device, width: w, height: h),
              let columnsTex = Self.makeTexture(device: device, width: w, height: h),
              let bongoIdleTex = Self.makeTexture(device: device, width: Self.bongoWidth, height: Self.bongoHeight),
              let bongoTapATex = Self.makeTexture(device: device, width: Self.bongoWidth, height: Self.bongoHeight),
              let bongoTapBTex = Self.makeTexture(device: device, width: Self.bongoWidth, height: Self.bongoHeight),
              let clockTex = Self.makeTexture(device: device, width: Self.clockWidth, height: Self.clockHeight),
              let outPB = Self.makeOutputPixelBuffer(width: w, height: h),
              let surface = CVPixelBufferGetIOSurface(outPB)?.takeUnretainedValue()
        else { return nil }

        let outDesc = MTLTextureDescriptor.texture2DDescriptor(
            pixelFormat: .bgra8Unorm, width: w, height: h, mipmapped: false)
        outDesc.usage = [.shaderWrite]
        outDesc.storageMode = .shared
        guard let outTex = device.makeTexture(descriptor: outDesc, iosurface: surface, plane: 0)
        else { return nil }

        self.staticTex = staticTex
        self.columnsTex = columnsTex
        self.bongoIdleTex = bongoIdleTex
        self.bongoTapATex = bongoTapATex
        self.bongoTapBTex = bongoTapBTex
        self.clockTex = clockTex
        self.outputPixelBuffer = outPB
        self.outputTexture = outTex
        self.outputBytesPerRow = CVPixelBufferGetBytesPerRow(outPB)
        self.hardwareJPEG = HardwareJPEGEncoder(width: w, height: h)

        // Upload Pikachu sprite once
        if let pika = PikachuAsset.image,
           let pTex = Self.makeTextureFromCGImage(device: device, image: pika) {
            self.pikachuTex = pTex
        } else if let blank = Self.makeTexture(device: device, width: 1, height: 1) {
            var zero: UInt32 = 0
            blank.replace(region: MTLRegionMake2D(0, 0, 1, 1), mipmapLevel: 0,
                          withBytes: &zero, bytesPerRow: 4)
            self.pikachuTex = blank
        } else {
            return nil
        }

        // Pre-render all 3 Bongo Cat states once
        Self.renderAndUploadBongo(texture: bongoIdleTex, tapping: false, phase: false, drawer: bongoDrawer)
        Self.renderAndUploadBongo(texture: bongoTapATex, tapping: true, phase: true, drawer: bongoDrawer)
        Self.renderAndUploadBongo(texture: bongoTapBTex, tapping: true, phase: false, drawer: bongoDrawer)

        log("[Metal] GPU compositor initialized on \(device.name)")
    }

    private static func makeOutputPixelBuffer(width: Int, height: Int) -> CVPixelBuffer? {
        let attrs: [CFString: Any] = [
            kCVPixelBufferIOSurfacePropertiesKey: [:],
            kCVPixelBufferMetalCompatibilityKey: true,
        ]
        var pb: CVPixelBuffer?
        let status = CVPixelBufferCreate(
            kCFAllocatorDefault, width, height,
            kCVPixelFormatType_32BGRA, attrs as CFDictionary, &pb)
        guard status == kCVReturnSuccess, let buffer = pb else { return nil }
        // Tag as sRGB + BT.601 so VideoToolbox's hardware JPEG encoder uses the
        // JFIF-standard BT.601 YCbCr matrix instead of defaulting to BT.709.
        CVBufferSetAttachment(buffer, kCVImageBufferColorPrimariesKey,
                              kCVImageBufferColorPrimaries_ITU_R_709_2, .shouldPropagate)
        CVBufferSetAttachment(buffer, kCVImageBufferTransferFunctionKey,
                              kCVImageBufferTransferFunction_sRGB, .shouldPropagate)
        CVBufferSetAttachment(buffer, kCVImageBufferYCbCrMatrixKey,
                              kCVImageBufferYCbCrMatrix_ITU_R_601_4, .shouldPropagate)
        return buffer
    }

    private static func makeTexture(device: MTLDevice, width: Int, height: Int) -> MTLTexture? {
        let desc = MTLTextureDescriptor.texture2DDescriptor(
            pixelFormat: .rgba8Unorm, width: width, height: height, mipmapped: false)
        desc.usage = [.shaderRead]
        desc.storageMode = .shared
        return device.makeTexture(descriptor: desc)
    }

    private static func makeTextureFromCGImage(device: MTLDevice, image: CGImage) -> MTLTexture? {
        let w = image.width, h = image.height
        guard let ctx = CGContext(
            data: nil, width: w, height: h, bitsPerComponent: 8, bytesPerRow: w * 4,
            space: CGColorSpaceCreateDeviceRGB(),
            bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue),
              let ptr = ctx.data,
              let tex = makeTexture(device: device, width: w, height: h)
        else { return nil }
        ctx.draw(image, in: CGRect(x: 0, y: 0, width: w, height: h))
        tex.replace(region: MTLRegionMake2D(0, 0, w, h), mipmapLevel: 0,
                    withBytes: ptr, bytesPerRow: ctx.bytesPerRow)
        return tex
    }

    private static func renderAndUploadBongo(
        texture: MTLTexture, tapping: Bool, phase: Bool,
        drawer: (CGContext, Int, Int, Bool, Bool) -> Void
    ) {
        let w = bongoWidth, h = bongoHeight
        guard let ctx = CGContext(
            data: nil, width: w, height: h, bitsPerComponent: 8, bytesPerRow: w * 4,
            space: CGColorSpaceCreateDeviceRGB(),
            bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue),
              let ptr = ctx.data
        else { return }
        ctx.clear(CGRect(x: 0, y: 0, width: w, height: h))
        ctx.translateBy(x: 0, y: CGFloat(h))
        ctx.scaleBy(x: 1, y: -1)
        drawer(ctx, bongoAnchorCX, bongoAnchorBaseY, tapping, phase)
        texture.replace(region: MTLRegionMake2D(0, 0, w, h), mipmapLevel: 0,
                        withBytes: ptr, bytesPerRow: ctx.bytesPerRow)
    }

    // MARK: - Uploads

    func uploadStaticBase(bytes: UnsafeRawPointer, bytesPerRow: Int) {
        staticTex.replace(
            region: MTLRegionMake2D(0, 0, Layout.width, Layout.height),
            mipmapLevel: 0, withBytes: bytes, bytesPerRow: bytesPerRow)
    }

    func uploadColumns(bytes: UnsafeRawPointer, bytesPerRow: Int) {
        columnsTex.replace(
            region: MTLRegionMake2D(0, 0, Layout.width, Layout.height),
            mipmapLevel: 0, withBytes: bytes, bytesPerRow: bytesPerRow)
    }

    func updateClockIfNeeded(text: String, second: Int, fontSize: CGFloat) {
        if let cached = cachedClockKey, cached.second == second, cached.fontSize == fontSize {
            return
        }
        if clockCtx == nil {
            clockCtx = CGContext(
                data: nil, width: Self.clockWidth, height: Self.clockHeight,
                bitsPerComponent: 8, bytesPerRow: Self.clockWidth * 4,
                space: colorSpace,
                bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue)
        }
        guard let ctx = clockCtx, let ptr = ctx.data else { return }
        ctx.clear(CGRect(x: 0, y: 0, width: Self.clockWidth, height: Self.clockHeight))
        ctx.saveGState()
        ctx.translateBy(x: 0, y: CGFloat(Self.clockHeight))
        ctx.scaleBy(x: 1, y: -1)
        Draw.centeredText(ctx, text, cx: Self.clockWidth / 2, y: 0,
                          font: Fonts.system(fontSize, weight: .medium),
                          color: Color.textW)
        ctx.restoreGState()

        clockTex.replace(
            region: MTLRegionMake2D(0, 0, Self.clockWidth, Self.clockHeight),
            mipmapLevel: 0, withBytes: ptr, bytesPerRow: ctx.bytesPerRow)
        cachedClockKey = (second, fontSize)
    }

    // MARK: - Dispatch

    private func lutBuffer(for brightness: Int) -> MTLBuffer? {
        if let hit = lutBuffers[brightness] { return hit }
        let table = JPEGEncoder.brightnessLUT(level: brightness)
        guard let buf = device.makeBuffer(bytes: table, length: table.count,
                                          options: .storageModeShared)
        else { return nil }
        lutBuffers[brightness] = buf
        return buf
    }

    private func dispatch(uniforms: CompositeUniforms, brightness: Int) -> Bool {
        var u = uniforms
        guard let lutBuf = lutBuffer(for: max(1, min(10, brightness))),
              let cmdBuf = commandQueue.makeCommandBuffer(),
              let encoder = cmdBuf.makeComputeCommandEncoder()
        else { return false }

        encoder.setComputePipelineState(pipeline)
        encoder.setTexture(staticTex, index: 0)
        encoder.setTexture(columnsTex, index: 1)
        encoder.setTexture(pikachuTex, index: 2)
        encoder.setTexture(bongoIdleTex, index: 3)
        encoder.setTexture(bongoTapATex, index: 4)
        encoder.setTexture(bongoTapBTex, index: 5)
        encoder.setTexture(clockTex, index: 6)
        encoder.setTexture(outputTexture, index: 7)
        encoder.setBytes(&u, length: MemoryLayout<CompositeUniforms>.stride, index: 0)
        encoder.setBuffer(lutBuf, offset: 0, index: 1)

        let tg = MTLSize(width: 16, height: 16, depth: 1)
        let grid = MTLSize(width: Layout.width, height: Layout.height, depth: 1)
        encoder.dispatchThreads(grid, threadsPerThreadgroup: tg)
        encoder.endEncoding()
        cmdBuf.commit()
        cmdBuf.waitUntilCompleted()
        return cmdBuf.status == .completed
    }

    /// Composite on GPU directly into the IOSurface-backed BGRA CVPixelBuffer
    /// and encode to JPEG via VideoToolbox hardware encoder (zero CPU copies),
    /// falling back transparently to ImageIO if hardware encoding is unavailable.
    func renderToJPEG(uniforms: CompositeUniforms, brightness: Int,
                      quality: Double = 0.9, maxBytes: Int = 650_000) -> Data? {
        guard dispatch(uniforms: uniforms, brightness: brightness) else { return nil }
        if let hw = hardwareJPEG,
           let data = hw.encode(outputPixelBuffer, quality: quality, maxBytes: maxBytes) {
            return data
        }

        // Software ImageIO fallback borrowing the IOSurface buffer directly.
        CVPixelBufferLockBaseAddress(outputPixelBuffer, .readOnly)
        defer { CVPixelBufferUnlockBaseAddress(outputPixelBuffer, .readOnly) }
        guard let base = CVPixelBufferGetBaseAddress(outputPixelBuffer) else { return nil }
        let byteCount = outputBytesPerRow * Layout.height
        let bitmapInfo = CGBitmapInfo(
            rawValue: CGBitmapInfo.byteOrder32Little.rawValue
                | CGImageAlphaInfo.noneSkipFirst.rawValue)
        return autoreleasepool {
            guard let provider = CGDataProvider(
                dataInfo: nil,
                data: base,
                size: byteCount,
                releaseData: { _, _, _ in }),
                  let image = CGImage(
                    width: Layout.width, height: Layout.height,
                    bitsPerComponent: 8, bitsPerPixel: 32,
                    bytesPerRow: outputBytesPerRow,
                    space: colorSpace,
                    bitmapInfo: bitmapInfo,
                    provider: provider, decode: nil, shouldInterpolate: false,
                    intent: .defaultIntent)
            else { return nil }
            return JPEGEncoder.encodePreprocessed(image, quality: quality, maxBytes: maxBytes)
        }
    }

    /// Composite on GPU and return a self-owned CGImage copy (safe to retain across frames).
    func renderToCGImage(uniforms: CompositeUniforms, brightness: Int) -> CGImage? {
        guard dispatch(uniforms: uniforms, brightness: brightness) else { return nil }
        CVPixelBufferLockBaseAddress(outputPixelBuffer, .readOnly)
        guard let base = CVPixelBufferGetBaseAddress(outputPixelBuffer) else {
            CVPixelBufferUnlockBaseAddress(outputPixelBuffer, .readOnly)
            return nil
        }
        let data = Data(bytes: base, count: outputBytesPerRow * Layout.height)
        CVPixelBufferUnlockBaseAddress(outputPixelBuffer, .readOnly)
        guard let provider = CGDataProvider(data: data as CFData) else { return nil }
        let bitmapInfo = CGBitmapInfo(
            rawValue: CGBitmapInfo.byteOrder32Little.rawValue
                | CGImageAlphaInfo.noneSkipFirst.rawValue)
        return CGImage(
            width: Layout.width, height: Layout.height,
            bitsPerComponent: 8, bitsPerPixel: 32,
            bytesPerRow: outputBytesPerRow,
            space: colorSpace,
            bitmapInfo: bitmapInfo,
            provider: provider, decode: nil, shouldInterpolate: false,
            intent: .defaultIntent)
    }
}
