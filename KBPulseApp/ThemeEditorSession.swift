//
//  ThemeEditorSession.swift
//  KBPulseApp
//
//  Owns the open theme document, file selection, dirty state and file
//  intents. The view renders bindings and asks the session to act.
//

import Combine
import Foundation

final class ThemeEditorSession: ObservableObject {
    let catalog: ThemeCatalog
    var library: ThemeLibrary { catalog.library }

    /// Catalog rows, so the view redraws from the one directory scan.
    var entries: [ThemeCatalog.Entry] { catalog.entries }
    var themes: [String] { catalog.entries.map(\.name) }
    @Published var theme = Theme() {
        didSet { refreshDerived() }
    }
    @Published private(set) var selection = ""
    @Published private(set) var pendingSelection: String?
    @Published private(set) var validationIssues: [ThemeIssue] = []
    @Published private(set) var invalidURLFields: [Theme.URLField] = []
    @Published var message: String?

    /// Issues grouped by their typed path, rebuilt whenever `theme` changes.
    private(set) var issuesByPath: [ThemeIssue.Path: [ThemeIssue]] = [:]
    private var fingerprint: Data?
    private var savedFingerprint: Data?
    /// Theme file contents captured at load (nil when the file did not
    /// exist). save refuses to overwrite when the file no longer matches.
    private var fileSnapshot: Data?
    private var hasFileSnapshot = false
    private var catalogObservation: AnyCancellable?
    private let onSaved: (String, String?) -> Void
    private let onFilesChanged: () -> Void

    init(catalog: ThemeCatalog,
         onSaved: @escaping (String, String?) -> Void = { _, _ in },
         onFilesChanged: @escaping () -> Void = {}) {
        self.catalog = catalog
        self.onSaved = onSaved
        self.onFilesChanged = onFilesChanged
        // Republish catalog scans: themes is computed from it.
        catalogObservation = catalog.objectWillChange.sink { [weak self] _ in
            self?.objectWillChange.send()
        }
        refreshDerived()
    }

    /// Compatibility constructor for callers that only have a ThemeLibrary.
    convenience init(library: ThemeLibrary,
                     onSaved: @escaping (String, String?) -> Void = { _, _ in },
                     onFilesChanged: @escaping () -> Void = {}) {
        self.init(catalog: ThemeCatalog(library: library),
                  onSaved: onSaved,
                  onFilesChanged: onFilesChanged)
    }

    var validationError: String? {
        validationIssues.first?.description
    }

    /// Issues for a typed path, e.g. `.homepage` or `.animation(id)`.
    func issues(for path: ThemeIssue.Path) -> [ThemeIssue] {
        issuesByPath[path] ?? []
    }

    /// Issues whose path is `.animation(id)`.
    func issues(forAnimationID id: UUID) -> [ThemeIssue] {
        issues(for: .animation(id))
    }

    /// The one URL rule lives on `Theme`; the session only forwards it.
    func url(for field: Theme.URLField) -> URL? {
        theme.url(for: field)
    }

    /// Registers one undoable structural edit. Text editing keeps its own
    /// native undo through the window's undo manager.
    func performStructuralEdit(named actionName: String,
                               undoManager: UndoManager?,
                               _ edit: () -> Void) {
        let before = theme
        edit()
        let after = theme
        guard let undoManager else { return }
        undoManager.registerUndo(withTarget: self) { target in
            target.theme = before
            undoManager.registerUndo(withTarget: target) { target in
                target.theme = after
            }
            undoManager.setActionName(actionName)
        }
        undoManager.setActionName(actionName)
    }

    /// Compares the document with the last loaded or saved snapshot. An empty
    /// selection is never dirty, so clearing the picker cannot prompt.
    var isDirty: Bool {
        guard !selection.isEmpty else { return false }
        return fingerprint != savedFingerprint
    }

    func activate(initial name: String) {
        refresh()
        guard selection.isEmpty else { return }
        if themes.contains(name) {
            load(name)
        } else if let first = themes.first {
            load(first)
        }
    }

    func refresh() {
        catalog.reload()
    }

    func displayName(for name: String) -> String {
        if name == selection {
            let display = theme.name.trimmingCharacters(in: .whitespacesAndNewlines)
            return display.isEmpty ? name : display
        }
        return catalog.entries.first { $0.name == name }?.displayName ?? name
    }

