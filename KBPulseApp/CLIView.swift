//
//  CLIView.swift
//  KBPulseApp
//
//  Command line section of the General tab: bundled/installed kbpulse CLI
//  status and the install/reinstall action.
//

import SwiftUI

struct CLIView: View {
    @ObservedObject var state: AppState
    @State private var cliInstallMessage: String?

    var body: some View {
        Section("Command line") {
            LabeledContent("Bundled", value: CLISymlinkManager.bundledCLIPath.path)
                .font(.caption)
                .foregroundStyle(.secondary)
            LabeledContent("Installed", value: installedLabel)
                .font(.caption)
                .foregroundStyle(.secondary)
            if state.cliOnPath {
                Text("`kbpulse` is on PATH.")
                    .font(.footnote)
                    .foregroundStyle(.green)
                    .fixedSize(horizontal: false, vertical: true)
            } else {
                Text("`kbpulse` is not on PATH.")
                    .font(.footnote)
                    .foregroundStyle(.secondary)
                    .fixedSize(horizontal: false, vertical: true)
            }
            if let msg = cliInstallMessage {
                Text(msg)
                    .font(.footnote)
                    .foregroundStyle(msg.contains("Refused") ? .orange : .primary)
                    .fixedSize(horizontal: false, vertical: true)
                if msg.contains("already installed") || msg.contains("Installed") {
                    Button("Refresh PATH") {
                        state.refreshCLIStatus()
                    }
                    .kbGlassButtonStyle()
                }
            }
            Button(state.cliInstalledPath == nil ? "Install kbpulse to ~/.local/bin" : "Reinstall") {
                let result = CLISymlinkManager.installWithStatus()
                cliInstallMessage = result.message
                if result.isSuccess {
                    state.refreshCLIStatus()
                }
            }
            .kbGlassButtonStyle(prominent: true)
            if state.cliInstalledPath != nil && !state.cliOnPath {
                Text("To call `kbpulse` from a shell, add ~/.local/bin to PATH in your shell profile.")
                    .font(.footnote)
                    .foregroundStyle(.orange)
                    .fixedSize(horizontal: false, vertical: true)
            }
            Text("The CLI runs the same engine as the app. Use it for scripts, launchers, keyboard shortcuts.")
                .font(.footnote)
                .foregroundStyle(.secondary)
                .fixedSize(horizontal: false, vertical: true)
        }
    }

    private var installedLabel: String {
        guard let path = state.cliInstalledPath else { return "not installed" }
        return path.path.replacingOccurrences(of: NSHomeDirectory(), with: "~")
    }
}