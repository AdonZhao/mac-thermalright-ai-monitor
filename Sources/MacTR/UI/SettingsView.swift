// SettingsView.swift — Modern macOS native sidebar Settings window (SwiftUI)
//
// Sections: Layout | Display & Perf | General | Device & About
//
// Window size is declared once here (`.frame(width: 740, height: 560)`) so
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
                .frame(width: 198)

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
        .frame(width: 740, height: 560)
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
    @State private var draggingKind: PanelKind?

    private var frames: [PanelFrame] {
        state.layout.resolveFrames()
    }

    private var availableKinds: [PanelKind] {
        PanelKind.allCases.filter { !state.layout.enabledKinds.contains($0) }
    }

    private var atMaxPanels: Bool {
        state.layout.slots.count >= DashboardLayout.maxPanels
    }

    var body: some View {
        LivePreviewCard(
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

        SettingsCard("Panels (Left → Right)") {
            VStack(spacing: 6) {
                ForEach(Array(state.layout.slots.enumerated()), id: \.element.id) { index, slot in
                    let frameWidth = frames.first(where: { $0.kind == slot.kind })?.w ?? 0
                    PanelSlotRow(
                        slot: slot,
                        index: index,
                        count: state.layout.slots.count,
                        pixelWidth: frameWidth,
                        isSelected: selectedKind == slot.kind,
                        onSelect: {
                            selectedKind = (selectedKind == slot.kind) ? nil : slot.kind
                        },
                        onWidthChange: { newWidth in
                            guard index < state.layout.slots.count else { return }
                            state.layout.slots[index].width = newWidth
                            state.applySettings()
                        },
                        onMoveUp: { moveSlot(from: index, to: index - 1) },
                        onMoveDown: { moveSlot(from: index, to: index + 1) },
                        onRemove: { removeSlot(at: index) }
                    )
                    .draggable(slot.kind.rawValue) {
                        Label(slot.kind.displayName, systemImage: "rectangle.split.3x1")
                            .padding(.horizontal, 10)
                            .padding(.vertical, 6)
                            .background(.regularMaterial, in: RoundedRectangle(cornerRadius: 8))
                    }
                    .dropDestination(for: String.self) { items, _ in
                        guard let raw = items.first,
                              let sourceKind = PanelKind(rawValue: raw),
                              let fromIndex = state.layout.slots.firstIndex(where: { $0.kind == sourceKind }),
                              fromIndex != index
                        else { return false }
                        let moved = state.layout.slots.remove(at: fromIndex)
                        state.layout.slots.insert(moved, at: index)
                        state.applySettings()
                        draggingKind = nil
                        return true
                    } isTargeted: { targeted in
                        draggingKind = targeted ? slot.kind : nil
                    }
                    .overlay(
                        RoundedRectangle(cornerRadius: 8, style: .continuous)
                            .strokeBorder(
                                draggingKind == slot.kind ? SwiftUI.Color.accentColor : SwiftUI.Color.clear,
                                lineWidth: 1.5
                            )
                    )
                }

                if !availableKinds.isEmpty {
                    HStack(spacing: 10) {
                        Menu {
                            ForEach(availableKinds) { kind in
                                Button {
                                    addSlot(kind)
                                } label: {
                                    Text(kind.displayName)
                                }
                            }
                        } label: {
                            Label("Add Panel", systemImage: "plus")
                                .font(.system(size: 12, weight: .medium))
                        }
                        .menuStyle(.borderedButton)
                        .controlSize(.small)
                        .disabled(atMaxPanels)
                        .fixedSize()

                        if atMaxPanels {
                            Text("Maximum of \(DashboardLayout.maxPanels) panels reached")
                                .font(.caption)
                                .foregroundStyle(.secondary)
                        }
                        Spacer()
                    }
                    .padding(.top, 4)
                }
            }
        }
    }

    private func moveSlot(from source: Int, to destination: Int) {
        guard state.layout.slots.indices.contains(source),
              state.layout.slots.indices.contains(destination),
              source != destination
        else { return }
        state.layout.slots.swapAt(source, destination)
        state.applySettings()
    }

    private func removeSlot(at index: Int) {
        guard state.layout.slots.count > 1,
              state.layout.slots.indices.contains(index)
        else { return }
        let removedKind = state.layout.slots[index].kind
        state.layout.slots.remove(at: index)
        if selectedKind == removedKind { selectedKind = nil }
        state.applySettings()
    }

    private func addSlot(_ kind: PanelKind) {
        guard state.layout.slots.count < DashboardLayout.maxPanels,
              !state.layout.enabledKinds.contains(kind)
        else { return }
        state.layout.slots.append(PanelSlot(kind: kind, width: kind.defaultWidth))
        selectedKind = kind
        state.applySettings()
    }
}

private struct LivePreviewCard: View {
    let state: AppState
    let frames: [PanelFrame]
    @Binding var selectedKind: PanelKind?
    @State private var liveImage: CGImage?

    private var refreshKey: String {
        "\(state.layout.summary)-\(state.brightness)-\(state.rotateDisplay)-\(state.jpegQuality)"
    }

