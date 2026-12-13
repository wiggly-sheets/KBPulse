//
//  HooksEditorSession.swift
//  KBPulseApp
//
//  Owns the hooks list, drag reorder/drop handling, enabled toggles and the
//  editor target for the Hooks tab. The view renders session state and asks
//  the session to act, mirroring ThemeEditorSession. Persistence stays
//  index-based, but a creating draft lives outside `hooks` until it saves;
//  an editing target carries its index plus the original it started from.
//

import Combine
import Foundation
import SwiftUI
import UniformTypeIdentifiers

final class HooksEditorSession: ObservableObject {
    /// Which hook the editor sheet is showing, if any.
    enum EditorTarget {
        case none
        case creating(Hook)
        case editing(index: Int, draft: Hook, original: Hook)

        var draft: Hook? {
            switch self {
            case .none:
                return nil
            case .creating(let draft), .editing(index: _, draft: let draft, original: _):
                return draft
            }
        }

        var isPresented: Bool {
            switch self {
            case .none:
                return false
            case .creating, .editing:
                return true
            }
        }
    }

    @Published private(set) var hooks: [Hook] = []
    @Published private(set) var error: String?
    @Published private(set) var loadFailed = false
    @Published private(set) var target: EditorTarget = .none

    private let themesProvider: () -> [String]
    /// File contents captured at load (nil when hooks.json did not exist).
    /// persist refuses to overwrite when the file no longer matches.
    private var fileSnapshot: Data?
    private var hasFileSnapshot = false

    init(themes: @escaping () -> [String] = { [] }) {
        self.themesProvider = themes
    }

    /// True only for a hook already on disk: a pending add has no Delete.
    var canDelete: Bool {
        if case .editing = target { return true }
        return false
    }

    /// Rows of one category, in list order, with global indices for persist.
    func hooksForCategory(_ category: HookCategory) -> [(Int, Hook)] {
        hooks.enumerated().filter { _, hook in
            (HookStore.spec(for: hook.hookType)?.category ?? .system) == category
        }
    }

    /// Merged diagnostics for display. Both runtimes already drop
    /// {lastFired: nil, skipped: 0} entries; the merged result is filtered
    /// again so a nil/0 entry never reaches the row.
    func diagnostics(for hook: Hook) -> HookDiagnostics? {
        let sys = SystemEventRuntime.diagnostics(for: hook)
        let agent = AgentHookRuntime.diagnostics(for: hook)
        let merged = HookDispatcher.mergedDiagnostics(
            sys.map { [hook: $0] } ?? [:],
            agent.map { [hook: $0] } ?? [:]
        )[hook]
        guard let merged, merged.lastFired != nil || merged.skipped > 0 else {
            return nil
        }
        return merged
    }

    // MARK: - Drop handling

    func handleDrop(from providers: [NSItemProvider], toIndex: Int) -> Bool {
        guard let provider = providers.first else { return false }
        // `loadItem` is asynchronous in practice; the synchronous return is
        // often nil. Load the payload in a completion handler and move the
        // row on the main thread once it arrives. NSString providers may hand
        // back a String or Data, so accept both.
        provider.loadItem(forTypeIdentifier: UTType.text.identifier, options: nil) { [weak self] item, _ in
            let text: String?
            switch item {
            case let string as String:
                text = string
            case let data as Data:
                text = String(data: data, encoding: .utf8)
            default:
                text = nil
            }
            guard let text, let fromIndex = Int(text) else { return }
            DispatchQueue.main.async { [weak self] in
                self?.moveHook(from: fromIndex, to: toIndex)
            }
        }
        return true
    }

    func moveHook(from fromIndex: Int, to toIndex: Int) {
        guard fromIndex != toIndex,
              hooks.indices.contains(fromIndex),
              hooks.indices.contains(toIndex) else { return }
        var updated = hooks
        let hook = updated.remove(at: fromIndex)
        let at = toIndex > fromIndex ? toIndex - 1 : toIndex
        updated.insert(hook, at: at)
        if let msg = persist(updated) {
            error = msg
        }
    }

    func enabledBinding(_ globalIndex: Int) -> Binding<Bool> {
        Binding(
            get: { self.hooks.indices.contains(globalIndex) ? self.hooks[globalIndex].enabled : false },
            set: { [weak self] enabled in
                guard let self, self.hooks.indices.contains(globalIndex) else { return }
                var updated = self.hooks
                updated[globalIndex].enabled = enabled
                _ = self.persist(updated)
            }
        )
    }

