// SettingsView.swift — Modern macOS native sidebar Settings window (SwiftUI)
//
// Sections: Layout | Display & Perf | General | Device & About
//
// Window size is declared once here (`.frame(width: 820, height: 560)`) so
// `MacTRApp.makeSettingsWindow()` sizes directly from SwiftUI's `fittingSize`.
// Live connection stats (`frameCount` / `lastFrameSize`) are isolated inside
// `DeviceStatisticsSection` so ticking stats never re-render the sidebar or
// other panes.

import AppKit
import ServiceManagement
import SwiftUI

// MARK: - Navigation

private enum SettingsSection: String, CaseIterable, Identifiable {
    case layout
    case display
    case general
    case device

    var id: String { rawValue }

    var title: String {
        switch self {
        case .layout: "Layout"
        case .display: "Display & Perf"
        case .general: "General"
        case .device: "Device & About"
        }
    }

    var symbol: String {
        switch self {
        case .layout: "square.grid.2x2.fill"
        case .display: "display"
        case .general: "gearshape.fill"
        case .device: "cpu.fill"
        }
    }

    var badgeColor: SwiftUI.Color {
        switch self {
        case .layout: .blue
        case .display: .orange
        case .general: .gray
        case .device: .purple
        }
    }
}

// MARK: - Root Settings View

struct SettingsView: View {
    @Bindable var state: AppState
    @State private var selection: SettingsSection = .layout
    @State private var launchAtLogin = SMAppService.mainApp.status == .enabled

    var body: some View {
        HStack(spacing: 0) {
            SettingsSidebar(state: state, selection: $selection)
                .frame(width: 190)

            Rectangle()
                .fill(SwiftUI.Color.primary.opacity(0.08))
                .frame(width: 1)

            ScrollView {
                VStack(alignment: .leading, spacing: 14) {
                    switch selection {
                    case .layout:
                        LayoutSettingsPane(state: state)
                    case .display:
                        DisplaySettingsPane(state: state)
                    case .general:
                        GeneralSettingsPane(state: state, launchAtLogin: $launchAtLogin)
                    case .device:
                        DeviceAndAboutPane(state: state)
                    }
                }
                .padding(.horizontal, 20)
                .padding(.top, 22)
                .padding(.bottom, 20)
                .frame(maxWidth: .infinity, alignment: .leading)
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity)
            .background(SwiftUI.Color(nsColor: .windowBackgroundColor))
        }
        .frame(width: 820, height: 560)
    }
}

// MARK: - Frosted Sidebar

private struct SettingsSidebar: View {
    let state: AppState
    @Binding var selection: SettingsSection

    private var versionString: String {
        Bundle.main.object(forInfoDictionaryKey: "CFBundleShortVersionString") as? String ?? "2.0.0"
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            Text("MacTR AI")
                .font(.system(size: 13, weight: .semibold))
                .foregroundStyle(.secondary)
                .padding(.horizontal, 6)
                .padding(.top, 38)

            SidebarStatusCard(state: state)

            VStack(spacing: 3) {
                ForEach(SettingsSection.allCases) { section in
                    SidebarNavRow(
                        section: section,
                        isSelected: selection == section
                    ) {
                        selection = section
                    }
                }
            }
            .padding(.top, 4)

            Spacer()

            HStack {
                Text("v\(versionString)")
                    .font(.caption2)
                    .foregroundStyle(.tertiary)
                    .monospacedDigit()
                Spacer()
            }
            .padding(.horizontal, 6)
            .padding(.bottom, 2)
        }
        .padding(.horizontal, 12)
        .padding(.bottom, 12)
        .frame(maxHeight: .infinity, alignment: .top)
        .background(.ultraThinMaterial)
    }
}

/// Isolated sidebar hardware status card observing only connection state & deviceInfo.
private struct SidebarStatusCard: View {
    let state: AppState

    private var statusColor: SwiftUI.Color {
        if state.isConnected { return .green }
        if state.isConnecting { return .orange }
        return .red
    }

    private var statusLabel: String {
        if state.isConnected { return "Connected" }
        if state.isConnecting { return "Connecting…" }
        let msg = state.statusMessage.trimmingCharacters(in: .whitespacesAndNewlines)
        return msg.isEmpty ? "Disconnected" : msg
    }

    private var subtitle: String {
        if let info = state.deviceInfo {
            return "\(info.width) × \(info.height) · USB"
        }
        return "Trofeo Vision · USB"
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            HStack(spacing: 10) {
                Image(systemName: "display")
                    .font(.system(size: 18, weight: .medium))
                    .foregroundStyle(state.isConnected ? SwiftUI.Color.primary : SwiftUI.Color.secondary)
                    .frame(width: 26, height: 26)

                VStack(alignment: .leading, spacing: 2) {
                    HStack(spacing: 5) {
                        Circle()
                            .fill(statusColor)
                            .frame(width: 7, height: 7)
                        Text(statusLabel)
                            .font(.system(size: 12, weight: .semibold))
                            .lineLimit(1)
                    }
                    Text(subtitle)
                        .font(.system(size: 10.5))
                        .foregroundStyle(.secondary)
                        .monospacedDigit()
                        .lineLimit(1)
                }
            }

            if !state.isConnected && !state.isConnecting {
                Button("Reconnect") {
                    state.connect()
                }
                .buttonStyle(.borderedProminent)
                .controlSize(.mini)
                .frame(maxWidth: .infinity)
            }
        }
        .padding(10)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(
            RoundedRectangle(cornerRadius: 10, style: .continuous)
                .fill(SwiftUI.Color(nsColor: .controlBackgroundColor).opacity(0.75))
        )
        .overlay(
            RoundedRectangle(cornerRadius: 10, style: .continuous)
                .strokeBorder(SwiftUI.Color.primary.opacity(0.08), lineWidth: 1)
        )
    }
}

private struct SidebarNavRow: View {
    let section: SettingsSection
    let isSelected: Bool
    let action: () -> Void

