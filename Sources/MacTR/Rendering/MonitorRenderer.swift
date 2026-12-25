// MonitorRenderer.swift — Composable multi-panel dashboard renderer
//
// Renders any `DashboardLayout` into the 1920×480 frame using the two-layer
// cache:
//   staticBase    (opaque)      gradient + non-agent panel contents + agent frames
//   columnsImage  (transparent) agent panel text/content (skipped if no agents)
// Animated tints draw underneath `columnsImage`; mascots and the seconds clock
// draw per-frame on top. Both `renderScene` (direct) and `composeLayeredFrame`
// (cached) iterate `layout.resolveFrames()` in the same order so they stay
// visually identical.

import AppKit
import CoreGraphics
import Foundation

// MARK: - Dashboard Snapshot

struct DashboardSnapshot: Equatable, Sendable {
    var cpu: CPUSnapshot?
    var mem: MemorySnapshot?
    var gpu: GPUSnapshot?
    var disk: DiskSnapshot?
    var diskIO: DiskIOSnapshot?
    var net: NetworkSnapshot?
    var battery: BatterySnapshot?
    var temp: TemperatureSnapshot?
    var sys: SystemSnapshot?
    var agents: AgentsSnapshot
    var netRxHistory: [Double]
    var netTxHistory: [Double]
    var diskReadHistory: [Double]
    var diskWriteHistory: [Double]
    var swapInHistory: [Double]
    var swapOutHistory: [Double]

    init(
        cpu: CPUSnapshot? = nil,
        mem: MemorySnapshot? = nil,
        gpu: GPUSnapshot? = nil,
        disk: DiskSnapshot? = nil,
        diskIO: DiskIOSnapshot? = nil,
        net: NetworkSnapshot? = nil,
        battery: BatterySnapshot? = nil,
        temp: TemperatureSnapshot? = nil,
        sys: SystemSnapshot? = nil,
        agents: AgentsSnapshot = AgentsSnapshot(claude: .empty, codex: .empty),
        netRxHistory: [Double] = [],
        netTxHistory: [Double] = [],
        diskReadHistory: [Double] = [],
        diskWriteHistory: [Double] = [],
        swapInHistory: [Double] = [],
        swapOutHistory: [Double] = []
    ) {
        self.cpu = cpu
        self.mem = mem
        self.gpu = gpu
        self.disk = disk
        self.diskIO = diskIO
        self.net = net
        self.battery = battery
        self.temp = temp
        self.sys = sys
        self.agents = agents
        self.netRxHistory = netRxHistory
        self.netTxHistory = netTxHistory
        self.diskReadHistory = diskReadHistory
        self.diskWriteHistory = diskWriteHistory
        self.swapInHistory = swapInHistory
        self.swapOutHistory = swapOutHistory
    }

    static let emptyCPU = CPUSnapshot(perCore: [], total: 0, loadAvg: (0, 0, 0), pCoreCount: 0)
    static let emptyMem = MemorySnapshot(
        total: 0, active: 0, wired: 0, compressed: 0, available: 0,
        swapUsed: 0, swapTotal: 0, swapInPerSec: 0, swapOutPerSec: 0,
        swapAvailable: false, pressure: 1)
    static let emptyGPU = GPUSnapshot(
        name: "GPU", cores: 0, deviceUtil: 0, rendererUtil: 0,
        tilerUtil: 0, memUsedMB: 0, memAllocMB: 0)
    static let emptyDisk = DiskSnapshot(totalGB: 0, usedGB: 0, freeGB: 0)
    static let emptyDiskIO = DiskIOSnapshot(readBytesPerSec: 0, writeBytesPerSec: 0)
    static let emptyNet = NetworkSnapshot(rxBytesPerSec: 0, txBytesPerSec: 0)
    static let emptyTemp = TemperatureSnapshot(cpuTemp: nil, gpuTemp: nil, thermalState: 0)
}

// MARK: - MonitorRenderer

final class MonitorRenderer: FrameRenderer, @unchecked Sendable {

    private let collector = SystemMetricsCollector()
    private let agentCollector = AgentUsageCollector()
    let textWrapper = TextWrapper()

    private static let historyLength = 30

    // Background metrics collection — decoupled from frame loop for consistent refresh
    private let metricsQueue = DispatchQueue(label: "com.thermalvision.metrics")
    private var metricsRunning = false
    private let lock = NSLock()

    // Active layout and cached snapshots (guarded by `lock`)
    private var _layout: DashboardLayout = .default
    private var needsImmediateSlowCollect = false
    private var _snapshot = DashboardSnapshot()

    // Reusable CGContext — avoids allocating 3.6MB every 0.5s (prevents CG raster data leak)
    private var reusableCtx: CGContext?

    // MARK: Layer cache

    private struct SystemStaticKey: Equatable {
        let uptimeMinutes: Int
        let processCount: Int
        let selfCPUTenths: Int
        let selfShareTenths: Int?
        let selfFootprintMB: Int

        init(_ sys: SystemSnapshot) {
            uptimeMinutes = sys.uptimeSeconds / 60
            processCount = sys.processCount
            selfCPUTenths = Int((sys.selfCPUPercent * 10).rounded())
            selfShareTenths = sys.selfShareOfLoad.map { Int(($0 * 10).rounded()) }
            selfFootprintMB = Int((Double(sys.selfFootprintBytes) / 1_048_576).rounded())
        }
    }

    private struct StaticKey: Equatable {
        let layout: DashboardLayout
        let dayKey: String?
        let cpu: CPUSnapshot?
        let mem: MemorySnapshot?
        let gpu: GPUSnapshot?
        let disk: DiskSnapshot?
        let diskIO: DiskIOSnapshot?
        let net: NetworkSnapshot?
        let battery: BatterySnapshot?
        let temp: TemperatureSnapshot?
        let sys: SystemStaticKey?
        let netRxHistory: [Double]?
        let netTxHistory: [Double]?
        let diskReadHistory: [Double]?
        let diskWriteHistory: [Double]?
        let swapInHistory: [Double]?
        let swapOutHistory: [Double]?
    }

