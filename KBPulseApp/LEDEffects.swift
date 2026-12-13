//
//  LEDEffects.swift
//  KBPulseApp
//
//  Caps Lock and MagSafe LED effects. Compiled into both the app and the
//  kbpulse CLI: the CLI runs these directly in its own process, which is
//  what makes "sudo kbpulse magsafe green" work. SMC ACLC writes need
//  root, so the unprivileged app can only report that they did not stick.
//

import Foundation
import IOKit
import IOKit.hid

// MARK: - MagSafe LED (SMC ACLC)

/// MagSafe LED modes. Raw values are the SMC ACLC byte values; only steady
/// green/orange exist on the hardware, blinking is an orange hardware blink.
enum MagSafeLEDMode: UInt8, CaseIterable, Identifiable {
    case system = 0
    case off = 1
    case green = 3
    case orange = 4
    case slowBlink = 6
    case fastBlink = 7

    var id: UInt8 { rawValue }

    var displayName: String {
        switch self {
        case .system: return "System"
        case .off: return "Off"
        case .green: return "Green"
        case .orange: return "Orange"
        case .slowBlink: return "Slow blink"
        case .fastBlink: return "Fast blink"
        }
    }

    /// Spelling accepted by "kbpulse magsafe <mode>".
    var cliName: String {
        switch self {
        case .system: return "system"
        case .off: return "off"
        case .green: return "green"
        case .orange: return "orange"
        case .slowBlink: return "slow-blink"
        case .fastBlink: return "fast-blink"
        }
    }

    init?(cliName: String) {
        switch cliName {
        case "system": self = .system
        case "off": self = .off
        case "green": self = .green
        case "orange": self = .orange
        case "slow-blink": self = .slowBlink
        case "fast-blink": self = .fastBlink
        default: return nil
        }
    }
}

/// Outcome of an ACLC write, verified by reading the key back.
enum MagSafeSetResult: Equatable {
    /// The write was acknowledged and the read-back matches (for .system,
    /// the LED is steady: 0 means the system decides the color, so a
    /// denied steady write is indistinguishable from an accepted one).
    case applied
    /// No ACLC key: this Mac has no controllable MagSafe LED.
    case unsupported
    /// The write was not acknowledged (SMC writes need root, so this is
    /// the expected result unprivileged) or the read-back kept the old
    /// value.
    case notStuck(currentRaw: UInt8?)
    /// The SMC could not be reached or read (transient); LED state unknown.
    case unreadable
}

/// Pure SMC request-buffer layout for the 80-byte AppleSMC struct-method
/// ABI. The key is stored reversed (big-endian order in memory), the
/// command byte sits at offset 42, the result byte at 40, keyInfo at
/// 28..<37, and the value byte at 48. Read/write requests must carry the
/// keyInfo bytes returned by getKeyInfo or the SMC answers result 0x89.
enum SMCRequest {
    static let size = 80
    static let commandRead: UInt8 = 5
    static let commandWrite: UInt8 = 6
    static let commandKeyInfo: UInt8 = 9

    static func make(key: String, command: UInt8, keyInfo: [UInt8]? = nil, value: UInt8? = nil) -> [UInt8] {
        var buffer = [UInt8](repeating: 0, count: size)
        let keyBytes = Array(key.utf8)
        guard keyBytes.count == 4 else { return buffer }
        buffer[0] = keyBytes[3]
        buffer[1] = keyBytes[2]
        buffer[2] = keyBytes[1]
        buffer[3] = keyBytes[0]
        buffer[42] = command
        if let keyInfo {
            let slice = keyInfo.count >= 37 ? Array(keyInfo[28..<37]) : keyInfo
            if slice.count == 9 {
                for (offset, byte) in slice.enumerated() { buffer[28 + offset] = byte }
            }
        }
        if let value { buffer[48] = value }
        return buffer
    }

    static func result(of buffer: [UInt8]) -> UInt8 {
        buffer.count > 40 ? buffer[40] : 0xFF
    }

    static func value(of buffer: [UInt8]) -> UInt8 {
        buffer.count > 48 ? buffer[48] : 0
    }

    static func keyInfo(of buffer: [UInt8]) -> [UInt8] {
        guard buffer.count >= 37 else { return [] }
        return Array(buffer[28..<37])
    }

    /// Little-endian dataSize at offset 28 of a getKeyInfo response.
    static func dataSize(of buffer: [UInt8]) -> UInt32 {
        guard buffer.count >= 32 else { return 0 }
        return UInt32(buffer[28]) | UInt32(buffer[29]) << 8 | UInt32(buffer[30]) << 16 | UInt32(buffer[31]) << 24
    }
}