    var body: some View {
        Button(action: action) {
            HStack(spacing: 9) {
                ZStack {
                    RoundedRectangle(cornerRadius: 6, style: .continuous)
                        .fill(section.badgeColor.gradient)
                        .frame(width: 22, height: 22)
                    Image(systemName: section.symbol)
                        .font(.system(size: 11.5, weight: .semibold))
                        .foregroundStyle(.white)
                }

                Text(section.title)
                    .font(.system(size: 13, weight: isSelected ? .semibold : .regular))
                    .foregroundStyle(isSelected ? SwiftUI.Color.primary : SwiftUI.Color.primary.opacity(0.85))

                Spacer()
            }
            .padding(.horizontal, 8)
            .padding(.vertical, 6)
            .background(
                RoundedRectangle(cornerRadius: 8, style: .continuous)
                    .fill(isSelected ? SwiftUI.Color.primary.opacity(0.11) : SwiftUI.Color.clear)
            )
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
    }
}

// MARK: - Shared Card & Pill Primitives

private struct SettingsCard<HeaderTrailing: View, Content: View>: View {
    let title: String
    let headerTrailing: HeaderTrailing
    let content: Content

    init(
        _ title: String,
        @ViewBuilder headerTrailing: () -> HeaderTrailing,
        @ViewBuilder content: () -> Content
    ) {
        self.title = title
        self.headerTrailing = headerTrailing()
        self.content = content()
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 11) {
            HStack {
                Text(title)
                    .font(.system(size: 13, weight: .semibold))
                    .foregroundStyle(.primary)
                Spacer()
                headerTrailing
            }

            content
        }
        .padding(14)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(
            RoundedRectangle(cornerRadius: 12, style: .continuous)
                .fill(SwiftUI.Color(nsColor: .controlBackgroundColor))
        )
        .overlay(
            RoundedRectangle(cornerRadius: 12, style: .continuous)
                .strokeBorder(SwiftUI.Color.primary.opacity(0.08), lineWidth: 1)
        )
    }
}

extension SettingsCard where HeaderTrailing == EmptyView {
    init(_ title: String, @ViewBuilder content: () -> Content) {
        self.init(title, headerTrailing: { EmptyView() }, content: content)
    }
}

private struct PillOptionButton: View {
    let title: String
    let isActive: Bool
    let action: () -> Void

    var body: some View {
        Button(action: action) {
            Text(title)
                .font(.system(size: 12, weight: isActive ? .semibold : .medium))
                .foregroundStyle(isActive ? SwiftUI.Color.white : SwiftUI.Color.primary.opacity(0.85))
                .padding(.horizontal, 11)
                .padding(.vertical, 5)
                .background(
                    Capsule(style: .continuous)
                        .fill(isActive ? SwiftUI.Color.accentColor : SwiftUI.Color.primary.opacity(0.06))
                )
                .overlay(
                    Capsule(style: .continuous)
                        .strokeBorder(
                            isActive ? SwiftUI.Color.clear : SwiftUI.Color.primary.opacity(0.09),
                            lineWidth: 1
                        )
                )
        }
        .buttonStyle(.plain)
    }
}

private struct CardDivider: View {
    var body: some View {
        Rectangle()
            .fill(SwiftUI.Color.primary.opacity(0.07))
            .frame(height: 1)
    }
}

// MARK: - Pane 1: Layout

private struct LayoutSettingsPane: View {
    @Bindable var state: AppState
    @State private var selectedKind: PanelKind?

    private var frames: [PanelFrame] {
        state.layout.resolveFrames()
    }

    var body: some View {
        LayoutEditorCard(
            state: state,
            frames: frames,
            selectedKind: $selectedKind
        )

        SettingsCard("Presets & Mascots") {
            VStack(alignment: .leading, spacing: 12) {
                HStack(spacing: 8) {
                    ForEach(LayoutPreset.allCases) { preset in
                        PillOptionButton(
                            title: preset.displayName,
                            isActive: state.layout.slots == preset.layout.slots
                        ) {
                            state.layout.slots = preset.layout.slots
                            selectedKind = nil
                            state.applySettings()
                        }
                    }
                    Spacer()
                }

                CardDivider()

                Toggle(isOn: $state.layout.showMascots) {
                    VStack(alignment: .leading, spacing: 1) {
                        Text("Show Mascots")
                            .font(.system(size: 13))
                        Text("Pikachu & Bongo Cat react when an AI agent is active.")
                            .font(.caption)
                            .foregroundStyle(.secondary)
                    }
                }
                .toggleStyle(.switch)
                .controlSize(.small)
                .onChange(of: state.layout.showMascots) {
                    state.applySettings()
                }
            }
        }
    }
}

private struct LayoutEditorCard: View {
    @Bindable var state: AppState
    let frames: [PanelFrame]
    @Binding var selectedKind: PanelKind?

    @State private var liveImage: CGImage?
    @State private var hoveredKind: PanelKind?
    @State private var hoveredDivider: Int?

    // Drag-to-reorder state
    @State private var draggingKind: PanelKind?
    @State private var dragStartLayout: DashboardLayout?
    @State private var dragStartFrame: PanelFrame?
    @State private var dragTranslationX: CGFloat = 0

    // Drag-to-resize state
    @State private var resizingDivider: Int?
    @State private var resizeBaselineLayout: DashboardLayout?
    @State private var resizeBaselineWidths: [Int] = []

    // Throttled live preview timestamp (avoids flooding DisplayEngine/USB mid-drag)
    @State private var lastPreviewPush: Date = .distantPast

    private var isInteracting: Bool {
        draggingKind != nil || resizingDivider != nil
    }

    private var availableKinds: [PanelKind] {
        PanelKind.allCases.filter { !state.layout.enabledKinds.contains($0) }
    }

    private var atMaxPanels: Bool {
        state.layout.slots.count >= DashboardLayout.maxPanels
    }

    private var selectedSlotIndex: Int? {
        guard let selectedKind else { return nil }
        return state.layout.slots.firstIndex(where: { $0.kind == selectedKind })
    }

    private var statusHint: String {
        if let div = resizingDivider, div >= 0, div + 1 < frames.count {
            let left = frames[div]
            let right = frames[div + 1]
            return "Resizing \(left.kind.shortName) (\(left.w)px) ↔ \(right.kind.shortName) (\(right.w)px)"
        }
        if let kind = draggingKind {
            return "Dragging \(kind.displayName) — drop to reorder"
        }
        return "Drag panels to reorder · Drag dividers to resize · Hover × to remove"
    }