    // MARK: - Actions

    func load(preserveError: Bool = false) {
        let url = HookStore.fileURL
        guard FileManager.default.fileExists(atPath: url.path) else {
            hooks = []
            if !preserveError { error = nil }
            loadFailed = false
            fileSnapshot = nil
            hasFileSnapshot = true
            return
        }
        // Read once, decode from that Data, and snapshot that same Data.
        // A second read for the snapshot could capture an external edit
        // made after the decode, letting a later save overwrite it.
        let data: Data
        do {
            data = try Data(contentsOf: url)
        } catch let failure {
            hooks = []
            error = HookStore.LoadError.read(failure.localizedDescription).localizedDescription
            loadFailed = true
            hasFileSnapshot = false
            return
        }
        do {
            hooks = try JSONDecoder().decode([Hook].self, from: data)
        } catch let failure {
            hooks = []
            error = HookStore.LoadError.decode(failure.localizedDescription).localizedDescription
            loadFailed = true
            hasFileSnapshot = false
            return
        }
        if !preserveError { error = nil }
        loadFailed = false
        fileSnapshot = data
        hasFileSnapshot = true
    }

    /// Outer nil: read failed. Inner nil: file does not exist.
    private func currentFileContents() -> Data?? {
        let url = HookStore.fileURL
        guard FileManager.default.fileExists(atPath: url.path) else { return .some(nil) }
        guard let data = try? Data(contentsOf: url) else { return nil }
        return .some(data)
    }

    func add() {
        guard !loadFailed else { return }
        error = nil
        let themes = themesProvider()
        let hook: Hook
        if themes.isEmpty {
            hook = Hook(hookType: "wake", trigger: "", action: "flash", theme: "", enabled: true)
        } else {
            hook = Hook(
                hookType: "agentAttention",
                trigger: "",
                action: "breathing",
                theme: themes.first ?? "",
                enabled: true
            )
        }
        target = .creating(hook)
    }

    func edit(_ index: Int) {
        guard !loadFailed, hooks.indices.contains(index) else { return }
        error = nil
        target = .editing(index: index, draft: hooks[index], original: hooks[index])
    }

    func saveDraft(_ hook: Hook) -> String? {
        var hook = hook
        hook.trigger = hook.trigger.trimmingCharacters(in: .whitespaces)
        if HookStore.spec(for: hook.hookType)?.isAgent == true {
            hook.cooldown = nil
        }
        if let message = HookStore.validationError(for: hook, themes: themesProvider()) {
            return message
        }
        var updated = hooks
        switch target {
        case .editing(let index, _, let original):
            guard updated.indices.contains(index) else {
                return "The hook could not be saved because it is no longer in the list. Reload and try again."
            }
            guard updated[index] == original else {
                return "The hook could not be saved because it changed while you were editing. Reload and try again."
            }
            updated[index] = hook
        case .creating:
            updated.insert(hook, at: 0)
        case .none:
            updated.insert(hook, at: 0)
        }
        if let message = persist(updated) {
            return message
        }
        target = .none
        return nil
    }

    func deleteDraft(undoManager: UndoManager? = nil) -> String? {
        switch target {
        case .creating:
            // A pending add is not on disk yet and not in `hooks`, so Delete
            // acts as Cancel: nothing to remove.
            target = .none
            return nil
        case .editing(let index, _, let original):
            guard hooks.indices.contains(index) else {
                return "The hook could not be deleted because it is no longer in the list. Reload and try again."
            }
            guard hooks[index] == original else {
                return "The hook could not be deleted because it changed while you were editing. Reload and try again."
            }
            var updated = hooks
            updated.remove(at: index)
            if let message = persist(updated) {
                return message
            }
            target = .none
            registerRestore(original, at: index, undoManager: undoManager)
            return nil
        case .none:
            return "The hook could not be deleted because it is no longer in the list. Reload and try again."
        }
    }