    private struct ColumnDisplayKey: Equatable {
        let kind: AgentKind
        let available: Bool
        let project: String?
        let activity: String?
        let model: String?
        let waitingFor: String?
        let agoText: String
        let agoActive: Bool
        let stepCurrent: Int?
        let stepTotal: Int?
        let tokensTotal: String
        let tokensIn: String
        let tokensOut: String
        // NOT quantized: the quota bar draws this at sub-percent precision
        let quotaPercent: Double?
        let quotaResetText: String?

        init(kind: AgentKind, usage u: AgentUsage) {
            self.kind = kind
            available = u.available
            project = u.project
            activity = u.activity
            model = u.model
            waitingFor = u.waitingFor
            (agoText, agoActive) = MonitorRenderer.agoDisplay(u)
            stepCurrent = u.stepCurrent
            stepTotal = u.stepTotal
            tokensTotal = MonitorRenderer.formatTokensCN(u.todayTotalTokens)
            tokensIn = MonitorRenderer.formatTokensCN(u.todayInputTokens)
            tokensOut = MonitorRenderer.formatTokensCN(u.todayOutputTokens)
            quotaPercent = u.quotaUsedPercent
            quotaResetText = u.quotaResetsAt.map {
                MonitorRenderer.quotaResetDisplay(secondsUntilReset: max(0, Int($0.timeIntervalSinceNow)))
            }
        }
    }

    private struct ColumnsKey: Equatable {
        let agentFrames: [PanelFrame]
        let columns: [ColumnDisplayKey]
    }

    private var staticCtx: CGContext?
    private var columnsCtx: CGContext?
    private var staticBase: CGImage?
    private var columnsImage: CGImage?
    private var cachedStaticKey: StaticKey?
    private var cachedColumnsKey: ColumnsKey?
    /// Rebuild counts — observability for tests.
    private(set) var staticLayerRebuilds = 0
    private(set) var columnsRebuilds = 0

    // Optional GPU compositor (guarded by `renderMutex`). Falls back to CPU
    // CoreGraphics composition if Metal is unavailable.
    private var metalCompositor: MetalFrameCompositor?
    private var metalInitAttempted = false
    private var metalStaticUploaded = false
    private var metalColumnsUploaded = false

    // Shared date/clock formatting. Locked because render() (USB queue) and
    // renderScene() (main-thread preview) both format.
    private let formatterLock = NSLock()
    private var clockCache: (second: Int, string: String)?
    private var dateCache: (minute: Int, date: String, weekday: String)?
    private let clockFormatter: DateFormatter = {
        let f = DateFormatter()
        f.locale = Locale(identifier: "en_US")
        f.dateFormat = "HH:mm:ss"
        return f
    }()
    private let dateFormatter: DateFormatter = {
        let f = DateFormatter()
        f.locale = Locale(identifier: "en_US")
        f.dateFormat = "yyyy-MM-dd"
        return f
    }()
    private let weekdayFormatter: DateFormatter = {
        let f = DateFormatter()
        f.locale = Locale(identifier: "en_US")
        f.dateFormat = "EEEE"
        return f
    }()

    /// "HH:mm:ss" for t, cached per whole second. Internal for tests.
    func clockString(t: Double) -> String {
        let second = Int(t)
        formatterLock.lock()
        defer { formatterLock.unlock() }
        if let cached = clockCache, cached.second == second { return cached.string }
        let string = clockFormatter.string(from: Date(timeIntervalSince1970: t))
        clockCache = (second, string)
        return string
    }

    func formattedDate(t: Double) -> (date: String, weekday: String) {
        let minute = Int(t) / 60
        formatterLock.lock()
        defer { formatterLock.unlock() }
        if let cached = dateCache, cached.minute == minute {
            return (cached.date, cached.weekday)
        }
        let date = Date(timeIntervalSince1970: t)
        let dateStr = dateFormatter.string(from: date)
        let weekdayStr = weekdayFormatter.string(from: date)
        dateCache = (minute, dateStr, weekdayStr)
        return (dateStr, weekdayStr)
    }

    // Test mode (--test-flash): force visible agent columns into the flashing state
    private var testFlashUntil: Date?

    func enableTestFlash(seconds: TimeInterval) {
        testFlashUntil = Date().addingTimeInterval(seconds)
        log("[Metrics] Test flash enabled for \(Int(seconds))s")
    }

    private func withAttention(_ u: AgentUsage) -> AgentUsage {
        AgentUsage(available: u.available,
                   todayInputTokens: u.todayInputTokens,
                   todayOutputTokens: u.todayOutputTokens,
                   secondsSinceActive: u.secondsSinceActive,
                   project: u.project, activity: u.activity,
                   quotaUsedPercent: u.quotaUsedPercent,
                   quotaResetsAt: u.quotaResetsAt,
                   needsAttention: true,
                   waitingFor: u.waitingFor, model: u.model,
                   stepCurrent: u.stepCurrent, stepTotal: u.stepTotal,
                   stepText: u.stepText)
    }

    // MARK: - Layout Configuration

    func updateLayout(_ layout: DashboardLayout) {
        let valid = layout.validated()
        lock.lock()
        let changed = valid != _layout
        _layout = valid
        if changed {
            needsImmediateSlowCollect = true
        }
        lock.unlock()
    }

    var currentLayout: DashboardLayout {
        lock.lock()
        defer { lock.unlock() }
        return _layout
    }

    /// Exposed for tests verifying that hidden agents do not keep frame rate high.
    func updateSnapshotForTesting(_ snapshot: DashboardSnapshot, layout: DashboardLayout) {
        lock.lock()
        _snapshot = snapshot
        _layout = layout.validated()
        lock.unlock()
    }

    // MARK: - Metrics Collection (on-demand per active layout)

