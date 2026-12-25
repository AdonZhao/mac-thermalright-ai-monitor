// SettingsView.swift — Settings window (SwiftUI)
//
// Tabs: General | Layout | Display | Device | About

import ServiceManagement
import SwiftUI

struct SettingsView: View {
    @Bindable var state: AppState
    @State private var launchAtLogin = SMAppService.mainApp.status == .enabled

    var body: some View {
        TabView {
            Tab("General", systemImage: "gearshape") {
                generalSettings
            }

            Tab("Layout", systemImage: "rectangle.split.3x1") {
                layoutSettings
            }

            Tab("Display", systemImage: "display") {
                displaySettings
            }

            Tab("Device", systemImage: "cable.connector") {
                DeviceSettingsView(state: state)
            }

            Tab("About", systemImage: "info.circle") {
                aboutView
            }
        }
        .padding(.top, 12)
        .frame(width: 520, height: 540)
    }

    // MARK: - General Tab

    private var generalSettings: some View {
        Form {
            Section("Startup") {
                Toggle("Launch at Login", isOn: $launchAtLogin)
                    .onChange(of: launchAtLogin) { _, newValue in
                        setLaunchAtLogin(newValue)
                    }
                Text("Requires .app bundle to work (not available in debug builds)")
                    .font(.caption)
                    .foregroundStyle(.secondary)
            }

            Section("Refresh") {
                // Built from Preferences' own lists: options offered here are
                // therefore always ones load() will accept back.
                Picker("Idle Interval", selection: $state.refreshInterval) {
                    ForEach(Preferences.refreshIntervalChoices) { choice in
                        Text(choice.label).tag(choice.seconds)
                    }
                }
                .onChange(of: state.refreshInterval) {
                    state.applySettings()
                }

                Picker("Animation FPS", selection: $state.animationFPS) {
                    ForEach(Preferences.animationFPSChoices) { choice in
                        Text(choice.label).tag(choice.fps)
                    }
                }
                .onChange(of: state.animationFPS) {
                    state.applySettings()
                }

                Text("Used while an AI agent is active or CPU load animates mascots. Lower values reduce CPU usage.")
                    .font(.caption)
                    .foregroundStyle(.secondary)
            }
        }
        .formStyle(.grouped)
        .padding()
    }

    // MARK: - Layout Tab

    private var layoutSettings: some View {
        let frames = state.layout.resolveFrames()
        let availableKinds = PanelKind.allCases.filter { !state.layout.enabledKinds.contains($0) }
        let atMax = state.layout.slots.count >= DashboardLayout.maxPanels

        return Form {
            Section("Preview (1920 × 480)") {
                LayoutPreviewBar(frames: frames)
            }

            Section("Presets") {
                HStack(spacing: 8) {
                    ForEach(LayoutPreset.allCases) { preset in
                        let isActive = state.layout.slots == preset.layout.slots
                        Button(preset.displayName) {
                            state.layout.slots = preset.layout.slots
                            state.applySettings()
                        }
                        .buttonStyle(.bordered)
                        .tint(isActive ? .accentColor : nil)
                        .controlSize(.small)
                    }
                }
            }

            Section("Panels (Left → Right)") {
                ForEach(Array(state.layout.slots.enumerated()), id: \.element.id) { index, slot in
                    slotRow(index: index, slot: slot)
                }

                if !availableKinds.isEmpty {
                    HStack {
                        Menu("Add Panel…") {
                            ForEach(availableKinds) { kind in
                                Button {
                                    addSlot(kind)
                                } label: {
                                    Text(kind.displayName)
                                }
                            }
                        }
                        .disabled(atMax)
                        .fixedSize()

                        if atMax {
                            Text("Maximum of \(DashboardLayout.maxPanels) panels reached")
                                .font(.caption)
                                .foregroundStyle(.secondary)
                        }
                    }
                }
            }

            Section("Mascots") {
                Toggle("Show Mascots (Pikachu & Bongo Cat)", isOn: $state.layout.showMascots)
                    .onChange(of: state.layout.showMascots) {
                        state.applySettings()
                    }
            }
        }
        .formStyle(.grouped)
        .padding(.horizontal)
        .padding(.bottom)
    }

