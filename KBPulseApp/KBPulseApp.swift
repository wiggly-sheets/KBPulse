//
//  KBPulseApp.swift
//  KBPulseApp
//
//  Main application entry point with MenuBarExtra and Settings window.
//

import SwiftUI

final class AppDelegate: NSObject, NSApplicationDelegate {
    func applicationShouldTerminateAfterLastWindowClosed(_ sender: NSApplication) -> Bool {
        false
    }
}

@main
struct KBPulseApp: App {
    // MARK: - App lifecycle

    @NSApplicationDelegateAdaptor(AppDelegate.self) private var appDelegate

    @StateObject private var state = AppState()

    var body: some Scene {
        // A single settings window. `openWindow(id:)` from the menu bar
        // requires a stable scene id; the previous `openSettings` environment
        // only works with a `Settings` scene.
        Window("KBPulse Settings", id: "settings") {
            SettingsView(state: state)
                .frame(minWidth: 820, minHeight: 600)
        }
        .windowStyle(.hiddenTitleBar)
        .defaultSize(width: 860, height: 640)

        // MenuBarExtra labels do not re-render from observed state, so the
        // status item is inserted or removed through this binding instead.
        MenuBarExtra(isInserted: Binding(
            get: { state.iconDisplayMode.showsMenuBar },
            set: { _ in } // The mode is the source of truth; ignore system-side removal.
        )) {
            MenuContent(state: state)
        } label: {
            Image(systemName: "light.max")
        }
        .menuBarExtraStyle(.menu)
    }
}

// MARK: - MenuContent

struct MenuContent: View {
    @ObservedObject var state: AppState
    @Environment(\.openWindow) private var openWindow

    var body: some View {
        Toggle("Animation engine", isOn: state.engineBinding)
        Picker("Themes", selection: state.themeBinding) {
            ForEach(state.themes, id: \.self) { Text($0).tag($0) }
        }
        .pickerStyle(.inline)
        Toggle("Launch at login", isOn: state.loginItemBinding)
        Divider()
        Button("Settings…") {
            openWindow(id: "settings")
            NSApp.activate(ignoringOtherApps: true)
        }
        Button("Quit KBPulse") {
            NSApp.terminate(nil)
        }
        .keyboardShortcut("q")
    }
}