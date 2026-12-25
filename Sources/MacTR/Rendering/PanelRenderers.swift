// PanelRenderers.swift — Modular, rect-parameterized panel drawing routines.
//
// Each panel renders inside a resolved `PanelFrame`, making it independent of
// slot index or width. Static passes draw into the cached `staticBase` layer;
// agent tints draw dynamically underneath the cached `columnsImage` text layer;
// animated mascots and the seconds clock draw per-frame on top.

import AppKit
import CoreGraphics
import Foundation

extension MonitorRenderer {

    // MARK: - Helpers

    func accentColor(for kind: PanelKind) -> CGColor {
        let rgb = kind.accentRGB
        return CGColor(red: rgb.r, green: rgb.g, blue: rgb.b, alpha: 1)
    }

    func agentDisplayName(for kind: AgentKind) -> String {
        switch kind {
        case .claude: return "CLAUDE"
        case .codex:  return "CODEX"
        }
    }

    func shortModel(_ id: String) -> String {
        let bare = id.contains("/") ? String(id.split(separator: "/").last!) : id

        if bare.hasPrefix("claude-") {
            var parts = bare.dropFirst("claude-".count).split(separator: "-").map(String.init)
            if let last = parts.last, last.count == 8, Int(last) != nil { parts.removeLast() }
            guard let family = parts.first else { return bare }
            let version = parts.dropFirst().joined(separator: ".")
            let name = family.prefix(1).uppercased() + family.dropFirst()
            return version.isEmpty ? name : "\(name) \(version)"
        }
        if bare.hasPrefix("gpt-") { return "GPT-" + bare.dropFirst(4) }
        return bare
    }

    func waitingLabel(_ reason: String) -> String {
        switch reason {
        case "permission prompt": return "待授权"
        case "input needed":      return "待输入"
        case "dialog open":       return "待确认"
        case "sandbox request":   return "沙箱授权"
        case "worker request":    return "子进程请求"
        default:                  return reason
        }
    }

    static func agoDisplay(_ usage: AgentUsage) -> (text: String, active: Bool) {
        let active = (usage.secondsSinceActive ?? Int.max) < 90
        if !usage.available { return ("not found", active) }
        guard let s = usage.secondsSinceActive else { return ("no session", active) }
        if active { return ("now", active) }
        let text = s < 3600 ? "\(s / 60)m ago"
            : (s < 86400 ? "\(s / 3600)h ago" : "\(s / 86400)d ago")
        return (text, active)
    }

    static func quotaResetDisplay(secondsUntilReset secs: Int) -> String {
        secs >= 86400 ? "\(secs / 86400)天后重置"
            : (secs >= 3600 ? "\(secs / 3600)小时后重置" : "\(max(secs / 60, 1))分钟后重置")
    }

    static func formatTokensCN(_ n: UInt64) -> String {
        let v = Double(n)
        if v >= 1e8 {
            let y = v / 1e8
            return String(format: y < 100 ? "%.2f亿" : "%.1f亿", y)
        }
        if v >= 1e4 {
            let w = v / 1e4
            return String(format: w < 100 ? "%.2f万" : (w < 1000 ? "%.1f万" : "%.0f万"), w)
        }
        return "\(n)"
    }

    private func formatUptime(_ seconds: Int) -> String {
        let h = seconds / 3600, m = (seconds % 3600) / 60
        return h >= 24 ? "\(h / 24)d \(h % 24)h \(m)m" : "\(h)h \(m)m"
    }

    private func formatMemoryMB(_ mb: Int) -> String {
        if mb >= 1024 {
            return String(format: "%.1fG", Double(mb) / 1024.0)
        }
        return "\(mb)M"
    }

    private func formatCapacityGB(_ gb: Double) -> String {
        if gb >= 1000 {
            return String(format: "%.1f TB", gb / 1000.0)
        }
        return String(format: "%.0f GB", gb)
    }

    private func thermalStateLabel(_ state: Int) -> (String, CGColor) {
        switch state {
        case 0: return ("Nominal", Color.green)
        case 1: return ("Fair", Color.orange)
        case 2: return ("Serious", Color.red)
        case 3: return ("Critical", Color.red)
        default: return ("Unknown", Color.textS)
        }
    }

    // MARK: - CPU Panel

    func renderCPUPanelStatic(_ ctx: CGContext, frame: PanelFrame,
                              cpu: CPUSnapshot, temp: TemperatureSnapshot) {
        let x = frame.x, y = frame.y, w = frame.w, h = frame.h
        let compact = w < 360
        let gaugeR = compact ? 64 : 70
        let gcx = x + (compact ? 90 : 100)
        let gcy = y + 138

        Draw.panel(ctx, x: x, y: y, w: w, h: h, accent: Color.blue)
        Draw.text(ctx, "CPU", x: x + 20, y: y + 14,
                  font: Fonts.system(24, weight: .bold), color: Color.blue)

        Draw.arcGauge(ctx, cx: gcx, cy: gcy, radius: gaugeR,
                      percent: cpu.total,
                      color: Color.forPercent(cpu.total),
                      colorDark: Color.forPercentDark(cpu.total), thickness: 13)
        Draw.centeredText(ctx, String(format: "%.0f", cpu.total),
                          cx: gcx, y: gcy - 28,
                          font: Fonts.system(compact ? 44 : 50, weight: .bold), color: Color.textW)
        Draw.centeredText(ctx, "%", cx: gcx, y: gcy + 24,
                          font: Fonts.system(20), color: Color.textS)

        // Per-core bars — E-cores first, then P-cores
        let barX = x + (compact ? 174 : 194)
        let barW = w - (barX - x) - 20
        let coreCount = cpu.perCore.count
        let bottomLimit = y + h - 96
        let fontSize: CGFloat = coreCount > 16 ? 12 : (coreCount > 10 ? 14 : 16)
        let barH = coreCount > 16 ? 8 : 10
        let spacing = min(36, (bottomLimit - y - 18) / max(coreCount, 1))
        let startY = y + 18 + spacing / 2

        let coreRows = CoreTopology.displayRows(for: cpu.coreTypes)
        for (row, entry) in coreRows.enumerated() {
            let by = startY + row * spacing
            if by + Int(fontSize) > bottomLimit { break }

            let pct = entry.index < cpu.perCore.count ? cpu.perCore[entry.index] : 0
            let barColor = entry.isEfficiency ? Color.cyan : Color.forPercent(pct)

            Draw.text(ctx, entry.label, x: barX, y: by,
                      font: Fonts.system(fontSize), color: entry.isEfficiency ? Color.cyan : Color.textD)
            Draw.bar(ctx, x: barX + 28, y: by + 4, w: max(20, barW - 76), h: barH,
                     percent: pct, color: barColor)
            Draw.text(ctx, String(format: "%.0f%%", pct),
                      x: barX + barW - 44, y: by,
                      font: Fonts.system(fontSize), color: Color.textS)
        }

        // Temp + Load at bottom
        let rightEdge = CGFloat(x + w - 18)
        let tempY = y + h - 78
        if let cpuTemp = temp.cpuTemp {
            let tempColor = cpuTemp > 65 ? Color.red : (cpuTemp > 50 ? Color.orange : Color.green)
            Draw.text(ctx, "Temp", x: x + 18, y: tempY + 8,
                      font: Fonts.system(26, weight: .medium), color: Color.textL)
            let vStr = String(format: "%.0f°C", cpuTemp)
            let vFont = Fonts.system(compact ? 38 : 42, weight: .bold)
            let vW = (vStr as NSString).size(withAttributes: [.font: vFont]).width
            Draw.text(ctx, vStr, x: Int(rightEdge - vW), y: tempY,
                      font: vFont, color: tempColor)
        }
        let loadY = y + h - 34
        let (l1, l5, l15) = cpu.loadAvg
        Draw.text(ctx, "Load", x: x + 18, y: loadY,
                  font: Fonts.system(22, weight: .medium), color: Color.textL)
        let lStr = String(format: "%.1f / %.1f / %.1f", l1, l5, l15)
        let lFont = Fonts.system(compact ? 23 : 26, weight: .medium)
        let lW = (lStr as NSString).size(withAttributes: [.font: lFont]).width
        Draw.text(ctx, lStr, x: Int(rightEdge - lW), y: loadY,
                  font: lFont, color: Color.textS)
    }