    var body: some View {
        SettingsCard("Layout Editor") {
            HStack(spacing: 8) {
                Text("1920 × 480")
                    .font(.system(size: 10.5, weight: .medium))
                    .monospacedDigit()
                    .foregroundStyle(.secondary)
                    .padding(.horizontal, 7)
                    .padding(.vertical, 2)
                    .background(Capsule(style: .continuous).fill(SwiftUI.Color.primary.opacity(0.06)))

                if state.layout.hasCustomWeights {
                    Button("Reset Widths") {
                        state.layout = state.layout.resettingCustomWidths()
                        state.applySettings()
                        refreshImage()
                    }
                    .buttonStyle(.bordered)
                    .controlSize(.mini)
                }

                Button {
                    refreshImage()
                } label: {
                    Image(systemName: "arrow.clockwise")
                        .font(.system(size: 11.5, weight: .medium))
                        .foregroundStyle(.secondary)
                }
                .buttonStyle(.borderless)
                .help("Refresh preview")
            }
        } content: {
            VStack(alignment: .leading, spacing: 10) {
                // Interactive 4:1 Live Preview Canvas
                GeometryReader { geo in
                    let scaleX = geo.size.width / CGFloat(Layout.width)
                    let scaleY = geo.size.height / CGFloat(Layout.height)

                    ZStack(alignment: .topLeading) {
                        RoundedRectangle(cornerRadius: 8, style: .continuous)
                            .fill(SwiftUI.Color(red: 10/255, green: 12/255, blue: 20/255))

                        if let image = liveImage {
                            Image(decorative: image, scale: 1.0)
                                .resizable()
                                .interpolation(.high)
                                .clipShape(RoundedRectangle(cornerRadius: 8, style: .continuous))
                        } else {
                            LayoutPreviewFallback(frames: frames)
                        }

                        // Draggable panel overlays
                        ForEach(frames, id: \.kind) { frame in
                            panelOverlay(
                                frame: frame,
                                canvasWidth: geo.size.width,
                                scaleX: scaleX,
                                scaleY: scaleY
                            )
                        }

                        // Resizable divider handles sitting above panel overlays
                        ForEach(0..<max(0, frames.count - 1), id: \.self) { idx in
                            dividerHandle(
                                index: idx,
                                canvasHeight: geo.size.height,
                                scaleX: scaleX
                            )
                        }
                    }
                    .coordinateSpace(name: "previewCanvas")
                    .overlay(
                        RoundedRectangle(cornerRadius: 8, style: .continuous)
                            .strokeBorder(SwiftUI.Color.primary.opacity(0.18), lineWidth: 1)
                            .allowsHitTesting(false)
                    )
                }
                .aspectRatio(4.0, contentMode: .fit)
                .task {
                    refreshImage()
                    while !Task.isCancelled {
                        try? await Task.sleep(for: .seconds(1))
                        guard !Task.isCancelled else { break }
                        if !isInteracting {
                            refreshImage()
                        }
                    }
                }
                .onChange(of: state.layout) {
                    if !isInteracting { refreshImage() }
                }
                .onChange(of: state.brightness) {
                    if !isInteracting { refreshImage() }
                }
                .onChange(of: state.rotateDisplay) {
                    if !isInteracting { refreshImage() }
                }
                .onChange(of: state.jpegQuality) {
                    if !isInteracting { refreshImage() }
                }

                // Dynamic hint line
                HStack(spacing: 6) {
                    Image(systemName: isInteracting ? "arrow.left.and.right" : "hand.draw")
                        .font(.system(size: 10.5))
                        .foregroundStyle(isInteracting ? SwiftUI.Color.accentColor : SwiftUI.Color.secondary)
                    Text(statusHint)
                        .font(.system(size: 11))
                        .foregroundStyle(isInteracting ? SwiftUI.Color.primary : SwiftUI.Color.secondary)
                        .monospacedDigit()
                    Spacer()
                }

                // Compact Selected Panel Strip
                if let index = selectedSlotIndex,
                   index < state.layout.slots.count {
                    let slot = state.layout.slots[index]
                    let frameW = frames.first(where: { $0.kind == slot.kind })?.w ?? 0
                    selectedPanelStrip(
                        slot: slot,
                        index: index,
                        count: state.layout.slots.count,
                        pixelWidth: frameW
                    )
                }

                CardDivider()

                // 1-Click Add Panel Chip Bar
                VStack(alignment: .leading, spacing: 6) {
                    HStack {
                        Text("Add Panel")
                            .font(.system(size: 11.5, weight: .semibold))
                            .foregroundStyle(.secondary)
                        if atMaxPanels {
                            Text("Max \(DashboardLayout.maxPanels) panels")
                                .font(.caption2)
                                .foregroundStyle(.tertiary)
                        } else if availableKinds.isEmpty {
                            Text("All panels added")
                                .font(.caption2)
                                .foregroundStyle(.tertiary)
                        }
                        Spacer()
                    }

                    if !availableKinds.isEmpty {
                        FlowRow(spacing: 6) {
                            ForEach(availableKinds) { kind in
                                Button {
                                    addSlot(kind)
                                } label: {
                                    HStack(spacing: 5) {
                                        Image(systemName: "plus")
                                            .font(.system(size: 9.5, weight: .bold))
                                            .foregroundStyle(.secondary)
                                        Circle()
                                            .fill(swiftUIColor(for: kind))
                                            .frame(width: 7, height: 7)
                                        Text(kind.displayName)
                                            .font(.system(size: 11.5, weight: .medium))
                                            .foregroundStyle(.primary)
                                    }
                                    .padding(.horizontal, 9)
                                    .padding(.vertical, 4.5)
                                    .background(
                                        Capsule(style: .continuous)
                                            .fill(SwiftUI.Color.primary.opacity(0.055))
                                    )
                                    .overlay(
                                        Capsule(style: .continuous)
                                            .strokeBorder(SwiftUI.Color.primary.opacity(0.09), lineWidth: 1)
                                    )
                                }
                                .buttonStyle(.plain)
                                .disabled(atMaxPanels)
                                .opacity(atMaxPanels ? 0.45 : 1.0)
                            }
                        }
                    }
                }
            }
        }
    }

    // MARK: - Panel Overlay

