//
//  ThemeCodecTests.swift
//  KBPulseAppTests
//
//  Theme validation and codec round-trip tests. Split from KBPulseAppTests.swift by subject class.
//

import XCTest
@testable import KBPulse

// MARK: - Theme validation

final class ThemeValidationTests: XCTestCase {

    func testThemeValidationAcceptsMinimalTheme() {
        let theme: [String: Any] = [
            "Name": "Test",
            "Animations": [
                ["Name": "Fade", "Brightness": 1.0, "Fade Duration": 1000, "Delay": 0],
            ],
        ]
        XCTAssertTrue(Theme(dictionary: theme).validate().isEmpty)
    }

    func testThemeValidationRejectsNonThemeJSON() {
        XCTAssertFalse(Theme(dictionary: ["name": "package.json"]).validate().isEmpty)
        XCTAssertFalse(Theme(dictionary: ["Name": "No Content"]).validate().isEmpty)
        XCTAssertFalse(Theme(dictionary: [
            "Name": "Bad Brightness",
            "Animations": [["Brightness": 2.0]],
        ]).validate().isEmpty)
    }

    func testReactiveModeKeepsValuesForValidation() {
        let theme = Theme(dictionary: [
            "Name": "Bad Reactive",
            "Reactive": [
                "Bump": 4.0,
                "Floor": -1.0,
                "Decay Duration": -50,
                "Space Bump": 3.0,
            ],
        ])
        XCTAssertEqual(theme.reactive?.bump, 4.0)
        XCTAssertEqual(theme.reactive?.floor, -1.0)
        XCTAssertEqual(theme.reactive?.decay, -50)
        XCTAssertEqual(theme.reactive?.spaceBump, 3.0)
        XCTAssertFalse(theme.validate().isEmpty)
    }

    func testThemeValidationRequiresAnimationNamesAndValidURLs() {
        let theme = Theme(dictionary: [
            "Name": "Test",
            "Homepage": "example.com",
            "Animations": [["Brightness": 1, "Fade Duration": 100, "Delay": 0]],
        ])
        let issues = theme.validate()
        XCTAssertTrue(issues.contains { $0.path == .homepage })
        XCTAssertTrue(issues.contains { $0.path == .animation(theme.animations[0].id) })
        XCTAssertTrue(issues.contains { $0.label == "Animations[0]" })
    }

    func testThemeTemplatesProduceValidThemes() {
        for template in ThemeTemplate.allCases {
            let theme = template.theme(named: "Template")
            XCTAssertTrue(theme.validate().isEmpty, "\(template) should be valid")
        }
    }

    func testBundledThemesAreValidAndUnique() {
        XCTAssertFalse(BundledThemes.all.isEmpty)
        XCTAssertEqual(Set(BundledThemes.all.map(\.theme.name)).count, BundledThemes.all.count)
        for bundled in BundledThemes.all {
            let issues = bundled.theme.validate().map(\.description).joined(separator: "\n")
            XCTAssertTrue(issues.isEmpty, "\(bundled.theme.name): \(issues)")
        }
    }
}

// MARK: - Theme codec round trips

final class ThemeCodecTests: XCTestCase {

    func testReactionBumpMapping() {
        XCTAssertEqual(ReactiveMode.bump(forVerticalFraction: 0, floor: 0), 1, accuracy: 0.001)
        XCTAssertEqual(ReactiveMode.bump(forVerticalFraction: 1, floor: 0), 0, accuracy: 0.001)
        XCTAssertEqual(ReactiveMode.bump(forVerticalFraction: 0, floor: 0.5), 1, accuracy: 0.001)
        XCTAssertEqual(ReactiveMode.bump(forVerticalFraction: 0.5, floor: 0.5), 0, accuracy: 0.001)
        XCTAssertEqual(ReactiveMode.bump(forVerticalFraction: 0.5, floor: 0.8), 0, accuracy: 0.001)
        XCTAssertEqual(ReactiveMode.bump(forVerticalFraction: -1, floor: 2), 0, accuracy: 0.001)
    }