    func startMetrics() {
        lock.lock()
        guard !metricsRunning else { lock.unlock(); return }
        metricsRunning = true
        let layout = _layout
        needsImmediateSlowCollect = false
        lock.unlock()

        log("[Metrics] Starting collection for layout \(layout.summary)...")
        let kinds = layout.enabledKinds

        let cpu0 = kinds.contains(.cpu) ? collector.collectCPU() : nil
        let mem = kinds.contains(.memory) ? collector.collectMemory() : nil
        let gpu = kinds.contains(.gpu) ? collector.collectGPU() : nil
        let net0 = kinds.contains(.network) ? collector.collectNetwork() : nil
        let diskIO0 = kinds.contains(.disk) ? collector.collectDiskIO() : nil
        let disk = kinds.contains(.disk) ? collector.collectDisk() : nil
        let battery = kinds.contains(.clock) ? collector.collectBattery() : nil
        let temp = (kinds.contains(.cpu) || kinds.contains(.gpu)) ? collector.collectTemperature() : nil
        let sys = (kinds.contains(.memory) || kinds.contains(.clock)) ? collector.collectSystem() : nil
        let agents = layout.enabledAgents.isEmpty
            ? AgentsSnapshot(claude: .empty, codex: .empty)
            : agentCollector.collect(enabled: layout.enabledAgents)

        lock.lock()
        _snapshot = DashboardSnapshot(
            cpu: cpu0, mem: mem, gpu: gpu, disk: disk, diskIO: diskIO0,
            net: net0, battery: battery, temp: temp, sys: sys, agents: agents)
        lock.unlock()

        // Second pass for delta-based metrics (CPU / Network / DiskIO)
        if kinds.contains(.cpu) || kinds.contains(.network) || kinds.contains(.disk) {
            Thread.sleep(forTimeInterval: 0.3)
            let cpu1 = kinds.contains(.cpu) ? collector.collectCPU() : nil
            let net1 = kinds.contains(.network) ? collector.collectNetwork() : nil
            let diskIO1 = kinds.contains(.disk) ? collector.collectDiskIO() : nil
            lock.lock()
            if let cpu1 { _snapshot.cpu = cpu1 }
            if let net1 {
                _snapshot.net = net1
                appendHistory(&_snapshot.netRxHistory, net1.rxBytesPerSec)
                appendHistory(&_snapshot.netTxHistory, net1.txBytesPerSec)
            }
            if let diskIO1 {
                _snapshot.diskIO = diskIO1
                appendHistory(&_snapshot.diskReadHistory, diskIO1.readBytesPerSec)
                appendHistory(&_snapshot.diskWriteHistory, diskIO1.writeBytesPerSec)
            }
            lock.unlock()
        }

        metricsQueue.async { [weak self] in self?.metricsLoop() }
    }

    func stopMetrics() {
        log("[Metrics] Stopping collection")
        lock.lock()
        metricsRunning = false
        lock.unlock()
    }

    /// True only when an *enabled* element needs smooth animation:
    ///   - Pikachu crackling under heavy CPU (when CPU & mascots are enabled)
    ///   - Any enabled agent working or flashing attention
    func wantsHighFrameRate() -> Bool {
        lock.lock()
        let layout = _layout
        let cpuTotal = _snapshot.cpu?.total ?? 0
        let agents = _snapshot.agents
        lock.unlock()

        for slot in layout.slots {
            switch slot.kind {
            case .cpu:
                if layout.showMascots, cpuTotal > 55 { return true }
            case .claude:
                if agents.claude.isWorking || agents.claude.needsAttention { return true }
            case .codex:
                if agents.codex.isWorking || agents.codex.needsAttention { return true }
            default:
                break
            }
        }
        return false
    }

    private func metricsLoop() {
        log("[Metrics] Loop started on metricsQueue")
        var slowTick = 0
        var tempTick = 0
        var diskTick = 0
        while true {
            lock.lock()
            let running = metricsRunning
            let layout = _layout
            let forceSlow = needsImmediateSlowCollect
            needsImmediateSlowCollect = false
            lock.unlock()
            guard running else { break }

            let kinds = layout.enabledKinds
            let runSlow = forceSlow || slowTick >= 2
            let runTemp = forceSlow || tempTick >= 4
            let runDisk = forceSlow || diskTick >= 59
            slowTick = runSlow ? 0 : slowTick + 1
            tempTick = runTemp ? 0 : tempTick + 1
            diskTick = runDisk ? 0 : diskTick + 1

            autoreleasepool {
                let cpu = kinds.contains(.cpu) ? collector.collectCPU() : nil
                let mem = kinds.contains(.memory) ? collector.collectMemory() : nil
                let gpu = kinds.contains(.gpu) ? collector.collectGPU() : nil
                let net = kinds.contains(.network) ? collector.collectNetwork() : nil
                let diskIO = kinds.contains(.disk) ? collector.collectDiskIO() : nil

                var temp: TemperatureSnapshot?
                var disk: DiskSnapshot?
                var battery: BatterySnapshot?
                var sys: SystemSnapshot?
                var agents: AgentsSnapshot?

                if runTemp && (kinds.contains(.cpu) || kinds.contains(.gpu)) {
                    temp = collector.collectTemperature()
                }
                if runDisk && kinds.contains(.disk) {
                    disk = collector.collectDisk()
                }
                if runSlow {
                    if kinds.contains(.clock) {
                        battery = collector.collectBattery()
                    }
                    if kinds.contains(.memory) || kinds.contains(.clock) {
                        sys = collector.collectSystem()
                    }
                    if !layout.enabledAgents.isEmpty {
                        agents = agentCollector.collect(enabled: layout.enabledAgents)
                    }
                }

                lock.lock()
                if let cpu { _snapshot.cpu = cpu }
                if let mem {
                    _snapshot.mem = mem
                    appendHistory(&_snapshot.swapInHistory, mem.swapInPerSec)
                    appendHistory(&_snapshot.swapOutHistory, mem.swapOutPerSec)
                }
                if let gpu { _snapshot.gpu = gpu }
                if let net {
                    _snapshot.net = net
                    appendHistory(&_snapshot.netRxHistory, net.rxBytesPerSec)
                    appendHistory(&_snapshot.netTxHistory, net.txBytesPerSec)
                }
                if let diskIO {
                    _snapshot.diskIO = diskIO
                    appendHistory(&_snapshot.diskReadHistory, diskIO.readBytesPerSec)
                    appendHistory(&_snapshot.diskWriteHistory, diskIO.writeBytesPerSec)
                }
                if let temp { _snapshot.temp = temp }
                if let disk { _snapshot.disk = disk }
                if let battery { _snapshot.battery = battery }
                if let sys { _snapshot.sys = sys }
                if let agents { _snapshot.agents = agents }
                lock.unlock()
            }

            Thread.sleep(forTimeInterval: 1.0)
        }
        log("[Metrics] Loop exited (metricsRunning=false)")
    }