    // MARK: - Shared animation geometry (used by both CPU & Metal paths)

    struct BoltSegment {
        let x0: Float
        let y0: Float
        let x1: Float
        let y1: Float
        let halfWidth: Float
    }

    struct PikachuAnimParams {
        let rect: CGRect
        let flipX: Bool
        let bolts: [BoltSegment]
    }

    struct AgentTintParams {
        let rect: CGRect
        let cornerRadius: CGFloat
        let accent: (r: Float, g: Float, b: Float)
        let fillAlpha: Float
        let borderAlpha: Float
        let borderWidth: Float
    }

    struct BongoOverlayParams {
        let cx: Int
        let baseY: Int
        let state: Int // 0 = idle, 1 = tapA (phase true), 2 = tapB (phase false)
    }

    struct ClockOverlayParams {
        let cx: Int
        let y: Int
        let fontSize: CGFloat
    }

    func pikachuAnimParams(frame: PanelFrame, cpuTotal: Double,
                           agentsBusy: Bool, t: Double) -> PikachuAnimParams {
        let compact = frame.w < 360
        let size: CGFloat = compact ? 120 : 132
        let gcx = CGFloat(frame.x + (compact ? 90 : 100))
        var rect = CGRect(x: gcx - size / 2, y: CGFloat(frame.y + 210),
                          width: size, height: size)
        var flip = false
        if agentsBusy {
            let hop = CGFloat(abs(sin(t * .pi * 2)) * 9)
            rect.origin.y -= hop
            flip = Int(t * 2) % 4 >= 2
        }

        let level = min(max(cpuTotal / 100, 0), 1)
        let boltCount = 2 + Int(level * 6)
        let halfWidth = Float((1.6 + CGFloat(level) * 1.2) * 0.5)
        let len = CGFloat(9 + level * 15)
        let jag = CGFloat(4 + level * 3)
        var segments: [BoltSegment] = []
        segments.reserveCapacity(boltCount * 3)

        for i in 0..<boltCount {
            if (Int(t * 14) + i * 5) % 3 == 0 { continue }
            let ang = Double(i) / Double(boltCount) * 2 * .pi + t * 0.7
            let ax = rect.midX + CGFloat(cos(ang)) * rect.width * 0.44
            let ay = rect.midY + CGFloat(sin(ang)) * rect.height * 0.42
            let dx = CGFloat(cos(ang)), dy = CGFloat(sin(ang))
            let nx = -dy, ny = dx
            let p1x = ax + dx * len * 0.4 + nx * jag
            let p1y = ay + dy * len * 0.4 + ny * jag
            let p2x = ax + dx * len * 0.7 - nx * jag
            let p2y = ay + dy * len * 0.7 - ny * jag
            let p3x = ax + dx * len
            let p3y = ay + dy * len
            segments.append(BoltSegment(x0: Float(ax), y0: Float(ay), x1: Float(p1x), y1: Float(p1y), halfWidth: halfWidth))
            segments.append(BoltSegment(x0: Float(p1x), y0: Float(p1y), x1: Float(p2x), y1: Float(p2y), halfWidth: halfWidth))
            segments.append(BoltSegment(x0: Float(p2x), y0: Float(p2y), x1: Float(p3x), y1: Float(p3y), halfWidth: halfWidth))
        }
        return PikachuAnimParams(rect: rect, flipX: flip, bolts: segments)
    }

    func agentTintParams(frame: PanelFrame, kind: AgentKind,
                         usage: AgentUsage, t: Double) -> AgentTintParams {
        let rgb = (kind == .claude ? PanelKind.claude : PanelKind.codex).accentRGB
        let bgRect = CGRect(x: CGFloat(frame.x + 6), y: CGFloat(frame.y + 8),
                            width: CGFloat(frame.w - 12), height: CGFloat(frame.h - 14))
        let base: Float = kind == .claude ? 0.09 : 0.08
        let blinkOn = Int(t * 2) % 2 == 0
        let phase = t.truncatingRemainder(dividingBy: 5) / 5
        let breath = Float(phase < 0.5 ? phase * 2 : (1 - phase) * 2)

        let fillAlpha: Float
        let borderAlpha: Float
        let borderWidth: Float
        if usage.needsAttention {
            fillAlpha = blinkOn ? 0.36 : 0.10
            borderAlpha = blinkOn ? 0.90 : 0.25
            borderWidth = 2.0
        } else if usage.isWorking {
            fillAlpha = base + 0.13 * breath
            borderAlpha = 0.12 + 0.28 * breath
            borderWidth = 1.5
        } else {
            fillAlpha = base
            borderAlpha = 0
            borderWidth = 0
        }
        return AgentTintParams(
            rect: bgRect, cornerRadius: 12,
            accent: (r: Float(rgb.r), g: Float(rgb.g), b: Float(rgb.b)),
            fillAlpha: fillAlpha, borderAlpha: borderAlpha, borderWidth: borderWidth)
    }

    func bongoOverlayParams(frame: PanelFrame, kind: PanelKind,
                            agentsBusy: Bool, t: Double) -> BongoOverlayParams {
        let dividerY = frame.y + frame.h - 116
        let cx: Int
        if kind == .clock {
            cx = frame.x + frame.w / 2
        } else {
            cx = frame.x + (frame.w < 360 ? 86 : 96)
        }
        let state: Int
        if agentsBusy {
            state = (Int(t * 5) % 2 == 0) ? 1 : 2
        } else {
            state = 0
        }
        return BongoOverlayParams(cx: cx, baseY: dividerY, state: state)
    }