    func testThemePreservesUnknownKeysAndFractionalDurations() throws {
        let theme = Theme(dictionary: [
            "Name": "Test",
            "Custom": ["nested": true],
            "Animations": [[
                "Name": "Fade",
                "Brightness": 1,
                "Fade Duration": 1000.5,
                "Delay": 0.25,
                "Animation Extra": "kept",
            ]],
        ])
        XCTAssertEqual(theme.animations.first?.fadeDuration, 1000.5)
        XCTAssertEqual(theme.animations.first?.delay, 0.25)
        let roundTrip = Theme(dictionary: theme.dictionary())
        XCTAssertEqual(roundTrip.unknown["Custom"] as? [String: Bool], ["nested": true])
        XCTAssertEqual(roundTrip.animations.first?.unknown["Animation Extra"] as? String, "kept")
        XCTAssertEqual(roundTrip.animations.first?.fadeDuration, 1000.5)
    }

    func testThemeHapticsRoundTrip() {
        var theme = Theme.defaultYawn
        theme.haptics = true
        XCTAssertEqual(Theme(dictionary: theme.dictionary()).haptics, true)

        var off = Theme.defaultYawn
        off.haptics = false
        XCTAssertNil(off.dictionary()["Haptics"])
    }

    func testThemeExpansionFieldsRoundTrip() {
        let theme = Theme(dictionary: [
            "Name": "Expanded",
            "Animations": [[
                "Name": "Thump",
                "Brightness": 1.0,
                "Fade Duration": 100.0,
                "Delay": 200.0,
                "Haptic": "thump",
                "Repeat": 3,
                "Jitter": 0.25,
            ]],
            "Reactive": [
                "Enabled": true,
                "Tab Bump": 0.33,
                "Escape Bump": 0.44,
                "Delete Bump": 0.55,
                "Navigation Bump": 0.66,
                "Blend": true,
                "Idle Dim": 4000.0,
            ],
        ])
        XCTAssertEqual(theme.animations[0].haptic, .thump)
        XCTAssertEqual(theme.animations[0].repeatCount, 3)
        XCTAssertEqual(theme.animations[0].jitter, 0.25)
        XCTAssertEqual(theme.reactive?.tabBump, 0.33)
        XCTAssertEqual(theme.reactive?.escapeBump, 0.44)
        XCTAssertEqual(theme.reactive?.deleteBump, 0.55)
        XCTAssertEqual(theme.reactive?.navigationBump, 0.66)
        XCTAssertEqual(theme.reactive?.blend, true)
        XCTAssertEqual(theme.reactive?.idleDim, 4000)

        let roundTrip = Theme(dictionary: theme.dictionary())
        XCTAssertEqual(roundTrip.animations[0].haptic, .thump)
        XCTAssertEqual(roundTrip.animations[0].repeatCount, 3)
        XCTAssertEqual(roundTrip.reactive?.blend, true)
        XCTAssertEqual(roundTrip.reactive?.idleDim, 4000)
    }

    func testReactiveIsNilWhenDisabledOrAbsent() {
        let disabled = Theme(dictionary: [
            "Name": "Off",
            "Reactive": ["Enabled": false, "Bump": 0.5],
        ])
        XCTAssertNil(disabled.reactive)
        XCTAssertEqual(
            disabled.dictionary()["Reactive"] as? NSDictionary,
            NSDictionary(dictionary: ["Enabled": false, "Bump": 0.5])
        )
        XCTAssertNil(Theme(dictionary: disabled.dictionary()).reactive)
        XCTAssertEqual(disabled.restoredReactiveMode()?.bump, 0.5)

        let absent = Theme(dictionary: ["Name": "Plain"])
        XCTAssertNil(absent.reactive)
        XCTAssertNil(absent.dictionary()["Reactive"])

        let enabled = Theme(dictionary: [
            "Name": "On",
            "Reactive": ["Enabled": true, "Bump": 0.5],
        ])
        XCTAssertNotNil(enabled.reactive)
        XCTAssertEqual(enabled.reactive?.bump, 0.5)
        let reactiveDict = enabled.dictionary()["Reactive"] as? [String: Any]
        XCTAssertNotNil(reactiveDict)
        XCTAssertNil(reactiveDict?["Enabled"])
    }
}