    /// True when the file on disk no longer matches the bytes loaded or saved last.
    private var fileChangedOnDisk: Bool {
        guard hasFileSnapshot else { return false }
        return currentFileContents() != fileSnapshot
    }

    func requestSelection(_ name: String) {
        // Selecting the open theme normally does nothing. After a stale-file
        // refusal it is the reopen affordance, so reload from disk; unsaved
        // edits still go through the discard prompt.
        guard name != selection || fileChangedOnDisk else { return }
        if isDirty {
            pendingSelection = name
        } else {
            load(name)
        }
    }

    func cancelPending() {
        pendingSelection = nil
    }

    func discardPending() {
        let target = pendingSelection
        pendingSelection = nil
        load(target ?? "")
    }

    func load(_ name: String) {
        guard !name.isEmpty else {
            reset()
            return
        }
        let url = library.url(for: name)
        do {
            // Read once, decode from that Data, and snapshot the same Data.
            // A second read for the snapshot could capture an external edit
            // made after the decode, letting a later save overwrite it.
            let data = try Data(contentsOf: url)
            guard let dictionary = try JSONSerialization.jsonObject(with: data) as? [String: Any] else {
                throw NSError(domain: "ThemeStore", code: 1,
                              userInfo: [NSLocalizedDescriptionKey: "\(url.lastPathComponent) is not a JSON object."])
            }
            theme = Theme(dictionary: dictionary)
            selection = name
            pendingSelection = nil
            fileSnapshot = data
            hasFileSnapshot = true
            savedFingerprint = fingerprint
            message = nil
        } catch {
            reset()
            message = error.localizedDescription
        }
    }

    func save() {
        guard !selection.isEmpty else { return }
        if let validationError {
            message = validationError
            return
        }
        let requestedName = clean(theme.name)
        if let error = nameError(for: requestedName, excluding: selection) {
            message = error
            return
        }
        // Refuse to overwrite an external edit: compare the file with the
        // bytes captured at load or at the last save.
        guard hasFileSnapshot, let current = currentFileContents(), current == fileSnapshot else {
            message = "\(selection).json changed on disk \u{2014} reopen the theme"
            return
        }
        theme.name = requestedName
        do {
            let previousName = selection
            let renamed = requestedName != previousName
            if renamed {
                try library.replace(previousName, with: theme, renamedTo: requestedName)
            } else {
                try library.write(theme, name: previousName)
            }
            selection = requestedName
            refresh()
            // Snapshot the bytes just written instead of re-reading the
            // file: a re-read could capture an external edit made between
            // the write and the read.
            fileSnapshot = try? JSONSerialization.data(withJSONObject: theme.dictionary(),
                                                       options: [.prettyPrinted, .sortedKeys])
            hasFileSnapshot = fileSnapshot != nil
            savedFingerprint = fingerprint
            onSaved(selection, renamed ? previousName : nil)
            message = "Saved \"\(selection).json\"."
        } catch {
            message = error.localizedDescription
        }
    }

    func create(named rawName: String, template: ThemeTemplate = .fade) {
        if refuseIfDirty("creating a theme") { return }
        let name = clean(rawName)
        if let error = nameError(for: name) {
            message = error
            return
        }
        writeAndOpen(template.theme(named: name), name: name)
    }

    func duplicate(as rawName: String) {
        let name = clean(rawName)
        guard !selection.isEmpty else { return }
        if let error = nameError(for: name) {
            message = error
            return
        }
        if let validationError {
            message = "Fix this theme before duplicating: \(validationError)"
            return
        }
        // writeAndOpen freshens animation ids; the struct copy carries `reactive`.
        writeAndOpen(theme, name: name)
    }

