// DashboardLayout.swift — user-configurable horizontal panel layout model.
//
// Pure Foundation value types so persistence, SwiftUI settings, the engine,
// and CoreGraphics rendering all share a single definition of panels, presets,
// validation rules, and pixel frame resolution.

import Foundation

// MARK: - Panel Kind

enum PanelKind: String, CaseIterable, Codable, Identifiable, Sendable {
    case cpu
    case memory
    case gpu
    case network
    case disk
    case clock
    case claude
    case codex

    var id: String { rawValue }

    var displayName: String {
        switch self {
        case .cpu:     return "CPU"
        case .memory:  return "Memory"
        case .gpu:     return "GPU"
        case .network: return "Network"
        case .disk:    return "Disk"
        case .clock:   return "Clock"
        case .claude:  return "Claude Code"
        case .codex:   return "Codex"
        }
    }

    var shortName: String {
        switch self {
        case .cpu:     return "CPU"
        case .memory:  return "MEM"
        case .gpu:     return "GPU"
        case .network: return "NET"
        case .disk:    return "DISK"
        case .clock:   return "CLK"
        case .claude:  return "Claude"
        case .codex:   return "Codex"
        }
    }

    var isAgent: Bool { agentKind != nil }

    var agentKind: AgentKind? {
        switch self {
        case .claude: return .claude
        case .codex:  return .codex
        default:      return nil
        }
    }

    var defaultWidth: PanelWidth {
        isAgent ? .wide : .compact
    }

    /// Minimum horizontal room each panel needs to avoid clipped gauges or text.
    /// Worst case 5 panels × 340 + 4 × 10 gap = 1740 ≤ 1892 usable width.
    var minPixelWidth: Int {
        self == .clock ? 320 : 340
    }

    /// Normalized sRGB accent matching `DesignTokens.Color`.
    var accentRGB: (r: Double, g: Double, b: Double) {
        switch self {
        case .cpu:     return (66 / 255, 133 / 255, 244 / 255)
        case .memory:  return (52 / 255, 211 / 255, 153 / 255)
        case .gpu:     return (251 / 255, 191 / 255, 36 / 255)
        case .network: return (34 / 255, 211 / 255, 238 / 255)
        case .disk:    return (217 / 255, 70 / 255, 239 / 255)
        case .clock:   return (167 / 255, 139 / 255, 250 / 255)
        case .claude:  return (217 / 255, 119 / 255, 87 / 255)
        case .codex:   return (34 / 255, 211 / 255, 238 / 255)
        }
    }
}

// MARK: - Panel Width

enum PanelWidth: Int, CaseIterable, Codable, Identifiable, Sendable {
    case compact = 2
    case wide = 3
    case extraWide = 4
    case hero = 6

    var id: Int { rawValue }
    var weight: Int { rawValue }

    var label: String {
        switch self {
        case .compact:   return "1×"
        case .wide:      return "1.5×"
        case .extraWide: return "2×"
        case .hero:      return "3×"
        }
    }

    var description: String {
        switch self {
        case .compact:   return "Compact (1×)"
        case .wide:      return "Wide (1.5×)"
        case .extraWide: return "Extra Wide (2×)"
        case .hero:      return "Hero (3×)"
        }
    }

    /// Nearest supported width for an unrecognized persisted integer weight.
    static func nearest(to raw: Int) -> PanelWidth {
        allCases.min { abs($0.rawValue - raw) < abs($1.rawValue - raw) } ?? .compact
    }
}

// MARK: - Slot & Frame

struct PanelSlot: Equatable, Hashable, Codable, Identifiable, Sendable {
    var kind: PanelKind
    var width: PanelWidth

    var id: PanelKind { kind }
}

struct PanelFrame: Equatable, Hashable, Sendable {
    let kind: PanelKind
    let x: Int
    let y: Int
    let w: Int
    let h: Int
}

// MARK: - Presets

enum LayoutPreset: String, CaseIterable, Identifiable, Sendable {
    case defaultDual
    case codexFocus
    case codexWide
    case systemOnly

    var id: String { rawValue }

    var displayName: String {
        switch self {
        case .defaultDual: return "Default"
        case .codexFocus:  return "Codex Focus"
        case .codexWide:   return "Codex Wide"
        case .systemOnly:  return "System Only"
        }
    }

    var layout: DashboardLayout {
        switch self {
        case .defaultDual:
            return DashboardLayout(slots: [
                PanelSlot(kind: .cpu, width: .compact),
                PanelSlot(kind: .claude, width: .wide),
                PanelSlot(kind: .codex, width: .wide),
                PanelSlot(kind: .memory, width: .compact),
            ], showMascots: true)
        case .codexFocus:
            return DashboardLayout(slots: [
                PanelSlot(kind: .cpu, width: .compact),
                PanelSlot(kind: .codex, width: .extraWide),
                PanelSlot(kind: .gpu, width: .compact),
                PanelSlot(kind: .memory, width: .compact),
            ], showMascots: true)
        case .codexWide:
            return DashboardLayout(slots: [
                PanelSlot(kind: .cpu, width: .compact),
                PanelSlot(kind: .codex, width: .hero),
                PanelSlot(kind: .memory, width: .compact),
            ], showMascots: true)
        case .systemOnly:
            return DashboardLayout(slots: [
                PanelSlot(kind: .cpu, width: .compact),
                PanelSlot(kind: .gpu, width: .compact),
                PanelSlot(kind: .network, width: .compact),
                PanelSlot(kind: .disk, width: .compact),
                PanelSlot(kind: .memory, width: .compact),
            ], showMascots: true)
        }
    }
}