/// Minimal AppleSMC client for the ACLC key. Each call opens the service,
/// runs one struct-method exchange, and closes it; calls are rare and the
/// service is cheap to open.
struct MagSafeLED {
    private static let key = "ACLC"

    /// ACLC bytes that mean hardware blinking, including the
    /// blink-then-off codes that have no MagSafeLEDMode case.
    static let blinkRawValues: [UInt8] = [MagSafeLEDMode.slowBlink.rawValue, MagSafeLEDMode.fastBlink.rawValue, 0x19, 0x25]

    /// Pure write-acknowledgement decision: the transport succeeded
    /// AND the SMC result byte is 0. Neither half alone counts.
    static func writeAcknowledged(krSuccess: Bool, resultByte: UInt8) -> Bool {
        krSuccess && resultByte == 0
    }

    private enum KeyInfoAccess {
        case found([UInt8])
        case notFound
        case failed
    }

    /// True when ACLC exists with the expected one-byte ui8 shape.
    var isSupported: Bool {
        if case .found = keyInfoAccess() { return true }
        return false
    }

    /// Launch-time ACLC presence, distinguishing a genuinely absent
    /// key from a transient SMC failure.
    enum SupportState {
        case supported
        case unsupported
        case unknown
    }

    func supportState() -> SupportState {
        switch keyInfoAccess() {
        case .found: return .supported
        case .notFound: return .unsupported
        case .failed: return .unknown
        }
    }

    /// Current ACLC byte, or nil when the key is missing/unreadable.
    func currentRawValue() -> UInt8? {
        guard case .found(let info) = keyInfoAccess() else { return nil }
        guard let response = call(SMCRequest.make(key: Self.key, command: SMCRequest.commandRead, keyInfo: info)),
              SMCRequest.result(of: response) == 0 else { return nil }
        return SMCRequest.value(of: response)
    }

    func set(_ mode: MagSafeLEDMode) -> MagSafeSetResult {
        let info: [UInt8]
        switch keyInfoAccess() {
        case .notFound: return .unsupported
        case .failed: return .unreadable
        case .found(let found): info = found
        }
        guard let (writeResponse, writeResult) = callStatus(SMCRequest.make(key: Self.key, command: SMCRequest.commandWrite, keyInfo: info, value: mode.rawValue)) else {
            return .unreadable
        }
        // A nonzero IOReturn (non-root writes fail not-privileged) means
        // the write did not stick even when the zeroed output buffer
        // shows result 0; the read-back below still works. A nil call
        // (service/open failure) stays unreadable above.
        let acknowledged = Self.writeAcknowledged(krSuccess: writeResult == kIOReturnSuccess, resultByte: SMCRequest.result(of: writeResponse))
        guard let readBack = currentRawValue() else { return .unreadable }
        guard acknowledged else { return .notStuck(currentRaw: readBack) }
        if mode == .system {
            // 0 means "system decides": the read-back then reports the
            // actual steady color, so a blink code means it did not stick.
            return Self.blinkRawValues.contains(readBack) ? .notStuck(currentRaw: readBack) : .applied
        }
        return readBack == mode.rawValue ? .applied : .notStuck(currentRaw: readBack)
    }

    private func keyInfoAccess() -> KeyInfoAccess {
        guard let response = call(SMCRequest.make(key: Self.key, command: SMCRequest.commandKeyInfo)) else { return .failed }
        switch SMCRequest.result(of: response) {
        case 0:
            return SMCRequest.dataSize(of: response) == 1 ? .found(SMCRequest.keyInfo(of: response)) : .failed
        case 0x84: // Key not found: no ACLC on this Mac.
            return .notFound
        default:
            return .failed
        }
    }

    private func call(_ input: [UInt8]) -> [UInt8]? {
        let service = IOServiceGetMatchingService(kIOMainPortDefault, IOServiceMatching("AppleSMC"))
        guard service != IO_OBJECT_NULL else { return nil }
        defer { IOObjectRelease(service) }
        var connection: io_connect_t = 0
        guard IOServiceOpen(service, mach_task_self_, 0, &connection) == kIOReturnSuccess else { return nil }
        defer { IOServiceClose(connection) }
        guard let (output, result) = callStatus(input, connection: connection) else { return nil }
        return result == kIOReturnSuccess ? output : nil
    }