    func deleteTheme(named name: String, undoManager: UndoManager? = nil) {
        let wasSelected = selection == name
        // Trash by file name alone: a corrupt file must stay deletable.
        // Snapshot raw bytes (best effort) before trashing so undo can
        // restore even a file that does not decode; the decoded theme
        // is only a fallback when the raw bytes could not be read.
        let snapshot = try? Data(contentsOf: library.url(for: name))
        let decoded = try? library.load(name)
        do {
            try library.trash(name)
        } catch {
            message = "Could not delete \"\(name).json\": \(error.localizedDescription)"
            return
        }
        undoManager?.registerUndo(withTarget: self) { target in
            if !target.library.exists(name) {
                do {
                    if let snapshot {
                        try FileManager.default.createDirectory(at: target.library.root, withIntermediateDirectories: true)
                        try snapshot.write(to: target.library.url(for: name), options: .atomic)
                    } else if let decoded {
                        try target.library.write(decoded, name: name)
                    } else {
                        target.message = "Could not restore \"\(name).json\": no saved copy available."
                        return
                    }
                } catch {
                    target.message = "Could not restore \"\(name).json\": \(error.localizedDescription)"
                    return
                }
            }
            target.onFilesChanged()
            target.refresh()
            if wasSelected, !target.isDirty {
                target.load(name)
            }
            undoManager?.registerUndo(withTarget: target) { target in
                target.deleteTheme(named: name, undoManager: undoManager)
            }
            undoManager?.setActionName("Delete Theme")
        }
        undoManager?.setActionName("Delete Theme")
        onFilesChanged()
        refresh()
        if selection == name {
            load(themes.first ?? "")
        }
    }

    func duplicateTheme(named name: String) {
        if refuseIfDirty("duplicating another theme") { return }
        do {
            let copy = try library.load(name)
            // Fresh catalog so the copy name and collision check see current files.
            refresh()
            let generated = uniqueCopyName(for: displayName(for: name))
            guard let newName = safeCopyName(generated: generated, fallbackStem: name) else {
                message = "Could not generate a unique copy name for \"\(name)\". Delete some copies and try again."
                return
            }
            // Recheck immediately before writing so a theme created
            // outside the editor since the name was picked is not overwritten.
            catalog.reload()
            if let error = localNameError(for: newName) {
                message = error
                return
            }
            writeAndOpen(copy, name: newName)
        } catch {
            message = error.localizedDescription
        }
    }

    private func uniqueCopyName(for base: String) -> String {
        let existing = Set(themes.map { $0.lowercased() })
        var candidate = "\(base) Copy"
        var number = 2
        while existing.contains(candidate.lowercased()) {
            candidate = "\(base) Copy \(number)"
            number += 1
        }
        return candidate
    }

    /// A generated copy name comes from the in-file `Name`, which an
    /// imported theme controls. Validate it like any other name; on
    /// error fall back to the file stem plus " Copy", counter-suffixed
    /// until valid and unique. The stem is sanitized first (separators
    /// and leading dots removed, truncated to fit) so the fallback loop
    /// can only fail on collision. Returns nil when both stems exhaust
    /// their counters, so the caller aborts instead of overwriting
    /// an existing theme.
    private func safeCopyName(generated: String, fallbackStem: String) -> String? {
        // Reload once up front; the loop below validates against this
        // snapshot via localNameError, never reloading per iteration.
        catalog.reload()
        if localNameError(for: generated) == nil {
            return clean(generated)
        }
        var stem = ""
        for character in clean(fallbackStem) where character != "/" && character != ":" && character != "\\" {
            stem.append(character)
        }
        while stem.hasPrefix(".") { stem.removeFirst() }
        if stem.isEmpty { stem = "Theme" }
        // Length-aware candidates: truncate stem so stem + suffix fits the
        // 100-char limit for the current counter. Cap at 1000 tries per stem,
        // then fall back to a "Copy" stem (also capped) so this terminates.
        for baseStem in [stem, "Copy"] {
            var candidate = Self.copyCandidate(stem: baseStem, suffix: " Copy")
            if localNameError(for: candidate) == nil {
                return candidate
            }
            for number in 2...1000 {
                candidate = Self.copyCandidate(stem: baseStem, suffix: " Copy \(number)")
                if localNameError(for: candidate) == nil {
                    return candidate
                }
            }
        }
        return nil
    }

    private static func copyCandidate(stem: String, suffix: String) -> String {
        let budget = max(0, 100 - suffix.count)
        return String(stem.prefix(budget)) + suffix
    }

    func installBundled(_ bundled: BundledTheme) {
        if refuseIfDirty("adding a bundled theme") { return }
        let name = clean(bundled.theme.name)
        if let error = nameError(for: name) {
            message = error
            return
        }
        writeAndOpen(bundled.theme, name: name)
    }

