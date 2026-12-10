//
//  HooksTab.swift
//  KBPulseApp
//
//  Hooks tab of the Settings window: category-grouped hook rows, drag
//  reorder, and the editor sheet. All list/editor state lives in
//  HooksEditorSession; this view only renders it and forwards actions.
//

import SwiftUI
import UniformTypeIdentifiers

/// Formats a cooldown for display without trapping on extreme values.
/// Shared with HookEditor, which uses the same label in its stepper.
func cooldownLabel(_ value: Double) -> String {
    String(format: "%.1f s", value)
}

/// Formats time since last fire for display.
func timeSince(_ date: Date) -> String {
    let diff = -date.timeIntervalSinceNow
    if diff < 60 {
        return "\(Int(diff)) s ago"
    } else if diff < 3600 {
        let minutes = Int(diff / 60)
        return "\(minutes) m ago"
    } else {
        let hours = Int(diff / 3600)
        return "\(hours) h ago"
    }
}

/// Section icon and tint per category. The category itself (raw value,
/// case order) comes from HookStore's HookCategory; specs carry no icon.
extension HookCategory {
    var systemImage: String {
        switch self {
        case .agent: return "terminal.fill"
        case .system: return "gearshape.fill"
        case .media: return "music.note"
        }
    }

    var color: Color {
        switch self {
        case .agent: return .blue
        case .system: return .purple
        case .media: return .orange
        }
    }
}

struct HooksTab: View {
    @ObservedObject var state: AppState
    @StateObject private var session: HooksEditorSession

    init(state: AppState) {
        self.state = state
        _session = StateObject(wrappedValue: HooksEditorSession(
            themes: { [weak state] in state?.themes ?? [] }
        ))
    }

    var body: some View {
        Form {
            Section("Hooks") {
                HStack {
                    Spacer()
                    Button("Rescan Agents") {
                        state.updateAgentDetection()
                    }
                    .kbGlassButtonStyle()
                }
                if session.hooks.isEmpty && !session.loadFailed {
                    Text("No hooks configured. Add one below; the file is created if needed.")
                        .font(.footnote)
                        .foregroundStyle(.secondary)
                        .fixedSize(horizontal: false, vertical: true)
                }
                ForEach(HookCategory.allCases, id: \.self) { category in
                    let categoryHooks = session.hooksForCategory(category)
                    if !categoryHooks.isEmpty {
                        Section {
                            ForEach(categoryHooks, id: \.0) { globalIndex, hook in
                                row(globalIndex: globalIndex, hook: hook)
                                    .onDrag {
                                        NSItemProvider(object: "\(globalIndex)" as NSString)
                                    }
                                    .onDrop(of: [.text], isTargeted: nil) { providers in
                                        session.handleDrop(from: providers, toIndex: globalIndex)
                                    }
                            }
                        } header: {
                            Label(category.rawValue, systemImage: category.systemImage)
                                .foregroundStyle(category.color)
                                .font(.subheadline.weight(.medium))
                        }
                    }
                }
                // A failed load leaves hooks empty; keep Reload visible so a
                // corrupt hooks.json can still be recovered from the UI.
                if !session.hooks.isEmpty || session.loadFailed {
                    Button("Reload") { session.load() }
                        .buttonStyle(.plain)
                }
            }
            if let error = session.error {
                Text(error)
                    .font(.footnote)
                    .foregroundStyle(.red)
                    .fixedSize(horizontal: false, vertical: true)
            }
            Section {
                Button("Add hook") { session.add() }
                    .disabled(session.loadFailed)
                    .kbGlassButtonStyle(prominent: true)
                Text("Default hooks are created automatically on first launch. The file lives at ~/Library/Application Support/KBPulse/hooks.json and the runtime reads it fresh.")
                    .font(.footnote)
                    .foregroundStyle(.secondary)
                    .fixedSize(horizontal: false, vertical: true)
            }
        }
        .formStyle(.grouped)
        .onAppear {
            state.refreshThemes()
            session.load()
        }
        .sheet(isPresented: Binding(
            get: { session.target.isPresented },
            set: { presented in
                if !presented { session.finishEditing() }
            }
        ), onDismiss: { session.finishEditing() }) {
            if let draft = session.target.draft {
                HookEditor(
                    hook: draft,
                    themeEntries: state.themeCatalog.entries,
                    canDelete: session.canDelete,
                    onSave: session.saveDraft,
                    onDelete: session.deleteDraft
                )
            }
        }
    }

    // MARK: - Rows

    private func row(globalIndex: Int, hook: Hook) -> some View {
        let spec = HookStore.spec(for: hook.hookType)
        let displayName = spec?.displayName ?? hook.hookType
        return HStack(spacing: 12) {
            Image(systemName: "line.3.horizontal")
                .foregroundStyle(.secondary)
                .help("Drag to reorder")
                .accessibilityLabel("Reorder hook")
            Toggle("", isOn: session.enabledBinding(globalIndex))
                .labelsHidden()
                .disabled(session.loadFailed)
                .accessibilityLabel("Enable \(displayName) hook")
            VStack(alignment: .leading, spacing: 3) {
                Text(displayName)
                    .font(.subheadline)
                    .fixedSize(horizontal: false, vertical: true)
                Text(hook.trigger.isEmpty ? "any" : hook.trigger)
                    .font(.caption)
                    .foregroundStyle(.secondary)
                    .fixedSize(horizontal: false, vertical: true)
            }
            Spacer()
            Text(HookStore.actionDisplayName(hook.action))
                .font(.subheadline)
                .fixedSize(horizontal: false, vertical: true)
            Text(hook.theme.isEmpty ? "none" : hook.theme)
                .font(.subheadline)
                .foregroundStyle(.secondary)
                .fixedSize(horizontal: false, vertical: true)
            if spec?.isAgent != true,
               let cooldown = hook.cooldown, cooldown > 0 {
                Text(cooldownLabel(cooldown))
                    .font(.caption)
                    .foregroundStyle(.secondary)
                    .fixedSize(horizontal: false, vertical: true)
            }
            if let d = session.diagnostics(for: hook) {
                if let lastFired = d.lastFired {
                    Text(timeSince(lastFired))
                        .font(.caption)
                        .foregroundStyle(.secondary)
                        .fixedSize(horizontal: false, vertical: true)
                } else {
                    Text("never")
                        .font(.caption)
                        .foregroundStyle(.secondary)
                }
                if d.skipped > 0 {
                    Text("skipped \(d.skipped)×")
                        .font(.caption)
                        .foregroundStyle(.secondary)
                        .fixedSize(horizontal: false, vertical: true)
                }
            }
            Button("Edit") { session.edit(globalIndex) }
                .disabled(session.loadFailed)
        }
        .padding(.vertical, 4)
    }
}