    /// One struct-method exchange on an already-open connection, keeping
    /// the IOReturn: SMC writes report not-privileged there even though
    /// the (zeroed) output buffer looks like a successful response.
    private func callStatus(_ input: [UInt8], connection: io_connect_t) -> ([UInt8], IOReturn)? {
        var output = [UInt8](repeating: 0, count: SMCRequest.size)
        var outputSize = SMCRequest.size
        let result = input.withUnsafeBufferPointer { inPointer in
            output.withUnsafeMutableBufferPointer { outPointer in
                IOConnectCallStructMethod(connection, 2, inPointer.baseAddress, input.count, outPointer.baseAddress, &outputSize)
            }
        }
        return (output, result)
    }

    private func callStatus(_ input: [UInt8]) -> ([UInt8], IOReturn)? {
        let service = IOServiceGetMatchingService(kIOMainPortDefault, IOServiceMatching("AppleSMC"))
        guard service != IO_OBJECT_NULL else { return nil }
        defer { IOObjectRelease(service) }
        var connection: io_connect_t = 0
        guard IOServiceOpen(service, mach_task_self_, 0, &connection) == kIOReturnSuccess else { return nil }
        defer { IOServiceClose(connection) }
        return callStatus(input, connection: connection)
    }
}

// MARK: - Caps Lock LED (IOHID)

/// Built-in keyboard Caps Lock LED via IOHID. Setting the LED value only
/// changes the lamp; it never changes the actual Caps Lock input state,
/// and the physical key overwrites the lamp when pressed.
enum CapsLockLED {
    /// Blinks the LED `cycles` times and restores the value read after
    /// opening the device. Synchronous; callers pass a background queue.
    /// - Returns: false when no built-in caps LED exists or opening it fails.
    static func blink(cycles: Int, interval: Double, cancelled: () -> Bool = { false }) -> Bool {
        for (device, element) in candidates() {
            guard IOHIDDeviceOpen(device, IOOptionBits(kIOHIDOptionsTypeNone)) == kIOReturnSuccess else { continue }
            defer { IOHIDDeviceClose(device, IOOptionBits(kIOHIDOptionsTypeNone)) }
            return blinkOpened(device: device, element: element, cycles: cycles, interval: interval, cancelled: cancelled)
        }
        return false
    }

    /// CLI cycle count: default 3, valid range 1...10, nil when invalid.
    static func blinkCycles(argument: String?) -> Int? {
        guard let argument else { return 3 }
        guard let parsed = Int(argument), (1...10).contains(parsed) else { return nil }
        return parsed
    }

    private static func blinkOpened(device: IOHIDDevice, element: IOHIDElement, cycles: Int, interval: Double, cancelled: () -> Bool) -> Bool {
        // Snapshot the Caps Lock input BEFORE the LED original, so a
        // press landing between the two reads is still detected below.
        let inputElement = capsLockInputElement(device: device)
        let inputBefore = inputElement.flatMap { currentValue(device: device, element: $0) }
        // Unknown original: leave the lamp alone instead of guessing off.
        guard let original = currentValue(device: device, element: element) else { return false }
        var ok = true
        var lastWritten: Int64?
        loop: for _ in 0..<max(cycles, 0) {
            if cancelled() { break }
            guard set(1, device: device, element: element) else { ok = false; break }
            lastWritten = 1
            if sleepCancelled(interval, cancelled) { break loop }
            guard set(0, device: device, element: element) else { ok = false; break }
            lastWritten = 0
            if sleepCancelled(interval, cancelled) { break loop }
        }
        // A Caps Lock press during the blink changes the real state behind
        // us. Restoring the pre-blink lamp would then contradict it (the
        // LED element alone cannot tell: our own writes move it too), so
        // compare the Caps Lock input element before/after instead.
        let inputAfter = inputElement.flatMap { currentValue(device: device, element: $0) }
        if inputElement != nil {
            // Input present but unreadable, or changed: a press may
            // have happened, and restoring could contradict it.
            guard let inputBefore, let inputAfter, inputAfter == inputBefore else { return ok }
        }
        guard let lastWritten, let now = currentValue(device: device, element: element) else { return ok }
        if now != lastWritten { return ok }
        _ = set(original, device: device, element: element)
        return ok
    }

    private static func sleepCancelled(_ interval: Double, _ cancelled: () -> Bool) -> Bool {
        var remaining = interval
        while remaining > 0 {
            if cancelled() { return true }
            Thread.sleep(forTimeInterval: min(remaining, 0.05))
            remaining -= 0.05
        }
        return cancelled()
    }