    @ViewBuilder
    private func panelOverlay(
        frame: PanelFrame,
        canvasWidth: CGFloat,
        scaleX: CGFloat,
        scaleY: CGFloat
    ) -> some View {
        let isDragging = draggingKind == frame.kind
        let isSelected = selectedKind == frame.kind
        let isHovered = hoveredKind == frame.kind
        let isResizingNeighbor = resizingDivider.map { div in
            div == frames.firstIndex(where: { $0.kind == frame.kind }) ||
            div + 1 == frames.firstIndex(where: { $0.kind == frame.kind })
        } ?? false

        let widthPx: CGFloat = isDragging && dragStartFrame != nil
            ? CGFloat(dragStartFrame!.w) * scaleX
            : CGFloat(frame.w) * scaleX
        let heightPx = max(1, CGFloat(frame.h) * scaleY)
        let clampedDragX: CGFloat = {
            guard isDragging, let start = dragStartFrame else {
                return CGFloat(frame.x) * scaleX
            }
            let rawX = CGFloat(start.x) * scaleX + dragTranslationX
            return min(max(0, rawX), max(0, canvasWidth - widthPx))
        }()
        let posY = CGFloat(frame.y) * scaleY
        let showChrome = !isDragging && !isResizingNeighbor && (isHovered || isSelected)
        let canRemove = state.layout.slots.count > 1

        ZStack(alignment: .top) {
            RoundedRectangle(cornerRadius: 5, style: .continuous)
                .fill(isDragging ? SwiftUI.Color.accentColor.opacity(0.14) : SwiftUI.Color.clear)
                .overlay(
                    RoundedRectangle(cornerRadius: 5, style: .continuous)
                        .strokeBorder(
                            (isDragging || isSelected)
                                ? SwiftUI.Color.accentColor
                                : (isHovered ? SwiftUI.Color.white.opacity(0.45) : SwiftUI.Color.clear),
                            lineWidth: (isDragging || isSelected) ? 2 : 1
                        )
                )

            if isResizingNeighbor {
                VStack {
                    Spacer()
                    Text("\(frame.w)px")
                        .font(.system(size: 10, weight: .semibold))
                        .monospacedDigit()
                        .foregroundStyle(.white)
                        .padding(.horizontal, 6)
                        .padding(.vertical, 2)
                        .background(Capsule(style: .continuous).fill(SwiftUI.Color.black.opacity(0.72)))
                    Spacer()
                }
            } else if showChrome {
                HStack(alignment: .top, spacing: 4) {
                    Text("\(frame.kind.shortName) · \(frame.w)px")
                        .font(.system(size: 9.5, weight: .semibold))
                        .monospacedDigit()
                        .foregroundStyle(.white)
                        .padding(.horizontal, 5)
                        .padding(.vertical, 2)
                        .background(
                            Capsule(style: .continuous)
                                .fill(isSelected ? SwiftUI.Color.accentColor : SwiftUI.Color.black.opacity(0.68))
                        )
                        .allowsHitTesting(false)

                    Spacer(minLength: 2)

                    if canRemove {
                        Button {
                            removeSlot(kind: frame.kind)
                        } label: {
                            Image(systemName: "xmark")
                                .font(.system(size: 8.5, weight: .bold))
                                .foregroundStyle(.white)
                                .frame(width: 17, height: 17)
                                .background(Circle().fill(SwiftUI.Color.black.opacity(0.72)))
                                .overlay(Circle().strokeBorder(SwiftUI.Color.white.opacity(0.35), lineWidth: 0.5))
                        }
                        .buttonStyle(.plain)
                        .help("Remove \(frame.kind.displayName)")
                    }
                }
                .padding(4)
            }
        }
        .frame(width: max(1, widthPx), height: heightPx)
        .shadow(color: isDragging ? SwiftUI.Color.black.opacity(0.35) : .clear, radius: 6, y: 2)
        .contentShape(Rectangle())
        .onHover { hovering in
            if hovering {
                hoveredKind = frame.kind
            } else if hoveredKind == frame.kind {
                hoveredKind = nil
            }
        }
        .onTapGesture {
            selectedKind = isSelected ? nil : frame.kind
        }
        .gesture(
            DragGesture(minimumDistance: 4, coordinateSpace: .named("previewCanvas"))
                .onChanged { value in
                    guard resizingDivider == nil else { return }
                    if dragStartLayout == nil {
                        dragStartLayout = state.layout
                        dragStartFrame = frame
                        draggingKind = frame.kind
                        selectedKind = frame.kind
                    }
                    dragTranslationX = value.translation.width
                    guard let startLayout = dragStartLayout,
                          let startFrame = dragStartFrame else { return }

                    let dragCenterX = (Double(startFrame.x) + Double(startFrame.w) / 2.0)
                        + Double(value.translation.width / scaleX)
                    if let targetIndex = startLayout.targetIndexForDrag(of: frame.kind, centerX: dragCenterX),
                       let currentIndex = state.layout.slots.firstIndex(where: { $0.kind == frame.kind }),
                       targetIndex != currentIndex {
                        var slots = state.layout.slots
                        let moved = slots.remove(at: currentIndex)
                        slots.insert(moved, at: targetIndex)
                        let updated = DashboardLayout(slots: slots, showMascots: state.layout.showMascots)
                        state.layout = updated
                        pushPreviewThrottled(updated)
                    }
                }
                .onEnded { _ in
                    guard draggingKind != nil else { return }
                    draggingKind = nil
                    dragStartLayout = nil
                    dragStartFrame = nil
                    dragTranslationX = 0
                    state.applySettings()
                    refreshImage()
                }
        )
        .offset(x: clampedDragX, y: posY)
        .animation(isDragging ? nil : .snappy(duration: 0.16), value: state.layout.slots)
        .zIndex(isDragging ? 25 : (isHovered || isSelected ? 10 : 1))
    }

    // MARK: - Divider Handle

