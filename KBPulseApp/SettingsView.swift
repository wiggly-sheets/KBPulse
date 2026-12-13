//
//  SettingsView.swift
//  KBPulseApp
//
//  Settings window: General tab of the TabView (engine, theme picker,
//  login item, display mode, accessibility and runtime status). CLIView,
//  HooksTab and HookEditor live in their own files.
//

import SwiftUI

struct SettingsView: View {
    @ObservedObject var state: AppState
    @State private var showNeitherConfirmation = false

    var body: some View {
        TabView {
            general
                .tabItem { Label("General", systemImage: "gearshape") }
            ThemesTab(state: state)
                .tabItem { Label("Themes", systemImage: "paintpalette") }
            HooksTab(state: state)
                .tabItem { Label("Hooks", systemImage: "bolt") }
        }
        .noInitialFocus()
    }

    private var general: some View {
        Form {
            Section {
                Toggle("Animation engine", isOn: state.engineBinding)
                Toggle("Trackpad haptics", isOn: state.hapticsBinding)
                    .controlSize(.mini)
                if state.hapticsEnabled {
                    HStack {
                        Text("Haptics intensity")
                        Slider(value: state.hapticsIntensityBinding, in: 0...1.0, step: 0.05)
                        Text("\(Int((state.hapticsIntensity * 100).rounded()))%")
                            .monospacedDigit()
                            .frame(width: 38, alignment: .trailing)
                    }
                }
            } footer: {
                Text("Master switch. When off, no theme taps. Turn it on, then enable haptics per theme.")
                if state.hapticsEnabled {
                    Text("0% is a light tick. 100% is a firm click.")
                }
            }
            Section {
                Picker("Active theme", selection: state.themeBinding) {
                    ForEach(state.themeCatalog.entries, id: \.name) { entry in
                        Text(entry.displayName).tag(entry.name)
                    }
                }
                if let error = state.themeLoadError {
                    Label(error, systemImage: "exclamationmark.triangle.fill")
                        .font(.footnote)
                        .foregroundStyle(.red)
                        .fixedSize(horizontal: false, vertical: true)
                }
                Toggle("Launch at login", isOn: state.loginItemBinding)
                    .controlSize(.mini)
                if let error = state.loginItemError {
                    Label(error, systemImage: "exclamationmark.triangle.fill")
                        .font(.footnote)
                        .foregroundStyle(.red)
                        .fixedSize(horizontal: false, vertical: true)
                }
            }
            CLIView(state: state)
            Section {
                Picker("Show icon in", selection: Binding(
                    get: { state.iconDisplayMode },
                    set: { newMode in
                        if newMode == .none {
                            showNeitherConfirmation = true
                        } else {
                            state.iconDisplayMode = newMode
                        }
                    })) {
                    ForEach(AppState.IconDisplayMode.allCases) {
                        Text($0.description).tag($0)
                    }
                }
                .pickerStyle(.menu)
                .alert("Hide both icons?", isPresented: $showNeitherConfirmation) {
                    Button("Hide Both Icons") { state.iconDisplayMode = .none }
                    Button("Cancel", role: .cancel) {}
                } message: {
                    Text("KBPulse will have no Dock or menu bar icon. Relaunch KBPulse from Finder and Settings opens automatically.")
                }
            } header: {
                Text("Display")
            } footer: {
                Text("Choose how KBPulse appears. Changes take effect immediately.")
                if state.iconDisplayMode == .none {
                    Label("“Neither” hides both icons. Relaunch KBPulse and Settings opens automatically.",
                          systemImage: "exclamationmark.triangle.fill")
                        .foregroundStyle(.orange)
                }
            }
            Section {
                HStack {
                    Label("Caps Lock LED", systemImage: "light.max")
                    Spacer()
                    Button("Blink") { state.blinkCapsLock() }
                        .disabled(state.capsBlinkInFlight)
                }
                if !state.magSafeSupportResolved {
                    Text("Checking MagSafe LED…")
                        .font(.footnote)
                        .foregroundStyle(.secondary)
                } else if state.magSafeSupported {
                    Picker("MagSafe LED", selection: state.magSafeBinding) {
                        ForEach(MagSafeLEDMode.allCases) {
                            Text($0.displayName).tag($0)
                        }
                    }
                    .pickerStyle(.menu)
                } else {
                    Text("No controllable MagSafe LED on this Mac.")
                        .font(.footnote)
                        .foregroundStyle(.secondary)
                }
            } header: {
                Text("LED Effects")
            } footer: {
                if state.magSafeSupportResolved && state.magSafeSupported {
                    Text("Color changes need root: the app runs unprivileged, so use sudo kbpulse magsafe <mode>.")
                }
                if let ledStatus = state.ledStatus {
                    Text(ledStatus)
                }
            }
            Section("Accessibility & Runtime") {
                HStack {
                    Label("Accessibility (key events)", systemImage: "accessibility")
                    Spacer()
                    if state.isAccessibilityGranted {
                        Text("Granted")
                            .font(.footnote)
                            .foregroundStyle(.secondary)
                        Image(systemName: "checkmark.circle.fill")
                            .foregroundStyle(.green)
                            .help("Permission granted — keyboard bumps are active")
                    } else {
                        Text("Required")
                            .font(.footnote)
                            .foregroundStyle(.red)
                        Image(systemName: "xmark.circle.fill")
                            .foregroundStyle(.red)
                            .help("Permission required for typing-reactive mode")
                        Button("Open Privacy Settings…") {
                            state.openAccessibilitySettings()
                        }
                    }
                }
                HStack {
                    Label("Active agents", systemImage: "terminal")
                    Spacer()
                    if !state.activeAgents.isEmpty {
                        HStack(spacing: 8) {
                            ForEach(state.activeAgents, id: \.self) { agent in
                                Text(agent)
                                    .font(.caption)
                                    .padding(.horizontal, 8)
                                    .padding(.vertical, 3)
                                    .background(.quaternary, in: Capsule())
                            }
                        }
                    } else if state.agentScanAvailable {
                        Image(systemName: "ellipsis.circle")
                            .foregroundStyle(.secondary)
                            .help("No agents detected")
                    } else {
                        Image(systemName: "questionmark.circle")
                            .foregroundStyle(.secondary)
                            .help("Process scan unavailable")
                    }
                }
            }
        }
        .formStyle(.grouped)
        .fitsContent()
        .onAppear { state.refreshThemes() }
    }
}