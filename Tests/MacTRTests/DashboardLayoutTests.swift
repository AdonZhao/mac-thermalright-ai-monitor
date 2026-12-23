// DashboardLayoutTests.swift — layout validation, pixel allocation,
// tolerant persistence, and on-demand agent collection.

import Foundation
import Testing

@testable import MacTR

@Test("default layout has 4 panels and spans the full usable width")
func defaultLayoutFrames() {
    let layout = DashboardLayout.default
    #expect(layout.slots.map(\.kind) == [.cpu, .claude, .codex, .memory])
    let frames = layout.resolveFrames()
    #expect(frames.count == 4)
    #expect(frames.first?.x == Layout.margin)
    let last = frames.last!
    #expect(last.x + last.w == Layout.width - Layout.margin)

    for i in 0..<(frames.count - 1) {
        #expect(frames[i].x + frames[i].w + Layout.gap == frames[i + 1].x)
    }
    for frame in frames {
        #expect(frame.w >= frame.kind.minPixelWidth)
        #expect(frame.y == Layout.margin)
        #expect(frame.h == Layout.height - 2 * Layout.margin)
    }
}

@Test("resolveFrames honours minPixelWidth, zero overlaps, and exact span for all presets and extreme weights")
func resolveFramesInvariants() {
    var layouts = LayoutPreset.allCases.map(\.layout)
    // Single panel
    layouts.append(DashboardLayout(slots: [PanelSlot(kind: .clock, width: .compact)], showMascots: true))
    // Extreme mix: 4 compact + 1 hero
    layouts.append(DashboardLayout(slots: [
        PanelSlot(kind: .cpu, width: .compact),
        PanelSlot(kind: .gpu, width: .compact),
        PanelSlot(kind: .network, width: .compact),
        PanelSlot(kind: .codex, width: .hero),
        PanelSlot(kind: .memory, width: .compact),
    ], showMascots: true))

    for layout in layouts {
        let frames = layout.resolveFrames()
        #expect(frames.first?.x == Layout.margin)
        let last = frames.last!
        #expect(last.x + last.w == Layout.width - Layout.margin)
        for i in 0..<frames.count {
            #expect(frames[i].w >= frames[i].kind.minPixelWidth,
                    "panel \(frames[i].kind) got \(frames[i].w)px < \(frames[i].kind.minPixelWidth)px")
            if i + 1 < frames.count {
                #expect(frames[i].x + frames[i].w + Layout.gap == frames[i + 1].x)
            }
        }
    }
}

@Test("validated deduplicates, caps at maxPanels, and falls back when empty")
func validationRules() {
    let empty = DashboardLayout(slots: [], showMascots: false).validated()
    #expect(empty.slots == DashboardLayout.default.slots)
    #expect(empty.showMascots == false)

    let dupesAndExtra = DashboardLayout(slots: [
        PanelSlot(kind: .cpu, width: .compact),
        PanelSlot(kind: .cpu, width: .hero),
        PanelSlot(kind: .codex, width: .extraWide),
        PanelSlot(kind: .gpu, width: .compact),
        PanelSlot(kind: .disk, width: .compact),
        PanelSlot(kind: .network, width: .compact),
        PanelSlot(kind: .memory, width: .compact),
    ], showMascots: true).validated()

    #expect(dupesAndExtra.slots.count == DashboardLayout.maxPanels)
    #expect(dupesAndExtra.slots.map(\.kind) == [.cpu, .codex, .gpu, .disk, .network])
    #expect(dupesAndExtra.slots.first?.width == .compact)
}

@Test("custom layout round-trips through Preferences")
func layoutRoundTripsThroughPreferences() throws {
    try withThrowawayStore { store in
        let prefs = Preferences(store: store)
        var settings = DisplaySettings.default
        settings.layout = DashboardLayout(slots: [
            PanelSlot(kind: .cpu, width: .compact),
            PanelSlot(kind: .codex, width: .extraWide),
            PanelSlot(kind: .clock, width: .compact),
        ], showMascots: false)

        prefs.save(settings)
        #expect(prefs.load() == settings)
    }
}

@Test("corrupt layout JSON falls back to default")
func corruptLayoutFallsBack() throws {
    try withThrowawayStore { store in
        store.set(Data("not json at all".utf8), forKey: Preferences.Key.layout)
        #expect(Preferences(store: store).load().layout == DashboardLayout.default)
    }
}

@Test("unknown panel kinds in persisted JSON are dropped while valid ones survive")
func unknownPanelKindsDropped() throws {
    try withThrowawayStore { store in
        let json = """
        {"slots":[{"kind":"cpu","width":2},{"kind":"future_widget","width":3},{"kind":"codex","width":5}],"showMascots":false}
        """
        store.set(Data(json.utf8), forKey: Preferences.Key.layout)
        let loaded = Preferences(store: store).load().layout
        #expect(loaded.slots == [
            PanelSlot(kind: .cpu, width: .compact),
            PanelSlot(kind: .codex, width: .extraWide),
        ])
        #expect(loaded.showMascots == false)
    }
}

@Test("AgentUsageCollector.collect(enabled:) skips disabled agents completely")
func disabledAgentIsNotScanned() throws {
    let home = FileManager.default.temporaryDirectory
        .appendingPathComponent("mactr-ondemand-\(UUID().uuidString)").path
    defer { try? FileManager.default.removeItem(atPath: home) }

    let projDir = home + "/.claude/projects/test-proj"
    try FileManager.default.createDirectory(atPath: projDir, withIntermediateDirectories: true)
    let line = #"{"type":"assistant","message":{"content":[{"type":"text","text":"你好"}]}}"#
    try (line + "\n").write(toFile: projDir + "/session.jsonl", atomically: false, encoding: .utf8)

    let collector = AgentUsageCollector(home: home)
    let snapshot = collector.collect(enabled: [.codex])

    #expect(collector.activityParses == 0)
    #expect(snapshot.claude == .empty)
    #expect(snapshot.codex.available == false)
}
