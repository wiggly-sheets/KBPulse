//
//  AppStateTests.swift
//  KBPulseAppTests
//
//  AppState icon display mode and override stack tests. Split from KBPulseAppTests.swift by subject class.
//

import XCTest
@testable import KBPulse

// MARK: - AppState icon display mode

final class AppStateIconDisplayModeTests: XCTestCase {

    func testAppStateIconDisplayModes() {
        let allCases = AppState.IconDisplayMode.allCases
        XCTAssertEqual(allCases.count, 4, "Should have 4 display modes")
        XCTAssertTrue(allCases.contains(.dockOnly))
        XCTAssertTrue(allCases.contains(.menuBarOnly))
        XCTAssertTrue(allCases.contains(.both))
        XCTAssertTrue(allCases.contains(.none))
    }

    func testAppStateShowsMenuBar() {
        // menuBarOnly and both show menu bar
        XCTAssertTrue(AppState.IconDisplayMode.menuBarOnly.showsMenuBar)
        XCTAssertTrue(AppState.IconDisplayMode.both.showsMenuBar)

        // dockOnly and none hide menu bar
        XCTAssertFalse(AppState.IconDisplayMode.dockOnly.showsMenuBar)
        XCTAssertFalse(AppState.IconDisplayMode.none.showsMenuBar)
    }

    func testAppStateShowsDock() {
        // dockOnly and both show dock
        XCTAssertTrue(AppState.IconDisplayMode.dockOnly.showsDock)
        XCTAssertTrue(AppState.IconDisplayMode.both.showsDock)

        // menuBarOnly and none hide dock
        XCTAssertFalse(AppState.IconDisplayMode.menuBarOnly.showsDock)
        XCTAssertFalse(AppState.IconDisplayMode.none.showsDock)
    }

    func testAppStateIconDisplayModeRawValues() {
        // Raw values are the persisted UserDefaults format; changing one breaks saved settings.
        XCTAssertEqual(AppState.IconDisplayMode.dockOnly.rawValue, "dock")
        XCTAssertEqual(AppState.IconDisplayMode.menuBarOnly.rawValue, "menu")
        XCTAssertEqual(AppState.IconDisplayMode.both.rawValue, "both")
        XCTAssertEqual(AppState.IconDisplayMode.none.rawValue, "none")

        // Mistyped names must not resolve to a mode.
        XCTAssertNil(AppState.IconDisplayMode(rawValue: "menuBarOnly"))
        XCTAssertNil(AppState.IconDisplayMode(rawValue: "dockOnly"))
    }
}

// MARK: - Override stack

final class OverrideStackTests: XCTestCase {

    func testOverrideStackPushCurrentAndRemoveOwnerFallback() {
        var stack = OverrideStack()
        XCTAssertNil(stack.current)

        stack.push(owner: "agent", theme: "Yawn")
        stack.push(owner: "system", theme: "Pulse")
        XCTAssertEqual(stack.current, "Pulse")
        XCTAssertEqual(stack.entries.map(\.owner), ["agent", "system"])

        // Re-push moves the owner to the top without duplicating it.
        stack.push(owner: "agent", theme: "Keys")
        XCTAssertEqual(stack.current, "Keys")
        XCTAssertEqual(stack.entries.map(\.owner), ["system", "agent"])
        XCTAssertEqual(stack.theme(for: "system"), "Pulse")

        // Removing the top owner falls back to the next override.
        XCTAssertTrue(stack.remove(owner: "agent"))
        XCTAssertEqual(stack.current, "Pulse")
        XCTAssertNil(stack.theme(for: "agent"))
        XCTAssertFalse(stack.remove(owner: "agent"))
        XCTAssertEqual(stack.current, "Pulse")
    }

    func testOverrideStackUpdateKeepsPrecedenceAndIgnoresAbsentOwner() {
        var stack = OverrideStack()
        stack.push(owner: "agent", theme: "Yawn")
        stack.push(owner: "system", theme: "Pulse")

        stack.update(theme: "Keys", forOwner: "agent")
        XCTAssertEqual(stack.theme(for: "agent"), "Keys")
        XCTAssertEqual(stack.current, "Pulse")

        stack.update(theme: "Nope", forOwner: "missing")
        XCTAssertNil(stack.theme(for: "missing"))
        XCTAssertEqual(stack.entries.count, 2)
    }

    func testOverrideStackPruneRenameAndRemoveAll() {
        var stack = OverrideStack()
        stack.push(owner: "agent", theme: "Old")
        stack.push(owner: "system", theme: "Gone")
        stack.push(owner: "idle", theme: "Old")

        stack.rename(old: "Old", new: "New")
        XCTAssertEqual(stack.theme(for: "agent"), "New")
        XCTAssertEqual(stack.theme(for: "idle"), "New")
        XCTAssertEqual(stack.theme(for: "system"), "Gone")
        // Idle owner was pushed last, so its renamed theme stays current.
        XCTAssertEqual(stack.current, "New")

        XCTAssertTrue(stack.prune(validNames: ["New"]))
        XCTAssertEqual(stack.entries.map(\.owner), ["agent", "idle"])
        XCTAssertEqual(stack.current, "New")
        XCTAssertFalse(stack.prune(validNames: ["New"]))

        stack.removeAll()
        XCTAssertTrue(stack.entries.isEmpty)
        XCTAssertNil(stack.current)
        XCTAssertNil(stack.theme(for: "agent"))
    }
}

