//
//  ReactiveEngineTests.swift
//  KBPulseAppTests
//
//  ReactiveEngine.brightness() envelope tests. Split from KBPulseAppTests.swift by subject class.
//

import XCTest
@testable import KBPulse

// MARK: - ReactiveEngine.brightness()

final class BrightnessEnvelopeTests: XCTestCase {

    func testBrightnessRestingState() {
        // When amount is 0, should return floor
        let result = ReactiveEngine.brightness(elapsedMS: 100, amount: 0, floor: 0.3, decay: 400)
        XCTAssertEqual(result, 0.3, accuracy: 0.001)
    }

    func testBrightnessZeroDecay() {
        // When decay is 0, brightness should stay at floor
        let result = ReactiveEngine.brightness(elapsedMS: 100, amount: 0.7, floor: 0.1, decay: 0)
        XCTAssertEqual(result, 0.1, accuracy: 0.001)
    }

    func testBrightnessNegativeElapsed() {
        // Negative elapsed should return floor
        let result = ReactiveEngine.brightness(elapsedMS: -10, amount: 0.7, floor: 0.2, decay: 400)
        XCTAssertEqual(result, 0.2, accuracy: 0.001)
    }

    func testBrightnessBeforeDecayCompletes() {
        // Within decay period: brightness = floor + amount * (1 - elapsed/decay)
        // elapsed = 200, decay = 400, amount = 0.7, floor = 0.1
        // result = 0.1 + 0.7 * (1 - 200/400) = 0.45
        let result = ReactiveEngine.brightness(elapsedMS: 200, amount: 0.7, floor: 0.1, decay: 400)
        XCTAssertEqual(result, 0.45, accuracy: 0.001)
    }

    func testBrightnessAtDecayStart() {
        // At start of decay (elapsed = 0): brightness = floor + amount
        let result = ReactiveEngine.brightness(elapsedMS: 0, amount: 0.7, floor: 0.1, decay: 400)
        XCTAssertEqual(result, 0.8, accuracy: 0.001)
    }

    func testBrightnessCappedAtOne() {
        // Result capped at 1.0
        let result = ReactiveEngine.brightness(elapsedMS: 10, amount: 0.9, floor: 0.5, decay: 400)
        XCTAssertEqual(result, 1.0, accuracy: 0.001)
    }

    func testBrightnessAfterDecayCompletes() {
        // After decay period, returns floor
        let result = ReactiveEngine.brightness(elapsedMS: 500, amount: 0.7, floor: 0.2, decay: 400)
        XCTAssertEqual(result, 0.2, accuracy: 0.001)
    }
}