    func importTheme(from source: URL) {
        if refuseIfDirty("importing a theme") { return }
        let name = clean(source.deletingPathExtension().lastPathComponent)
        if let error = nameError(for: name) {
            message = error + " Rename the source file and try again."
            return
        }
        do {
            let imported = try ThemeStore.loadTheme(at: source)
            let issues = imported.validate()
            guard issues.isEmpty else {
                let details = issues.map(\.description).joined(separator: "\n")
                message = "That file is not a valid theme:\n\(details)"
                return
            }
        } catch {
            message = error.localizedDescription
            return
        }
        // File copy, not a re-serialize, so the imported bytes stay identical.
        commitNewTheme(name: name) {
            try library.importTheme(from: source, name: name)
        }
    }

    func export(to url: URL) {
        if let validationError {
            message = validationError
            return
        }
        do {
            try library.write(theme, to: url)
            message = "Exported to \(url.path)."
        } catch {
            message = error.localizedDescription
        }
    }

    /// Validates a prospective file name. APFS is case-insensitive by
    /// default, so collisions are checked the same way.
    func nameError(for rawName: String, excluding current: String? = nil) -> String? {
        // Rescan so a file added outside the editor cannot be overwritten.
        catalog.reload()
        return localNameError(for: rawName, excluding: current)
    }

    /// Same checks as `nameError`, against the current catalog snapshot
    /// without reloading. Callers that loop must reload once before.
    private func localNameError(for rawName: String, excluding current: String? = nil) -> String? {
        let name = clean(rawName)
        if name.isEmpty { return "Enter a theme name." }
        if name.count > 100 { return "Theme names must be 100 characters or fewer." }
        if name.hasPrefix(".") { return "Theme names cannot start with a period." }
        if name.rangeOfCharacter(from: CharacterSet(charactersIn: "/:\\")) != nil {
            return "Theme names cannot contain /, :, or \\."
        }
        if name.caseInsensitiveCompare("hooks") == .orderedSame {
            return "\"hooks\" is reserved for hooks.json."
        }
        let otherNames = themes.filter { $0 != current }
        if otherNames.contains(where: { $0.caseInsensitiveCompare(name) == .orderedSame }) {
            return "A theme named \"\(name)\" already exists."
        }
        return nil
    }

    /// One refusal for every flow that replaces the open document: unsaved
    /// edits must be saved or discarded first. Returns true when the caller
    /// must stop.
    private func refuseIfDirty(_ action: String) -> Bool {
        guard isDirty else { return false }
        message = "Save or discard changes before \(action)."
        return true
    }

    private func writeAndOpen(_ theme: Theme, name: String) {
        var copy = theme
        copy.name = name
        // Fresh ids for every typed write; .duplicated() keeps haptic/repeatCount/jitter.
        copy.animations = copy.animations.map { $0.duplicated() }
        commitNewTheme(name: name) {
            try library.write(copy, name: name)
        }
    }

    /// The shared tail of every add-a-theme flow: write, notify, open.
    private func commitNewTheme(name: String, write: () throws -> Void) {
        do {
            try write()
            reloadAfterChange(selecting: name)
        } catch {
            message = error.localizedDescription
        }
    }

    private func reloadAfterChange(selecting name: String) {
        onFilesChanged()
        refresh()
        load(name)
    }

    private func reset() {
        theme = Theme()
        selection = ""
        pendingSelection = nil
        savedFingerprint = nil
        fileSnapshot = nil
        hasFileSnapshot = false
    }

    /// Outer nil: read failed. Inner nil: file does not exist.
    private func currentFileContents() -> Data?? {
        let url = library.url(for: selection)
        guard FileManager.default.fileExists(atPath: url.path) else { return .some(nil) }
        guard let data = try? Data(contentsOf: url) else { return nil }
        return .some(data)
    }

    private func clean(_ name: String) -> String {
        name.trimmingCharacters(in: .whitespacesAndNewlines)
    }

    private func refreshDerived() {
        let issues = theme.validate()
        issuesByPath = Dictionary(grouping: issues, by: \.path)
        validationIssues = issues
        invalidURLFields = theme.invalidURLFields
        fingerprint = (try? JSONSerialization.data(withJSONObject: theme.dictionary(),
                                                  options: [.sortedKeys]))
    }
}
