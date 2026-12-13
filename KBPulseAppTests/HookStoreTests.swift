//
//  HookStoreTests.swift
//  KBPulseAppTests
//
//  Hook JSON, HookStore validation/dispatch and cachedHooks tests. Split from KBPulseAppTests.swift by subject class.
//

import XCTest
@testable import KBPulse

// MARK: - Hook JSON decoding

final class HookDecodingTests: XCTestCase {

    func testHookDecodingMinimal() throws {
        let json = """
        [
            {
                "hookType": "wake",
                "trigger": "",
                "action": "flash",
                "theme": "",
                "enabled": true
            }
        ]
        """.data(using: .utf8)!

        let decoder = JSONDecoder()
        let hooks = try decoder.decode([Hook].self, from: json)

        XCTAssertEqual(hooks.count, 1)
        XCTAssertEqual(hooks[0].hookType, "wake")
        XCTAssertEqual(hooks[0].trigger, "")
        XCTAssertEqual(hooks[0].action, "flash")
        XCTAssertEqual(hooks[0].theme, "")
        XCTAssertTrue(hooks[0].enabled)
        XCTAssertNil(hooks[0].cooldown)
    }

    func testHookDecodingWithCooldown() throws {
        let json = """
        [
            {
                "hookType": "fileDownload",
                "trigger": "*.zip",
                "action": "flash",
                "theme": "",
                "enabled": true,
                "cooldown": 2.5
            }
        ]
        """.data(using: .utf8)!

        let decoder = JSONDecoder()
        let hooks = try decoder.decode([Hook].self, from: json)

        XCTAssertEqual(hooks.count, 1)
        XCTAssertEqual(hooks[0].hookType, "fileDownload")
        XCTAssertEqual(hooks[0].trigger, "*.zip")
        XCTAssertEqual(hooks[0].cooldown, 2.5)
    }

    func testHookDecodingAgentAttention() throws {
        let json = """
        [
            {
                "hookType": "agentAttention",
                "trigger": "claude",
                "action": "breathing",
                "theme": "Yawn",
                "enabled": true
            }
        ]
        """.data(using: .utf8)!

        let decoder = JSONDecoder()
        let hooks = try decoder.decode([Hook].self, from: json)

        XCTAssertEqual(hooks.count, 1)
        XCTAssertEqual(hooks[0].hookType, "agentAttention")
        XCTAssertEqual(hooks[0].trigger, "claude")
        XCTAssertEqual(hooks[0].action, "breathing")
        XCTAssertEqual(hooks[0].theme, "Yawn")
    }

    func testHookDecodingMultiple() throws {
        let json = """
        [
            {
                "hookType": "wake",
                "trigger": "",
                "action": "flash",
                "theme": "",
                "enabled": true
            },
            {
                "hookType": "agentAttention",
                "trigger": "opencode",
                "action": "breathing",
                "theme": "Pulse",
                "enabled": false
            }
        ]
        """.data(using: .utf8)!

        let decoder = JSONDecoder()
        let hooks = try decoder.decode([Hook].self, from: json)

        XCTAssertEqual(hooks.count, 2)
        XCTAssertEqual(hooks[0].enabled, true)
        XCTAssertEqual(hooks[1].enabled, false)
    }

    func testHookDecodingInvalidJSON() {
        let json = "not valid json".data(using: .utf8)!

        XCTAssertThrowsError(try JSONDecoder().decode([Hook].self, from: json))
    }

    func testHookDecodingMissingRequiredField() throws {
        let json = """
        [
            {
                "hookType": "wake"
            }
        ]
        """.data(using: .utf8)!

        // Missing required fields - decoder should fail or use defaults
        let decoder = JSONDecoder()
        // Decoding should succeed but use default values for missing fields
        let hooks = try decoder.decode([Hook].self, from: json)
        XCTAssertEqual(hooks.count, 1)
        // String and Bool have defaults in DecodingKeyedContainer
        XCTAssertEqual(hooks[0].trigger, "")
        XCTAssertEqual(hooks[0].action, "")
        XCTAssertEqual(hooks[0].theme, "")
    }

    func testHookDecodingPreservesUnknownKeysRoundTrip() throws {
        let json = """
        [
            {
                "hookType": "wake",
                "trigger": "",
                "action": "flash",
                "theme": "",
                "enabled": true,
                "futureLabel": "from newer build",
                "futureCount": 3,
                "futureNested": {"beta": true}
            }
        ]
        """.data(using: .utf8)!

        let hooks = try JSONDecoder().decode([Hook].self, from: json)
        XCTAssertEqual(hooks.count, 1)
        XCTAssertEqual(hooks[0].unknown["futureLabel"], .string("from newer build"))
        XCTAssertEqual(hooks[0].unknown["futureCount"], .int(3))
        XCTAssertEqual(hooks[0].unknown["futureNested"], .object(["beta": .bool(true)]))

        let reencoded = try JSONEncoder().encode(hooks)
        let roundTrip = try JSONDecoder().decode([Hook].self, from: reencoded)
        XCTAssertEqual(roundTrip, hooks)
    }
}

