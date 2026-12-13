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
    @State private var cliInstallResult: CLIInstallResult?

    var body: some View {
        Section {
            LabeledContent("Bundled", value: CLISymlinkManager.bundledCLIPath.path)
                .font(.caption)
                .foregroundStyle(.secondary)
            LabeledContent("Installed", value: installedLabel)
                .font(.caption)
                .foregroundStyle(.secondary)
            if state.cliOnPath {
                Label("`kbpulse` is on PATH.", systemImage: "checkmark.circle.fill")
                    .font(.footnote)
                    .foregroundStyle(.green)
                    .fixedSize(horizontal: false, vertical: true)
            } else {
                Text("`kbpulse` is not on PATH.")
                    .font(.footnote)
                    .foregroundStyle(.secondary)
                    .fixedSize(horizontal: false, vertical: true)
            }
            if let result = cliInstallResult, let msg = result.message {
                if result.isSuccess {
                    Label(msg, systemImage: "checkmark.circle.fill")
                        .font(.footnote)
                        .foregroundStyle(.green)
                        .fixedSize(horizontal: false, vertical: true)
                } else if case .protectedFile = result {
                    Label(msg, systemImage: "exclamationmark.triangle.fill")
                        .font(.footnote)
                        .foregroundStyle(.orange)
                        .fixedSize(horizontal: false, vertical: true)
                } else {
                    Label(msg, systemImage: "exclamationmark.triangle.fill")
                        .font(.footnote)
                        .foregroundStyle(.red)
                        .fixedSize(horizontal: false, vertical: true)
                }
                if result.isSuccess {
                    Button("Refresh PATH") {
                        state.refreshCLIStatus()
                    }
                    .buttonStyle(.bordered)
                }
            }
            Button(state.cliInstalledPath == nil ? "Install kbpulse to ~/.local/bin" : "Reinstall") {
                cliInstallResult = CLISymlinkManager.installWithStatus()
                if cliInstallResult?.isSuccess == true {
                    state.refreshCLIStatus()
                }
            }
            .buttonStyle(.borderedProminent)
            if state.cliInstalledPath != nil && !state.cliOnPath {
                Label("To call `kbpulse` from a shell, add ~/.local/bin to PATH in your shell profile.",
                      systemImage: "exclamationmark.triangle.fill")
                    .font(.footnote)
                    .foregroundStyle(.orange)
                    .fixedSize(horizontal: false, vertical: true)
            }
        } header: {
            Text("Command line")
        } footer: {
            Text("The CLI runs the same engine as the app. Use it for scripts, launchers, keyboard shortcuts.")
        }
    }

    private var installedLabel: String {
        guard let path = state.cliInstalledPath else { return "not installed" }
        return path.path.replacingOccurrences(of: NSHomeDirectory(), with: "~")
    }
}