    func clockOverlayParams(frame: PanelFrame, kind: PanelKind) -> ClockOverlayParams {
        let dividerY = frame.y + frame.h - 116
        if kind == .clock {
            let fontSize: CGFloat = frame.w >= 460 ? 78 : (frame.w < 340 ? 58 : 66)
            let yOffset = frame.w >= 460 ? 22 : 30
            return ClockOverlayParams(cx: frame.x + frame.w / 2, y: dividerY + yOffset, fontSize: fontSize)
        } else {
            let fontSize: CGFloat = frame.w < 360 ? 58 : 66
            return ClockOverlayParams(cx: frame.x + frame.w / 2, y: dividerY + 30, fontSize: fontSize)
        }
    }

    func renderCPUPanelAnimated(_ ctx: CGContext, frame: PanelFrame, cpuTotal: Double,
                                agentsBusy: Bool, showMascot: Bool, t: Double) {
        guard showMascot, let pika = PikachuAsset.image else { return }
        let params = pikachuAnimParams(frame: frame, cpuTotal: cpuTotal, agentsBusy: agentsBusy, t: t)
        drawElectricity(ctx, segments: params.bolts)
        drawImageUpright(ctx, pika, in: params.rect, flipX: params.flipX)
    }

    private func drawElectricity(_ ctx: CGContext, segments: [BoltSegment]) {
        guard !segments.isEmpty else { return }
        let yellow = CGColor(red: 1.0, green: 0.9, blue: 0.15, alpha: 1)
        ctx.setStrokeColor(yellow)
        ctx.setLineCap(.round)
        ctx.setLineJoin(.round)
        for seg in segments {
            ctx.setLineWidth(CGFloat(seg.halfWidth * 2))
            ctx.move(to: CGPoint(x: CGFloat(seg.x0), y: CGFloat(seg.y0)))
            ctx.addLine(to: CGPoint(x: CGFloat(seg.x1), y: CGFloat(seg.y1)))
            ctx.strokePath()
        }
    }

    // MARK: - Memory Panel

    func renderMemoryPanelStatic(_ ctx: CGContext, frame: PanelFrame,
                                 mem: MemorySnapshot, sys: SystemSnapshot?,
                                 hasSeparateClock: Bool,
                                 swapInHistory: [Double], swapOutHistory: [Double],
                                 t: Double) {
        let x = frame.x, y = frame.y, w = frame.w, h = frame.h
        let compact = w < 360
        let totalGB = max(0.001, Double(mem.total) / (1024 * 1024 * 1024))
        let pct = mem.total > 0 ? mem.percent : 0

        Draw.panel(ctx, x: x, y: y, w: w, h: h, accent: Color.green)
        Draw.text(ctx, "MEMORY", x: x + 20, y: y + 14,
                  font: Fonts.system(24, weight: .bold), color: Color.green)
        let totalStr = String(format: "%.0f GB", totalGB)
        let totalFont = Fonts.system(18)
        let totalW = (totalStr as NSString).size(withAttributes: [.font: totalFont]).width
        Draw.text(ctx, totalStr, x: Int(CGFloat(x + w - 18) - totalW), y: y + 16,
                  font: totalFont, color: Color.textD)

        let gaugeR = compact ? 64 : 70
        let gcx = x + (compact ? 90 : 100), gcy = y + 138
        Draw.arcGauge(ctx, cx: gcx, cy: gcy, radius: gaugeR,
                      percent: pct,
                      color: Color.forPressure(mem.pressure),
                      colorDark: Color.forPressureDark(mem.pressure), thickness: 13)
        Draw.centeredText(ctx, String(format: "%.0f", pct), cx: gcx, y: gcy - 28,
                          font: Fonts.system(compact ? 44 : 50, weight: .bold), color: Color.textW)
        Draw.centeredText(ctx, "%", cx: gcx, y: gcy + 24,
                          font: Fonts.system(20), color: Color.textS)

        let rx = x + (compact ? 174 : 194)
        let rw = w - (rx - x) - 20
        var ry = y + 48

        Draw.text(ctx, "Breakdown", x: rx, y: ry,
                  font: Fonts.system(18), color: Color.textL)
        ry += 28

        let activeGB = Double(mem.active) / (1024 * 1024 * 1024)
        let wiredGB = Double(mem.wired) / (1024 * 1024 * 1024)
        let compressedGB = Double(mem.compressed) / (1024 * 1024 * 1024)
        let availGB = Double(mem.available) / (1024 * 1024 * 1024)

        let items: [(String, Double, CGColor)] = [
            ("Active", activeGB, Color.green),
            ("Wired", wiredGB, Color.orange),
            ("Compressed", compressedGB, Color.purple),
            ("Available", availGB, Color.cyan),
        ]
        let baseSize: CGFloat = compact ? 15 : 17
        let rowPitch = hasSeparateClock ? 48 : 42
        let barOffset = hasSeparateClock ? 24 : 22
        for (label, val, color) in items {
            // Omit decimals >= 100G; shrink label only when it would collide with value.
            let valStr = val >= 100 ? String(format: "%.0fG", val) : String(format: "%.1fG", val)
            let valFont = Fonts.system(baseSize)
            let valW = (valStr as NSString).size(withAttributes: [.font: valFont]).width
            let room = CGFloat(rw) - valW - 6
            var labelSize = baseSize
            while labelSize > 12,
                  (label as NSString).size(withAttributes: [.font: Fonts.system(labelSize)]).width > room {
                labelSize -= 1
            }
            Draw.text(ctx, label, x: rx, y: ry + Int(baseSize - labelSize),
                      font: Fonts.system(labelSize), color: Color.textL)
            Draw.text(ctx, valStr, x: Int(CGFloat(rx + rw) - valW), y: ry,
                      font: valFont, color: Color.textS)
            Draw.bar(ctx, x: rx, y: ry + barOffset, w: max(20, rw), h: 10,
                     percent: val / totalGB * 100, color: color)
            ry += rowPitch
        }

        if hasSeparateClock {
            // Avoid duplicating clock & Bongo Cat when a dedicated Clock panel is present
            let sepY = y + h - 196
            Draw.line(ctx, from: CGPoint(x: x + 16, y: sepY),
                      to: CGPoint(x: x + w - 16, y: sepY), color: Color.border)

            let swapLabelY = sepY + 14
            Draw.text(ctx, "Swap", x: x + 18, y: swapLabelY,
                      font: Fonts.system(18, weight: .medium), color: Color.textL)
            let swapStr: String
            if !mem.swapAvailable {
                swapStr = "N/A"
            } else if mem.swapTotal == 0 {
                swapStr = "Idle"
            } else {
                let usedG = Double(mem.swapUsed) / (1024 * 1024 * 1024)
                let totG = Double(mem.swapTotal) / (1024 * 1024 * 1024)
                swapStr = String(format: "%.1fG / %.1fG", usedG, totG)
            }
            let sFont = Fonts.system(17, weight: .medium)
            let sW = (swapStr as NSString).size(withAttributes: [.font: sFont]).width
            Draw.text(ctx, swapStr, x: Int(CGFloat(x + w - 18) - sW), y: swapLabelY + 1,
                      font: sFont, color: Color.textS)

            let chartY = sepY + 46
            let chartH = (y + h - 18) - chartY
            Draw.mirrorBarChart(
                ctx,
                topValues: swapInHistory.isEmpty ? [0] : swapInHistory,
                bottomValues: swapOutHistory.isEmpty ? [0] : swapOutHistory,
                x: x + 18, y: chartY, w: w - 36, h: chartH,
                topColor: Color.cyan, bottomColor: Color.orange,
                topLabel: "In", bottomLabel: "Out",
                topCurrent: Draw.formatBytesPerSec(mem.swapInPerSec),
                bottomCurrent: Draw.formatBytesPerSec(mem.swapOutPerSec))
        } else {
            let dividerY = y + h - 116
            Draw.line(ctx, from: CGPoint(x: x + 16, y: dividerY),
                      to: CGPoint(x: x + w - 16, y: dividerY), color: Color.border)

            let (dateStr, weekdayStr) = formattedDate(t: t)
            let ix = x + (compact ? 170 : 190)
            let iw = w - (ix - x) - 16
            let dateY = y + h - 208
            Draw.text(ctx, dateStr, x: ix, y: dateY,
                      font: Fonts.system(compact ? 19 : 21, weight: .semibold), color: Color.textW)
            let wdFont = Fonts.system(14)
            let wdW = (weekdayStr as NSString).size(withAttributes: [.font: wdFont]).width
            Draw.text(ctx, weekdayStr, x: Int(CGFloat(ix + iw) - wdW), y: dateY + 4,
                      font: wdFont, color: Color.textS)

            func stat(_ label: String, _ value: String, _ sy: Int,
                      valueColor: CGColor = Color.textS) {
                Draw.text(ctx, label, x: ix, y: sy, font: Fonts.system(14), color: Color.textL)
                let vf = Fonts.system(14, weight: .medium)
                let vw = (value as NSString).size(withAttributes: [.font: vf]).width
                Draw.text(ctx, value, x: Int(CGFloat(ix + iw) - vw), y: sy,
                          font: vf, color: valueColor)
            }
            if let sys {
                stat("Uptime", formatUptime(sys.uptimeSeconds), y + h - 180)
                stat("Procs", "\(sys.processCount)", y + h - 158)
                let memMB = Int((Double(sys.selfFootprintBytes) / 1_048_576).rounded())
                let selfStr = String(format: "%.1f%% · %dM", sys.selfCPUPercent, memMB)
                let selfColor = sys.selfCPUPercent >= 10 ? Color.orange : Color.textS
                stat("MacTR", selfStr, y + h - 136, valueColor: selfColor)
            }
        }
    }