// MARK: - HookStore validation and dispatch

final class HookStoreValidationTests: XCTestCase {

    func testHookStoreAllowedActions() {
        // agentAttention allows breathing and activating its theme
        let allowed = HookStore.allowedActions(for: "agentAttention")
        XCTAssertEqual(allowed, ["breathing", "activate"])

        // agentExit allows flash, pulse, hold, fade, capsBlink, magsafeBlink
        let allowedExit = HookStore.allowedActions(for: "agentExit")
        XCTAssertEqual(allowedExit, ["flash", "pulse", "hold", "fade", "capsBlink", "magsafeBlink"])

        // musicVolume allows all actions
        let allowedVol = HookStore.allowedActions(for: "musicVolume")
        XCTAssertEqual(allowedVol, ["flash", "pulse", "hold", "fade", "breathing", "activate", "capsBlink", "magsafeBlink"])

        // appFrontmost allows all actions
        let allowedFront = HookStore.allowedActions(for: "appFrontmost")
        XCTAssertEqual(allowedFront, ["flash", "pulse", "hold", "fade", "breathing", "activate", "capsBlink", "magsafeBlink"])
    }

    func testHookStoreValidationMusicVolume() {
        // musicVolume with valid threshold trigger
        var hook = Hook(hookType: "musicVolume", trigger: "80", action: "flash", theme: "", enabled: true)
        var error = HookStore.validationError(for: hook, themes: ["Yawn", "Pulse"])
        XCTAssertNil(error, "Valid musicVolume should have no error")

        // musicVolume with invalid threshold
        hook.trigger = "150"
        error = HookStore.validationError(for: hook, themes: ["Yawn", "Pulse"])
        XCTAssertNotNil(error, "Volume > 100 should fail")

        hook.trigger = "-5"
        error = HookStore.validationError(for: hook, themes: ["Yawn", "Pulse"])
        XCTAssertNotNil(error, "Negative volume should fail")

        hook.trigger = ""
        error = HookStore.validationError(for: hook, themes: ["Yawn", "Pulse"])
        // Empty trigger should be valid for musicVolume (disabled)
        XCTAssertNil(error, "Empty trigger should be valid")
    }

    func testHookStoreValidationMusicPlaybackNew() {
        // New musicPlayback hook type validation
        var hook = Hook(hookType: "musicPlayback", trigger: "", action: "flash", theme: "", enabled: true)
        var error = HookStore.validationError(for: hook, themes: ["Yawn", "Pulse"])
        XCTAssertNil(error, "musicPlayback with empty trigger should be valid")

        hook.trigger = "com.apple.iTunes"
        error = HookStore.validationError(for: hook, themes: ["Yawn", "Pulse"])
        XCTAssertNotNil(error, "A non-empty playback trigger can never match")

        // musicPlayback with breathing action needs a theme
        hook.trigger = ""
        hook.action = "breathing"
        error = HookStore.validationError(for: hook, themes: ["Yawn", "Pulse"])
        XCTAssertNotNil(error, "breathing action needs theme for musicPlayback")
        XCTAssertTrue(error!.contains("needs a theme"))

        hook.theme = "Yawn"
        error = HookStore.validationError(for: hook, themes: ["Yawn", "Pulse"])
        XCTAssertNil(error, "musicPlayback with breathing and theme should be valid")
    }

    func testHookStoreMonitoredNames() {
        // Test the from-hooks overload with a small hand-built array.
        let sampleHooks = [
            Hook(hookType: "agentAttention", trigger: "claude", action: "breathing", theme: "Yawn", enabled: true),
            Hook(hookType: "musicVolume", trigger: "80", action: "flash", theme: "", enabled: true),
            Hook(hookType: "agentAttention", trigger: "opencode", action: "breathing", theme: "Pulse", enabled: true),
        ]
        let names = HookStore.monitoredNames(from: sampleHooks)
        XCTAssertTrue(names.contains("claude"), "Should include claude")
        XCTAssertTrue(names.contains("opencode"), "Should include opencode")
        XCTAssertFalse(names.contains("80"), "Should not include music volume trigger")
        XCTAssertFalse(names.isEmpty, "Should have monitored names")
    }

    func testHookStoreHookTypesList() {
        let types = HookStore.hookSpecs.map(\.type)
        XCTAssertTrue(types.contains("musicVolume"), "hookSpecs should contain musicVolume")
        XCTAssertTrue(types.contains("agentAttention"), "hookSpecs should contain agentAttention")
        XCTAssertTrue(types.contains("musicPlayback"), "hookSpecs should contain musicPlayback after addition")
    }

    func testHookDisplayNamesAreUserFacing() {
        for spec in HookStore.hookSpecs {
            XCTAssertNotEqual(spec.displayName, spec.type)
        }
        for action in HookStore.actions {
            XCTAssertNotEqual(HookStore.actionDisplayName(action), action)
        }
    }