    @ViewBuilder
    private func dividerHandle(
        index: Int,
        canvasHeight: CGFloat,
        scaleX: CGFloat
    ) -> some View {
        let left = frames[index]
        let right = frames[index + 1]
        let gapCenter = (CGFloat(left.x + left.w) + CGFloat(right.x)) / 2.0 * scaleX
        let active = resizingDivider == index || hoveredDivider == index

        ZStack {
            // Guide line across full height while hovered or resizing
            if active {
                Rectangle()
                    .fill(SwiftUI.Color.accentColor.opacity(resizingDivider == index ? 0.95 : 0.7))
                    .frame(width: 2, height: max(1, canvasHeight - 8))
            }

            // Pill grabber
            RoundedRectangle(cornerRadius: 2, style: .continuous)
                .fill(active ? SwiftUI.Color.accentColor : SwiftUI.Color.white.opacity(0.45))
                .frame(width: active ? 4 : 3, height: active ? 36 : 26)
                .shadow(color: SwiftUI.Color.black.opacity(0.4), radius: 2, y: 0.5)

            CursorRectView(cursor: .resizeLeftRight)
                .allowsHitTesting(false)
        }
        .frame(width: 14, height: canvasHeight)
        .contentShape(Rectangle())
        .onHover { hovering in
            if hovering {
                hoveredDivider = index
            } else if hoveredDivider == index {
                hoveredDivider = nil
            }
        }
        .onTapGesture(count: 2) {
            let baseline = frames.map(\.w)
            state.layout = state.layout.equalized(dividerAt: index, baselineWidths: baseline)
            state.applySettings()
            refreshImage()
        }
        .gesture(
            DragGesture(minimumDistance: 1, coordinateSpace: .named("previewCanvas"))
                .onChanged { value in
                    guard draggingKind == nil else { return }
                    if resizeBaselineLayout == nil {
                        resizeBaselineLayout = state.layout
                        resizeBaselineWidths = frames.map(\.w)
                        resizingDivider = index
                    }
                    guard let baselineLayout = resizeBaselineLayout else { return }
                    let deltaPx = Int((value.translation.width / scaleX).rounded())
                    let updated = baselineLayout.resized(
                        dividerAt: index,
                        deltaPixels: deltaPx,
                        baselineWidths: resizeBaselineWidths
                    )
                    state.layout = updated
                    pushPreviewThrottled(updated)
                }
                .onEnded { _ in
                    guard resizingDivider != nil else { return }
                    resizingDivider = nil
                    resizeBaselineLayout = nil
                    resizeBaselineWidths = []
                    state.applySettings()
                    refreshImage()
                }
        )
        .offset(x: gapCenter - 7, y: 0)
        .zIndex(30)
    }

    // MARK: - Selected Panel Strip

    @ViewBuilder
    private func selectedPanelStrip(
        slot: PanelSlot,
        index: Int,
        count: Int,
        pixelWidth: Int
    ) -> some View {
        let cannotRemove = count <= 1

        HStack(spacing: 8) {
            Circle()
                .fill(swiftUIColor(for: slot.kind))
                .frame(width: 8, height: 8)

            Text(slot.kind.displayName)
                .font(.system(size: 12, weight: .semibold))

            Text("\(pixelWidth)px")
                .font(.system(size: 11))
                .foregroundStyle(.secondary)
                .monospacedDigit()

            if slot.customWeight != nil {
                Text("Custom")
                    .font(.system(size: 9.5, weight: .medium))
                    .foregroundStyle(SwiftUI.Color.accentColor)
                    .padding(.horizontal, 5)
                    .padding(.vertical, 1)
                    .background(Capsule(style: .continuous).fill(SwiftUI.Color.accentColor.opacity(0.12)))
            }

            Spacer()

            HStack(spacing: 2) {
                ForEach(PanelWidth.allCases) { width in
                    let active = slot.customWeight == nil && slot.width == width
                    Button {
                        guard index < state.layout.slots.count else { return }
                        state.layout.slots[index].width = width
                        state.layout.slots[index].customWeight = nil
                        state.applySettings()
                        refreshImage()
                    } label: {
                        Text(width.label)
                            .font(.system(size: 11, weight: active ? .semibold : .regular))
                            .foregroundStyle(active ? SwiftUI.Color.primary : SwiftUI.Color.secondary)
                            .frame(width: 34, height: 22)
                            .background(
                                RoundedRectangle(cornerRadius: 5, style: .continuous)
                                    .fill(active ? SwiftUI.Color(nsColor: .controlBackgroundColor) : SwiftUI.Color.clear)
                                    .shadow(color: active ? SwiftUI.Color.black.opacity(0.08) : .clear, radius: 1, y: 0.5)
                            )
                    }
                    .buttonStyle(.plain)
                }
            }
            .padding(2)
            .background(
                RoundedRectangle(cornerRadius: 7, style: .continuous)
                    .fill(SwiftUI.Color.primary.opacity(0.06))
            )

            HStack(spacing: 2) {
                Button {
                    moveSlot(from: index, to: index - 1)
                } label: {
                    Image(systemName: "arrow.left")
                        .font(.system(size: 10, weight: .semibold))
                        .frame(width: 20, height: 20)
                }
                .buttonStyle(.borderless)
                .disabled(index == 0)

                Button {
                    moveSlot(from: index, to: index + 1)
                } label: {
                    Image(systemName: "arrow.right")
                        .font(.system(size: 10, weight: .semibold))
                        .frame(width: 20, height: 20)
                }
                .buttonStyle(.borderless)
                .disabled(index == count - 1)
            }

            Button {
                removeSlot(kind: slot.kind)
            } label: {
                Text("Remove")
                    .font(.system(size: 11, weight: .medium))
            }
            .buttonStyle(.bordered)
            .controlSize(.mini)
            .disabled(cannotRemove)
        }
        .padding(.horizontal, 10)
        .padding(.vertical, 6)
        .background(
            RoundedRectangle(cornerRadius: 8, style: .continuous)
                .fill(SwiftUI.Color.accentColor.opacity(0.08))
        )
        .overlay(
            RoundedRectangle(cornerRadius: 8, style: .continuous)
                .strokeBorder(SwiftUI.Color.accentColor.opacity(0.18), lineWidth: 1)
        )
    }

    // MARK: - Actions

    private func refreshImage() {
        liveImage = state.currentFrame()
    }

    private func pushPreviewThrottled(_ layout: DashboardLayout) {
        let now = Date()
        guard now.timeIntervalSince(lastPreviewPush) >= 0.08 else { return }
        lastPreviewPush = now
        state.previewLayout(layout)
        liveImage = state.currentFrame()
    }

    private func moveSlot(from source: Int, to destination: Int) {
        guard state.layout.slots.indices.contains(source),
              state.layout.slots.indices.contains(destination),
              source != destination
        else { return }
        state.layout.slots.swapAt(source, destination)
        state.applySettings()
        refreshImage()
    }

