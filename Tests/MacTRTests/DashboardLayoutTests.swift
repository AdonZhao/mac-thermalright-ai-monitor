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

@Test("resized adjusts only flanking panels, clamps at minPixelWidth, and keeps span invariants")
func resizedDividerInvariants() {
    let base = LayoutPreset.defaultDual.layout
    let baseFrames = base.resolveFrames()
    let baseWidths = baseFrames.map(\.w)

    // Resize divider 0 (+120px to CPU, -120px from Claude)
    let widened = base.resized(dividerAt: 0, deltaPixels: 120, baselineWidths: baseWidths)
    let widenedFrames = widened.resolveFrames()
    #expect(widened.hasCustomWeights)
    #expect(abs(widenedFrames[0].w - (baseWidths[0] + 120)) <= 1)
    #expect(abs(widenedFrames[1].w - (baseWidths[1] - 120)) <= 1)
    #expect(abs(widenedFrames[2].w - baseWidths[2]) <= 1)
    #expect(abs(widenedFrames[3].w - baseWidths[3]) <= 1)
    #expect(widenedFrames.first?.x == Layout.margin)
    let last = widenedFrames.last!
    #expect(last.x + last.w == Layout.width - Layout.margin)

    // Extreme negative drag clamps left panel at minPixelWidth
    let clampedLeft = base.resized(dividerAt: 0, deltaPixels: -999, baselineWidths: baseWidths)
    let clampedLeftFrames = clampedLeft.resolveFrames()
    #expect(clampedLeftFrames[0].w >= clampedLeftFrames[0].kind.minPixelWidth)
    #expect(clampedLeftFrames[0].w <= clampedLeftFrames[0].kind.minPixelWidth + 1)

    // Extreme positive drag clamps right panel at minPixelWidth
    let clampedRight = base.resized(dividerAt: 0, deltaPixels: 999, baselineWidths: baseWidths)
    let clampedRightFrames = clampedRight.resolveFrames()
    #expect(clampedRightFrames[1].w >= clampedRightFrames[1].kind.minPixelWidth)
    #expect(clampedRightFrames[1].w <= clampedRightFrames[1].kind.minPixelWidth + 1)

    // Equalize divider 0
    let eq = base.equalized(dividerAt: 0, baselineWidths: baseWidths)
    let eqFrames = eq.resolveFrames()
    #expect(abs(eqFrames[0].w - eqFrames[1].w) <= 2)
}

@Test("customWeight persists through Preferences while legacy JSON without it still loads")
func customWeightPersistenceAndLegacyCompat() throws {
    try withThrowawayStore { store in
        let prefs = Preferences(store: store)
        let base = LayoutPreset.defaultDual.layout
        let resized = base.resized(dividerAt: 1, deltaPixels: 150, baselineWidths: base.resolveFrames().map(\.w))
        var settings = DisplaySettings.default
        settings.layout = resized
        prefs.save(settings)

        let loaded = prefs.load().layout
        #expect(loaded.hasCustomWeights)
        for i in 0..<resized.slots.count {
            #expect(abs((loaded.slots[i].customWeight ?? 0) - (resized.slots[i].customWeight ?? -1)) < 1e-9)
        }

        // resettingCustomWidths clears every customWeight back to nil
        let reset = loaded.resettingCustomWidths()
        #expect(!reset.hasCustomWeights)
        #expect(reset.slots.allSatisfy { $0.customWeight == nil })

        // Legacy JSON without customWeight loads cleanly with nil customWeight
        let legacyJSON = #"{"slots":[{"kind":"cpu","width":2},{"kind":"codex","width":4}],"showMascots":true}"#
        store.set(Data(legacyJSON.utf8), forKey: Preferences.Key.layout)
        let legacyLoaded = prefs.load().layout
        #expect(!legacyLoaded.hasCustomWeights)
        #expect(legacyLoaded.slots.map(\.kind) == [.cpu, .codex])
    }
}

@Test("targetIndexForDrag is monotonic across unequal-width panels")
func targetIndexForDragMonotonic() {
    let layout = LayoutPreset.codexWide.layout // [cpu(compact), codex(hero), memory(compact)]
    var previous = 0
    for x in stride(from: Layout.margin, through: Layout.width - Layout.margin, by: 20) {
        let idx = layout.targetIndexForDrag(of: .cpu, centerX: Double(x))
        #expect(idx != nil)
        if let idx {
            #expect(idx >= previous, "targetIndex went backwards at x=\(x): \(idx) < \(previous)")
            previous = idx
        }
    }
    #expect(layout.targetIndexForDrag(of: .cpu, centerX: Double(Layout.margin)) == 0)
    #expect(layout.targetIndexForDrag(of: .cpu, centerX: Double(Layout.width - Layout.margin)) == 2)
}