    /// The physical Caps Lock key element, used to detect a user press
    /// during a blink. Nil on keyboards that do not expose it.
    private static func capsLockInputElement(device: IOHIDDevice) -> IOHIDElement? {
        let matching: [String: Any] = [
            kIOHIDElementUsagePageKey: kHIDPage_KeyboardOrKeypad,
            kIOHIDElementUsageKey: kHIDUsage_KeyboardCapsLock,
        ]
        return (IOHIDDeviceCopyMatchingElements(device, matching as CFDictionary, IOOptionBits(kIOHIDOptionsTypeNone)) as? [IOHIDElement])?.first
    }

    /// Every keyboard with a Caps Lock LED element, built-ins first.
    /// blink tries each in order, so a preferred device that fails to
    /// open falls back instead of giving up.
    private static func candidates() -> [(device: IOHIDDevice, element: IOHIDElement)] {
        let manager = IOHIDManagerCreate(kCFAllocatorDefault, IOOptionBits(kIOHIDOptionsTypeNone))
        let matching: [String: Any] = [
            kIOHIDDeviceUsagePageKey: kHIDPage_GenericDesktop,
            kIOHIDDeviceUsageKey: kHIDUsage_GD_Keyboard,
        ]
        IOHIDManagerSetDeviceMatching(manager, matching as CFDictionary)
        guard let deviceSet = IOHIDManagerCopyDevices(manager) else { return [] }
        let devices = (deviceSet as NSSet).allObjects.map { $0 as! IOHIDDevice }
        var preferred: [(device: IOHIDDevice, element: IOHIDElement)] = []
        var rest: [(device: IOHIDDevice, element: IOHIDElement)] = []
        for device in devices {
            let elementMatching: [String: Any] = [
                kIOHIDElementUsagePageKey: kHIDPage_LEDs,
                kIOHIDElementUsageKey: kHIDUsage_LED_CapsLock,
            ]
            guard let elements = IOHIDDeviceCopyMatchingElements(device, elementMatching as CFDictionary, IOOptionBits(kIOHIDOptionsTypeNone)) as? [IOHIDElement],
                  let element = elements.first else { continue }
            let builtIn = IOHIDDeviceGetProperty(device, kIOHIDBuiltInKey as CFString) as? Bool ?? false
            let product = IOHIDDeviceGetProperty(device, kIOHIDProductKey as CFString) as? String ?? ""
            if builtIn || product.contains("Apple Internal Keyboard") {
                preferred.append((device, element))
            } else {
                rest.append((device, element))
            }
        }
        return preferred + rest
    }

    private static func currentValue(device: IOHIDDevice, element: IOHIDElement) -> Int64? {
        let valuePtr = UnsafeMutablePointer<Unmanaged<IOHIDValue>>.allocate(capacity: 1)
        defer { valuePtr.deinitialize(count: 1); valuePtr.deallocate() }
        guard IOHIDDeviceGetValue(device, element, valuePtr) == kIOReturnSuccess else { return nil }
        return Int64(IOHIDValueGetIntegerValue(valuePtr.pointee.takeUnretainedValue()))
    }

    @discardableResult
    private static func set(_ value: Int64, device: IOHIDDevice, element: IOHIDElement) -> Bool {
        let hidValue = IOHIDValueCreateWithIntegerValue(kCFAllocatorDefault, element, 0, CFIndex(value))
        return IOHIDDeviceSetValue(device, element, hidValue) == kIOReturnSuccess
    }
}

// MARK: - LED service (app side)

/// Serializes LED work off the main thread and tracks what this process
/// changed, so termination can hand the MagSafe LED back to the system.
/// Caps blinks restore themselves; a MagSafe blink restores after a delay.
final class LEDService {
    static let shared = LEDService()

    // Caps blinks sleep for seconds; MagSafe writes are short SMC
    // exchanges. Separate queues keep a blink from freezing MagSafe
    // picks and quit on the main thread.
    private let capsQueue = DispatchQueue(label: "com.ethanrdoesmc.kbpulse.led.caps")
    private let magSafeQueue = DispatchQueue(label: "com.ethanrdoesmc.kbpulse.led.magsafe")
    private var capsBlinkInFlight = false
    private let capsStateLock = NSLock()
    private var capsGeneration = 0
    private var capsStopRequested = false
    private var capsBlinkDone: DispatchSemaphore?
    private var lastAppliedMagSafeMode: MagSafeLEDMode?
    private var magSafeRestoreWork: DispatchWorkItem?

    private init() {}

