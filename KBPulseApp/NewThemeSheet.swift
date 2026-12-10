//
//  NewThemeSheet.swift
//  KBPulseApp
//
//  Sheet for creating a theme from a template.
//

import SwiftUI

struct NewThemeSheet: View {
    let onCreate: (String, ThemeTemplate) -> Void
    let onCancel: () -> Void

    @State private var name = ""
    @State private var template: ThemeTemplate = .fade
    @FocusState private var nameFocused: Bool

    private var trimmedName: String {
        name.trimmingCharacters(in: .whitespacesAndNewlines)
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 16) {
            VStack(alignment: .leading, spacing: 4) {
                Text("New Theme")
                    .font(.title2.bold())
                Text("Pick a starting point. You can edit every field after creating it.")
                    .font(.callout)
                    .foregroundStyle(.secondary)
            }

            TextField("Theme name", text: $name)
                .textFieldStyle(.roundedBorder)
                .focused($nameFocused)

            VStack(alignment: .leading, spacing: 8) {
                Text("Template")
                    .font(.headline)
                Picker("Template", selection: $template) {
                    ForEach(ThemeTemplate.allCases) { template in
                        Label(template.title, systemImage: template.systemImage)
                            .tag(template)
                    }
                }
                .pickerStyle(.radioGroup)
                .labelsHidden()
                Text(template.summary)
                    .font(.callout)
                    .foregroundStyle(.secondary)
            }

            VStack(alignment: .leading, spacing: 6) {
                Text("Preview")
                    .font(.caption)
                    .foregroundStyle(.secondary)
                if template == .reactive {
                    Label("Keystroke-driven", systemImage: "keyboard")
                        .frame(maxWidth: .infinity, minHeight: 64)
                        .background(.quaternary, in: RoundedRectangle(cornerRadius: 8))
                } else {
                    BrightnessCurveView(animations: template.theme(named: trimmedName).animations)
                        .frame(height: 64)
                }
            }

            HStack {
                Spacer()
                Button("Cancel", role: .cancel, action: onCancel)
                    .keyboardShortcut(.cancelAction)
                Button("Create") {
                    onCreate(trimmedName, template)
                }
                .keyboardShortcut(.defaultAction)
                .disabled(trimmedName.isEmpty)
            }
        }
        .padding(20)
        .frame(width: 440)
        .onAppear { nameFocused = true }
    }
}
