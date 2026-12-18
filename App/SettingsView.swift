import SwiftUI

struct SettingsView: View {
    @Bindable var appState: AppState
    /// True when presented as a sheet from the pause menu.
    var embedded: Bool = false
    @Environment(\.dismiss) private var dismiss

    var body: some View {
        if embedded {
            NavigationStack { form }
        } else {
            MenuScreen(titleKey: "menu.settings") { form }
        }
    }

    private var form: some View {
        Form {
            Section {
                Picker("settings.steeringMode", selection: $appState.steeringMode) {
                    Label("settings.steeringWheel", systemImage: "steeringwheel")
                        .tag(SteeringMode.wheel)
                    Label("settings.steeringButtons", systemImage: "chevron.left.chevron.right")
                        .tag(SteeringMode.buttons)
                }
                .pickerStyle(.segmented)
                VStack(alignment: .leading, spacing: 8) {
                    Label("settings.wheelIndicator", systemImage: "steeringwheel")
                    Picker("settings.wheelIndicator",
                           selection: $appState.wheelIndicatorMode) {
                        Text("settings.wheelSimple").tag(WheelIndicatorMode.simple)
                        Text("settings.wheelReal").tag(WheelIndicatorMode.real)
                    }
                    .pickerStyle(.segmented)
                    .labelsHidden()
                }
            } header: {
                Text("settings.controls")
            } footer: {
                VStack(alignment: .leading, spacing: 4) {
                    Text(appState.steeringMode == .wheel
                         ? "settings.steeringWheelHint" : "settings.steeringButtonsHint")
                    Text("settings.wheelIndicatorHint")
                }
            }

            Section {
                Picker("settings.camera", selection: $appState.cameraMode) {
                    Label("settings.cameraFollow", systemImage: "scope")
                        .tag(CameraMode.follow)
                    Label("settings.cameraFit", systemImage: "arrow.up.left.and.arrow.down.right")
                        .tag(CameraMode.fit)
                }
                .pickerStyle(.segmented)
                Toggle(isOn: $appState.nearViewEnabled) {
                    Label("settings.nearView", systemImage: "magnifyingglass")
                }
                Toggle(isOn: $appState.nightModeEnabled) {
                    Label("settings.nightMode", systemImage: "moon.fill")
                }
                Toggle(isOn: $appState.reverseCameraEnabled) {
                    Label("settings.reverseCamera", systemImage: "video.fill")
                }
                Toggle(isOn: $appState.sideMirrorsEnabled) {
                    Label("settings.sideMirrors",
                          systemImage: "rectangle.split.2x1.fill")
                }
            } header: {
                Text("settings.camera")
            } footer: {
                VStack(alignment: .leading, spacing: 4) {
                    Text("settings.cameraHint")
                    Text("settings.nearViewHint")
                    Text("settings.nightModeHint")
                    Text("settings.reverseCameraHint")
                    Text("settings.sideMirrorsHint")
                }
            }

            Section("settings.feedback") {
                Toggle(isOn: $appState.hapticsEnabled) {
                    Label("settings.haptics", systemImage: "waveform.path")
                }
                VStack(alignment: .leading, spacing: 8) {
                    Label("settings.buttonHaptics", systemImage: "hand.tap.fill")
                    Picker("settings.buttonHaptics",
                           selection: $appState.buttonHapticsLevel) {
                        Text("settings.buttonHapticsOff").tag(ButtonHapticsLevel.off)
                        Text("settings.buttonHapticsLight").tag(ButtonHapticsLevel.light)
                        Text("settings.buttonHapticsMedium").tag(ButtonHapticsLevel.medium)
                        Text("settings.buttonHapticsStrong").tag(ButtonHapticsLevel.strong)
                    }
                    .pickerStyle(.segmented)
                    .labelsHidden()
                }
                Toggle(isOn: $appState.soundEnabled) {
                    Label("settings.sound", systemImage: "speaker.wave.2.fill")
                }
                Toggle(isOn: $appState.sensorsEnabled) {
                    Label("settings.sensors", systemImage: "dot.radiowaves.left.and.right")
                }
            }

            Section("settings.vehicle") {
                if embedded {
                    LabeledContent("menu.currentVehicle") {
                        Text(verbatim: "\(appState.vehicle.label) · \(appState.vehicle.ref)")
                    }
                } else {
                    Button {
                        Haptics.shared.buttonTap()
                        appState.path.append(.garage(.car))
                    } label: {
                        HStack {
                            Label("menu.currentVehicle", systemImage: "car.fill")
                            Spacer()
                            Text(verbatim: appState.vehicle.label)
                                .foregroundStyle(.secondary)
                            Image(systemName: "chevron.forward")
                                .font(.caption.weight(.semibold))
                                .foregroundStyle(.tertiary)
                        }
                        .contentShape(.rect)
                    }
                    .foregroundStyle(.primary)
                    Button {
                        Haptics.shared.buttonTap()
                        appState.path.append(.garage(.large))
                    } label: {
                        HStack {
                            Label("menu.largeMode", systemImage: "bus.fill")
                            Spacer()
                            Text(verbatim: appState.vehicle(for: .large).label)
                                .foregroundStyle(.secondary)
                            Image(systemName: "chevron.forward")
                                .font(.caption.weight(.semibold))
                                .foregroundStyle(.tertiary)
                        }
                        .contentShape(.rect)
                    }
                    .foregroundStyle(.primary)
                }
            }

            Section {
                Link(destination: URL(string: "https://github.com/jianhuagao/parking-simulator-ios")!) {
                    HStack {
                        Label("settings.github", systemImage: "chevron.left.forwardslash.chevron.right")
                        Spacer()
                        Text(verbatim: "jianhuagao/parking-simulator-ios")
                            .foregroundStyle(.secondary)
                            .lineLimit(1)
                    }
                    .contentShape(.rect)
                }
                .simultaneousGesture(TapGesture().onEnded {
                    Haptics.shared.buttonTap()
                })
                LabeledContent("settings.version") {
                    Text(verbatim: Bundle.main.infoDictionary?["CFBundleShortVersionString"]
                         as? String ?? "1.0")
                }
            } footer: {
                Text("settings.about")
            }
        }
        .scrollContentBackground(embedded ? .automatic : .hidden)
        .navigationTitle("menu.settings")
        .navigationBarTitleDisplayMode(.inline)
        .toolbar {
            if embedded {
                ToolbarItem(placement: .confirmationAction) {
                    Button("common.done") {
                        Haptics.shared.buttonTap()
                        dismiss()
                    }
                }
            }
        }
        .onChange(of: appState.hapticsEnabled) { _, enabled in
            Haptics.shared.enabled = enabled
            if enabled { Haptics.shared.uiTap() }
        }
        .onChange(of: appState.buttonHapticsLevel) { _, level in
            // AppState's didSet already synced the level; preview it.
            if level != .off { Haptics.shared.buttonTap() }
        }
        .onChange(of: appState.soundEnabled) { _, enabled in
            SoundEngine.shared.setEnabled(enabled)
            Haptics.shared.buttonTap()
        }
        .onChange(of: appState.sensorsEnabled) { _, _ in
            Haptics.shared.buttonTap()
        }
        .onChange(of: appState.steeringMode) { _, _ in
            Haptics.shared.buttonTap()
        }
        .onChange(of: appState.cameraMode) { _, _ in
            Haptics.shared.buttonTap()
        }
        .onChange(of: appState.wheelIndicatorMode) { _, _ in
            Haptics.shared.buttonTap()
        }
        .onChange(of: appState.nearViewEnabled) { _, _ in
            Haptics.shared.buttonTap()
        }
        .onChange(of: appState.nightModeEnabled) { _, _ in
            Haptics.shared.buttonTap()
        }
        .onChange(of: appState.reverseCameraEnabled) { _, _ in
            Haptics.shared.buttonTap()
        }
        .onChange(of: appState.sideMirrorsEnabled) { _, _ in
            Haptics.shared.buttonTap()
        }
    }
}