    /// Starts a caps blink on the caps queue unless one is already running.
    /// The completion fires on the caps queue. Each call bumps a
    /// generation counter: a queued blink superseded (or invalidated
    /// by restoreAll) before it starts sees a stale generation,
    /// reports cancelled, and never touches the lamp.
    func blinkCapsLock(completion: @escaping (Bool) -> Void) {
        capsStateLock.lock()
        capsStopRequested = false
        capsGeneration += 1
        let generation = capsGeneration
        let done = DispatchSemaphore(value: 0)
        capsBlinkDone = done
        capsStateLock.unlock()
        capsQueue.async { [weak self] in
            guard let self else {
                done.signal()
                completion(false)
                return
            }
            guard !self.capsBlinkInFlight else {
                done.signal()
                completion(false)
                return
            }
            self.capsBlinkInFlight = true
            defer {
                self.capsBlinkInFlight = false
                self.capsStateLock.lock()
                if self.capsBlinkDone === done { self.capsBlinkDone = nil }
                self.capsStateLock.unlock()
                done.signal()
            }
            let cancelled = { [weak self] in
                guard let self else { return true }
                self.capsStateLock.lock()
                defer { self.capsStateLock.unlock() }
                return self.capsStopRequested || generation != self.capsGeneration
            }
            if cancelled() {
                completion(false)
                return
            }
            let ok = CapsLockLED.blink(cycles: 3, interval: 0.5, cancelled: cancelled)
            completion(ok)
        }
    }

    private func invalidateCapsBlink() {
        capsStateLock.lock()
        capsStopRequested = true
        capsGeneration += 1
        capsStateLock.unlock()
    }

    /// Writes a MagSafe mode and remembers it only when the read-back
    /// verified, so restoreAll never claims a change that did not
    /// happen. Asynchronous: the completion fires on the MagSafe
    /// queue, so callers on the main thread never wait on the SMC.
    func setMagSafe(_ mode: MagSafeLEDMode, completion: @escaping (MagSafeSetResult) -> Void) {
        magSafeQueue.async { [weak self] in
            guard let self else {
                completion(.unreadable)
                return
            }
            completion(self.applyMagSafeSync(mode))
        }
    }

    /// The MagSafe write itself. Only call on magSafeQueue. An
    /// explicit mode wins over a pending blink restore.
    private func applyMagSafeSync(_ mode: MagSafeLEDMode) -> MagSafeSetResult {
        magSafeRestoreWork?.cancel()
        magSafeRestoreWork = nil
        let result = MagSafeLED().set(mode)
        if result == .applied { lastAppliedMagSafeMode = mode }
        return result
    }

    /// Hardware slow-blink for a hook flash, restored to System after
    /// 15 seconds. The completion fires on the MagSafe queue with
    /// whether the write verified.
    func blinkMagSafe(completion: @escaping (Bool) -> Void) {
        magSafeQueue.async { [weak self] in
            guard let self else {
                completion(false)
                return
            }
            guard self.applyMagSafeSync(.slowBlink) == .applied else {
                completion(false)
                return
            }
            let work = DispatchWorkItem { [weak self] in
                guard let self else { return }
                if MagSafeLED().set(.system) == .applied { self.lastAppliedMagSafeMode = .system }
            }
            self.magSafeRestoreWork = work
            self.magSafeQueue.asyncAfter(deadline: .now() + 15, execute: work)
            completion(true)
        }
    }

    /// Hands the MagSafe LED back to the system when this process applied
    /// a mode. Non-root writes may not stick; the attempt is harmless.
    func restoreAll() {
        // Bounded wait: termination must not hang forever if an SMC
        // exchange stalls or a caps blink is mid-sleep. Enqueue the
        // MagSafe restore first so a late-finishing caps blink cannot
        // starve it; the generation bump also stops a blink that is
        // queued but not yet started. One shared deadline covers
        // both waits; the restores still run if we stop waiting.
        let deadline = DispatchTime.now() + 2
        let magDone = DispatchSemaphore(value: 0)
        magSafeQueue.async { [weak self] in
            defer { magDone.signal() }
            guard let self else { return }
            magSafeRestoreWork?.cancel()
            magSafeRestoreWork = nil
            if let mode = lastAppliedMagSafeMode, mode != .system {
                _ = MagSafeLED().set(.system)
            }
            lastAppliedMagSafeMode = nil
        }
        invalidateCapsBlink()
        capsStateLock.lock()
        let capsDone = capsBlinkDone
        capsStateLock.unlock()
        if let capsDone { _ = capsDone.wait(timeout: deadline) }
        _ = magDone.wait(timeout: deadline)
    }
}