    private func appendHistory(_ array: inout [Double], _ value: Double) {
        array.append(value)
        if array.count > Self.historyLength {
            array.removeFirst(array.count - Self.historyLength)
        }
    }

    // MARK: - Demo Mode

    var demoMode = false

    private func demoSnapshot(coreCount: Int = 10) -> DashboardSnapshot {
        let tt = Date().timeIntervalSince1970
        let n = max(1, coreCount)
        let cores: [Double] = (0..<n).map { i in
            let wave: Double = sin(tt * 1.3 + Double(i) * 0.9)
            return 25.0 + 55.0 * (0.5 + 0.5 * wave)
        }
        let total: Double = cores.reduce(0.0, +) / Double(n)
        let pCores = max(1, Int(Double(n) * 0.8))
        let cpu = CPUSnapshot(perCore: cores, total: total,
                              loadAvg: (3.5, 4.2, 3.8), pCoreCount: pCores)
        let gb: UInt64 = 1024 * 1024 * 1024
        let mem = MemorySnapshot(
            total: 32 * gb, active: 9 * gb, wired: 3 * gb,
            compressed: 2 * gb, available: 18 * gb,
            swapUsed: 512 * 1024 * 1024, swapTotal: 4 * gb,
            swapInPerSec: 120_000, swapOutPerSec: 45_000, swapAvailable: true, pressure: 1)
        let gpu = GPUSnapshot(
            name: "Apple M4 Pro (G16, 20 cores)", cores: 20,
            deviceUtil: 42, rendererUtil: 38, tilerUtil: 21,
            memUsedMB: 2150, memAllocMB: 8192)
        let disk = DiskSnapshot(totalGB: 1000, usedGB: 542, freeGB: 458)
        let diskIO = DiskIOSnapshot(readBytesPerSec: 84_500_000, writeBytesPerSec: 23_200_000)
        let net = NetworkSnapshot(rxBytesPerSec: 14_800_000, txBytesPerSec: 2_350_000)
        let battery = BatterySnapshot(percent: 87, isCharging: true, isPresent: true)
        let temp = TemperatureSnapshot(cpuTemp: 52, gpuTemp: 45, thermalState: 0)
        let sys = SystemSnapshot(
            uptimeSeconds: 27 * 3600 + 3 * 60, processCount: 612,
            selfCPUPercent: 4.2, selfShareOfLoad: 1.8, selfFootprintBytes: 256 * 1_048_576)
        let agents = AgentsSnapshot(
            claude: AgentUsage(available: true,
                               todayInputTokens: 48_300_000, todayOutputTokens: 512_000,
                               secondsSinceActive: 3, project: "MacTR",
                               activity: """
                               已完成 AI Agents 面板的三项优化，改动集中在两个文件：

                               | 文件 | 改动 |
                               |---|---|
                               | Collector | 解析消息与待办 |
                               | Renderer | 表格化排版 |
                               """,
                               isWorking: true,
                               model: "claude-sonnet-4-5",
                               stepCurrent: 3, stepTotal: 4,
                               stepText: "渲染 Claude 消息表格"),
            codex: AgentUsage(available: true,
                              todayInputTokens: 60_100_000, todayOutputTokens: 375_000,
                              secondsSinceActive: 6, project: "web-service",
                              activity: """
                              已完成部署，四个服务全部推送到 `main`：

                              | 服务 | 提交 | 文件 |
                              |---|---|---:|
                              | `api-gateway` | `a4872c56` | 24 |
                              | `auth-service` | `4d6934de` | 10 |
                              | `web-client` | `9b0e17aa` | 32 |
                              | `job-worker` | `ac02bea6` | 88 |
                              """,
                              quotaUsedPercent: 57,
                              quotaResetsAt: Date().addingTimeInterval(3600 * 24 * 6),
                              isWorking: true,
                              model: "gpt-5.6-sol",
                              stepCurrent: 4, stepTotal: 6,
                              stepText: "部署到预发环境并跑冒烟测试"))

        let rxHist = (0..<Self.historyLength).map { i in
            (6.0 + 9.0 * abs(sin(Double(i) * 0.45 + tt))) * 1_000_000
        }
        let txHist = (0..<Self.historyLength).map { i in
            (1.2 + 3.2 * abs(cos(Double(i) * 0.35 + tt))) * 1_000_000
        }
        let readHist = (0..<Self.historyLength).map { i in
            (30.0 + 80.0 * abs(sin(Double(i) * 0.5))) * 1_000_000
        }
        let writeHist = (0..<Self.historyLength).map { i in
            (10.0 + 40.0 * abs(cos(Double(i) * 0.4))) * 1_000_000
        }
        let swapInHist = (0..<Self.historyLength).map { i in
            (40.0 + 140.0 * abs(sin(Double(i) * 0.3))) * 1_000
        }
        let swapOutHist = (0..<Self.historyLength).map { i in
            (20.0 + 80.0 * abs(cos(Double(i) * 0.35))) * 1_000
        }

        return DashboardSnapshot(
            cpu: cpu, mem: mem, gpu: gpu, disk: disk, diskIO: diskIO,
            net: net, battery: battery, temp: temp, sys: sys, agents: agents,
            netRxHistory: rxHist, netTxHistory: txHist,
            diskReadHistory: readHist, diskWriteHistory: writeHist,
            swapInHistory: swapInHist, swapOutHistory: swapOutHist)
    }

    func renderSimulated(coreCount: Int, layout: DashboardLayout = .default) -> CGImage? {
        let snapshot = demoSnapshot(coreCount: coreCount)
        let w = Layout.width, h = Layout.height
        let colorSpace = CGColorSpaceCreateDeviceRGB()
        guard let ctx = CGContext(data: nil, width: w, height: h, bitsPerComponent: 8,
                                  bytesPerRow: w * 4, space: colorSpace,
                                  bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue)
        else { return nil }
        ctx.translateBy(x: 0, y: CGFloat(h)); ctx.scaleBy(x: 1, y: -1)
        renderScene(ctx, snapshot: snapshot, layout: layout.validated(),
                    t: Date().timeIntervalSince1970)
        return ctx.makeImage()
    }

    // MARK: - Scene Composition