    func renderMemoryPanelAnimated(_ ctx: CGContext, frame: PanelFrame,
                                   agentsBusy: Bool, hasSeparateClock: Bool,
                                   showMascot: Bool, t: Double) {
        guard !hasSeparateClock else { return }
        if showMascot {
            let bongo = bongoOverlayParams(frame: frame, kind: .memory, agentsBusy: agentsBusy, t: t)
            drawBongoCat(ctx, cx: bongo.cx, baseY: bongo.baseY,
                         tapping: bongo.state != 0, phase: bongo.state == 1)
        }
        let clock = clockOverlayParams(frame: frame, kind: .memory)
        Draw.centeredText(ctx, clockString(t: t),
                          cx: clock.cx, y: clock.y,
                          font: Fonts.system(clock.fontSize, weight: .medium),
                          color: Color.textW)
    }

    // MARK: - GPU Panel

    func renderGPUPanelStatic(_ ctx: CGContext, frame: PanelFrame,
                              gpu: GPUSnapshot, temp: TemperatureSnapshot) {
        let x = frame.x, y = frame.y, w = frame.w, h = frame.h
        let compact = w < 360
        let gaugeR = compact ? 64 : 70
        let gcx = x + (compact ? 90 : 100), gcy = y + 138
        let util = Double(max(0, min(100, gpu.deviceUtil)))

        Draw.panel(ctx, x: x, y: y, w: w, h: h, accent: Color.orange)
        Draw.text(ctx, "GPU", x: x + 20, y: y + 14,
                  font: Fonts.system(24, weight: .bold), color: Color.orange)
        if gpu.cores > 0 {
            let coresStr = "\(gpu.cores) cores"
            let cFont = Fonts.system(18)
            let cW = (coresStr as NSString).size(withAttributes: [.font: cFont]).width
            Draw.text(ctx, coresStr, x: Int(CGFloat(x + w - 18) - cW), y: y + 16,
                      font: cFont, color: Color.textD)
        }

        Draw.arcGauge(ctx, cx: gcx, cy: gcy, radius: gaugeR,
                      percent: util,
                      color: Color.forPercent(util),
                      colorDark: Color.forPercentDark(util), thickness: 13)
        Draw.centeredText(ctx, "\(gpu.deviceUtil)", cx: gcx, y: gcy - 28,
                          font: Fonts.system(compact ? 44 : 50, weight: .bold), color: Color.textW)
        Draw.centeredText(ctx, "%", cx: gcx, y: gcy + 24,
                          font: Fonts.system(20), color: Color.textS)

        let rx = x + (compact ? 174 : 194)
        let rw = w - (rx - x) - 20
        var ry = y + 66

        Draw.text(ctx, "Pipeline", x: rx, y: ry, font: Fonts.system(18), color: Color.textL)
        ry += 30

        let memPct = gpu.memAllocMB > 0
            ? min(100, Double(gpu.memUsedMB) / Double(gpu.memAllocMB) * 100)
            : 0
        let memValue = gpu.memAllocMB > 0
            ? "\(formatMemoryMB(gpu.memUsedMB))/\(formatMemoryMB(gpu.memAllocMB))"
            : formatMemoryMB(gpu.memUsedMB)

        let items: [(String, String, Double, CGColor)] = [
            ("Renderer", "\(gpu.rendererUtil)%", Double(gpu.rendererUtil), Color.blue),
            ("Tiler", "\(gpu.tilerUtil)%", Double(gpu.tilerUtil), Color.purple),
            ("Memory", memValue, memPct, Color.cyan),
        ]
        for (label, valStr, pct, color) in items {
            let lFont = Fonts.system(compact ? 15 : 17)
            Draw.text(ctx, label, x: rx, y: ry, font: lFont, color: Color.textL)
            let vW = (valStr as NSString).size(withAttributes: [.font: lFont]).width
            Draw.text(ctx, valStr, x: Int(CGFloat(rx + rw) - vW), y: ry,
                      font: lFont, color: Color.textS)
            Draw.bar(ctx, x: rx, y: ry + 24, w: max(20, rw), h: 10,
                     percent: pct, color: color)
            ry += 56
        }

        // Bottom: Temp / Thermal + GPU Name
        let rightEdge = CGFloat(x + w - 18)
        let tempY = y + h - 78
        if let gpuTemp = temp.gpuTemp {
            let tempColor = gpuTemp > 65 ? Color.red : (gpuTemp > 50 ? Color.orange : Color.green)
            Draw.text(ctx, "Temp", x: x + 18, y: tempY + 8,
                      font: Fonts.system(26, weight: .medium), color: Color.textL)
            let vStr = String(format: "%.0f°C", gpuTemp)
            let vFont = Fonts.system(compact ? 38 : 42, weight: .bold)
            let vW = (vStr as NSString).size(withAttributes: [.font: vFont]).width
            Draw.text(ctx, vStr, x: Int(rightEdge - vW), y: tempY,
                      font: vFont, color: tempColor)
        } else {
            let (label, color) = thermalStateLabel(temp.thermalState)
            Draw.text(ctx, "Thermal", x: x + 18, y: tempY + 10,
                      font: Fonts.system(24, weight: .medium), color: Color.textL)
            let vFont = Fonts.system(30, weight: .bold)
            let vW = (label as NSString).size(withAttributes: [.font: vFont]).width
            Draw.text(ctx, label, x: Int(rightEdge - vW), y: tempY + 6,
                      font: vFont, color: color)
        }

        let nameY = y + h - 34
        let nameFont = Fonts.system(18, weight: .medium)
        let nameStr = textWrapper.truncate(gpu.name, font: nameFont, maxW: CGFloat(w - 36))
        Draw.text(ctx, nameStr, x: x + 18, y: nameY, font: nameFont, color: Color.textS)
    }

