//
//  RuntimeLogicTests.swift
//  KBPulseAppTests
//
//  Theme timeline, seeding and system volume client tests. Split from KBPulseAppTests.swift by subject class.
//

import XCTest
@testable import KBPulse

// MARK: - Theme timeline

final class ThemeTimelineTests: XCTestCase {

    func testTimelineFadesThenHolds() {
        let timeline = ThemeTimeline(animations: [
            Theme.Animation(name: "In", brightness: 1, fadeDuration: 100, delay: 50),
            Theme.Animation(name: "Out", brightness: 0, fadeDuration: 200, delay: 0),
        ])

        XCTAssertEqual(timeline.duration, 350)
        XCTAssertEqual(timeline.steps.map(\.startTime), [0, 150])
        XCTAssertEqual(timeline.brightness(at: 0), 0)
        XCTAssertEqual(timeline.brightness(at: 50), 0.5)
        XCTAssertEqual(timeline.brightness(at: 100), 1)
        XCTAssertEqual(timeline.brightness(at: 150), 1)
        XCTAssertEqual(timeline.brightness(at: 250), 0.5)
        XCTAssertEqual(timeline.brightness(at: 350), 0)
    }

    func testTimelineKeepsFractionalDurations() {
        let timeline = ThemeTimeline(animations: [
            Theme.Animation(name: "Slow", brightness: 1, fadeDuration: 1000.5, delay: 0.25),
        ])

        XCTAssertEqual(timeline.duration, 1000.75)
        XCTAssertEqual(timeline.steps.first?.fadeDuration, 1000.5)
    }

    func testTimelineRepeatsAndJittersDeterministically() {
        let animation = Theme.Animation(
            name: "Beat",
            brightness: 1,
            fadeDuration: 100,
            delay: 200,
            haptic: .click,
            repeatCount: 3,
            jitter: 0.5
        )
        let first = ThemeTimeline(animations: [animation])
        let second = ThemeTimeline(animations: [animation])

        XCTAssertEqual(first.steps.count, 3)
        XCTAssertEqual(first, second)
        XCTAssertTrue(first.steps.allSatisfy { $0.haptic == .click })
        XCTAssertTrue(first.steps.allSatisfy { $0.delay >= 100 && $0.delay <= 300 })
    }
}

// MARK: - Seeding

final class SeedingTests: XCTestCase {

    func testInitialThemesSeedOnlyOnce() throws {
        let dir = FileManager.default.temporaryDirectory
            .appendingPathComponent("KBPulseSeed-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        let suite = "KBPulseSeed-\(UUID().uuidString)"
        let defaults = UserDefaults(suiteName: suite)!
        defer {
            try? FileManager.default.removeItem(at: dir)
            defaults.removePersistentDomain(forName: suite)
        }

        ThemeStore.seedInitialThemesIfNeeded(in: dir, defaults: defaults)
        let yawn = dir.appendingPathComponent("Yawn.json")
        let pulse = dir.appendingPathComponent("Pulse.json")
        XCTAssertTrue(FileManager.default.fileExists(atPath: yawn.path))
        XCTAssertTrue(FileManager.default.fileExists(atPath: pulse.path))

        try FileManager.default.removeItem(at: yawn)
        ThemeStore.seedInitialThemesIfNeeded(in: dir, defaults: defaults)
        XCTAssertFalse(FileManager.default.fileExists(atPath: yawn.path))
    }

    func testInitialSeedingLeavesExistingLibraryAlone() throws {
        let dir = FileManager.default.temporaryDirectory
            .appendingPathComponent("KBPulseSeed-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        let suite = "KBPulseSeed-\(UUID().uuidString)"
        let defaults = UserDefaults(suiteName: suite)!
        defer {
            try? FileManager.default.removeItem(at: dir)
            defaults.removePersistentDomain(forName: suite)
        }

        try ThemeStore.write(Theme.defaultYawn, to: dir.appendingPathComponent("Custom.json"))
        ThemeStore.seedInitialThemesIfNeeded(in: dir, defaults: defaults)
        XCTAssertFalse(FileManager.default.fileExists(atPath: dir.appendingPathComponent("Pulse.json").path))
    }
}

// MARK: - System volume client

final class SystemVolumeClientTests: XCTestCase {

    func testSystemVolumeClientReturnsUnitRange() {
        // nil is the documented unavailable case (sandbox/CI/headless: no
        // readable output device). That branch is named explicitly here; it
        // asserts nothing about range because no value exists to check.
        // When a volume is present it must be finite and in the unit range.
        if let volume = SystemVolumeClient.systemOutputVolume() {
            XCTAssertTrue(volume.isFinite)
            XCTAssertTrue((0...1).contains(volume), "volume \(volume) outside 0...1")
        }
    }
}

