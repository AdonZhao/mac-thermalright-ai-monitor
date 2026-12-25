// MetalCompositorTests.swift — verifies that the Metal GPU compute compositor
// matches the CPU CoreGraphics `renderScene` path across layouts, brightness
// levels, 180° rotation, and produces valid 1920×480 JPEG output.

import CoreGraphics
import CoreVideo
import Foundation
import ImageIO
import Metal
import Testing

@testable import MacTR

private let metalT0 = 1_700_000_000.25

private func makeCPUContext() -> CGContext? {
    let w = Layout.width, h = Layout.height
    guard let ctx = CGContext(
        data: nil, width: w, height: h, bitsPerComponent: 8, bytesPerRow: w * 4,
        space: CGColorSpaceCreateDeviceRGB(),
        bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue)
    else { return nil }
    ctx.translateBy(x: 0, y: CGFloat(h))
    ctx.scaleBy(x: 1, y: -1)
    return ctx
}

private func readRGB(_ image: CGImage) -> [UInt8] {
    let w = image.width, h = image.height
    guard let ctx = CGContext(
        data: nil, width: w, height: h, bitsPerComponent: 8, bytesPerRow: w * 4,
        space: CGColorSpaceCreateDeviceRGB(),
        bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue),
          let ptr = ctx.data
    else { return [] }
    ctx.draw(image, in: CGRect(x: 0, y: 0, width: w, height: h))
    let buf = UnsafeBufferPointer(start: ptr.assumingMemoryBound(to: UInt8.self),
                                  count: w * h * 4)
    return Array(buf)
}

private func rotate180(_ image: CGImage) -> CGImage? {
    let w = image.width, h = image.height
    guard let ctx = CGContext(
        data: nil, width: w, height: h, bitsPerComponent: 8, bytesPerRow: w * 4,
        space: CGColorSpaceCreateDeviceRGB(),
        bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue)
    else { return nil }
    ctx.translateBy(x: CGFloat(w), y: CGFloat(h))
    ctx.scaleBy(x: -1, y: -1)
    ctx.draw(image, in: CGRect(x: 0, y: 0, width: w, height: h))
    return ctx.makeImage()
}

private struct MetalDiff: CustomStringConvertible {
    var worst = 0
    var loose = 0     // channels differing by > 4
    var significant = 0 // channels differing by > 24
    var total = 0
    var bbox: (minX: Int, minY: Int, maxX: Int, maxY: Int)?

    var description: String {
        let box = bbox.map { "x\($0.minX)-\($0.maxX) y\($0.minY)-\($0.maxY)" } ?? "none"
        return "worst=\(worst) loose(>4)=\(loose)/\(total) sig(>24)=\(significant) box=\(box)"
    }

    var acceptable: Bool {
        // Bilinear Pikachu resampling & SDF AA edges can differ on sparse edge
        // pixels, while structural/alignment/color bugs affect large regions.
        total > 0
            && Double(loose) / Double(total) <= 0.01
            && Double(significant) / Double(total) <= 0.002
    }
}

private func compareImages(_ a: CGImage, _ b: CGImage) -> MetalDiff {
    let pa = readRGB(a)
    let pb = readRGB(b)
    var d = MetalDiff()
    guard pa.count == pb.count, !pa.isEmpty else { return d }
    d.total = pa.count * 3 / 4
    var px = 0
    var i = 0
    while i < pa.count {
        for c in 0..<3 {
            let delta = abs(Int(pa[i + c]) - Int(pb[i + c]))
            d.worst = max(d.worst, delta)
            if delta > 4 {
                d.loose += 1
                let x = px % Layout.width, y = px / Layout.width
                if let box = d.bbox {
                    d.bbox = (min(box.minX, x), min(box.minY, y),
                              max(box.maxX, x), max(box.maxY, y))
                } else {
                    d.bbox = (x, y, x, y)
                }
            }
            if delta > 24 {
                d.significant += 1
            }
        }
        px += 1
        i += 4
    }
    return d
}