    // MARK: - Network Panel

    func renderNetworkPanelStatic(_ ctx: CGContext, frame: PanelFrame,
                                  net: NetworkSnapshot,
                                  rxHistory: [Double], txHistory: [Double]) {
        let x = frame.x, y = frame.y, w = frame.w, h = frame.h
        let compact = w < 360

        Draw.panel(ctx, x: x, y: y, w: w, h: h, accent: Color.cyan)
        Draw.text(ctx, "NETWORK", x: x + 20, y: y + 14,
                  font: Fonts.system(24, weight: .bold), color: Color.cyan)

        let speedFont = Fonts.system(compact ? 34 : 38, weight: .bold)
        let labelFont = Fonts.system(17, weight: .medium)

        // Download
        let downY = y + 66
        Draw.text(ctx, "↓ Down", x: x + 20, y: downY, font: labelFont, color: Color.green)
        Draw.text(ctx, Draw.formatBytesPerSec(net.rxBytesPerSec), x: x + 20, y: downY + 24,
                  font: speedFont, color: Color.textW)

        // Upload
        let upY = y + 142
        Draw.text(ctx, "↑ Up", x: x + 20, y: upY, font: labelFont, color: Color.orange)
        Draw.text(ctx, Draw.formatBytesPerSec(net.txBytesPerSec), x: x + 20, y: upY + 24,
                  font: speedFont, color: Color.textW)

        let divY = y + 220
        Draw.line(ctx, from: CGPoint(x: x + 16, y: divY),
                  to: CGPoint(x: x + w - 16, y: divY), color: Color.border)

        let chartY = divY + 14
        let chartH = (y + h - 20) - chartY
        Draw.mirrorBarChart(
            ctx,
            topValues: rxHistory.isEmpty ? [0] : rxHistory,
            bottomValues: txHistory.isEmpty ? [0] : txHistory,
            x: x + 18, y: chartY, w: w - 36, h: chartH,
            topColor: Color.green, bottomColor: Color.orange,
            topLabel: "↓", bottomLabel: "↑",
            topCurrent: Draw.formatBytesPerSec(net.rxBytesPerSec),
            bottomCurrent: Draw.formatBytesPerSec(net.txBytesPerSec))
    }

    // MARK: - Disk Panel

    func renderDiskPanelStatic(_ ctx: CGContext, frame: PanelFrame,
                               disk: DiskSnapshot, diskIO: DiskIOSnapshot,
                               readHistory: [Double], writeHistory: [Double]) {
        let x = frame.x, y = frame.y, w = frame.w, h = frame.h
        let compact = w < 360
        let gaugeR = compact ? 64 : 70
        let gcx = x + (compact ? 90 : 100), gcy = y + 138
        let pct = disk.totalGB > 0 ? max(0, min(100, disk.percent)) : 0

        Draw.panel(ctx, x: x, y: y, w: w, h: h, accent: Color.magenta)
        Draw.text(ctx, "DISK", x: x + 20, y: y + 14,
                  font: Fonts.system(24, weight: .bold), color: Color.magenta)
        if disk.totalGB > 0 {
            let capStr = formatCapacityGB(disk.totalGB)
            let cFont = Fonts.system(18)
            let cW = (capStr as NSString).size(withAttributes: [.font: cFont]).width
            Draw.text(ctx, capStr, x: Int(CGFloat(x + w - 18) - cW), y: y + 16,
                      font: cFont, color: Color.textD)
        }

        Draw.arcGauge(ctx, cx: gcx, cy: gcy, radius: gaugeR,
                      percent: pct,
                      color: Color.forPercent(pct),
                      colorDark: Color.forPercentDark(pct), thickness: 13)
        Draw.centeredText(ctx, String(format: "%.0f", pct), cx: gcx, y: gcy - 28,
                          font: Fonts.system(compact ? 44 : 50, weight: .bold), color: Color.textW)
        Draw.centeredText(ctx, "%", cx: gcx, y: gcy + 24,
                          font: Fonts.system(20), color: Color.textS)

        let rx = x + (compact ? 174 : 194)
        let rw = w - (rx - x) - 20
        var ry = y + 76

        let usedPct = disk.totalGB > 0 ? disk.usedGB / disk.totalGB * 100 : 0
        let freePct = disk.totalGB > 0 ? disk.freeGB / disk.totalGB * 100 : 0
        let items: [(String, String, Double, CGColor)] = [
            ("Used", formatCapacityGB(disk.usedGB), usedPct, Color.magenta),
            ("Free", formatCapacityGB(disk.freeGB), freePct, Color.green),
        ]
        for (label, valStr, itemPct, color) in items {
            let lFont = Fonts.system(compact ? 16 : 18)
            Draw.text(ctx, label, x: rx, y: ry, font: lFont, color: Color.textL)
            let vW = (valStr as NSString).size(withAttributes: [.font: lFont]).width
            Draw.text(ctx, valStr, x: Int(CGFloat(rx + rw) - vW), y: ry,
                      font: lFont, color: Color.textS)
            Draw.bar(ctx, x: rx, y: ry + 26, w: max(20, rw), h: 10,
                     percent: itemPct, color: color)
            ry += 62
        }

        let divY = y + 228
        Draw.line(ctx, from: CGPoint(x: x + 16, y: divY),
                  to: CGPoint(x: x + w - 16, y: divY), color: Color.border)

        let chartY = divY + 14
        let chartH = (y + h - 20) - chartY
        Draw.mirrorBarChart(
            ctx,
            topValues: readHistory.isEmpty ? [0] : readHistory,
            bottomValues: writeHistory.isEmpty ? [0] : writeHistory,
            x: x + 18, y: chartY, w: w - 36, h: chartH,
            topColor: Color.cyan, bottomColor: Color.orange,
            topLabel: "R", bottomLabel: "W",
            topCurrent: Draw.formatBytesPerSec(diskIO.readBytesPerSec),
            bottomCurrent: Draw.formatBytesPerSec(diskIO.writeBytesPerSec))
    }