    private func makeStaticKey(layout: DashboardLayout, snapshot: DashboardSnapshot,
                               t: Double) -> StaticKey {
        let kinds = layout.enabledKinds
        let needsDate = kinds.contains(.memory) || kinds.contains(.clock)
        let dayKey = needsDate ? formattedDate(t: t).date : nil
        return StaticKey(
            layout: layout,
            dayKey: dayKey,
            cpu: kinds.contains(.cpu) ? (snapshot.cpu ?? DashboardSnapshot.emptyCPU) : nil,
            mem: kinds.contains(.memory) ? (snapshot.mem ?? DashboardSnapshot.emptyMem) : nil,
            gpu: kinds.contains(.gpu) ? (snapshot.gpu ?? DashboardSnapshot.emptyGPU) : nil,
            disk: kinds.contains(.disk) ? (snapshot.disk ?? DashboardSnapshot.emptyDisk) : nil,
            diskIO: kinds.contains(.disk) ? (snapshot.diskIO ?? DashboardSnapshot.emptyDiskIO) : nil,
            net: kinds.contains(.network) ? (snapshot.net ?? DashboardSnapshot.emptyNet) : nil,
            battery: kinds.contains(.clock) ? snapshot.battery : nil,
            temp: (kinds.contains(.cpu) || kinds.contains(.gpu))
                ? (snapshot.temp ?? DashboardSnapshot.emptyTemp) : nil,
            sys: (kinds.contains(.memory) || kinds.contains(.clock))
                ? snapshot.sys.map(SystemStaticKey.init) : nil,
            netRxHistory: kinds.contains(.network) ? snapshot.netRxHistory : nil,
            netTxHistory: kinds.contains(.network) ? snapshot.netTxHistory : nil,
            diskReadHistory: kinds.contains(.disk) ? snapshot.diskReadHistory : nil,
            diskWriteHistory: kinds.contains(.disk) ? snapshot.diskWriteHistory : nil,
            swapInHistory: (kinds.contains(.memory) && kinds.contains(.clock))
                ? snapshot.swapInHistory : nil,
            swapOutHistory: (kinds.contains(.memory) && kinds.contains(.clock))
                ? snapshot.swapOutHistory : nil)
    }

    private func isAgentsBusy(layout: DashboardLayout, agents: AgentsSnapshot) -> Bool {
        layout.enabledAgents.contains { kind in
            let u = agents[kind]
            return u.isWorking || u.needsAttention
        }
    }

    /// Draw the entire dashboard directly without caching. Used by one-shot
    /// paths and as the reference `composeLayeredFrame` is tested against.
    func renderScene(_ ctx: CGContext, snapshot: DashboardSnapshot,
                     layout: DashboardLayout, t: Double) {
        let valid = layout.validated()
        let frames = valid.resolveFrames()
        let hasSeparateClock = valid.enabledKinds.contains(.clock)
        let agentsBusy = isAgentsBusy(layout: valid, agents: snapshot.agents)

        Draw.gradientBackground(ctx)

        // 1. Static panels + agent panel frames
        for frame in frames {
            drawStaticPanel(ctx, frame: frame, snapshot: snapshot,
                            hasSeparateClock: hasSeparateClock, t: t)
        }

        // 2. Agent tints (under content)
        for frame in frames {
            if let agentKind = frame.kind.agentKind {
                renderAgentPanelTint(ctx, frame: frame, kind: agentKind,
                                     usage: snapshot.agents[agentKind], t: t)
            }
        }

        // 3. Agent contents
        for frame in frames {
            if let agentKind = frame.kind.agentKind {
                renderAgentPanelContent(ctx, frame: frame, kind: agentKind,
                                        usage: snapshot.agents[agentKind])
            }
        }

        // 4. Animated overlays (mascots + clock)
        for frame in frames {
            drawAnimatedPanel(ctx, frame: frame, snapshot: snapshot,
                              agentsBusy: agentsBusy, hasSeparateClock: hasSeparateClock,
                              showMascots: valid.showMascots, t: t)
        }
    }

    /// Draw the dashboard into `ctx` via the two cached layers, rebuilding only
    /// what changed. Callers must serialize (`render()` holds `renderMutex`).
    func composeLayeredFrame(_ ctx: CGContext, snapshot: DashboardSnapshot,
                             layout: DashboardLayout, t: Double) {
        let valid = layout.validated()
        let frames = valid.resolveFrames()
        let agentFrames = frames.filter { $0.kind.isAgent }
        let hasSeparateClock = valid.enabledKinds.contains(.clock)
        let agentsBusy = isAgentsBusy(layout: valid, agents: snapshot.agents)

        let staticKey = makeStaticKey(layout: valid, snapshot: snapshot, t: t)
        if staticKey != cachedStaticKey || staticBase == nil {
            rebuildStaticBase(frames: frames, snapshot: snapshot,
                              hasSeparateClock: hasSeparateClock, key: staticKey, t: t)
        }

        if let base = staticBase { blitFullFrame(ctx, base) }

        if !agentFrames.isEmpty {
            let columnsKey = ColumnsKey(
                agentFrames: agentFrames,
                columns: agentFrames.compactMap { frame in
                    frame.kind.agentKind.map {
                        ColumnDisplayKey(kind: $0, usage: snapshot.agents[$0])
                    }
                })
            if columnsKey != cachedColumnsKey || columnsImage == nil {
                rebuildColumns(agentFrames: agentFrames, agents: snapshot.agents, key: columnsKey)
            }

            for frame in agentFrames {
                if let agentKind = frame.kind.agentKind {
                    renderAgentPanelTint(ctx, frame: frame, kind: agentKind,
                                         usage: snapshot.agents[agentKind], t: t)
                }
            }

            if let cols = columnsImage { blitFullFrame(ctx, cols) }
        }

        for frame in frames {
            drawAnimatedPanel(ctx, frame: frame, snapshot: snapshot,
                              agentsBusy: agentsBusy, hasSeparateClock: hasSeparateClock,
                              showMascots: valid.showMascots, t: t)
        }
    }