    private func removeSlot(kind: PanelKind) {
        guard state.layout.slots.count > 1,
              let index = state.layout.slots.firstIndex(where: { $0.kind == kind })
        else { return }
        state.layout.slots.remove(at: index)
        if selectedKind == kind { selectedKind = nil }
        state.applySettings()
        refreshImage()
    }

    private func addSlot(_ kind: PanelKind) {
        guard state.layout.slots.count < DashboardLayout.maxPanels,
              !state.layout.enabledKinds.contains(kind)
        else { return }
        state.layout.slots.append(PanelSlot(kind: kind, width: kind.defaultWidth))
        selectedKind = kind
        state.applySettings()
        refreshImage()
    }
}

private struct CursorRectView: NSViewRepresentable {
    let cursor: NSCursor

    func makeNSView(context: Context) -> PassthroughCursorView {
        let view = PassthroughCursorView()
        view.cursor = cursor
        return view
    }

    func updateNSView(_ nsView: PassthroughCursorView, context: Context) {
        nsView.cursor = cursor
        nsView.window?.invalidateCursorRects(for: nsView)
    }

    final class PassthroughCursorView: NSView {
        var cursor: NSCursor = .resizeLeftRight

        override func hitTest(_ point: NSPoint) -> NSView? {
            nil
        }

        override func resetCursorRects() {
            addCursorRect(bounds, cursor: cursor)
        }
    }
}

private struct FlowRow: SwiftUI.Layout {
    var spacing: CGFloat = 6

    func sizeThatFits(proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) -> CGSize {
        let maxWidth = proposal.width ?? .infinity
        var x: CGFloat = 0
        var y: CGFloat = 0
        var rowHeight: CGFloat = 0

        for subview in subviews {
            let size = subview.sizeThatFits(.unspecified)
            if x > 0 && x + size.width > maxWidth {
                x = 0
                y += rowHeight + spacing
                rowHeight = 0
            }
            x += size.width + spacing
            rowHeight = max(rowHeight, size.height)
        }
        return CGSize(width: maxWidth.isFinite ? maxWidth : x, height: y + rowHeight)
    }

    func placeSubviews(in bounds: CGRect, proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) {
        var x = bounds.minX
        var y = bounds.minY
        var rowHeight: CGFloat = 0

        for subview in subviews {
            let size = subview.sizeThatFits(.unspecified)
            if x > bounds.minX && x + size.width > bounds.maxX {
                x = bounds.minX
                y += rowHeight + spacing
                rowHeight = 0
            }
            subview.place(at: CGPoint(x: x, y: y), proposal: ProposedViewSize(size))
            x += size.width + spacing
            rowHeight = max(rowHeight, size.height)
        }
    }
}

private struct LayoutPreviewFallback: View {
    let frames: [PanelFrame]

    var body: some View {
        GeometryReader { geo in
            let scaleX = geo.size.width / CGFloat(Layout.width)
            let scaleY = geo.size.height / CGFloat(Layout.height)
            ZStack(alignment: .topLeading) {
                ForEach(frames, id: \.kind) { frame in
                    let accent = swiftUIColor(for: frame.kind)
                    ZStack(alignment: .top) {
                        RoundedRectangle(cornerRadius: 4, style: .continuous)
                            .fill(SwiftUI.Color(red: 20/255, green: 23/255, blue: 34/255))
                        Rectangle()
                            .fill(accent)
                            .frame(height: 2.5)
                            .clipShape(RoundedRectangle(cornerRadius: 2))
                        VStack(spacing: 1) {
                            Text(frame.kind.shortName)
                                .font(.system(size: 11, weight: .semibold))
                                .foregroundStyle(accent)
                                .lineLimit(1)
                            Text("\(frame.w)px")
                                .font(.system(size: 9))
                                .foregroundStyle(.secondary)
                                .monospacedDigit()
                        }
                        .frame(maxWidth: .infinity, maxHeight: .infinity)
                    }
                    .frame(width: max(1, CGFloat(frame.w) * scaleX),
                           height: max(1, CGFloat(frame.h) * scaleY))
                    .offset(x: CGFloat(frame.x) * scaleX,
                            y: CGFloat(frame.y) * scaleY)
                }
            }
        }
    }
}

// MARK: - Pane 2: Display & Performance

private struct DisplaySettingsPane: View {
    @Bindable var state: AppState

    private var nightStart: Binding<Date> { nightTime(\.startMinute) }
    private var nightEnd: Binding<Date> { nightTime(\.endMinute) }

    private var currentQualityLabel: String {
        Preferences.jpegQualityChoices
            .first(where: { abs($0.quality - state.jpegQuality) < 1e-6 })?.label ?? "90%"
    }

    private var blankingExplanation: String {
        if state.night.enabled && state.night.startMinute == state.night.endMinute {
            return "Both times are the same, so the LCD is never blanked. "
                + "Move them apart, or switch this off."
        }
        return "While the LCD is dark the dashboard moves to a window on the Mac."
    }