    // MARK: - Clock / System Panel

    func renderClockPanelStatic(_ ctx: CGContext, frame: PanelFrame,
                                sys: SystemSnapshot?, battery: BatterySnapshot?,
                                t: Double) {
        let x = frame.x, y = frame.y, w = frame.w, h = frame.h
        let pad = 20
        let innerW = w - pad * 2
        let rightEdge = CGFloat(x + w - pad)

        Draw.panel(ctx, x: x, y: y, w: w, h: h, accent: Color.purple)
        Draw.text(ctx, "SYSTEM", x: x + pad, y: y + 14,
                  font: Fonts.system(24, weight: .bold), color: Color.purple)

        let (dateStr, weekdayStr) = formattedDate(t: t)
        Draw.text(ctx, dateStr, x: x + pad, y: y + 46,
                  font: Fonts.system(w >= 460 ? 30 : 25, weight: .semibold), color: Color.textW)
        let wdFont = Fonts.system(17)
        let wdW = (weekdayStr as NSString).size(withAttributes: [.font: wdFont]).width
        Draw.text(ctx, weekdayStr, x: Int(rightEdge - wdW), y: y + (w >= 460 ? 58 : 54),
                  font: wdFont, color: Color.textS)

        func statRow(_ label: String, _ value: String, _ sy: Int,
                     fontSize: CGFloat = 16, labelColor: CGColor = Color.textL,
                     valueColor: CGColor = Color.textS) {
            Draw.text(ctx, label, x: x + pad, y: sy,
                      font: Fonts.system(fontSize), color: labelColor)
            let vf = Fonts.system(fontSize, weight: .medium)
            let vw = (value as NSString).size(withAttributes: [.font: vf]).width
            Draw.text(ctx, value, x: Int(rightEdge - vw), y: sy, font: vf, color: valueColor)
        }

        if let sys {
            statRow("Uptime", formatUptime(sys.uptimeSeconds), y + 84)
            statRow("Procs", "\(sys.processCount)", y + 108)
        }

        if let bat = battery, bat.isPresent {
            let by = y + 132
            let statusText = bat.isCharging ? "⚡ \(bat.percent)%" : "\(bat.percent)%"
            let batColor = bat.isCharging ? Color.green : Color.forPercent(Double(100 - bat.percent))
            statRow("Battery", statusText, by, valueColor: batColor)
            Draw.bar(ctx, x: x + pad, y: by + 22, w: innerW, h: 8,
                     percent: Double(bat.percent), color: batColor)
        }

        if let sys {
            Draw.line(ctx, from: CGPoint(x: x + pad, y: y + 174),
                      to: CGPoint(x: x + w - pad, y: y + 174), color: Color.border)
            let cpuText: String
            if let share = sys.selfShareOfLoad, w >= 340 {
                cpuText = String(format: "%.1f%% (%.1f%% sys)", sys.selfCPUPercent, share)
            } else {
                cpuText = String(format: "%.1f%%", sys.selfCPUPercent)
            }
            let cpuColor = sys.selfCPUPercent >= 10 ? Color.orange : Color.textS
            let memMB = Int((Double(sys.selfFootprintBytes) / 1_048_576).rounded())
            statRow("MacTR CPU", cpuText, y + 182, fontSize: 15,
                    labelColor: Color.textL, valueColor: cpuColor)
            statRow("MacTR Mem", "\(memMB) MB", y + 204, fontSize: 15,
                    labelColor: Color.textD, valueColor: Color.textS)
        }

        let dividerY = y + h - 116
        Draw.line(ctx, from: CGPoint(x: x + 16, y: dividerY),
                  to: CGPoint(x: x + w - 16, y: dividerY), color: Color.border)
    }

    func renderClockPanelAnimated(_ ctx: CGContext, frame: PanelFrame,
                                  agentsBusy: Bool, showMascot: Bool, t: Double) {
        if showMascot {
            let bongo = bongoOverlayParams(frame: frame, kind: .clock, agentsBusy: agentsBusy, t: t)
            drawBongoCat(ctx, cx: bongo.cx, baseY: bongo.baseY,
                         tapping: bongo.state != 0, phase: bongo.state == 1)
        }
        let clock = clockOverlayParams(frame: frame, kind: .clock)
        Draw.centeredText(ctx, clockString(t: t),
                          cx: clock.cx, y: clock.y,
                          font: Fonts.system(clock.fontSize, weight: .medium),
                          color: Color.textW)
    }

    // MARK: - Bongo Cat & Sprite Drawing

    func drawBongoCat(_ ctx: CGContext, cx: Int, baseY: Int, tapping: Bool, phase: Bool) {
        let dark = CGColor(red: 30/255, green: 34/255, blue: 48/255, alpha: 1)
        let pink = CGColor(red: 244/255, green: 150/255, blue: 174/255, alpha: 1)
        let kbTop = CGColor(red: 210/255, green: 216/255, blue: 230/255, alpha: 1)
        let cxD = CGFloat(cx), b = CGFloat(baseY)

        let kbW: CGFloat = 152, kbH: CGFloat = 15
        let kbX = cxD - kbW / 2, kbY = b - kbH
        let kbPath = CGPath(roundedRect: CGRect(x: kbX, y: kbY, width: kbW, height: kbH),
                            cornerWidth: 4, cornerHeight: 4, transform: nil)
        ctx.setFillColor(kbTop); ctx.addPath(kbPath); ctx.fillPath()
        ctx.setStrokeColor(dark); ctx.setLineWidth(1.5); ctx.addPath(kbPath); ctx.strokePath()
        ctx.setLineWidth(1)
        var kx = kbX + 13
        while kx < kbX + kbW - 6 {
            ctx.move(to: CGPoint(x: kx, y: kbY + 2))
            ctx.addLine(to: CGPoint(x: kx, y: kbY + kbH - 2))
            kx += 13
        }
        ctx.strokePath()

        if let cat = BongoCatAsset.image {
            let cw: CGFloat = 148
            let ch = cw * CGFloat(cat.height) / CGFloat(cat.width)
            let rect = CGRect(x: cxD - cw / 2, y: kbY - 4 - ch, width: cw, height: ch)
            drawImageUpright(ctx, cat, in: rect)
        }

        let pawRX: CGFloat = 13, pawRY: CGFloat = 10
        let downY = kbY + 2, upY = kbY - 14
        let lY = tapping ? (phase ? upY : downY) : downY
        let rY = tapping ? (phase ? downY : upY) : downY
        for (px, py2) in [(cxD - 34, lY), (cxD + 34, rY)] {
            let r = CGRect(x: px - pawRX, y: py2 - pawRY, width: pawRX * 2, height: pawRY * 2)
            ctx.setFillColor(pink); ctx.fillEllipse(in: r)
            ctx.setStrokeColor(dark); ctx.setLineWidth(2); ctx.strokeEllipse(in: r)
        }

        if !tapping {
            Draw.text(ctx, "z", x: Int(cxD) + 60, y: Int(kbY) - 74,
                      font: Fonts.system(16, weight: .bold), color: Color.textL)
            Draw.text(ctx, "z", x: Int(cxD) + 72, y: Int(kbY) - 88,
                      font: Fonts.system(12, weight: .bold), color: Color.textD)
        }
    }

