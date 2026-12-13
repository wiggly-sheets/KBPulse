//
//  HookEditor.swift
//  KBPulseApp
//
//  Sheet editor for one hook. Type names, effects, trigger label and help
//  all come from HookStore.hookSpecs; saving runs HookStore's per-spec
//  validation through the session callback.
//

import SwiftUI

struct HookEditor: View {
    @Environment(\.dismiss) private var dismiss
    @State private var draft: Hook
    @State private var error: String?
    @State private var saved = false
    let themeEntries: [ThemeCatalog.Entry]
    let canDelete: Bool
    let onSave: (Hook) -> String?
    let onDelete: () -> String?

    init(
        hook: Hook,
        themeEntries: [ThemeCatalog.Entry],
        canDelete: Bool,
        onSave: @escaping (Hook) -> String?,
        onDelete: @escaping () -> String?
    ) {
        _draft = State(initialValue: hook)
        self.themeEntries = themeEntries
        self.canDelete = canDelete
        self.onSave = onSave
        self.onDelete = onDelete
    }

    private var spec: HookSpec? { HookStore.spec(for: draft.hookType) }

    /// Theme is executed only for breathing/activate (HookStore schema;
    /// flash/pulse/hold/fade ignore hook.theme). Show the picker only
    /// where the value takes effect.
    private var usesTheme: Bool {
        let action = actionSelection.wrappedValue
        return action == .breathing || action == .activate
    }

    var body: some View {
        Form {
            Section {
                Picker("Event", selection: $draft.hookType) {
                    ForEach(HookStore.hookSpecs, id: \.type) { spec in
                        Text(spec.displayName).tag(spec.type)
                    }
                }
                .onChange(of: draft.hookType) { _, _ in
                    let allowed = spec?.actions ?? []
                    if !allowed.map(\.rawValue).contains(draft.action) {
                        draft.action = allowed.first?.rawValue ?? draft.action
                    }
                }
                TextField(spec?.triggerLabel ?? "Trigger", text: $draft.trigger)
                    .lineLimit(nil)
            } footer: {
                if let help = spec?.triggerHelp {
                    Text(help)
                }
            }
            Picker("Effect", selection: actionSelection) {
                ForEach(spec?.actions ?? [], id: \.self) { action in
                    Text(HookStore.actionDisplayName(action.rawValue)).tag(action)
                }
            }
            if usesTheme {
                Picker("Theme", selection: $draft.theme) {
                    Text("None").tag("")
                    ForEach(themeEntries, id: \.name) { entry in
                        Text(entry.displayName).tag(entry.name)
                    }
                }
            }
            if spec?.isAgent != true {
                Stepper(value: cooldown, in: 0...3600, step: 1) {
                    Text("Cooldown: \(cooldownLabel(min(max(draft.cooldown ?? 0, 0), 3600)))")
                        .fixedSize(horizontal: false, vertical: true)
                }
            }
            Toggle("Enabled", isOn: $draft.enabled)
            .controlSize(.mini)
            if let error {
                Label(error, systemImage: "exclamationmark.triangle.fill")
                    .font(.footnote)
                    .foregroundStyle(.red)
                    .fixedSize(horizontal: false, vertical: true)
            }
            Section {
                HStack {
                    if canDelete {
                        Button("Delete", role: .destructive) {
                            if let message = onDelete() {
                                error = message
                            } else {
                                dismiss()
                            }
                        }
                    }
                    Spacer()
                    Button("Cancel") { dismiss() }
                    .keyboardShortcut(.cancelAction)
                    Button("Save") {
                        guard !saved else { return }
                        // Trigger rules are type-specific: wake, screen lock,
                        // file download and several others legitimately use an
                        // empty trigger. `onSave` runs the full validator.
                        // Actions that ignore the theme must not persist a
                        // stale one (e.g. opened from a file with flash +
                        // theme set); the session persists this copy as-is.
                        var hookToSave = draft
                        if !usesTheme { hookToSave.theme = "" }
                        if let message = onSave(hookToSave) {
                            error = message
                        } else {
                            saved = true
                            dismiss()
                        }
                    }
                    .keyboardShortcut(.defaultAction)
                    .buttonStyle(.borderedProminent)
                }
            }
        }
        .formStyle(.grouped)
        .fitsContent()
        .noInitialFocus()
        .frame(width: 520)
    }

    /// Hook.action stays a plain String for hooks.json; the picker binds
    /// the typed HookAction, falling back to the spec's first action.
    private var actionSelection: Binding<HookAction> {
        Binding(
            get: { HookAction(rawValue: draft.action) ?? spec?.actions.first ?? .flash },
            set: { draft.action = $0.rawValue }
        )
    }

    /// Zero in the UI means "no cooldown" in the file.
    private var cooldown: Binding<Double> {
        Binding(
            get: { draft.cooldown ?? 0 },
            set: { draft.cooldown = $0 > 0 ? $0 : nil }
        )
    }
}