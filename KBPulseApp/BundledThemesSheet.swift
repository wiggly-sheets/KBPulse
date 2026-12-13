//
//  BundledThemesSheet.swift
//  KBPulseApp
//
//  Sheet listing bundled themes to install as editable copies.
//

import SwiftUI

struct BundledThemesSheet: View {
    @ObservedObject var session: ThemeEditorSession
    @Environment(\.dismiss) private var dismiss

    var body: some View {
        VStack(spacing: 0) {
            HStack(alignment: .top) {
                VStack(alignment: .leading, spacing: 4) {
                    Text("Bundled Themes").font(.title2.weight(.semibold))
                    Text("Add an editable copy. Existing themes are never overwritten.")
                        .font(.caption)
                        .foregroundStyle(.secondary)
                }
                Spacer()
                Button("Done") { dismiss() }
                    .keyboardShortcut(.defaultAction)
            }
            .padding(20)
            Divider()
            List {
                Section("Standard") {
                    ForEach(BundledThemes.all.filter { $0.kind == .standard }) { bundled in
                        row(bundled)
                    }
                }
                Section("Reactive") {
                    ForEach(BundledThemes.all.filter { $0.kind == .reactive }) { bundled in
                        row(bundled)
                    }
                }
            }
            .listStyle(.inset)
        }
        .frame(minWidth: 560, idealWidth: 620, maxWidth: 720, minHeight: 360, idealHeight: 540)
        .noInitialFocus()
    }

    private func row(_ bundled: BundledTheme) -> some View {
        let installed = session.themes.contains { $0.lowercased() == bundled.theme.name.lowercased() }
        return HStack(alignment: .top, spacing: 12) {
            Image(systemName: bundled.kind == .reactive ? "keyboard" : "waveform.path.ecg")
                .foregroundStyle(.secondary)
                .frame(width: 18)
            VStack(alignment: .leading, spacing: 5) {
                HStack(spacing: 8) {
                    Text(bundled.theme.name).font(.headline)
                    Text(bundled.kind == .reactive ? "Reactive" : "Loop")
                        .font(.caption)
                        .foregroundStyle(.secondary)
                }
                Text(bundled.summary)
                    .font(.caption)
                    .foregroundStyle(.secondary)
                    .fixedSize(horizontal: false, vertical: true)
                if !bundled.theme.animations.isEmpty {
                    BrightnessCurveView(animations: bundled.theme.animations)
                        .frame(height: 32)
                }
            }
            Spacer(minLength: 8)
            if installed {
                Label("Installed", systemImage: "checkmark")
                    .font(.caption)
                    .foregroundStyle(.secondary)
            } else {
                Button("Add") { session.installBundled(bundled) }
            }
        }
        .padding(.vertical, 4)
    }
}