// MARK: - DashboardLayout

struct DashboardLayout: Equatable, Hashable, Codable, Sendable {
    static let maxPanels = 5

    var slots: [PanelSlot]
    var showMascots: Bool

    static let `default` = LayoutPreset.defaultDual.layout

    var enabledKinds: Set<PanelKind> {
        Set(slots.map(\.kind))
    }

    var enabledAgents: Set<AgentKind> {
        Set(slots.compactMap { $0.kind.agentKind })
    }

    var summary: String {
        let panels = slots.map { "\($0.kind.rawValue)(\($0.width.label))" }.joined(separator: "|")
        return "[\(panels)] mascots=\(showMascots)"
    }

    /// Deduplicates by kind (keeping first occurrence), caps at `maxPanels`,
    /// and falls back to default slots when empty.
    func validated() -> DashboardLayout {
        var seen: Set<PanelKind> = []
        var clean: [PanelSlot] = []
        for slot in slots {
            guard seen.insert(slot.kind).inserted else { continue }
            clean.append(slot)
            if clean.count == Self.maxPanels { break }
        }
        if clean.isEmpty {
            clean = Self.default.slots
        }
        return DashboardLayout(slots: clean, showMascots: showMascots)
    }

    /// Flexbox-style horizontal allocation: honours each panel's `minPixelWidth`
    /// floor while distributing remaining width proportionally by `weight`.
    /// The returned frames always cover `totalWidth - 2 * margin` with `gap`
    /// between adjacent panels and zero overlap.
    func resolveFrames(
        totalWidth: Int = Layout.width,
        totalHeight: Int = Layout.height,
        margin: Int = Layout.margin,
        gap: Int = Layout.gap
    ) -> [PanelFrame] {
        let active = validated().slots
        let n = active.count
        let available = totalWidth - 2 * margin - max(0, n - 1) * gap
        let h = totalHeight - 2 * margin

        var locked = [Int?](repeating: nil, count: n)
        var remaining = available

        // Iteratively lock any unlocked panel whose proportional share falls
        // below its minimum width so the remaining pool adjusts accurately.
        while true {
            let unlocked = (0..<n).filter { locked[$0] == nil }
            guard !unlocked.isEmpty else { break }
            let weightSum = Double(unlocked.reduce(0) { $0 + active[$1].width.weight })
            guard weightSum > 0 else { break }

            var newlyLocked = false
            for idx in unlocked {
                let share = Double(remaining) * Double(active[idx].width.weight) / weightSum
                let minW = active[idx].kind.minPixelWidth
                if share < Double(minW) {
                    locked[idx] = minW
                    remaining -= minW
                    newlyLocked = true
                }
            }
            if !newlyLocked { break }
        }

        // Compute integer widths for unlocked panels using floor + remainder
        // distribution so total width equals `available` exactly.
        var widths = [Int](repeating: 0, count: n)
        var unlockedIndices: [Int] = []
        for idx in 0..<n {
            if let fixed = locked[idx] {
                widths[idx] = fixed
            } else {
                unlockedIndices.append(idx)
            }
        }

        if !unlockedIndices.isEmpty {
            let weightSum = Double(unlockedIndices.reduce(0) { $0 + active[$1].width.weight })
            var fractional: [(idx: Int, rem: Double)] = []
            var used = 0
            for idx in unlockedIndices {
                let exact = Double(max(0, remaining)) * Double(active[idx].width.weight) / weightSum
                let w = Int(floor(exact))
                widths[idx] = w
                used += w
                fractional.append((idx, exact - Double(w)))
            }
            let leftover = max(0, remaining) - used
            // Give leftover pixels to the largest fractional remainders (ties go rightmost).
            fractional.sort { a, b in
                if a.rem != b.rem { return a.rem > b.rem }
                return a.idx > b.idx
            }
            for k in 0..<leftover {
                widths[fractional[k % fractional.count].idx] += 1
            }
        } else {
            // All panels locked — adjust last panel if floors did not match `available`.
            let diff = available - widths.reduce(0, +)
            if n > 0 { widths[n - 1] += diff }
        }

        var frames: [PanelFrame] = []
        var cursorX = margin
        for idx in 0..<n {
            let w = widths[idx]
            frames.append(PanelFrame(kind: active[idx].kind, x: cursorX, y: margin, w: w, h: h))
            cursorX += w + gap
        }
        return frames
    }

    // MARK: - Tolerant JSON decoding

    /// Decodes a persisted layout JSON payload, silently dropping unknown
    /// future panel kinds and normalizing unknown widths instead of discarding
    /// the whole user configuration.
    static func decodeTolerantly(from data: Data) -> DashboardLayout? {
        struct RawSlot: Decodable {
            let kind: String
            let width: Int
        }
        struct RawLayout: Decodable {
            let slots: [RawSlot]
            let showMascots: Bool?
        }
        guard let raw = try? JSONDecoder().decode(RawLayout.self, from: data) else {
            return nil
        }
        let parsedSlots: [PanelSlot] = raw.slots.compactMap { entry in
            guard let kind = PanelKind(rawValue: entry.kind) else { return nil }
            let width = PanelWidth(rawValue: entry.width) ?? PanelWidth.nearest(to: entry.width)
            return PanelSlot(kind: kind, width: width)
        }
        return DashboardLayout(slots: parsedSlots,
                               showMascots: raw.showMascots ?? true).validated()
    }
}
