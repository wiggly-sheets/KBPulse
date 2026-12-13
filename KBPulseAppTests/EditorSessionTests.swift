//
//  EditorSessionTests.swift
//  KBPulseAppTests
//
//  Theme editor session and preview session tests. Split from KBPulseAppTests.swift by subject class.
//

import XCTest
@testable import KBPulse

// MARK: - Theme editor session

final class ThemeEditorSessionTests: XCTestCase {

    private func makeThemeDirectory() throws -> URL {
        let dir = FileManager.default.temporaryDirectory
            .appendingPathComponent("KBPulseTests-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        var first = Theme.defaultYawn
        first.name = "Yawn"
        try ThemeStore.write(first, to: dir.appendingPathComponent("Yawn.json"))
        var second = Theme.defaultYawn
        second.name = "Second"
        try ThemeStore.write(second, to: dir.appendingPathComponent("Second.json"))
        return dir
    }

    func testEditorSessionDirtyStateUsesSavedSnapshot() throws {
        let dir = try makeThemeDirectory()
        defer { try? FileManager.default.removeItem(at: dir) }
        let session = ThemeEditorSession(library: ThemeLibrary(root: dir))

        session.activate(initial: "Yawn")
        XCTAssertEqual(session.selection, "Yawn")
        XCTAssertFalse(session.isDirty)

        session.theme.comment = "Edited description"
        XCTAssertTrue(session.isDirty)

        session.save()
        XCTAssertFalse(session.isDirty)
        XCTAssertEqual(try ThemeStore.loadTheme(at: dir.appendingPathComponent("Yawn.json")).comment,
                       "Edited description")
    }

    func testEditorSessionReopensSameSelectionAfterExternalEdit() throws {
        let dir = try makeThemeDirectory()
        defer { try? FileManager.default.removeItem(at: dir) }
        let session = ThemeEditorSession(library: ThemeLibrary(root: dir))
        let url = dir.appendingPathComponent("Yawn.json")

        session.activate(initial: "Yawn")
        var external = Theme.defaultYawn
        external.name = "Yawn"
        external.comment = "External edit"
        try ThemeStore.write(external, to: url)

        session.theme.comment = "Local edit"
        session.save()
        XCTAssertEqual(session.message, "Yawn.json changed on disk \u{2014} reopen the theme")
        XCTAssertEqual(try ThemeStore.loadTheme(at: url).comment, "External edit")

        // Clicking the same theme is the reopen affordance: dirty edits go
        // through the discard prompt, then the file reloads.
        session.requestSelection("Yawn")
        XCTAssertEqual(session.pendingSelection, "Yawn")
        session.discardPending()
        XCTAssertEqual(session.theme.comment, "External edit")
        XCTAssertFalse(session.isDirty)
        XCTAssertNil(session.message)
    }

    func testEditorSessionSaveRenamesFileAndReportsOldName() throws {
        let dir = try makeThemeDirectory()
        defer { try? FileManager.default.removeItem(at: dir) }
        var savedOldName: String?
        let session = ThemeEditorSession(
            library: ThemeLibrary(root: dir),
            onSaved: { _, oldName in savedOldName = oldName }
        )

        session.activate(initial: "Yawn")
        session.theme.name = "Renamed"
        session.save()

        XCTAssertEqual(session.selection, "Renamed")
        XCTAssertEqual(savedOldName, "Yawn")
        XCTAssertFalse(FileManager.default.fileExists(atPath: dir.appendingPathComponent("Yawn.json").path))
        XCTAssertTrue(FileManager.default.fileExists(atPath: dir.appendingPathComponent("Renamed.json").path))
        XCTAssertEqual(try ThemeStore.loadTheme(at: dir.appendingPathComponent("Renamed.json")).name,
                       "Renamed")
    }

    func testEditorSessionRejectsRenameCollision() throws {
        let dir = try makeThemeDirectory()
        defer { try? FileManager.default.removeItem(at: dir) }
        let session = ThemeEditorSession(library: ThemeLibrary(root: dir))

        session.activate(initial: "Yawn")
        session.theme.name = "Second"
        session.save()

        XCTAssertEqual(session.selection, "Yawn")
        XCTAssertEqual(try ThemeStore.loadTheme(at: dir.appendingPathComponent("Yawn.json")).name,
                       "Yawn")
        XCTAssertTrue(session.message?.contains("already exists") == true)
    }

    func testEditorSessionBlocksSelectionUntilDiscarded() throws {
        let dir = try makeThemeDirectory()
        defer { try? FileManager.default.removeItem(at: dir) }
        let session = ThemeEditorSession(library: ThemeLibrary(root: dir))

        session.activate(initial: "Yawn")
        session.theme.name = "Changed"
        session.requestSelection("Second")

        XCTAssertEqual(session.selection, "Yawn")
        XCTAssertEqual(session.pendingSelection, "Second")

        session.discardPending()
        XCTAssertEqual(session.selection, "Second")
        XCTAssertNil(session.pendingSelection)
        XCTAssertFalse(session.isDirty)
    }

    func testEditorSessionCreatesAndSelectsNewTheme() throws {
        let dir = try makeThemeDirectory()
        defer { try? FileManager.default.removeItem(at: dir) }
        let session = ThemeEditorSession(library: ThemeLibrary(root: dir))

        session.activate(initial: "Yawn")
        session.create(named: "Fresh")

        XCTAssertEqual(session.selection, "Fresh")
        XCTAssertFalse(session.isDirty)
        XCTAssertTrue(FileManager.default.fileExists(atPath: dir.appendingPathComponent("Fresh.json").path))
        XCTAssertEqual(session.themes, ["Fresh", "Second", "Yawn"])
    }

    func testEditorSessionStructuralEditUndoAndRedo() throws {
        let dir = try makeThemeDirectory()
        defer { try? FileManager.default.removeItem(at: dir) }
        let session = ThemeEditorSession(library: ThemeLibrary(root: dir))
        session.activate(initial: "Yawn")
        let count = session.theme.animations.count
        let undoManager = UndoManager()

        undoManager.beginUndoGrouping()
        session.performStructuralEdit(named: "Add Animation", undoManager: undoManager) {
            session.theme.animations.append(Theme.Animation(
                name: "Extra", comment: "", brightness: 0.5, fadeDuration: 100, delay: 0
            ))
        }
        undoManager.endUndoGrouping()

        XCTAssertEqual(session.theme.animations.count, count + 1)
        XCTAssertTrue(undoManager.canUndo)
        undoManager.undo()
        XCTAssertEqual(session.theme.animations.count, count)
        undoManager.redo()
        XCTAssertEqual(session.theme.animations.count, count + 1)
    }

    func testEditorSessionImportsValidTheme() throws {
        let dir = try makeThemeDirectory()
        let sources = FileManager.default.temporaryDirectory
            .appendingPathComponent("KBPulseSources-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: sources, withIntermediateDirectories: true)
        defer {
            try? FileManager.default.removeItem(at: dir)
            try? FileManager.default.removeItem(at: sources)
        }

        var imported = Theme.defaultYawn
        imported.name = "Imported"
        let source = sources.appendingPathComponent("Imported.json")
        try ThemeStore.write(imported, to: source)

        let session = ThemeEditorSession(library: ThemeLibrary(root: dir))
        session.activate(initial: "Yawn")
        session.importTheme(from: source)

        XCTAssertEqual(session.selection, "Imported")
        XCTAssertTrue(FileManager.default.fileExists(atPath: dir.appendingPathComponent("Imported.json").path))
        XCTAssertEqual(session.theme.name, "Imported")
    }

    func testEditorSessionImportListsEveryIssue() throws {
        let dir = try makeThemeDirectory()
        let sources = FileManager.default.temporaryDirectory
            .appendingPathComponent("KBPulseSources-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: sources, withIntermediateDirectories: true)
        defer {
            try? FileManager.default.removeItem(at: dir)
            try? FileManager.default.removeItem(at: sources)
        }

        let source = sources.appendingPathComponent("Broken.json")
        try ThemeStore.write([
            "Name": "",
            "Homepage": "example.com",
            "Animations": [[
                "Brightness": 2,
                "Fade Duration": -1,
                "Delay": 0,
            ]],
        ], to: source)

        let session = ThemeEditorSession(library: ThemeLibrary(root: dir))
        session.activate(initial: "Yawn")
        session.importTheme(from: source)

        let message = try XCTUnwrap(session.message)
        XCTAssertTrue(message.contains("Homepage"))
        XCTAssertTrue(message.contains("Animations[0]"))
        XCTAssertFalse(FileManager.default.fileExists(atPath: dir.appendingPathComponent("Broken.json").path))
    }

    func testEditorSessionRejectsNameCollisionsAndReservedHooks() {
        let dir = FileManager.default.temporaryDirectory
            .appendingPathComponent("KBPulseTests-\(UUID().uuidString)")
        try? FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: dir) }

        try? ThemeStore.write(Theme.defaultYawn, to: dir.appendingPathComponent("Yawn.json"))
        let session = ThemeEditorSession(library: ThemeLibrary(root: dir))
        XCTAssertNotNil(session.nameError(for: "hooks"))
        XCTAssertNotNil(session.nameError(for: "yawn"))
        XCTAssertNil(session.nameError(for: "Fresh"))
    }

    func testEditorSessionCreatesReactiveTemplate() throws {
        let dir = FileManager.default.temporaryDirectory
            .appendingPathComponent("KBPulseTests-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: dir) }

        let session = ThemeEditorSession(library: ThemeLibrary(root: dir))
        session.create(named: "Keys", template: .reactive)

        XCTAssertEqual(session.selection, "Keys")
        XCTAssertNotNil(session.theme.reactive)
        XCTAssertTrue(session.theme.animations.isEmpty)
        XCTAssertTrue(FileManager.default.fileExists(atPath: dir.appendingPathComponent("Keys.json").path))
    }
}

// MARK: - Preview session

final class PreviewSessionTests: XCTestCase {

    func testPreviewSessionPlaysInMemoryAndRestores() {
        let player = FakePreviewPlayer()
        let session = PreviewSession(player: player)
        let expectation = expectation(description: "preview finished")

        session.play(theme: .defaultYawn, duration: 0.01)
        XCTAssertEqual(player.playCount, 1)
        XCTAssertEqual(session.state, .playing(themeName: "Yawn (default)"))

        DispatchQueue.main.asyncAfter(deadline: .now() + 0.05) {
            expectation.fulfill()
        }
        wait(for: [expectation], timeout: 1)

        XCTAssertEqual(player.stops, 1)
        XCTAssertEqual(player.restores, 1)
        XCTAssertEqual(session.state, .idle)
    }

    func testPreviewSessionCancelRestoresImmediately() {
        let player = FakePreviewPlayer()
        let session = PreviewSession(player: player)

        session.play(theme: .defaultYawn, duration: 10)
        session.cancel()

        XCTAssertEqual(player.stops, 1)
        XCTAssertEqual(player.restores, 1)
        XCTAssertEqual(session.state, .idle)
    }

    func testPreviewSessionRejectsInvalidTheme() {
        let player = FakePreviewPlayer()
        let session = PreviewSession(player: player)

        var theme = Theme.defaultYawn
        theme.name = ""
        session.play(theme: theme)

        XCTAssertEqual(player.playCount, 0)
        guard case .failed = session.state else {
            return XCTFail("Expected failed state")
        }
    }
}

private final class FakePreviewPlayer: PreviewPlayer {
    var playCount = 0
    var stops = 0
    var restores = 0

    func play(theme: Theme) {
        playCount += 1
    }

    func stop() {
        stops += 1
    }

    func restore() {
        restores += 1
    }
}

// MARK: - Hooks editor session stale-file guard

final class HooksEditorSessionTests: XCTestCase {

    func testPersistRefusesWhenHooksFileChangedOnDisk() throws {
        let dir = FileManager.default.temporaryDirectory
            .appendingPathComponent("KBPulseHooksSessionTests-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        let url = dir.appendingPathComponent("hooks.json")
        HookStore.hooksFileURLOverride = url
        defer {
            HookStore.hooksFileURLOverride = nil
            _ = HookStore.cachedHooks()
            try? FileManager.default.removeItem(at: dir)
        }

        let original = [Hook(hookType: "wake", trigger: "", action: "flash", theme: "",
                             enabled: true)]
        try HookStore.save(original)

        let session = HooksEditorSession()
        session.load()
        XCTAssertEqual(session.hooks, original)

        // Hand-edit hooks.json while the editor is open.
        let edited = [Hook(hookType: "wake", trigger: "", action: "pulse", theme: "",
                           enabled: true)]
        let editedData = try JSONEncoder().encode(edited)
        try editedData.write(to: url, options: .atomic)

        session.enabledBinding(0).wrappedValue = false
        XCTAssertEqual(session.error, "hooks.json changed on disk — reopen Hooks")
        XCTAssertEqual(try Data(contentsOf: url), editedData)
        XCTAssertEqual(session.hooks, original)

        // Reopening adopts the edited file; saving works again.
        session.load()
        XCTAssertEqual(session.hooks, edited)
        session.enabledBinding(0).wrappedValue = false
        XCTAssertNil(session.error)
        XCTAssertFalse(session.hooks[0].enabled)
    }

    func testDeleteHookUndoRedoRestoresDuplicateHook() throws {
        let dir = FileManager.default.temporaryDirectory
            .appendingPathComponent("KBPulseHooksSessionTests-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        HookStore.hooksFileURLOverride = dir.appendingPathComponent("hooks.json")
        defer {
            HookStore.hooksFileURLOverride = nil
            _ = HookStore.cachedHooks()
            try? FileManager.default.removeItem(at: dir)
        }

        let dup = Hook(hookType: "wake", trigger: "", action: "flash", theme: "",
                       enabled: true)
        let other = Hook(hookType: "wake", trigger: "", action: "pulse", theme: "",
                         enabled: true)
        try HookStore.save([dup, other, dup])

        let session = HooksEditorSession()
        session.load()
        let undoManager = UndoManager()
        session.edit(2)
        XCTAssertNil(session.deleteDraft(undoManager: undoManager))
        XCTAssertEqual(session.hooks, [dup, other])

        undoManager.undo()
        XCTAssertEqual(session.hooks, [dup, other, dup])

        undoManager.redo()
        XCTAssertEqual(session.hooks, [dup, other])
    }

    func testRedoAfterRestoredHookEditedDeletesSlot() throws {
        let dir = FileManager.default.temporaryDirectory
            .appendingPathComponent("KBPulseHooksSessionTests-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        HookStore.hooksFileURLOverride = dir.appendingPathComponent("hooks.json")
        defer {
            HookStore.hooksFileURLOverride = nil
            _ = HookStore.cachedHooks()
            try? FileManager.default.removeItem(at: dir)
        }

        let first = Hook(hookType: "wake", trigger: "", action: "flash", theme: "",
                         enabled: true)
        let other = Hook(hookType: "wake", trigger: "", action: "pulse", theme: "",
                         enabled: true)
        try HookStore.save([first, other])

        let session = HooksEditorSession()
        session.load()
        let undoManager = UndoManager()
        session.edit(0)
        XCTAssertNil(session.deleteDraft(undoManager: undoManager))
        XCTAssertEqual(session.hooks, [other])

        undoManager.undo()
        XCTAssertEqual(session.hooks, [first, other])

        // Edit the restored hook's value; redo must still delete its slot.
        session.enabledBinding(0).wrappedValue = false
        undoManager.redo()
        XCTAssertEqual(session.hooks, [other])
    }

    func testRedoRefusesWhenListShapeChangedSinceDelete() throws {
        let dir = FileManager.default.temporaryDirectory
            .appendingPathComponent("KBPulseHooksSessionTests-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        HookStore.hooksFileURLOverride = dir.appendingPathComponent("hooks.json")
        defer {
            HookStore.hooksFileURLOverride = nil
            _ = HookStore.cachedHooks()
            try? FileManager.default.removeItem(at: dir)
        }

        let first = Hook(hookType: "wake", trigger: "", action: "flash", theme: "",
                         enabled: true)
        let other = Hook(hookType: "wake", trigger: "", action: "pulse", theme: "",
                         enabled: true)
        try HookStore.save([first, other])

        let session = HooksEditorSession()
        session.load()
        let undoManager = UndoManager()
        session.edit(0)
        XCTAssertNil(session.deleteDraft(undoManager: undoManager))
        XCTAssertEqual(session.hooks, [other])

        undoManager.undo()
        XCTAssertEqual(session.hooks, [first, other])

        // Edit the restored hook, then shift it by adding a hook at 0.
        session.enabledBinding(0).wrappedValue = false
        var editedFirst = first
        editedFirst.enabled = false
        let added = Hook(hookType: "wake", trigger: "", action: "pulse", theme: "",
                         enabled: true)
        XCTAssertNil(session.saveDraft(added))
        XCTAssertEqual(session.hooks, [added, editedFirst, other])

        // Redo must refuse instead of deleting whatever sits at index 0.
        undoManager.redo()
        XCTAssertEqual(session.hooks, [added, editedFirst, other])
        XCTAssertEqual(session.error, "The hook list changed since the delete. Reload Hooks to check the current list.")
    }

    func testUndoAfterEditedRedoRestoresEditedValue() throws {
        let dir = FileManager.default.temporaryDirectory
            .appendingPathComponent("KBPulseHooksSessionTests-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        HookStore.hooksFileURLOverride = dir.appendingPathComponent("hooks.json")
        defer {
            HookStore.hooksFileURLOverride = nil
            _ = HookStore.cachedHooks()
            try? FileManager.default.removeItem(at: dir)
        }

        let first = Hook(hookType: "wake", trigger: "", action: "flash", theme: "",
                         enabled: true)
        let other = Hook(hookType: "wake", trigger: "", action: "pulse", theme: "",
                         enabled: true)
        try HookStore.save([first, other])

        let session = HooksEditorSession()
        session.load()
        let undoManager = UndoManager()
        session.edit(0)
        XCTAssertNil(session.deleteDraft(undoManager: undoManager))
        XCTAssertEqual(session.hooks, [other])

        undoManager.undo()
        XCTAssertEqual(session.hooks, [first, other])

        session.enabledBinding(0).wrappedValue = false
        var editedFirst = first
        editedFirst.enabled = false

        undoManager.redo()
        XCTAssertEqual(session.hooks, [other])

        // Undoing the redo restores the edited occupant, not the original.
        undoManager.undo()
        XCTAssertEqual(session.hooks, [editedFirst, other])
    }
}