    func drawImageUpright(_ ctx: CGContext, _ image: CGImage, in rect: CGRect,
                          flipX: Bool = false) {
        ctx.saveGState()
        if flipX {
            ctx.translateBy(x: rect.maxX, y: rect.minY + rect.height)
            ctx.scaleBy(x: -1, y: -1)
        } else {
            ctx.translateBy(x: rect.minX, y: rect.minY + rect.height)
            ctx.scaleBy(x: 1, y: -1)
        }
        ctx.draw(image, in: CGRect(x: 0, y: 0, width: rect.width, height: rect.height))
        ctx.restoreGState()
    }

    // MARK: - Agent Panel (standalone, resizable)

    func renderAgentPanelFrame(_ ctx: CGContext, frame: PanelFrame, kind: AgentKind) {
        let accent = accentColor(for: kind == .claude ? .claude : .codex)
        Draw.panel(ctx, x: frame.x, y: frame.y, w: frame.w, h: frame.h, accent: accent)
    }

    func renderAgentPanelTint(_ ctx: CGContext, frame: PanelFrame,
                              kind: AgentKind, usage: AgentUsage, t: Double) {
        let accent = accentColor(for: kind == .claude ? .claude : .codex)
        let params = agentTintParams(frame: frame, kind: kind, usage: usage, t: t)
        let bgPath = CGPath(roundedRect: params.rect, cornerWidth: params.cornerRadius,
                            cornerHeight: params.cornerRadius, transform: nil)
        ctx.setFillColor(accent.copy(alpha: CGFloat(params.fillAlpha)) ?? accent)
        ctx.addPath(bgPath)
        ctx.fillPath()
        if params.borderWidth > 0 && params.borderAlpha > 0 {
            ctx.setStrokeColor(accent.copy(alpha: CGFloat(params.borderAlpha)) ?? accent)
            ctx.setLineWidth(CGFloat(params.borderWidth))
            ctx.addPath(bgPath)
            ctx.strokePath()
        }
    }

    func renderAgentPanelContent(_ ctx: CGContext, frame: PanelFrame,
                                 kind: AgentKind, usage: AgentUsage) {
        let name = agentDisplayName(for: kind)
        let accent = accentColor(for: kind == .claude ? .claude : .codex)
        let pad = 20
        let x = frame.x + pad
        let w = frame.w - pad * 2
        let py = frame.y
        let ph = frame.h
        let narrow = w < 360

        // Header
        Draw.text(ctx, name, x: x, y: py + 16,
                  font: Fonts.system(24, weight: .bold), color: accent)
        let (agoStr, active) = MonitorRenderer.agoDisplay(usage)
        let agoFont = Fonts.system(17, weight: .medium)
        let agoColor = active ? Color.green : Color.textD
        let agoW = (agoStr as NSString).size(withAttributes: [.font: agoFont]).width
        Draw.text(ctx, agoStr, x: Int(CGFloat(x + w) - agoW), y: py + 22,
                  font: agoFont, color: agoColor)
        let dotR: CGFloat = 5
        ctx.setFillColor(agoColor)
        ctx.fillEllipse(in: CGRect(x: CGFloat(x + w) - agoW - dotR * 2 - 8,
                                   y: CGFloat(py + 22) + 10 - dotR,
                                   width: dotR * 2, height: dotR * 2))

        let nameW = (name as NSString)
            .size(withAttributes: [.font: Fonts.system(24, weight: .bold)]).width
        var cursor = CGFloat(x) + nameW + 14
        let rightLimit = CGFloat(x + w) - agoW - 24

        if let id = usage.model {
            let label = shortModel(id)
            let mFont = Fonts.system(16, weight: .medium)
            let mW = (label as NSString).size(withAttributes: [.font: mFont]).width
            if cursor + mW < rightLimit {
                Draw.text(ctx, label, x: Int(cursor), y: py + 22,
                          font: mFont, color: Color.textL)
                cursor += mW + 12
            }
        }

        if let reason = usage.waitingFor {
            let label = waitingLabel(reason)
            let bFont = Fonts.system(16, weight: .bold)
            let bW = (label as NSString).size(withAttributes: [.font: bFont]).width
            let padX: CGFloat = 9, padY: CGFloat = 4
            let by = CGFloat(py + 16) + 3
            if cursor + bW + padX * 2 < rightLimit {
                let pill = CGRect(x: cursor, y: by, width: bW + padX * 2,
                                  height: bFont.pointSize + padY * 2)
                ctx.setFillColor(Color.orange)
                ctx.addPath(CGPath(roundedRect: pill, cornerWidth: 5, cornerHeight: 5,
                                   transform: nil))
                ctx.fillPath()
                Draw.text(ctx, label, x: Int(cursor + padX), y: Int(by + padY - 1),
                          font: bFont, color: Color.bgTop)
            }
        }

        // Project + step badge
        var y = py + 58
        if let project = usage.project {
            var projMaxW = CGFloat(w)
            if let cur = usage.stepCurrent, let total = usage.stepTotal {
                let badge = "步骤 \(cur)/\(total)"
                let bFont = Fonts.system(narrow ? 16 : 18, weight: .semibold)
                let bW = (badge as NSString).size(withAttributes: [.font: bFont]).width
                Draw.text(ctx, badge, x: Int(CGFloat(x + w) - bW), y: y + 4,
                          font: bFont, color: accent)
                projMaxW = CGFloat(w) - bW - 14
            }
            let pFont = Fonts.system(narrow ? 23 : 26, weight: .semibold)
            Draw.text(ctx, textWrapper.truncate(project, font: pFont, maxW: projMaxW),
                      x: x, y: y, font: pFont, color: Color.textW)
            y += 38
        }

        if let cur = usage.stepCurrent, let total = usage.stepTotal, total > 0 {
            drawStepBar(ctx, x: x, y: y, w: w, current: cur, total: total, accent: accent)
            y += 20
        }

        // Latest message
        let actText = usage.activity ?? (usage.available ? "空闲" : "—")
        let msgBottom = py + ph - 140
        renderMessage(ctx, text: actText, x: x, y: y, w: w, bottom: msgBottom, accent: accent)

        // Token usage
        let tokY = py + ph - 126
        Draw.line(ctx, from: CGPoint(x: x, y: tokY - 12),
                  to: CGPoint(x: x + w, y: tokY - 12), color: Color.border)
        Draw.text(ctx, "今日 Token", x: x, y: tokY,
                  font: Fonts.system(narrow ? 17 : 19), color: Color.textL)
        Draw.text(ctx, MonitorRenderer.formatTokensCN(usage.todayTotalTokens), x: x, y: tokY + (narrow ? 26 : 24),
                  font: Fonts.system(narrow ? 34 : 46, weight: .bold), color: Color.textW)

        let ioFont = Fonts.system(narrow ? 17 : 20, weight: .medium)
        let ioStep = narrow ? 26 : 30
        let ioRows: [(String, UInt64)] = [
            ("In", usage.todayInputTokens),
            ("Out", usage.todayOutputTokens),
        ]
        for (i, row) in ioRows.enumerated() {
            let ry = tokY + 6 + i * ioStep
            let valStr = MonitorRenderer.formatTokensCN(row.1)
            let valW = (valStr as NSString).size(withAttributes: [.font: ioFont]).width
            Draw.text(ctx, valStr, x: Int(CGFloat(x + w) - valW), y: ry,
                      font: ioFont, color: Color.textS)
            let labelW = (row.0 as NSString).size(withAttributes: [.font: ioFont]).width
            Draw.text(ctx, row.0, x: Int(CGFloat(x + w) - valW - labelW - 10), y: ry,
                      font: ioFont, color: Color.textL)
        }

        // Quota (Codex)
        if let used = usage.quotaUsedPercent {
            let remaining = max(0, 100 - used)
            let qColor: CGColor = remaining > 50 ? Color.green
                : (remaining > 20 ? Color.orange : Color.red)
            let qy = tokY + 78
            Draw.text(ctx, String(format: "剩余额度 %.0f%%", remaining), x: x, y: qy,
                      font: Fonts.system(narrow ? 19 : 21, weight: .medium), color: qColor)
            if let resets = usage.quotaResetsAt {
                let resetStr = MonitorRenderer.quotaResetDisplay(
                    secondsUntilReset: max(0, Int(resets.timeIntervalSinceNow)))
                let rFont = Fonts.system(narrow ? 15 : 17)
                let rW = (resetStr as NSString).size(withAttributes: [.font: rFont]).width
                Draw.text(ctx, resetStr, x: Int(CGFloat(x + w) - rW), y: qy + 3,
                          font: rFont, color: Color.textD)
            }
            Draw.bar(ctx, x: x, y: qy + 28, w: w, h: 8,
                     percent: remaining, color: qColor)
        }
    }