    private func slotRow(index: Int, slot: PanelSlot) -> some View {
        let count = state.layout.slots.count
        let cannotRemove = count <= 1
        return HStack(spacing: 8) {
            Circle()
                .fill(swiftUIColor(for: slot.kind))
                .frame(width: 9, height: 9)

            Text(slot.kind.displayName)
                .frame(maxWidth: .infinity, alignment: .leading)

            Picker("Width", selection: widthBinding(for: index)) {
                ForEach(PanelWidth.allCases) { width in
                    Text(width.label).tag(width)
                }
            }
            .labelsHidden()
            .frame(width: 72)

            Button {
                moveSlot(from: index, to: index - 1)
            } label: {
                Image(systemName: "chevron.up")
            }
            .buttonStyle(.borderless)
            .disabled(index == 0)

            Button {
                moveSlot(from: index, to: index + 1)
            } label: {
                Image(systemName: "chevron.down")
            }
            .buttonStyle(.borderless)
            .disabled(index == count - 1)

            Button {
                removeSlot(at: index)
            } label: {
                Image(systemName: "minus.circle")
                    .foregroundStyle(cannotRemove ? SwiftUI.Color.secondary : SwiftUI.Color.red)
            }
            .buttonStyle(.borderless)
            .disabled(cannotRemove)
        }
    }

    private func widthBinding(for index: Int) -> Binding<PanelWidth> {
        Binding(
            get: {
                guard index < state.layout.slots.count else { return .compact }
                return state.layout.slots[index].width
            },
            set: { newWidth in
                guard index < state.layout.slots.count else { return }
                state.layout.slots[index].width = newWidth
                state.applySettings()
            }
        )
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
        state.layout.slots.remove(at: index)
        state.applySettings()
    }

    private func addSlot(_ kind: PanelKind) {
        guard state.layout.slots.count < DashboardLayout.maxPanels,
              !state.layout.enabledKinds.contains(kind)
        else { return }
        state.layout.slots.append(PanelSlot(kind: kind, width: kind.defaultWidth))
        state.applySettings()
    }

    // MARK: - Display Tab

    private var displaySettings: some View {
        Form {
            Section("Display Set") {
                Picker("Active Set", selection: $state.currentSet) {
                    ForEach(DisplaySet.allCases) { set in
                        Text(set.rawValue).tag(set)
                    }
                }
                .onChange(of: state.currentSet) {
                    state.applySettings()
                }
            }

            Section("Brightness") {
                HStack {
                    Slider(value: brightnessBinding, in: Preferences.brightnessBounds, step: 1) {
                        Text("Level")
                    }
                    Text("\(state.brightness)")
                        .monospacedDigit()
                        .frame(width: 24)
                }
                .onChange(of: state.brightness) {
                    state.applySettings()
                }
                Text("1 = original, 10 = maximum")
                    .font(.caption)
                    .foregroundStyle(.secondary)
            }

            Section("Rotation") {
                Toggle("Rotate 180°", isOn: $state.rotateDisplay)
                    .onChange(of: state.rotateDisplay) {
                        state.applySettings()
                    }
                Text("Enable if display appears upside down")
                    .font(.caption)
                    .foregroundStyle(.secondary)
            }

            Section("Image Quality") {
                Picker("JPEG Quality", selection: $state.jpegQuality) {
                    ForEach(Preferences.jpegQualityChoices) { choice in
                        Text(choice.label).tag(choice.quality)
                    }
                }
                .onChange(of: state.jpegQuality) {
                    state.applySettings()
                }
                Text("Lower quality shrinks USB frame size. Hardware-encoded on Apple Silicon.")
                    .font(.caption)
                    .foregroundStyle(.secondary)
            }

            // "Blanking" rather than "Night": the window is whatever the user sets,
            // and 10:00–12:00 is not a night.
            Section("Blanking") {
                Toggle("Blank the LCD on a schedule", isOn: $state.night.enabled)
                    .onChange(of: state.night.enabled) {
                        state.applySettings()
                    }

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

                Text(blankingExplanation)
                    .font(.caption)
                    .foregroundStyle(.secondary)
            }
        }
        .formStyle(.grouped)
        .padding()
    }

    // MARK: - About Tab