    func testEmptyTriggerAllowedForEventHooks() {
        // These hooks legitimately use an empty trigger. The hook editor used
        // to reject them with a generic "trigger must not be empty" check.
        let types = ["wake", "screenLock", "screenUnlock", "fileDownload",
                     "appFrontmost", "idleThreshold", "musicVolume", "musicPlayback"]
        for type in types {
            let hook = Hook(hookType: type, trigger: "", action: "flash",
                            theme: "", enabled: true)
            XCTAssertNil(HookStore.validationError(for: hook, themes: ["Yawn"]),
                         "\(type) should allow an empty trigger")
        }
    }

    func testAgentHooksRequireTrigger() {
        let hook = Hook(hookType: "agentExit", trigger: "   ", action: "flash",
                        theme: "", enabled: true)
        XCTAssertNotNil(HookStore.validationError(for: hook, themes: ["Yawn"]))
    }

    func testBreathingHookRequiresExistingTheme() {
        let hook = Hook(hookType: "appFrontmost", trigger: "", action: "breathing",
                        theme: "Missing", enabled: true)
        let error = HookStore.validationError(for: hook, themes: ["Yawn"])
        XCTAssertNotNil(error)
        XCTAssertTrue(error!.contains("does not exist"))
    }

    func testDispatcherCooldownSkipContinuesToNextHook() {
        var dispatcher = HookDispatcher()
        let first = Hook(hookType: "wake", trigger: "", action: "flash", theme: "",
                         enabled: true, cooldown: 60)
        let second = Hook(hookType: "wake", trigger: "", action: "pulse", theme: "",
                          enabled: true)
        let now = Date()

        dispatcher.recordFired(first, now: now)
        // First hook is cooling down; the second matching hook takes the event.
        var executed: [Hook] = []
        _ = dispatcher.select(hooks: [first, second],
                              matching: { _ in true },
                              now: now.addingTimeInterval(1),
                              execute: { hook in executed.append(hook); return true })

        XCTAssertEqual(executed, [second])
        XCTAssertEqual(dispatcher.diagnostics[first]?.skipped, 1)
        XCTAssertEqual(dispatcher.diagnostics[second]?.lastFired, now.addingTimeInterval(1))
    }

    func testDispatcherExecuteFailureFallsThroughWithoutConsumingCooldown() {
        var dispatcher = HookDispatcher()
        let first = Hook(hookType: "wake", trigger: "", action: "flash", theme: "",
                         enabled: true, cooldown: 60)
        let second = Hook(hookType: "wake", trigger: "", action: "pulse", theme: "",
                          enabled: true)
        let now = Date()
        var executed: [Hook] = []

        // First hook's execute fails; the event falls through to the second.
        _ = dispatcher.select(hooks: [first, second],
                              matching: { _ in true },
                              now: now,
                              execute: { hook in executed.append(hook); return hook != first })

        XCTAssertEqual(executed, [first, second])
        // Cooldown is consumed only by the hook that actually fired.
        XCTAssertNil(dispatcher.diagnostics[first]?.lastFired)
        XCTAssertEqual(dispatcher.diagnostics[second]?.lastFired, now)

        // The failed hook is still eligible at the same instant: no cooldown
        // was consumed by its failure, so it takes the next event itself.
        executed = []
        _ = dispatcher.select(hooks: [first, second],
                              matching: { _ in true },
                              now: now,
                              execute: { hook in executed.append(hook); return true })
        XCTAssertEqual(executed, [first])
        XCTAssertEqual(dispatcher.diagnostics[first]?.lastFired, now)
    }

    func testCachedHooksReflectsSaveAndExternalMtimeBump() throws {
        // Temp-dir seam: never touches the real hooks.json, even if the
        // test is killed mid-run. The override is restored (and the cache
        // refreshed against the real file) in defer.
        let dir = FileManager.default.temporaryDirectory
            .appendingPathComponent("KBPulseHooksTests-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        let url = dir.appendingPathComponent("hooks.json")
        HookStore.hooksFileURLOverride = url
        defer {
            HookStore.hooksFileURLOverride = nil
            _ = HookStore.cachedHooks()
            try? FileManager.default.removeItem(at: dir)
        }

        let saved = [Hook(hookType: "wake", trigger: "", action: "flash", theme: "",
                          enabled: true)]
        try HookStore.save(saved)
        XCTAssertEqual(HookStore.cachedHooks(), saved)

        // External edit bypasses save(): only the bumped mtime can invalidate.
        let edited = [Hook(hookType: "wake", trigger: "", action: "pulse", theme: "",
                           enabled: true)]
        try JSONEncoder().encode(edited).write(to: url, options: .atomic)
        try FileManager.default.setAttributes([.modificationDate: Date(timeIntervalSinceNow: 60)],
                                              ofItemAtPath: url.path)
        XCTAssertEqual(HookStore.cachedHooks(), edited)
    }
}