    private func drawStaticPanel(_ ctx: CGContext, frame: PanelFrame,
                                 snapshot: DashboardSnapshot,
                                 hasSeparateClock: Bool, t: Double) {
        switch frame.kind {
        case .cpu:
            renderCPUPanelStatic(ctx, frame: frame,
                                 cpu: snapshot.cpu ?? DashboardSnapshot.emptyCPU,
                                 temp: snapshot.temp ?? DashboardSnapshot.emptyTemp)
        case .memory:
            renderMemoryPanelStatic(ctx, frame: frame,
                                    mem: snapshot.mem ?? DashboardSnapshot.emptyMem,
                                    sys: snapshot.sys,
                                    hasSeparateClock: hasSeparateClock,
                                    swapInHistory: snapshot.swapInHistory,
                                    swapOutHistory: snapshot.swapOutHistory,
                                    t: t)
        case .gpu:
            renderGPUPanelStatic(ctx, frame: frame,
                                 gpu: snapshot.gpu ?? DashboardSnapshot.emptyGPU,
                                 temp: snapshot.temp ?? DashboardSnapshot.emptyTemp)
        case .network:
            renderNetworkPanelStatic(ctx, frame: frame,
                                     net: snapshot.net ?? DashboardSnapshot.emptyNet,
                                     rxHistory: snapshot.netRxHistory,
                                     txHistory: snapshot.netTxHistory)
        case .disk:
            renderDiskPanelStatic(ctx, frame: frame,
                                  disk: snapshot.disk ?? DashboardSnapshot.emptyDisk,
                                  diskIO: snapshot.diskIO ?? DashboardSnapshot.emptyDiskIO,
                                  readHistory: snapshot.diskReadHistory,
                                  writeHistory: snapshot.diskWriteHistory)
        case .clock:
            renderClockPanelStatic(ctx, frame: frame,
                                   sys: snapshot.sys,
                                   battery: snapshot.battery,
                                   t: t)
        case .claude:
            renderAgentPanelFrame(ctx, frame: frame, kind: .claude)
        case .codex:
            renderAgentPanelFrame(ctx, frame: frame, kind: .codex)
        }
    }

    private func drawAnimatedPanel(_ ctx: CGContext, frame: PanelFrame,
                                   snapshot: DashboardSnapshot,
                                   agentsBusy: Bool, hasSeparateClock: Bool,
                                   showMascots: Bool, t: Double) {
        switch frame.kind {
        case .cpu:
            renderCPUPanelAnimated(ctx, frame: frame,
                                   cpuTotal: snapshot.cpu?.total ?? 0,
                                   agentsBusy: agentsBusy,
                                   showMascot: showMascots, t: t)
        case .memory:
            renderMemoryPanelAnimated(ctx, frame: frame,
                                      agentsBusy: agentsBusy,
                                      hasSeparateClock: hasSeparateClock,
                                      showMascot: showMascots, t: t)
        case .clock:
            renderClockPanelAnimated(ctx, frame: frame,
                                     agentsBusy: agentsBusy,
                                     showMascot: showMascots, t: t)
        default:
            break
        }
    }

    private func rebuildStaticBase(frames: [PanelFrame], snapshot: DashboardSnapshot,
                                   hasSeparateClock: Bool, key: StaticKey, t: Double) {
        if staticCtx == nil { staticCtx = Self.makeLayerContext() }
        guard let sctx = staticCtx else { return }

        sctx.saveGState()
        sctx.translateBy(x: 0, y: CGFloat(Layout.height))
        sctx.scaleBy(x: 1, y: -1)
        Draw.gradientBackground(sctx)
        for frame in frames {
            drawStaticPanel(sctx, frame: frame, snapshot: snapshot,
                            hasSeparateClock: hasSeparateClock, t: t)
        }
        staticBase = sctx.makeImage()
        sctx.restoreGState()

        cachedStaticKey = key
        staticLayerRebuilds += 1
        metalStaticUploaded = false
    }

    private func rebuildColumns(agentFrames: [PanelFrame], agents: AgentsSnapshot,
                                key: ColumnsKey) {
        if columnsCtx == nil { columnsCtx = Self.makeLayerContext() }
        guard let cctx = columnsCtx else { return }

        cctx.clear(CGRect(x: 0, y: 0, width: Layout.width, height: Layout.height))
        cctx.saveGState()
        cctx.translateBy(x: 0, y: CGFloat(Layout.height))
        cctx.scaleBy(x: 1, y: -1)
        for frame in agentFrames {
            if let agentKind = frame.kind.agentKind {
                renderAgentPanelContent(cctx, frame: frame, kind: agentKind,
                                        usage: agents[agentKind])
            }
        }
        columnsImage = cctx.makeImage()
        cctx.restoreGState()

        cachedColumnsKey = key
        columnsRebuilds += 1
        metalColumnsUploaded = false
    }

    // MARK: - Metal GPU Compositor Path

    private func ensureMetalCompositor() -> MetalFrameCompositor? {
        if !metalInitAttempted {
            metalInitAttempted = true
            metalCompositor = MetalFrameCompositor { [weak self] ctx, cx, baseY, tapping, phase in
                self?.drawBongoCat(ctx, cx: cx, baseY: baseY, tapping: tapping, phase: phase)
            }
            if metalCompositor == nil {
                log("[Metal] Unavailable — falling back to CPU composition")
            }
        }
        return metalCompositor
    }

    private func prepareMetalLayers(metal: MetalFrameCompositor,
                                    snapshot: DashboardSnapshot,
                                    layout: DashboardLayout, t: Double)
        -> (frames: [PanelFrame], hasColumns: Bool) {
        let valid = layout.validated()
        let frames = valid.resolveFrames()
        let agentFrames = frames.filter { $0.kind.isAgent }
        let hasSeparateClock = valid.enabledKinds.contains(.clock)

        let staticKey = makeStaticKey(layout: valid, snapshot: snapshot, t: t)
        if staticKey != cachedStaticKey || staticBase == nil {
            rebuildStaticBase(frames: frames, snapshot: snapshot,
                              hasSeparateClock: hasSeparateClock, key: staticKey, t: t)
        }
        if !metalStaticUploaded, let sctx = staticCtx, let sdata = sctx.data {
            metal.uploadStaticBase(bytes: sdata, bytesPerRow: sctx.bytesPerRow)
            metalStaticUploaded = true
        }

        let hasColumns = !agentFrames.isEmpty
        if hasColumns {
            let columnsKey = ColumnsKey(
                agentFrames: agentFrames,
                columns: agentFrames.compactMap { frame in
                    frame.kind.agentKind.map {
                        ColumnDisplayKey(kind: $0, usage: snapshot.agents[$0])
                    }
                })
            if columnsKey != cachedColumnsKey || columnsImage == nil {
                rebuildColumns(agentFrames: agentFrames, agents: snapshot.agents, key: columnsKey)
            }
            if !metalColumnsUploaded, let cctx = columnsCtx, let cdata = cctx.data {
                metal.uploadColumns(bytes: cdata, bytesPerRow: cctx.bytesPerRow)
                metalColumnsUploaded = true
            }
        }
        return (frames, hasColumns)
    }