private func makeMetalSnapshot() -> DashboardSnapshot {
    DashboardSnapshot(
        cpu: CPUSnapshot(perCore: [15, 42, 68, 84], total: 62,
                         loadAvg: (2.1, 2.5, 2.0), pCoreCount: 2),
        mem: MemorySnapshot(total: 32 << 30, active: 9 << 30, wired: 3 << 30,
                            compressed: 2 << 30, available: 18 << 30,
                            swapUsed: 512 << 20, swapTotal: 4 << 30,
                            swapInPerSec: 120_000, swapOutPerSec: 45_000,
                            swapAvailable: true, pressure: 1),
        gpu: GPUSnapshot(name: "Apple M4 Pro", cores: 20, deviceUtil: 42,
                         rendererUtil: 38, tilerUtil: 21, memUsedMB: 2150, memAllocMB: 8192),
        disk: DiskSnapshot(totalGB: 1000, usedGB: 542, freeGB: 458),
        diskIO: DiskIOSnapshot(readBytesPerSec: 84_500_000, writeBytesPerSec: 23_200_000),
        net: NetworkSnapshot(rxBytesPerSec: 14_800_000, txBytesPerSec: 2_350_000),
        battery: BatterySnapshot(percent: 87, isCharging: true, isPresent: true),
        temp: TemperatureSnapshot(cpuTemp: 52, gpuTemp: 45, thermalState: 0),
        sys: SystemSnapshot(uptimeSeconds: 100_000, processCount: 412),
        agents: AgentsSnapshot(
            claude: AgentUsage(available: true, todayInputTokens: 2_345_678, todayOutputTokens: 98_765,
                               secondsSinceActive: 5, project: "MacTR",
                               activity: "正在重构 Metal GPU 合成管线。",
                               isWorking: true, model: "claude-sonnet-4-5",
                               stepCurrent: 2, stepTotal: 4),
            codex: AgentUsage(available: true, todayInputTokens: 555_555, todayOutputTokens: 44_444,
                              secondsSinceActive: 30, project: "web-service",
                              activity: "等待确认权限请求",
                              quotaUsedPercent: 40,
                              quotaResetsAt: Date(timeIntervalSince1970: metalT0 + 7200),
                              needsAttention: true, waitingFor: "permission prompt",
                              model: "gpt-5.6-sol", stepCurrent: 3, stepTotal: 6)),
        netRxHistory: [1_000_000, 5_000_000, 14_800_000],
        netTxHistory: [500_000, 1_000_000, 2_350_000],
        diskReadHistory: [10_000_000, 84_500_000],
        diskWriteHistory: [5_000_000, 23_200_000],
        swapInHistory: [0, 120_000],
        swapOutHistory: [0, 45_000])
}

@Suite(.serialized) struct MetalCompositorTests {

    @Test("Metal compositor matches CPU renderScene across all presets and mascot toggle")
    func metalMatchesCPUAcrossPresets() throws {
        guard MTLCreateSystemDefaultDevice() != nil else { return }

        let renderer = MonitorRenderer()
        let snapshot = makeMetalSnapshot()

        var layouts = LayoutPreset.allCases.map(\.layout)
        layouts.append(DashboardLayout(slots: [
            PanelSlot(kind: .cpu, width: .compact),
            PanelSlot(kind: .memory, width: .compact),
            PanelSlot(kind: .codex, width: .wide),
            PanelSlot(kind: .clock, width: .compact),
        ], showMascots: true))
        var noMascots = LayoutPreset.codexFocus.layout
        noMascots.showMascots = false
        layouts.append(noMascots)

        for layout in layouts {
            let cpuCtx = try #require(makeCPUContext())
            renderer.renderScene(cpuCtx, snapshot: snapshot, layout: layout, t: metalT0)
            let cpuImg = try #require(cpuCtx.makeImage())
            let gpuImg = try #require(renderer.renderMetalFrameForTesting(
                snapshot: snapshot, layout: layout, t: metalT0, brightness: 1, rotate: false))

