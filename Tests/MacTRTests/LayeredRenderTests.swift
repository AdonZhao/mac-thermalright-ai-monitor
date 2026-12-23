// LayeredRenderTests.swift — the layered (cached) frame composition must look
// exactly like drawing the whole scene directly across all layouts, and must
// skip redundant rebuilds and hidden-agent frame-rate boosts.

import CoreGraphics
import Foundation
import Testing

@testable import MacTR

// MARK: - Fixtures

private let t0 = 1_700_000_000.0

private func makeContext() -> CGContext? {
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

private func pixels(_ ctx: CGContext) -> [UInt8] {
    guard let data = ctx.data else { return [] }
    return Array(UnsafeBufferPointer(start: data.assumingMemoryBound(to: UInt8.self),
                                     count: ctx.bytesPerRow * ctx.height))
}

private struct DiffStats: Equatable, CustomStringConvertible {
    var worst = 0
    var loose = 0
    var total = 0
    var bbox: (minX: Int, minY: Int, maxX: Int, maxY: Int)?

    static func == (a: DiffStats, b: DiffStats) -> Bool {
        a.worst == b.worst && a.loose == b.loose && a.total == b.total
    }

    var description: String {
        let box = bbox.map { "x\($0.minX)-\($0.maxX) y\($0.minY)-\($0.maxY)" } ?? "none"
        return "worst=\(worst) loose=\(loose)/\(total) box=\(box)"
    }
    var acceptable: Bool {
        total > 0 && worst <= 24 && Double(loose) / Double(total) <= 0.005
    }
}

private func diffStats(_ a: [UInt8], _ b: [UInt8]) -> DiffStats {
    var s = DiffStats()
    guard a.count == b.count, !a.isEmpty else { return s }
    s.total = a.count
    for i in 0..<a.count {
        let d = abs(Int(a[i]) - Int(b[i]))
        s.worst = max(s.worst, d)
        if d > 3 {
            s.loose += 1
            let px = i / 4
            let x = px % Layout.width, y = px / Layout.width
            if let box = s.bbox {
                s.bbox = (min(box.minX, x), min(box.minY, y),
                          max(box.maxX, x), max(box.maxY, y))
            } else {
                s.bbox = (x, y, x, y)
            }
        }
    }
    return s
}

private let cpuA = CPUSnapshot(perCore: [12, 34, 56, 78], total: 45,
                               loadAvg: (1.0, 1.2, 1.4), pCoreCount: 2)
private let cpuB = CPUSnapshot(perCore: [90, 80, 70, 60], total: 75,
                               loadAvg: (4.0, 3.0, 2.0), pCoreCount: 2)
private let memA = MemorySnapshot(
    total: 32 << 30, active: 8 << 30, wired: 4 << 30, compressed: 2 << 30,
    available: 16 << 30, swapUsed: 512 << 20, swapTotal: 4 << 30,
    swapInPerSec: 100_000, swapOutPerSec: 50_000, swapAvailable: true, pressure: 1)
private let gpuA = GPUSnapshot(
    name: "Apple M4 Pro", cores: 20, deviceUtil: 40, rendererUtil: 35,
    tilerUtil: 20, memUsedMB: 2048, memAllocMB: 8192)
private let diskA = DiskSnapshot(totalGB: 1000, usedGB: 450, freeGB: 550)
private let diskIOA = DiskIOSnapshot(readBytesPerSec: 50_000_000, writeBytesPerSec: 15_000_000)
private let netA = NetworkSnapshot(rxBytesPerSec: 12_000_000, txBytesPerSec: 2_000_000)
private let batA = BatterySnapshot(percent: 82, isCharging: true, isPresent: true)
private let tempA = TemperatureSnapshot(cpuTemp: 55, gpuTemp: 50, thermalState: 0)
private let sysA = SystemSnapshot(uptimeSeconds: 100_000, processCount: 412)

private let idleUsage = AgentUsage(
    available: true, todayInputTokens: 123_456, todayOutputTokens: 7890,
    secondsSinceActive: 600, project: "demo-project", activity: "空闲")
private let workingUsage = AgentUsage(
    available: true, todayInputTokens: 2_345_678, todayOutputTokens: 98_765,
    secondsSinceActive: 5, project: "mac-thermalright-ai-monitor",
    activity: "正在重构渲染层，这是一段足够长的中文活动描述，用来驱动折行和多行布局。",
    isWorking: true, model: "claude-fable-5", stepCurrent: 2, stepTotal: 5)
private let attentionUsage = AgentUsage(
    available: true, todayInputTokens: 555_555, todayOutputTokens: 44_444,
    secondsSinceActive: 30, project: "review-branch", activity: "等待确认 | 权限请求",
    quotaUsedPercent: 40, quotaResetsAt: Date(timeIntervalSince1970: t0 + 7200),
    needsAttention: true, waitingFor: "permission prompt")

private func makeSnapshot(claude: AgentUsage, codex: AgentUsage,
                          cpu: CPUSnapshot = cpuA) -> DashboardSnapshot {
    DashboardSnapshot(
        cpu: cpu, mem: memA, gpu: gpuA, disk: diskA, diskIO: diskIOA,
        net: netA, battery: batA, temp: tempA, sys: sysA,
        agents: AgentsSnapshot(claude: claude, codex: codex),
        netRxHistory: [1_000_000, 5_000_000, 12_000_000],
        netTxHistory: [500_000, 1_000_000, 2_000_000],
        diskReadHistory: [10_000_000, 50_000_000],
        diskWriteHistory: [5_000_000, 15_000_000],
        swapInHistory: [0, 100_000],
        swapOutHistory: [0, 50_000])
}

// MARK: - Tests

@Suite(.serialized) struct LayeredRenderTests {

    @Test("layered composition matches direct rendering, idle / working / attention",
          arguments: [
              (idleUsage, idleUsage),
              (workingUsage, idleUsage),
              (attentionUsage, workingUsage),
          ])
    func layeredMatchesDirect(pair: (AgentUsage, AgentUsage)) throws {
        let renderer = MonitorRenderer()
        let snapshot = makeSnapshot(claude: pair.0, codex: pair.1)
        let direct = try #require(makeContext())
        let layered = try #require(makeContext())

        renderer.renderScene(direct, snapshot: snapshot, layout: .default, t: t0)
        renderer.composeLayeredFrame(layered, snapshot: snapshot, layout: .default, t: t0)

        let stats = diffStats(pixels(direct), pixels(layered))
        #expect(stats.acceptable, Comment(rawValue: stats.description))
    }

    @Test("layered composition matches direct rendering across all presets and mascot toggle")
    func layeredMatchesDirectAcrossPresets() throws {
        let renderer = MonitorRenderer()
        let snapshot = makeSnapshot(claude: workingUsage, codex: attentionUsage)
        var layouts = LayoutPreset.allCases.map(\.layout)
        var noMascots = LayoutPreset.codexFocus.layout
        noMascots.showMascots = false
        layouts.append(noMascots)
        layouts.append(DashboardLayout(slots: [
            PanelSlot(kind: .cpu, width: .compact),
            PanelSlot(kind: .memory, width: .compact),
            PanelSlot(kind: .clock, width: .compact),
        ], showMascots: true))

        for layout in layouts {
            let direct = try #require(makeContext())
            let layered = try #require(makeContext())
            renderer.renderScene(direct, snapshot: snapshot, layout: layout, t: t0)
            renderer.composeLayeredFrame(layered, snapshot: snapshot, layout: layout, t: t0)
            let stats = diffStats(pixels(direct), pixels(layered))
            #expect(stats.acceptable, Comment(rawValue: "\(layout.summary): \(stats.description)"))
        }
    }

    @Test("layered composition matches direct rendering at a second animation phase")
    func layeredMatchesDirectAtOtherPhase() throws {
        let renderer = MonitorRenderer()
        let snapshot = makeSnapshot(claude: workingUsage, codex: attentionUsage)
        let direct = try #require(makeContext())
        let layered = try #require(makeContext())

        renderer.composeLayeredFrame(layered, snapshot: snapshot, layout: .default, t: t0)
        renderer.renderScene(direct, snapshot: snapshot, layout: .default, t: t0 + 1.25)
        renderer.composeLayeredFrame(layered, snapshot: snapshot, layout: .default, t: t0 + 1.25)

        let stats = diffStats(pixels(direct), pixels(layered))
        #expect(stats.acceptable, Comment(rawValue: stats.description))
    }

    @Test("static layers rebuild only when the data or layout changes")
    func staticLayersRebuildOnDataChangeOnly() throws {
        let renderer = MonitorRenderer()
        let snapshot = makeSnapshot(claude: workingUsage, codex: idleUsage)
        let ctx = try #require(makeContext())

        renderer.composeLayeredFrame(ctx, snapshot: snapshot, layout: .default, t: t0)
        renderer.composeLayeredFrame(ctx, snapshot: snapshot, layout: .default, t: t0 + 0.066)
        renderer.composeLayeredFrame(ctx, snapshot: snapshot, layout: .default, t: t0 + 0.133)
        #expect(renderer.staticLayerRebuilds == 1)

        let snapshotB = makeSnapshot(claude: workingUsage, codex: idleUsage, cpu: cpuB)
        renderer.composeLayeredFrame(ctx, snapshot: snapshotB, layout: .default, t: t0 + 0.2)
        #expect(renderer.staticLayerRebuilds == 2)
    }

    @Test("changing layout invalidates both static and agent layers")
    func layoutChangeInvalidatesBothLayers() throws {
        let renderer = MonitorRenderer()
        let snapshot = makeSnapshot(claude: workingUsage, codex: idleUsage)
        let ctx = try #require(makeContext())

        renderer.composeLayeredFrame(ctx, snapshot: snapshot, layout: LayoutPreset.defaultDual.layout, t: t0)
        #expect(renderer.staticLayerRebuilds == 1)
        #expect(renderer.columnsRebuilds == 1)

        renderer.composeLayeredFrame(ctx, snapshot: snapshot, layout: LayoutPreset.codexFocus.layout, t: t0 + 0.5)
        #expect(renderer.staticLayerRebuilds == 2)
        #expect(renderer.columnsRebuilds == 2)
    }

    @Test("system-only layout skips building the agent columns layer")
    func systemOnlySkipsColumnsLayer() throws {
        let renderer = MonitorRenderer()
        let snapshot = makeSnapshot(claude: workingUsage, codex: attentionUsage)
        let ctx = try #require(makeContext())

        renderer.composeLayeredFrame(ctx, snapshot: snapshot, layout: LayoutPreset.systemOnly.layout, t: t0)
        #expect(renderer.staticLayerRebuilds == 1)
        #expect(renderer.columnsRebuilds == 0)
    }

    @Test("a CPU change rebuilds the base but does not re-layout the agent columns")
    func cpuChangeDoesNotRebuildColumns() throws {
        let renderer = MonitorRenderer()
        let ctx = try #require(makeContext())

        renderer.composeLayeredFrame(ctx, snapshot: makeSnapshot(claude: workingUsage, codex: idleUsage, cpu: cpuA),
                                     layout: .default, t: t0)
        renderer.composeLayeredFrame(ctx, snapshot: makeSnapshot(claude: workingUsage, codex: idleUsage, cpu: cpuB),
                                     layout: .default, t: t0 + 0.5)

        #expect(renderer.staticLayerRebuilds == 2)
        #expect(renderer.columnsRebuilds == 1)
    }

    @Test("an agent activity change rebuilds the columns but not the base")
    func agentChangeDoesNotRebuildBase() throws {
        let renderer = MonitorRenderer()
        let ctx = try #require(makeContext())

        renderer.composeLayeredFrame(ctx, snapshot: makeSnapshot(claude: workingUsage, codex: idleUsage),
                                     layout: .default, t: t0)
        let changed = AgentUsage(
            available: true, todayInputTokens: workingUsage.todayInputTokens,
            todayOutputTokens: workingUsage.todayOutputTokens,
            secondsSinceActive: workingUsage.secondsSinceActive, project: workingUsage.project,
            activity: "换了一条新的活动消息", isWorking: true,
            model: workingUsage.model, stepCurrent: workingUsage.stepCurrent,
            stepTotal: workingUsage.stepTotal)
        renderer.composeLayeredFrame(ctx, snapshot: makeSnapshot(claude: changed, codex: idleUsage),
                                     layout: .default, t: t0 + 0.5)

        #expect(renderer.staticLayerRebuilds == 1)
        #expect(renderer.columnsRebuilds == 2)
    }

    @Test("a seconds-since-active tick with the same display text skips the rebuild")
    func displayEquivalentAgentTickSkipsRebuild() throws {
        let renderer = MonitorRenderer()
        let ctx = try #require(makeContext())

        let atFive = workingUsage
        let atSeven = AgentUsage(
            available: true, todayInputTokens: atFive.todayInputTokens,
            todayOutputTokens: atFive.todayOutputTokens,
            secondsSinceActive: 7, project: atFive.project,
            activity: atFive.activity, isWorking: true,
            model: atFive.model, stepCurrent: atFive.stepCurrent,
            stepTotal: atFive.stepTotal)

        renderer.composeLayeredFrame(ctx, snapshot: makeSnapshot(claude: atFive, codex: idleUsage),
                                     layout: .default, t: t0)
        renderer.composeLayeredFrame(ctx, snapshot: makeSnapshot(claude: atSeven, codex: idleUsage),
                                     layout: .default, t: t0 + 0.5)
        #expect(renderer.columnsRebuilds == 1)

        let direct = try #require(makeContext())
        let layered = try #require(makeContext())
        renderer.renderScene(direct, snapshot: makeSnapshot(claude: atSeven, codex: idleUsage),
                             layout: .default, t: t0 + 0.5)
        renderer.composeLayeredFrame(layered, snapshot: makeSnapshot(claude: atSeven, codex: idleUsage),
                                     layout: .default, t: t0 + 0.5)
        let stats = diffStats(pixels(direct), pixels(layered))
        #expect(stats.acceptable, Comment(rawValue: stats.description))
    }

    @Test("animation keeps moving between frames with identical data")
    func animationMovesWithoutDataChange() throws {
        let renderer = MonitorRenderer()
        let snapshot = makeSnapshot(claude: workingUsage, codex: idleUsage)
        let frame1 = try #require(makeContext())
        let frame2 = try #require(makeContext())

        renderer.composeLayeredFrame(frame1, snapshot: snapshot, layout: .default, t: t0)
        renderer.composeLayeredFrame(frame2, snapshot: snapshot, layout: .default, t: t0 + 1.25)

        #expect(pixels(frame1) != pixels(frame2))
    }

    @Test("hidden working agent does not request high frame rate")
    func hiddenAgentDoesNotBoostFrameRate() {
        let renderer = MonitorRenderer()
        let snapshot = makeSnapshot(claude: workingUsage, codex: idleUsage, cpu: cpuA)

        // Default includes Claude (working) → high frame rate
        renderer.updateSnapshotForTesting(snapshot, layout: LayoutPreset.defaultDual.layout)
        #expect(renderer.wantsHighFrameRate() == true)

        // Codex Focus excludes Claude; Codex is idle and CPU is 45% → low frame rate
        renderer.updateSnapshotForTesting(snapshot, layout: LayoutPreset.codexFocus.layout)
        #expect(renderer.wantsHighFrameRate() == false)

        // High CPU with mascots off → low frame rate
        var noMascots = LayoutPreset.codexFocus.layout
        noMascots.showMascots = false
        renderer.updateSnapshotForTesting(makeSnapshot(claude: workingUsage, codex: idleUsage, cpu: cpuB),
                                          layout: noMascots)
        #expect(renderer.wantsHighFrameRate() == false)

        // High CPU with mascots on → high frame rate
        renderer.updateSnapshotForTesting(makeSnapshot(claude: workingUsage, codex: idleUsage, cpu: cpuB),
                                          layout: LayoutPreset.codexFocus.layout)
        #expect(renderer.wantsHighFrameRate() == true)
    }
}