    private static let deviceRGBSpace = CGColorSpaceCreateDeviceRGB()

    /// Convert a `CGColor` (which macOS creates in sRGB by default) into
    /// `DeviceRGB` so Metal blending matches CoreGraphics bitmap contexts.
    private static func deviceRGB(_ cgColor: CGColor) -> (Float, Float, Float) {
        let converted = cgColor.converted(to: deviceRGBSpace, intent: .defaultIntent, options: nil)
            ?? cgColor
        let comps = converted.components ?? [0, 0, 0, 1]
        if comps.count >= 3 {
            return (Float(comps[0]), Float(comps[1]), Float(comps[2]))
        }
        return (Float(comps[0]), Float(comps[0]), Float(comps[0]))
    }

    private func buildCompositeUniforms(
        frames: [PanelFrame], snapshot: DashboardSnapshot, layout: DashboardLayout,
        hasColumns: Bool, t: Double, rotate: Bool, brightness: Int
    ) -> (uniforms: CompositeUniforms, clock: (text: String, second: Int, fontSize: CGFloat)?) {
        let valid = layout.validated()
        let hasSeparateClock = valid.enabledKinds.contains(.clock)
        let agentsBusy = isAgentsBusy(layout: valid, agents: snapshot.agents)

        var u = CompositeUniforms()
        u.canvas = SIMD4<Int32>(Int32(Layout.width), Int32(Layout.height),
                                rotate ? 1 : 0, brightness > 1 ? 1 : 0)

        var tintIdx = 0
        var hasPikachu = false
        var boltCount = 0
        var hasBongo = false
        var bongoState = 0
        var clockSpec: (text: String, second: Int, fontSize: CGFloat)?

        for frame in frames {
            if let agentKind = frame.kind.agentKind, tintIdx < CompositeUniforms.maxTints {
                let tp = agentTintParams(frame: frame, kind: agentKind,
                                         usage: snapshot.agents[agentKind], t: t)
                let (ar, ag, ab) = Self.deviceRGB(accentColor(for: agentKind == .claude ? .claude : .codex))
                u.setTint(at: tintIdx, TintUniform(
                    rect: SIMD4<Float>(Float(tp.rect.origin.x), Float(tp.rect.origin.y),
                                       Float(tp.rect.width), Float(tp.rect.height)),
                    fillColor: SIMD4<Float>(ar, ag, ab, tp.fillAlpha),
                    borderColor: SIMD4<Float>(ar, ag, ab, tp.borderAlpha),
                    params: SIMD4<Float>(Float(tp.cornerRadius), tp.borderWidth, 0, 0)))
                tintIdx += 1
            }

            if frame.kind == .cpu, valid.showMascots {
                let p = pikachuAnimParams(frame: frame, cpuTotal: snapshot.cpu?.total ?? 0,
                                          agentsBusy: agentsBusy, t: t)
                hasPikachu = true
                u.pikachuRect = SIMD4<Float>(Float(p.rect.origin.x), Float(p.rect.origin.y),
                                             Float(p.rect.width), Float(p.rect.height))
                u.flags.w = p.flipX ? 1 : 0

                var minX = Float(p.rect.minX), minY = Float(p.rect.minY)
                var maxX = Float(p.rect.maxX), maxY = Float(p.rect.maxY)
                for seg in p.bolts.prefix(CompositeUniforms.maxBolts) {
                    u.setBolt(at: boltCount, BoltSegmentUniform(
                        pts: SIMD4<Float>(seg.x0, seg.y0, seg.x1, seg.y1),
                        params: SIMD4<Float>(seg.halfWidth, 0, 0, 0)))
                    let pad = seg.halfWidth + 2
                    minX = min(minX, min(seg.x0, seg.x1) - pad)
                    minY = min(minY, min(seg.y0, seg.y1) - pad)
                    maxX = max(maxX, max(seg.x0, seg.x1) + pad)
                    maxY = max(maxY, max(seg.y0, seg.y1) + pad)
                    boltCount += 1
                }
                u.pikachuBBox = SIMD4<Float>(minX, minY, maxX, maxY)
            }

            if (frame.kind == .memory && !hasSeparateClock) || frame.kind == .clock {
                if valid.showMascots {
                    let b = bongoOverlayParams(frame: frame, kind: frame.kind,
                                               agentsBusy: agentsBusy, t: t)
                    hasBongo = true
                    bongoState = b.state
                    u.bongoRect = SIMD4<Float>(
                        Float(b.cx - MetalFrameCompositor.bongoAnchorCX),
                        Float(b.baseY - MetalFrameCompositor.bongoAnchorBaseY),
                        Float(MetalFrameCompositor.bongoWidth),
                        Float(MetalFrameCompositor.bongoHeight))
                }
                let c = clockOverlayParams(frame: frame, kind: frame.kind)
                let text = clockString(t: t)
                clockSpec = (text: text, second: Int(t), fontSize: c.fontSize)
                u.clockRect = SIMD4<Float>(
                    Float(c.cx - MetalFrameCompositor.clockWidth / 2),
                    Float(c.y),
                    Float(MetalFrameCompositor.clockWidth),
                    Float(MetalFrameCompositor.clockHeight))
            }
        }

        u.counts = SIMD4<Int32>(Int32(tintIdx), hasColumns ? 1 : 0,
                                hasPikachu ? 1 : 0, Int32(boltCount))
        u.flags.x = hasBongo ? 1 : 0
        u.flags.y = Int32(bongoState)
        u.flags.z = clockSpec != nil ? 1 : 0
        return (u, clockSpec)
    }