    var body: some View {
        SettingsCard("Appearance") {
            VStack(alignment: .leading, spacing: 12) {
                VStack(alignment: .leading, spacing: 8) {
                    HStack {
                        Text("Brightness")
                            .font(.system(size: 13))
                        Spacer()
                        Text("Level \(state.brightness) / \(Preferences.brightnessRange.upperBound)")
                            .font(.system(size: 11.5, weight: .semibold))
                            .monospacedDigit()
                            .foregroundStyle(.secondary)
                            .padding(.horizontal, 8)
                            .padding(.vertical, 2)
                            .background(Capsule().fill(SwiftUI.Color.primary.opacity(0.06)))
                    }

                    // 10-step clickable brightness bar matching Preferences.brightnessRange
                    HStack(spacing: 4) {
                        ForEach(Array(Preferences.brightnessRange), id: \.self) { level in
                            let filled = level <= state.brightness
                            Button {
                                state.brightness = level
                                state.applySettings()
                            } label: {
                                RoundedRectangle(cornerRadius: 4, style: .continuous)
                                    .fill(filled ? SwiftUI.Color.accentColor : SwiftUI.Color.primary.opacity(0.10))
                                    .frame(height: 18)
                                    .contentShape(Rectangle())
                            }
                            .buttonStyle(.plain)
                            .help("Level \(level)")
                        }
                    }

                    Text("1 = original, 10 = maximum")
                        .font(.caption)
                        .foregroundStyle(.secondary)
                }

                CardDivider()

                Toggle(isOn: $state.rotateDisplay) {
                    VStack(alignment: .leading, spacing: 1) {
                        Text("Rotate 180°")
                            .font(.system(size: 13))
                        Text("Enable if display appears upside down.")
                            .font(.caption)
                            .foregroundStyle(.secondary)
                    }
                }
                .toggleStyle(.switch)
                .controlSize(.small)
                .onChange(of: state.rotateDisplay) {
                    state.applySettings()
                }
            }
        }

        SettingsCard("Performance & Quality") {
            VStack(alignment: .leading, spacing: 12) {
                VStack(alignment: .leading, spacing: 7) {
                    Text("Animation FPS")
                        .font(.system(size: 13))
                    HStack(spacing: 6) {
                        ForEach(Preferences.animationFPSChoices) { choice in
                            PillOptionButton(
                                title: shortFPSLabel(choice.fps),
                                isActive: state.animationFPS == choice.fps
                            ) {
                                state.animationFPS = choice.fps
                                state.applySettings()
                            }
                        }
                        Spacer()
                    }
                    Text("Used while an AI agent is active or CPU load animates mascots.")
                        .font(.caption)
                        .foregroundStyle(.secondary)
                }

                CardDivider()

                VStack(alignment: .leading, spacing: 7) {
                    Text("Idle Interval")
                        .font(.system(size: 13))
                    HStack(spacing: 6) {
                        ForEach(Preferences.refreshIntervalChoices) { choice in
                            PillOptionButton(
                                title: shortIntervalLabel(choice.seconds),
                                isActive: state.refreshInterval == choice.seconds
                            ) {
                                state.refreshInterval = choice.seconds
                                state.applySettings()
                            }
                        }
                        Spacer()
                    }
                    Text("Refresh cadence when the dashboard is idle.")
                        .font(.caption)
                        .foregroundStyle(.secondary)
                }

                CardDivider()

                VStack(alignment: .leading, spacing: 7) {
                    HStack {
                        Text("JPEG Quality")
                            .font(.system(size: 13))
                        Spacer()
                        Text(currentQualityLabel)
                            .font(.caption)
                            .foregroundStyle(.secondary)
                    }
                    HStack(spacing: 6) {
                        ForEach(Preferences.jpegQualityChoices) { choice in
                            PillOptionButton(
                                title: "\(Int((choice.quality * 100).rounded()))%",
                                isActive: abs(state.jpegQuality - choice.quality) < 1e-6
                            ) {
                                state.jpegQuality = choice.quality
                                state.applySettings()
                            }
                        }
                        Spacer()
                    }
                    Text("Lower quality shrinks USB frame size. Hardware-encoded on Apple Silicon.")
                        .font(.caption)
                        .foregroundStyle(.secondary)
                }
            }
        }

        SettingsCard("Scheduled Blanking") {
            VStack(alignment: .leading, spacing: 11) {
                Toggle("Blank the LCD on a schedule", isOn: $state.night.enabled)
                    .toggleStyle(.switch)
                    .controlSize(.small)
                    .onChange(of: state.night.enabled) {
                        state.applySettings()
                    }

                HStack(spacing: 20) {
                    DatePicker("From", selection: nightStart, displayedComponents: .hourAndMinute)
                        .disabled(!state.night.enabled)
                        .onChange(of: state.night.startMinute) {
                            state.applySettings()
                        }

                    DatePicker("Until", selection: nightEnd, displayedComponents: .hourAndMinute)
                        .disabled(!state.night.enabled)
                        .onChange(of: state.night.endMinute) {
                            state.applySettings()
                        }
                    Spacer()
                }

                BlankingTimelineBar(schedule: state.night)

                Text(blankingExplanation)
                    .font(.caption)
                    .foregroundStyle(.secondary)
            }
        }
    }

    private func shortFPSLabel(_ fps: Int) -> String {
        fps == 0 ? "Off" : "\(fps) fps"
    }

    private func shortIntervalLabel(_ seconds: Double) -> String {
        String(format: "%.1fs", seconds)
    }

    private func nightTime(_ minute: WritableKeyPath<NightSchedule, Int>) -> Binding<Date> {
        Binding(
            get: { state.night.time(atMinuteOf: minute) },
            set: { state.night[keyPath: minute] = NightSchedule.minuteOfDay(of: $0) }
        )
    }
}

private struct BlankingTimelineBar: View {
    let schedule: NightSchedule

    private var activeRanges: [(start: Double, end: Double)] {
        guard schedule.enabled, schedule.startMinute != schedule.endMinute else { return [] }
        let total = Double(NightSchedule.minutesPerDay)
        let s = Double(schedule.startMinute) / total
        let e = Double(schedule.endMinute) / total
        if s < e {
            return [(s, e)]
        } else {
            return [(s, 1.0), (0.0, e)]
        }
    }

    var body: some View {
        VStack(spacing: 4) {
            GeometryReader { geo in
                ZStack(alignment: .leading) {
                    RoundedRectangle(cornerRadius: 4, style: .continuous)
                        .fill(SwiftUI.Color.primary.opacity(0.08))

                    ForEach(Array(activeRanges.enumerated()), id: \.offset) { _, range in
                        RoundedRectangle(cornerRadius: 4, style: .continuous)
                            .fill(SwiftUI.Color.indigo.opacity(0.75))
                            .frame(width: max(2, geo.size.width * (range.end - range.start)))
                            .offset(x: geo.size.width * range.start)
                    }
                }
            }
            .frame(height: 10)

            HStack {
                Text("00:00")
                Spacer()
                Text("06:00")
                Spacer()
                Text("12:00")
                Spacer()
                Text("18:00")
                Spacer()
                Text("24:00")
            }
            .font(.system(size: 9.5))
            .foregroundStyle(.tertiary)
            .monospacedDigit()
        }
        .opacity(schedule.enabled ? 1.0 : 0.45)
    }
}

// MARK: - Pane 3: General

private struct GeneralSettingsPane: View {
    @Bindable var state: AppState
    @Binding var launchAtLogin: Bool

