//
//  LEDEffectsTests.swift
//  KBPulseAppTests
//

import XCTest
@testable import KBPulse

final class LEDEffectsTests: XCTestCase {

    func testMagSafeModeRawValues() {
        XCTAssertEqual(MagSafeLEDMode.system.rawValue, 0)
        XCTAssertEqual(MagSafeLEDMode.off.rawValue, 1)
        XCTAssertEqual(MagSafeLEDMode.green.rawValue, 3)
        XCTAssertEqual(MagSafeLEDMode.orange.rawValue, 4)
        XCTAssertEqual(MagSafeLEDMode.slowBlink.rawValue, 6)
        XCTAssertEqual(MagSafeLEDMode.fastBlink.rawValue, 7)
    }

    func testMagSafeModeCLINamesRoundTrip() {
        for mode in MagSafeLEDMode.allCases {
            XCTAssertEqual(MagSafeLEDMode(cliName: mode.cliName), mode)
        }
        XCTAssertNil(MagSafeLEDMode(cliName: "red"))
        XCTAssertNil(MagSafeLEDMode(cliName: ""))
    }

    func testSMCRequestLayout() {
        let buffer = SMCRequest.make(key: "ACLC", command: SMCRequest.commandWrite, value: 4)
        XCTAssertEqual(buffer.count, SMCRequest.size)
        XCTAssertEqual(Array(buffer[0..<4]), [UInt8(ascii: "C"), UInt8(ascii: "L"), UInt8(ascii: "C"), UInt8(ascii: "A")])
        XCTAssertEqual(buffer[42], SMCRequest.commandWrite)
        XCTAssertEqual(buffer[48], 4)
    }

    func testSMCRequestKeyInfoCopy() {
        var response = [UInt8](repeating: 0, count: SMCRequest.size)
        response[28] = 1
        let info = SMCRequest.keyInfo(of: response)
        XCTAssertEqual(info.count, 9)
        XCTAssertEqual(SMCRequest.dataSize(of: response), 1)
        let request = SMCRequest.make(key: "ACLC", command: SMCRequest.commandRead, keyInfo: info)
        XCTAssertEqual(Array(request[28..<37]), info)
    }

    func testSMCRequestResultAndValue() {
        var buffer = [UInt8](repeating: 0, count: SMCRequest.size)
        buffer[40] = 0x84
        buffer[48] = 3
        XCTAssertEqual(SMCRequest.result(of: buffer), 0x84)
        XCTAssertEqual(SMCRequest.value(of: buffer), 3)
    }

    func testHookActionsIncludeLED() {
        XCTAssertTrue(HookStore.allowedActions(for: "agentExit").contains("capsBlink"))
        XCTAssertTrue(HookStore.allowedActions(for: "agentExit").contains("magsafeBlink"))
        XCTAssertTrue(HookStore.allowedActions(for: "wake").contains("capsBlink"))
    }

    func testMagSafeWriteAcknowledgement() {
        XCTAssertTrue(MagSafeLED.writeAcknowledged(krSuccess: true, resultByte: 0))
        XCTAssertFalse(MagSafeLED.writeAcknowledged(krSuccess: true, resultByte: 0x89))
        XCTAssertFalse(MagSafeLED.writeAcknowledged(krSuccess: false, resultByte: 0))
        XCTAssertFalse(MagSafeLED.writeAcknowledged(krSuccess: false, resultByte: 0x89))
    }

    func testMagSafeBlinkRawValues() {
        XCTAssertEqual(MagSafeLED.blinkRawValues, [6, 7, 0x19, 0x25])
    }

    func testCapsBlinkCycleParsing() {
        XCTAssertEqual(CapsLockLED.blinkCycles(argument: nil), 3)
        XCTAssertEqual(CapsLockLED.blinkCycles(argument: "1"), 1)
        XCTAssertEqual(CapsLockLED.blinkCycles(argument: "10"), 10)
        XCTAssertNil(CapsLockLED.blinkCycles(argument: "0"))
        XCTAssertNil(CapsLockLED.blinkCycles(argument: "-3"))
        XCTAssertNil(CapsLockLED.blinkCycles(argument: "11"))
        XCTAssertNil(CapsLockLED.blinkCycles(argument: "abc"))
        XCTAssertNil(CapsLockLED.blinkCycles(argument: ""))
    }
}