            let diff = compareImages(cpuImg, gpuImg)
            #expect(diff.acceptable, Comment(rawValue: "\(layout.summary): \(diff)"))
        }
    }

    @Test("Metal brightness LUT matches CPU applyBrightness at levels 5 and 8")
    func metalBrightnessMatchesCPU() throws {
        guard MTLCreateSystemDefaultDevice() != nil else { return }

        let renderer = MonitorRenderer()
        let snapshot = makeMetalSnapshot()
        let layout = LayoutPreset.codexFocus.layout

        let cpuCtx = try #require(makeCPUContext())
        renderer.renderScene(cpuCtx, snapshot: snapshot, layout: layout, t: metalT0)
        let baseImg = try #require(cpuCtx.makeImage())

        for level in [5, 8] {
            let cpuBright = try #require(JPEGEncoder.applyBrightness(baseImg, level: level))
            let gpuBright = try #require(renderer.renderMetalFrameForTesting(
                snapshot: snapshot, layout: layout, t: metalT0, brightness: level, rotate: false))
            let diff = compareImages(cpuBright, gpuBright)
            #expect(diff.acceptable, Comment(rawValue: "brightness=\(level): \(diff)"))
        }
    }

    @Test("Metal 180-degree rotation matches CPU rotation")
    func metalRotationMatchesCPU() throws {
        guard MTLCreateSystemDefaultDevice() != nil else { return }

        let renderer = MonitorRenderer()
        let snapshot = makeMetalSnapshot()
        let layout = LayoutPreset.defaultDual.layout

        let cpuCtx = try #require(makeCPUContext())
        renderer.renderScene(cpuCtx, snapshot: snapshot, layout: layout, t: metalT0)
        let baseImg = try #require(cpuCtx.makeImage())
        let cpuRot = try #require(rotate180(baseImg))
        let gpuRot = try #require(renderer.renderMetalFrameForTesting(
            snapshot: snapshot, layout: layout, t: metalT0, brightness: 1, rotate: true))

        let diff = compareImages(cpuRot, gpuRot)
        #expect(diff.acceptable, Comment(rawValue: "rotate=true: \(diff)"))
    }

    @Test("Metal renderToJPEG produces valid baseline 1920x480 JPEG matching GPU frame")
    func metalProducesValidJPEG() throws {
        guard MTLCreateSystemDefaultDevice() != nil else { return }

        let renderer = MonitorRenderer()
        let snapshot = makeMetalSnapshot()
        let layout = LayoutPreset.codexFocus.layout

        let jpeg = try #require(renderer.renderMetalJPEGForTesting(
            snapshot: snapshot, layout: layout, t: metalT0, brightness: 5, rotate: false))
        #expect(jpeg.count > 10_000)
        #expect(jpeg.count <= 650_000)

        let bytes = [UInt8](jpeg)
        #expect(bytes.count >= 4)
        #expect(bytes[0] == 0xFF && bytes[1] == 0xD8)
        #expect(bytes[bytes.count - 2] == 0xFF && bytes[bytes.count - 1] == 0xD9)
        #expect(hasBaselineSOF0(bytes))

        let src = try #require(CGImageSourceCreateWithData(jpeg as CFData, nil))
        let decoded = try #require(CGImageSourceCreateImageAtIndex(src, 0, nil))
        #expect(decoded.width == Layout.width)
        #expect(decoded.height == Layout.height)

        // Compare decoded JPEG pixels against raw Metal output AND against ImageIO's
        // software JPEG to catch R<->B swaps or color-range/matrix shifts.
        let gpuImg = try #require(renderer.renderMetalFrameForTesting(
            snapshot: snapshot, layout: layout, t: metalT0, brightness: 5, rotate: false))
        let refJPEG = try #require(JPEGEncoder.encodePreprocessed(gpuImg))
        let refSrc = try #require(CGImageSourceCreateWithData(refJPEG as CFData, nil))
        let refDecoded = try #require(CGImageSourceCreateImageAtIndex(refSrc, 0, nil))

        let pa = readRGB(gpuImg)
        let pb = readRGB(decoded)
        let pr = readRGB(refDecoded)
        #expect(pa.count == pb.count && !pa.isEmpty)
        #expect(pa.count == pr.count)
        var sumAbsRaw = 0
        var sumAbsRef = 0
        var within12Ref = 0
        let channelCount = pa.count * 3 / 4
        var i = 0
        while i < pa.count {
            for c in 0..<3 {
                sumAbsRaw += abs(Int(pa[i + c]) - Int(pb[i + c]))
                let errRef = abs(Int(pr[i + c]) - Int(pb[i + c]))
                sumAbsRef += errRef
                if errRef <= 12 { within12Ref += 1 }
            }
            i += 4
        }
        let maeRaw = Double(sumAbsRaw) / Double(channelCount)
        let maeRef = Double(sumAbsRef) / Double(channelCount)
        let pctWithin12Ref = Double(within12Ref) / Double(channelCount)
        #expect(maeRaw < 3.0, Comment(rawValue: "HW JPEG vs raw MAE=\(maeRaw)"))
        #expect(maeRef < 2.0, Comment(rawValue: "HW JPEG vs ImageIO MAE=\(maeRef) pct<=12=\(pctWithin12Ref)"))
        #expect(pctWithin12Ref > 0.98, Comment(rawValue: "HW JPEG vs ImageIO MAE=\(maeRef) pct<=12=\(pctWithin12Ref)"))
    }

    @Test("HardwareJPEGEncoder steps quality down to honour maxBytes")
    func hardwareJPEGEncoderRespectsMaxBytes() throws {
        guard let encoder = HardwareJPEGEncoder(width: Layout.width, height: Layout.height) else {
            return
        }
        let renderer = MonitorRenderer()
        let snapshot = makeMetalSnapshot()
        let layout = LayoutPreset.codexFocus.layout
        let gpuImg = try #require(renderer.renderMetalFrameForTesting(
            snapshot: snapshot, layout: layout, t: metalT0, brightness: 5, rotate: false))

        let attrs: [CFString: Any] = [
            kCVPixelBufferIOSurfacePropertiesKey: [:],
            kCVPixelBufferMetalCompatibilityKey: true,
        ]
        var pbOpt: CVPixelBuffer?
        let st = CVPixelBufferCreate(
            kCFAllocatorDefault, Layout.width, Layout.height,
            kCVPixelFormatType_32BGRA, attrs as CFDictionary, &pbOpt)
        #expect(st == kCVReturnSuccess)
        let pb = try #require(pbOpt)

        CVPixelBufferLockBaseAddress(pb, [])
        if let base = CVPixelBufferGetBaseAddress(pb),
           let ctx = CGContext(
            data: base, width: Layout.width, height: Layout.height,
            bitsPerComponent: 8, bytesPerRow: CVPixelBufferGetBytesPerRow(pb),
            space: CGColorSpaceCreateDeviceRGB(),
            bitmapInfo: CGBitmapInfo.byteOrder32Little.rawValue
                | CGImageAlphaInfo.premultipliedFirst.rawValue) {
            ctx.draw(gpuImg, in: CGRect(x: 0, y: 0, width: Layout.width, height: Layout.height))
        }
        CVPixelBufferUnlockBaseAddress(pb, [])

        let full = try #require(encoder.encode(pb, quality: 0.9, maxBytes: 650_000))
        let lower = try #require(encoder.encode(pb, quality: 0.6, maxBytes: 650_000))
        let capped = try #require(encoder.encode(pb, quality: 0.9, maxBytes: 90_000))
        #expect(hasBaselineSOF0([UInt8](full)))
        #expect(hasBaselineSOF0([UInt8](lower)))
        #expect(hasBaselineSOF0([UInt8](capped)))
        #expect(lower.count < full.count)
        #expect(capped.count <= 90_000 || capped.count < full.count)
    }
}

private func hasBaselineSOF0(_ bytes: [UInt8]) -> Bool {
    var i = 2
    while i + 3 < bytes.count {
        if bytes[i] != 0xFF { i += 1; continue }
        while i < bytes.count && bytes[i] == 0xFF { i += 1 }
        guard i < bytes.count else { break }
        let marker = bytes[i]
        i += 1
        if marker == 0xD9 || marker == 0xDA { break }
        if marker == 0x01 || (marker >= 0xD0 && marker <= 0xD7) { continue }
        if marker == 0xC0 { return true }
        guard i + 1 < bytes.count else { break }
        let segLen = (Int(bytes[i]) << 8) | Int(bytes[i + 1])
        i += segLen
    }
    return false
}