    /// Undo for a deleted hook: re-insert it at its old index. The redo
    /// deletes it again, mirroring ThemeEditorSession.deleteTheme.
    private func registerRestore(_ hook: Hook, at index: Int, undoManager: UndoManager?) {
        guard let undoManager else { return }
        undoManager.registerUndo(withTarget: self) { target in
            target.restoreHook(hook, at: index, undoManager: undoManager)
        }
        undoManager.setActionName("Delete Hook")
    }

    /// Order-stable slot identity: type and trigger survive value edits
    /// (toggle, cooldown, theme) but break on add, remove, or move, so a
    /// redo never deletes a hook that merely reused the restored slot.
    private func identityFingerprint(_ list: [Hook]) -> [String] {
        list.map { "\($0.hookType)\u{1F}\($0.trigger)" }
    }

    private func restoreHook(_ hook: Hook, at index: Int, undoManager: UndoManager?) {
        // Insert unconditionally: an identical twin already in the list must
        // not swallow this undo (the delete being undone removed a copy).
        let insertedIndex = max(0, min(index, hooks.count))
        var updated = hooks
        updated.insert(hook, at: insertedIndex)
        if let message = persist(updated) {
            error = message
            // Keep the undo alive so Command-Z retries once the blocker clears.
            // Register after this undo pass ends: registering mid-undo would
            // land the retry on the redo stack instead.
            DispatchQueue.main.async { [weak self] in
                self?.registerRestore(hook, at: index, undoManager: undoManager)
            }
            return
        }
        guard let undoManager else { return }
        undoManager.registerUndo(withTarget: self) { target in
            target.deleteHookValue(hook, at: insertedIndex, fingerprint: target.identityFingerprint(updated), undoManager: undoManager)
        }
        undoManager.setActionName("Delete Hook")
    }

    private func deleteHookValue(_ hook: Hook, at index: Int, fingerprint: [String], undoManager: UndoManager?) {
        let removeIndex: Int
        if hooks.indices.contains(index), hooks[index] == hook {
            removeIndex = index
        } else if let found = hooks.firstIndex(of: hook) {
            removeIndex = found
        } else if hooks.indices.contains(index), identityFingerprint(hooks) == fingerprint {
            // The restored hook was edited after undo (same type and
            // trigger, same list shape): its slot is still its identity,
            // so redo removes whatever now sits there.
            removeIndex = index
        } else {
            error = "The hook list changed since the delete. Reload Hooks to check the current list."
            return
        }
        let removed = hooks[removeIndex]
        var updated = hooks
        updated.remove(at: removeIndex)
        if let message = persist(updated) {
            // No retry is registered here: a redo-stack retry cannot be
            // expressed, and the hook is still in the list. Say so plainly.
            error = "Could not redo the hook deletion. \(message)"
            return
        }
        // Restore the removed occupant, not the original value: after a
        // fingerprint-gated redo the occupant carries edits made since undo.
        registerRestore(removed, at: removeIndex, undoManager: undoManager)
    }

    /// Writes `updated` to disk and adopts it only when the write succeeds.
    /// Refuses (leaving the file untouched) when hooks.json changed on disk
    /// since load() captured it.
    private func persist(_ updated: [Hook]) -> String? {
        guard hasFileSnapshot, let current = currentFileContents(), current == fileSnapshot else {
            let message = "hooks.json changed on disk \u{2014} reopen Hooks"
            error = message
            return message
        }
        // Encode with the same settings HookStore.save uses, so the
        // snapshot can be set to the bytes just written without re-reading
        // the file (a re-read could capture an external edit made between
        // the write and the read).
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.prettyPrinted, .sortedKeys]
        let writtenData: Data
        do {
            writtenData = try encoder.encode(updated)
        } catch {
            let message = "Could not save hooks.json: \(error.localizedDescription)"
            self.error = message
            return message
        }
        do {
            try HookStore.save(updated)
            hooks = updated
            error = nil
            fileSnapshot = writtenData
            hasFileSnapshot = true
            return nil
        } catch {
            let message = "Could not save hooks.json: \(error.localizedDescription)"
            self.error = message
            return message
        }
    }

    /// Clears editor state. A creating draft lives outside `hooks`, so
    /// cancelling it removes nothing. Idempotent: a successful save has
    /// already set the target to `.none`.
    func finishEditing() {
        switch target {
        case .creating:
            target = .none
            error = nil
        case .editing:
            target = .none
            error = nil
        case .none:
            error = nil
        }
    }
}