    private var aboutView: some View {
        VStack(spacing: 12) {
            Image(systemName: "display")
                .font(.system(size: 48))
                .foregroundStyle(.blue)

            Text("MacTR")
                .font(.title)
                .fontWeight(.semibold)

            Text("macOS driver for Thermalright Trofeo Vision 9.16 LCD")
                .font(.caption)
                .foregroundStyle(.secondary)
                .multilineTextAlignment(.center)

            Divider().frame(width: 200)

            VStack(spacing: 4) {
                Text("Built with Swift 6.3 + libusb")
                Text("Protocol: LY Bulk (thermalright-trcc-linux)")
            }
            .font(.caption)
            .foregroundStyle(.secondary)

            Spacer()
        }
        .padding()
    }

    // MARK: - Helpers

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

    private var brightnessBinding: Binding<Double> {
        Binding(
            get: { Double(state.brightness) },
            set: { state.brightness = Int($0) }
        )
    }

    // DatePicker speaks Date; the schedule stores minutes since midnight, because
    // a window like 18:30→09:00 has to be comparable without dragging a calendar
    // date into it. These bindings only convert — persisting is left to the
    // .onChange handlers on the pickers, the same way every other control in this
    // file does it.
    private var nightStart: Binding<Date> { nightTime(\.startMinute) }
    private var nightEnd: Binding<Date> { nightTime(\.endMinute) }

    /// Describes what the current setting actually does. Two equal times is the
    /// one combination that looks configured but has no effect, so it says so
    /// instead of leaving the user to wonder why the panel never goes dark.
    private var blankingExplanation: String {
        if state.night.enabled && state.night.startMinute == state.night.endMinute {
            return "Both times are the same, so the LCD is never blanked. "
                + "Move them apart, or switch this off."
        }
        return "While the LCD is dark the dashboard moves to a window on the Mac."
    }

    private func nightTime(_ minute: WritableKeyPath<NightSchedule, Int>) -> Binding<Date> {
        Binding(
            get: { state.night.time(atMinuteOf: minute) },
            set: { state.night[keyPath: minute] = NightSchedule.minuteOfDay(of: $0) }
        )
    }
}

private func swiftUIColor(for kind: PanelKind) -> SwiftUI.Color {
    let rgb = kind.accentRGB
    return SwiftUI.Color(red: rgb.r, green: rgb.g, blue: rgb.b)
}

/// Proportional 4:1 preview strip mirroring the exact pixel widths resolved by
/// `DashboardLayout.resolveFrames()`.
private struct LayoutPreviewBar: View {
    let frames: [PanelFrame]

    var body: some View {
        GeometryReader { geo in
            let scaleX = geo.size.width / CGFloat(Layout.width)
            let scaleY = geo.size.height / CGFloat(Layout.height)
            ZStack(alignment: .topLeading) {
                RoundedRectangle(cornerRadius: 6)
                    .fill(SwiftUI.Color(red: 10/255, green: 12/255, blue: 20/255))

                ForEach(frames, id: \.kind) { frame in
                    let accent = swiftUIColor(for: frame.kind)
                    ZStack(alignment: .top) {
                        RoundedRectangle(cornerRadius: 4)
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
        .frame(height: 86)
    }
}

/// Isolated Device tab so live connection/statistics updates never invalidate
/// the root Settings `TabView` or macOS toolbar.
private struct DeviceSettingsView: View {
    let state: AppState

    var body: some View {
        Form {
            Section("Connection") {
                LabeledContent("Status") {
                    HStack {
                        Circle()
                            .fill(state.isConnected ? .green : .red)
                            .frame(width: 8, height: 8)
                        Text(state.isConnected ? "Connected" : "Disconnected")
                    }
                }

                if let info = state.deviceInfo {
                    LabeledContent("Resolution", value: "\(info.width) × \(info.height)")
                    LabeledContent("PM / SUB / FBL", value: "\(info.pm) / \(info.sub) / \(info.fbl)")
                    LabeledContent("PID", value: String(format: "0x%04X", info.pid))
                }

                if !state.isConnected {
                    Button("Reconnect") {
                        state.connect()
                    }
                }
            }

            DeviceStatisticsSection(state: state)
        }
        .formStyle(.grouped)
        .padding()
    }
}

private struct DeviceStatisticsSection: View {
    let state: AppState

    var body: some View {
        Section("Statistics") {
            LabeledContent("Frames Sent", value: "\(state.frameCount)")
            LabeledContent("Last Frame", value: "\(state.lastFrameSize / 1024) KB")
        }
    }
}
