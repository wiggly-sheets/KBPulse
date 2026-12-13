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

    // With both icons hidden there is no menu to reopen Settings from, so a
    // fresh launch (or clicking the app in Finder while it runs) presents
    // Settings directly instead of stranding an invisible app.
    func applicationDidFinishLaunching(_ notification: Notification) {
        if UserDefaults.standard.string(forKey: "iconDisplayMode") == "none" {
            showSettings()
        }
    }

    func applicationShouldHandleReopen(_ sender: NSApplication, hasVisibleWindows flag: Bool) -> Bool {
        if UserDefaults.standard.string(forKey: "iconDisplayMode") == "none" {
            showSettings()
        }
        return true
    }

    private func showSettings() {
        DispatchQueue.main.async {
            NSApp.activate(ignoringOtherApps: true)
            NSApp.sendAction(Selector("showSettingsWindow:"), to: nil, from: nil)
        }
    }
}

@main
struct KBPulseApp: App {
    // MARK: - App lifecycle

    @NSApplicationDelegateAdaptor(AppDelegate.self) private var appDelegate

    @StateObject private var state = AppState()

    var body: some Scene {
        Settings {
            SettingsView(state: state)
        }
        .windowResizability(.contentSize)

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
    @Environment(\.openSettings) private var openSettings

    var body: some View {
        Toggle("Animation engine", isOn: state.engineBinding)
        Picker("Themes", selection: state.themeBinding) {
            ForEach(state.themes, id: \.self) { Text($0).tag($0) }
        }
        .pickerStyle(.inline)
        Toggle("Launch at login", isOn: state.loginItemBinding)
        Divider()
        Button("Settings…") {
            openSettings()
            NSApp.activate(ignoringOtherApps: true)
        }
        .keyboardShortcut(",", modifiers: .command)
        Button("Quit KBPulse") {
            NSApp.terminate(nil)
        }
        .keyboardShortcut("q")
    }
}