    private func drawStepBar(_ ctx: CGContext, x: Int, y: Int, w: Int,
                             current: Int, total: Int, accent: CGColor) {
        guard total > 0 else { return }
        let gap = 4
        let segW = (w - gap * (total - 1)) / total
        guard segW > 0 else { return }
        for i in 0..<total {
            let sx = x + i * (segW + gap)
            let color: CGColor
            if i < current - 1 {
                color = accent.copy(alpha: 0.5) ?? accent
            } else if i == current - 1 {
                color = accent
            } else {
                color = Color.barBG
            }
            let rect = CGRect(x: CGFloat(sx), y: CGFloat(y), width: CGFloat(segW), height: 7)
            ctx.setFillColor(color)
            ctx.addPath(CGPath(roundedRect: rect, cornerWidth: 3, cornerHeight: 3, transform: nil))
            ctx.fillPath()
        }
    }

    // MARK: - Agent message layout (markdown-aware)

    private func renderMessage(_ ctx: CGContext, text: String, x: Int, y: Int, w: Int,
                               bottom: Int, accent: CGColor) {
        let proseFont = Fonts.system(19)
        let lineH = 26
        var cy = y
        let raw = text.components(separatedBy: "\n")
            .map { $0.trimmingCharacters(in: .whitespaces) }

        var reserve = [Int](repeating: 0, count: raw.count + 1)
        for j in stride(from: raw.count - 1, through: 0, by: -1) {
            let cost = raw[j].isEmpty ? 0 : (isTableLine(raw[j]) ? 1 : 2)
            reserve[j] = reserve[j + 1] + cost
        }

        var i = 0
        while i < raw.count && cy + 20 <= bottom {
            let line = raw[i]
            if line.isEmpty { i += 1; continue }

            if isTableLine(line) {
                var block: [String] = []
                while i < raw.count && isTableLine(raw[i]) {
                    block.append(raw[i])
                    i += 1
                }
                cy = renderTable(ctx, rows: block, x: x, y: cy, w: w, bottom: bottom, accent: accent)
            } else {
                let remaining = (bottom - cy) / lineH
                guard remaining > 0 else { break }
                let cap = max(2, remaining - reserve[i + 1])
                let wrapped = textWrapper.wrap(stripMarkdown(line), font: proseFont,
                                               maxW: CGFloat(w), maxLines: min(cap, remaining))
                for wl in wrapped {
                    if cy + lineH > bottom { break }
                    Draw.text(ctx, wl, x: x, y: cy, font: proseFont, color: Color.textS)
                    cy += lineH
                }
                i += 1
            }
        }
    }

    private func isTableLine(_ s: String) -> Bool {
        s.hasPrefix("|") && s.filter { $0 == "|" }.count >= 2
    }

    private func isSeparatorCell(_ s: String) -> Bool {
        !s.isEmpty && s.allSatisfy { $0 == "-" || $0 == ":" } && s.contains("-")
    }

    private func stripMarkdown(_ s: String) -> String {
        s.replacingOccurrences(of: "`", with: "")
            .replacingOccurrences(of: "**", with: "")
    }

    private func renderTable(_ ctx: CGContext, rows rawRows: [String], x: Int, y: Int,
                             w: Int, bottom: Int, accent: CGColor) -> Int {
        var rows: [[String]] = []
        for line in rawRows {
            var cells = line.components(separatedBy: "|").map {
                stripMarkdown($0.trimmingCharacters(in: .whitespaces))
            }
            if cells.first == "" { cells.removeFirst() }
            if cells.last == "" { cells.removeLast() }
            if cells.allSatisfy({ isSeparatorCell($0) }) { continue }
            if !cells.isEmpty { rows.append(cells) }
        }
        guard !rows.isEmpty else { return y }

        let cols = rows.map(\.count).max() ?? 1
        let rowH = 24
        let colGap = 8
        let colW = (w - colGap * (cols - 1)) / max(cols, 1)
        guard colW > 20 else { return y }
        let cellFont = Fonts.system(16)
        let headFont = Fonts.system(16, weight: .semibold)

        var cy = y + 2
        for (ri, row) in rows.enumerated() {
            if cy + rowH > bottom { break }
            for ci in 0..<cols {
                let cell = ci < row.count ? row[ci] : ""
                if cell.isEmpty { continue }
                let cx = x + ci * (colW + colGap)
                let font = ri == 0 ? headFont : cellFont
                let color = ri == 0 ? accent : Color.textS
                Draw.text(ctx, textWrapper.truncate(cell, font: font, maxW: CGFloat(colW)),
                          x: cx, y: cy, font: font, color: color)
            }
            cy += rowH
            if ri == 0 {
                Draw.line(ctx, from: CGPoint(x: x, y: cy - 4),
                          to: CGPoint(x: x + w, y: cy - 4), color: Color.border)
            }
        }
        return cy + 4
    }
}