    private func fetchCurrentFrameState() -> (DashboardLayout, DashboardSnapshot)? {
        let layout: DashboardLayout
        var snapshot: DashboardSnapshot
        if demoMode {
            lock.lock()
            layout = _layout
            lock.unlock()
            snapshot = demoSnapshot()
        } else {
            lock.lock()
            layout = _layout
            snapshot = _snapshot
            lock.unlock()

            let kinds = layout.enabledKinds
            let hasAny = (!kinds.contains(.cpu) || snapshot.cpu != nil)
                && (!kinds.contains(.memory) || snapshot.mem != nil)
            if !hasAny { return nil }
        }

        if let until = testFlashUntil, Date() < until {
            snapshot.agents = AgentsSnapshot(
                claude: withAttention(snapshot.agents.claude),
                codex: withAttention(snapshot.agents.codex))
        }
        return (layout, snapshot)
    }

    /// Preferred frame loop entry point: composites on GPU via Metal directly
    /// into an opaque RGBX shared buffer and encodes JPEG with zero extra copies.
    /// Falls back transparently to CPU CoreGraphics if Metal is unavailable.
    func renderJPEG(brightness: Int, rotate: Bool, quality: Double = 0.9) -> Data? {
        renderMutex.lock()
        defer { renderMutex.unlock() }

        guard let (layout, snapshot) = fetchCurrentFrameState() else { return nil }
        let t = Date().timeIntervalSince1970

        if let metal = ensureMetalCompositor() {
            let (frames, hasColumns) = prepareMetalLayers(
                metal: metal, snapshot: snapshot, layout: layout, t: t)
            let (uniforms, clockSpec) = buildCompositeUniforms(
                frames: frames, snapshot: snapshot, layout: layout,
                hasColumns: hasColumns, t: t, rotate: rotate, brightness: brightness)
            if let clockSpec {
                metal.updateClockIfNeeded(text: clockSpec.text, second: clockSpec.second,
                                          fontSize: clockSpec.fontSize)
            }
            if let jpeg = metal.renderToJPEG(uniforms: uniforms, brightness: brightness,
                                             quality: quality) {
                return jpeg
            }
        }

        // CPU fallback
        guard let image = renderLockedCPU(snapshot: snapshot, layout: layout, t: t) else {
            return nil
        }
        return JPEGEncoder.encode(image, brightness: brightness, rotate: rotate, quality: quality)
    }

    /// Internal helper for parity tests comparing Metal GPU output against CPU `renderScene`.
    func renderMetalFrameForTesting(snapshot: DashboardSnapshot, layout: DashboardLayout,
                                    t: Double, brightness: Int = 1,
                                    rotate: Bool = false) -> CGImage? {
        renderMutex.lock()
        defer { renderMutex.unlock() }

        guard let metal = ensureMetalCompositor() else { return nil }
        let (frames, hasColumns) = prepareMetalLayers(
            metal: metal, snapshot: snapshot, layout: layout, t: t)
        let (uniforms, clockSpec) = buildCompositeUniforms(
            frames: frames, snapshot: snapshot, layout: layout,
            hasColumns: hasColumns, t: t, rotate: rotate, brightness: brightness)
        if let clockSpec {
            metal.updateClockIfNeeded(text: clockSpec.text, second: clockSpec.second,
                                      fontSize: clockSpec.fontSize)
        }
        return metal.renderToCGImage(uniforms: uniforms, brightness: brightness)
    }

    func renderMetalJPEGForTesting(snapshot: DashboardSnapshot, layout: DashboardLayout,
                                   t: Double, brightness: Int = 1,
                                   rotate: Bool = false, quality: Double = 0.9) -> Data? {
        renderMutex.lock()
        defer { renderMutex.unlock() }

        guard let metal = ensureMetalCompositor() else { return nil }
        let (frames, hasColumns) = prepareMetalLayers(
            metal: metal, snapshot: snapshot, layout: layout, t: t)
        let (uniforms, clockSpec) = buildCompositeUniforms(
            frames: frames, snapshot: snapshot, layout: layout,
            hasColumns: hasColumns, t: t, rotate: rotate, brightness: brightness)
        if let clockSpec {
            metal.updateClockIfNeeded(text: clockSpec.text, second: clockSpec.second,
                                      fontSize: clockSpec.fontSize)
        }
        return metal.renderToJPEG(uniforms: uniforms, brightness: brightness, quality: quality)
    }

    private static func makeLayerContext() -> CGContext? {
        CGContext(data: nil, width: Layout.width, height: Layout.height,
                  bitsPerComponent: 8, bytesPerRow: Layout.width * 4,
                  space: CGColorSpaceCreateDeviceRGB(),
                  bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue)
    }

    private func blitFullFrame(_ ctx: CGContext, _ image: CGImage) {
        ctx.saveGState()
        ctx.scaleBy(x: 1, y: -1)
        ctx.translateBy(x: 0, y: -CGFloat(Layout.height))
        ctx.draw(image, in: CGRect(x: 0, y: 0, width: Layout.width, height: Layout.height))
        ctx.restoreGState()
    }

    // Serializes render() callers
    private let renderMutex = NSLock()

    func render() -> CGImage? {
        renderMutex.lock()
        defer { renderMutex.unlock() }

        guard let (layout, snapshot) = fetchCurrentFrameState() else { return nil }
        return renderLockedCPU(snapshot: snapshot, layout: layout,
                               t: Date().timeIntervalSince1970)
    }

    private func renderLockedCPU(snapshot: DashboardSnapshot, layout: DashboardLayout,
                                 t: Double) -> CGImage? {
        let w = Layout.width, h = Layout.height
        if reusableCtx == nil {
            let colorSpace = CGColorSpaceCreateDeviceRGB()
            reusableCtx = CGContext(
                data: nil, width: w, height: h,
                bitsPerComponent: 8, bytesPerRow: w * 4,
                space: colorSpace,
                bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue)
        }
        guard let ctx = reusableCtx else { return nil }

        ctx.saveGState()
        ctx.translateBy(x: 0, y: CGFloat(h))
        ctx.scaleBy(x: 1, y: -1)

        composeLayeredFrame(ctx, snapshot: snapshot, layout: layout, t: t)

        let image = ctx.makeImage()
        ctx.restoreGState()
        return image
    }
}