    var body: some View {
        SettingsCard("Startup") {
            VStack(alignment: .leading, spacing: 6) {
                Toggle(isOn: $launchAtLogin) {
                    VStack(alignment: .leading, spacing: 1) {
                        Text("Launch at Login")
                            .font(.system(size: 13))
                        Text("Requires .app bundle to work (not available in debug builds).")
                            .font(.caption)
                            .foregroundStyle(.secondary)
                    }
                }
                .toggleStyle(.switch)
                .controlSize(.small)
                .onChange(of: launchAtLogin) { _, newValue in
                    setLaunchAtLogin(newValue)
                }
            }
        }

        SettingsCard("Display Set") {
            VStack(alignment: .leading, spacing: 7) {
                HStack(spacing: 6) {
                    ForEach(DisplaySet.allCases) { set in
                        PillOptionButton(
                            title: set.rawValue,
                            isActive: state.currentSet == set
                        ) {
                            state.currentSet = set
                            state.applySettings()
                        }
                    }
                    Spacer()
                }
                Text("Choose which dashboard mode drives the connected LCD.")
                    .font(.caption)
                    .foregroundStyle(.secondary)
            }
        }
    }

    private func setLaunchAtLogin(_ enabled: Bool) {
        do {
            if enabled {
                try SMAppService.mainApp.register()
            } else {
                try SMAppService.mainApp.unregister()
            }
        } catch {
            log("[Settings] Launch at login: \(error.localizedDescription)")
            launchAtLogin = SMAppService.mainApp.status == .enabled
        }
    }
}

// MARK: - Pane 4: Device & About

private struct DeviceAndAboutPane: View {
    let state: AppState

    private var versionString: String {
        Bundle.main.object(forInfoDictionaryKey: "CFBundleShortVersionString") as? String ?? "2.0.0"
    }

    var body: some View {
        SettingsCard("Connected Hardware") {
            VStack(alignment: .leading, spacing: 12) {
                HStack(spacing: 12) {
                    ZStack {
                        RoundedRectangle(cornerRadius: 10, style: .continuous)
                            .fill(SwiftUI.Color.blue.opacity(0.12))
                            .frame(width: 44, height: 44)
                        Image(systemName: "display")
                            .font(.system(size: 22, weight: .medium))
                            .foregroundStyle(.blue)
                    }

                    VStack(alignment: .leading, spacing: 2) {
                        Text("Thermalright Trofeo Vision 9.16")
                            .font(.system(size: 13.5, weight: .semibold))
                        HStack(spacing: 6) {
                            Circle()
                                .fill(state.isConnected ? SwiftUI.Color.green : (state.isConnecting ? SwiftUI.Color.orange : SwiftUI.Color.red))
                                .frame(width: 7, height: 7)
                            Text(state.isConnected ? "Connected" : (state.isConnecting ? "Connecting…" : (state.statusMessage.isEmpty ? "Disconnected" : state.statusMessage)))
                                .font(.caption)
                                .foregroundStyle(.secondary)
                        }
                    }

                    Spacer()

                    if !state.isConnected {
                        Button("Reconnect") {
                            state.connect()
                        }
                        .buttonStyle(.borderedProminent)
                        .controlSize(.small)
                    }
                }

                if let info = state.deviceInfo {
                    CardDivider()

                    HStack(spacing: 10) {
                        SpecTile(label: "Resolution", value: "\(info.width) × \(info.height)")
                        SpecTile(label: "PM / SUB / FBL", value: "\(info.pm) / \(info.sub) / \(info.fbl)")
                        SpecTile(label: "PID", value: String(format: "0x%04X", info.pid))
                        SpecTile(label: "Protocol", value: "LY Bulk · USB")
                    }
                }
            }
        }

        DeviceStatisticsSection(state: state)

        SettingsCard("About MacTR AI") {
            VStack(alignment: .leading, spacing: 6) {
                HStack {
                    Text("MacTR AI")
                        .font(.system(size: 14, weight: .semibold))
                    Text("v\(versionString)")
                        .font(.caption)
                        .foregroundStyle(.secondary)
                        .monospacedDigit()
                        .padding(.horizontal, 6)
                        .padding(.vertical, 1.5)
                        .background(Capsule().fill(SwiftUI.Color.primary.opacity(0.06)))
                    Spacer()
                }

                Text("Native macOS driver & AI agent dashboard for Thermalright Trofeo Vision 9.16 LCD.")
                    .font(.caption)
                    .foregroundStyle(.secondary)

                Text("Swift 6 · Metal GPU · VideoToolbox HW JPEG · libusb")
                    .font(.caption2)
                    .foregroundStyle(.tertiary)

                Text("Based on beret21/MacTR & thermalright-trcc-linux")
                    .font(.caption2)
                    .foregroundStyle(.tertiary)
            }
        }
    }
}

private struct SpecTile: View {
    let label: String
    let value: String

    var body: some View {
        VStack(alignment: .leading, spacing: 2) {
            Text(label)
                .font(.system(size: 10))
                .foregroundStyle(.tertiary)
            Text(value)
                .font(.system(size: 11.5, weight: .semibold))
                .monospacedDigit()
                .lineLimit(1)
        }
        .padding(.horizontal, 9)
        .padding(.vertical, 7)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(
            RoundedRectangle(cornerRadius: 8, style: .continuous)
                .fill(SwiftUI.Color.primary.opacity(0.035))
        )
    }
}

/// Strictly isolated so 1 Hz frame-stat updates only re-render this card,
/// never invalidating the sidebar, header, or other panes.
private struct DeviceStatisticsSection: View {
    let state: AppState

    var body: some View {
        SettingsCard("Transfer Statistics") {
            HStack(spacing: 12) {
                MetricTile(label: "Frames Sent", value: "\(state.frameCount)")
                MetricTile(label: "Last Frame Size", value: "\(state.lastFrameSize / 1024) KB")
            }
        }
    }
}

private struct MetricTile: View {
    let label: String
    let value: String

    var body: some View {
        VStack(alignment: .leading, spacing: 3) {
            Text(label)
                .font(.system(size: 11))
                .foregroundStyle(.secondary)
            Text(value)
                .font(.system(size: 20, weight: .semibold))
                .monospacedDigit()
        }
        .padding(12)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(
            RoundedRectangle(cornerRadius: 9, style: .continuous)
                .fill(SwiftUI.Color.primary.opacity(0.035))
        )
    }
}

private func swiftUIColor(for kind: PanelKind) -> SwiftUI.Color {
    let rgb = kind.accentRGB
    return SwiftUI.Color(red: rgb.r, green: rgb.g, blue: rgb.b)
}