    var body: some View {
        SettingsCard("Live Preview (1920 × 480)") {
            Button {
                liveImage = state.currentFrame()
            } label: {
                Image(systemName: "arrow.clockwise")
                    .font(.system(size: 11.5, weight: .medium))
                    .foregroundStyle(.secondary)
            }
            .buttonStyle(.borderless)
            .help("Refresh preview")
        } content: {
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

                    // Clickable panel overlays matching exact pixel geometry
                    ForEach(frames, id: \.kind) { frame in
                        let isSelected = selectedKind == frame.kind
                        Button {
                            selectedKind = isSelected ? nil : frame.kind
                        } label: {
                            ZStack(alignment: .topTrailing) {
                                RoundedRectangle(cornerRadius: 5, style: .continuous)
                                    .fill(SwiftUI.Color.clear)
                                    .overlay(
                                        RoundedRectangle(cornerRadius: 5, style: .continuous)
                                            .strokeBorder(
                                                isSelected ? SwiftUI.Color.accentColor : SwiftUI.Color.clear,
                                                lineWidth: 2
                                            )
                                    )

                                if isSelected {
                                    Text("\(frame.w)px")
                                        .font(.system(size: 9.5, weight: .semibold))
                                        .monospacedDigit()
                                        .foregroundStyle(.white)
                                        .padding(.horizontal, 5)
                                        .padding(.vertical, 2)
                                        .background(
                                            Capsule(style: .continuous)
                                                .fill(SwiftUI.Color.accentColor)
                                        )
                                        .padding(4)
                                }
                            }
                            .contentShape(Rectangle())
                        }
                        .buttonStyle(.plain)
                        .frame(width: max(1, CGFloat(frame.w) * scaleX),
                               height: max(1, CGFloat(frame.h) * scaleY))
                        .offset(x: CGFloat(frame.x) * scaleX,
                                y: CGFloat(frame.y) * scaleY)
                    }
                }
                .overlay(
                    RoundedRectangle(cornerRadius: 8, style: .continuous)
                        .strokeBorder(SwiftUI.Color.primary.opacity(0.18), lineWidth: 1)
                )
            }
            .aspectRatio(4.0, contentMode: .fit)
            .task(id: refreshKey) {
                liveImage = state.currentFrame()
                while !Task.isCancelled {
                    try? await Task.sleep(for: .seconds(1))
                    guard !Task.isCancelled else { break }
                    liveImage = state.currentFrame()
                }
            }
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

private struct PanelSlotRow: View {
    let slot: PanelSlot
    let index: Int
    let count: Int
    let pixelWidth: Int
    let isSelected: Bool
    let onSelect: () -> Void
    let onWidthChange: (PanelWidth) -> Void
    let onMoveUp: () -> Void
    let onMoveDown: () -> Void
    let onRemove: () -> Void

    private var cannotRemove: Bool { count <= 1 }

    var body: some View {
        HStack(spacing: 9) {
            Image(systemName: "line.3.horizontal")
                .font(.system(size: 11, weight: .medium))
                .foregroundStyle(.tertiary)
                .frame(width: 14)

            Circle()
                .fill(swiftUIColor(for: slot.kind))
                .frame(width: 9, height: 9)

            Text(slot.kind.displayName)
                .font(.system(size: 13, weight: isSelected ? .semibold : .regular))

            Text("\(pixelWidth)px")
                .font(.system(size: 11))
                .foregroundStyle(.tertiary)
                .monospacedDigit()

            Spacer()

            // Inline segmented width selector (1× | 1.5× | 2×)
            HStack(spacing: 2) {
                ForEach(PanelWidth.allCases) { width in
                    let active = slot.width == width
                    Button {
                        onWidthChange(width)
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
                Button(action: onMoveUp) {
                    Image(systemName: "chevron.up")
                        .font(.system(size: 10, weight: .semibold))
                        .frame(width: 18, height: 20)
                }
                .buttonStyle(.borderless)
                .disabled(index == 0)

                Button(action: onMoveDown) {
                    Image(systemName: "chevron.down")
                        .font(.system(size: 10, weight: .semibold))
                        .frame(width: 18, height: 20)
                }
                .buttonStyle(.borderless)
                .disabled(index == count - 1)
            }

            Button(action: onRemove) {
                Image(systemName: "xmark.circle.fill")
                    .font(.system(size: 13))
                    .foregroundStyle(cannotRemove ? SwiftUI.Color.secondary.opacity(0.35) : SwiftUI.Color.secondary)
            }
            .buttonStyle(.borderless)
            .disabled(cannotRemove)
        }
        .padding(.horizontal, 10)
        .padding(.vertical, 6)
        .background(
            RoundedRectangle(cornerRadius: 8, style: .continuous)
                .fill(isSelected ? SwiftUI.Color.accentColor.opacity(0.10) : SwiftUI.Color.primary.opacity(0.025))
        )
        .contentShape(Rectangle())
        .onTapGesture(perform: onSelect)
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
