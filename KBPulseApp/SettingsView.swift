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

    var body: some View {
        TabView {
            general
                .tabItem { Label("General", systemImage: "gearshape") }
            ThemesTab(state: state)
                .tabItem { Label("Themes", systemImage: "paintpalette") }
            ScrollView {
                HooksTab(state: state)
            }
            .tabItem { Label("Hooks", systemImage: "bolt") }
        }
        .frame(minWidth: 820, minHeight: 600)
    }

    private var general: some View {
        Form {
            Toggle("Animation engine", isOn: state.engineBinding)
            Toggle("Trackpad haptics", isOn: state.hapticsBinding)
            Text("Master switch. When off, no theme taps. Turn it on, then enable haptics per theme.")
                .font(.footnote)
                .foregroundStyle(.secondary)
                .fixedSize(horizontal: false, vertical: true)
            if state.hapticsEnabled {
                HStack {
                    Text("Haptics intensity")
                    Slider(value: state.hapticsIntensityBinding, in: 0...1.0, step: 0.05)
                    Text("\(Int((state.hapticsIntensity * 100).rounded()))%")
                        .monospacedDigit()
                        .frame(width: 38, alignment: .trailing)
                }
                Text("0% is a light tick. 100% is a firm click.")
                    .font(.footnote)
                    .foregroundStyle(.secondary)
                    .fixedSize(horizontal: false, vertical: true)
            }
            Picker("Theme", selection: state.themeBinding) {
                ForEach(state.themeCatalog.entries, id: \.name) { entry in
                    Text(entry.displayName).tag(entry.name)
                }
            }
            if let error = state.themeLoadError {
                Text(error)
                    .font(.footnote)
                    .foregroundStyle(.orange)
                    .fixedSize(horizontal: false, vertical: true)
            }
            Toggle("Launch at login", isOn: state.loginItemBinding)
            if let error = state.loginItemError {
                Text(error)
                    .font(.footnote)
                    .foregroundStyle(.orange)
                    .fixedSize(horizontal: false, vertical: true)
            }
            CLIView(state: state)
            Section("Display") {
                Picker("Icon display", selection: $state.iconDisplayMode) {
                    ForEach(AppState.IconDisplayMode.allCases) {
                        Text($0.description).tag($0)
                    }
                }
                .pickerStyle(.menu)
                Text("Choose how KBPulse appears. Changes take effect immediately.")
                    .font(.footnote)
                    .foregroundStyle(.secondary)
                    .fixedSize(horizontal: false, vertical: true)
                if state.iconDisplayMode == .none {
                    Text("“Neither” hides both icons. Relaunch KBPulse to reach Settings again.")
                        .font(.footnote)
                        .foregroundStyle(.orange)
                        .fixedSize(horizontal: false, vertical: true)
                }
            }
            Section("LED Effects") {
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
                    Text("Color changes need root: the app runs unprivileged, so use sudo kbpulse magsafe <mode>.")
                        .font(.footnote)
                        .foregroundStyle(.secondary)
                        .fixedSize(horizontal: false, vertical: true)
                } else {
                    Text("No controllable MagSafe LED on this Mac.")
                        .font(.footnote)
                        .foregroundStyle(.secondary)
                }
                if let ledStatus = state.ledStatus {
                    Text(ledStatus)
                        .font(.footnote)
                        .foregroundStyle(.secondary)
                        .fixedSize(horizontal: false, vertical: true)
                }
            }
            Section("Accessibility & Runtime") {
                HStack {
                    Label("Accessibility (key events)", systemImage: "accessibility")
                    Spacer()
                    if state.isAccessibilityGranted {
                        Image(systemName: "checkmark.circle.fill")
                            .foregroundStyle(.green)
                            .help("Permission granted — keyboard bumps are active")
                    } else {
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
                        KBGlassContainer(spacing: 8) {
                            HStack(spacing: 8) {
                                ForEach(state.activeAgents, id: \.self) { agent in
                                    Text(agent)
                                        .font(.caption)
                                        .padding(.horizontal, 8)
                                        .padding(.vertical, 3)
                                        .kbGlassCapsule()
                                        .foregroundStyle(.primary)
                                }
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
        .onAppear { state.refreshThemes() }
    }
}