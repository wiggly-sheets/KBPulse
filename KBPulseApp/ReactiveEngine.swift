//
//  ReactiveEngine.swift
//  KBPulseApp
//
//  Typing-reactive mode: a listen-only CGEventTap on the engine thread records
//  keydowns, and a 60 Hz timer applies a bump-and-decay brightness envelope.
//  Requires Accessibility permission; when the tap cannot start, the caller
//  falls back to the theme's animation loop or fades the backlight off.
//
//

import ApplicationServices
import Foundation
import os.log

final class ReactiveEngine {
    private static let log = OSLog(subsystem: "com.kbpulse.app", category: "ReactiveEngine")
    // Mutable state shared between the tap callback and the decay timer.
    private final class State {
        let lock = NSLock()
        var cfg = ReactiveMode()
        var amount = 0.0     // bump magnitude of the last keystroke
        var timestamp = 0.0  // last keystroke time, ms since boot
        var seq = 0          // bump counter; identifies the last event
        var hasEvent = false
        var idleApplied = false
        var onBump: ((HapticCue) -> Void)?
    }

    private var tap: CFMachPort?
    private var tapSource: CFRunLoopSource?
    private var timer: CFRunLoopTimer?
    private var state: State?
    private let stateLock = NSLock()
    private var pendingImpulse: Double?
    private var stale: (() -> Bool)?
    private var ambient: ThemeTimeline?
    private var ambientStart = 0.0
    private var lastTapCheck = 0.0
    private let haptic: HapticPlayer

    init(haptic: HapticPlayer = NoopHapticPlayer()) {
        self.haptic = haptic
    }

    static func isAccessibilityGranted(prompt: Bool) -> Bool {
        AXIsProcessTrustedWithOptions([kAXTrustedCheckOptionPrompt.takeUnretainedValue(): prompt] as CFDictionary)
    }

    /// Envelope: instant bump, linear decay from `floor + amount` down to
    /// `floor` over `decay` ms. Pure function so it can be tested standalone.
    static func brightness(elapsedMS: Double, amount: Double, floor: Double, decay: Double) -> Double {
        guard amount > 0, decay > 0, elapsedMS >= 0, elapsedMS < decay else { return min(1, max(0, floor)) }
        return min(1, max(0, floor + amount * (1 - elapsedMS / decay)))
    }

    private func currentState() -> State? {
        stateLock.lock()
        let s = state
        stateLock.unlock()
        return s
    }

    /// Records a bump from outside the event tap (e.g. a hook flash).
    /// Thread-safe; stored until `run` installs its state.
    func impulse(amount: Double) {
        stateLock.lock()
        guard let s = state else {
            os_log("impulse dropped: inactive state", log: Self.log, type: .debug)
            pendingImpulse = amount
            stateLock.unlock()
            return
        }
        // Keep stateLock for the whole mutation so `run`'s teardown cannot
        // release the state we are touching. Lock order: stateLock -> s.lock.
        s.lock.lock()
        s.amount = amount
        s.timestamp = ProcessInfo.processInfo.systemUptime * 1000
        s.seq += 1
        s.hasEvent = true
        s.lock.unlock()
        stateLock.unlock()
        haptic.tap(.click)
    }

    /// Blocks the calling thread (must have a run loop) until `stale()` turns
    /// true, then tears down the tap and fades the backlight to rest.
    /// Returns false when the tap could not run (no Accessibility permission,
    /// or tap creation failed): the caller runs its fallback.
    func run(cfg: ReactiveMode, ambient: ThemeTimeline? = nil, stale: @escaping () -> Bool) -> Bool {
        self.stale = stale
        self.ambient = cfg.blend ? ambient : nil
        guard Self.isAccessibilityGranted(prompt: false) else { return false }

        let s = State()
        s.lock.lock()
        s.cfg = cfg
        s.onBump = { [weak self] cue in self?.haptic.tap(cue) }
        s.lock.unlock()
        stateLock.lock()
        state = s
        if let pending = pendingImpulse {
            pendingImpulse = nil
            s.lock.lock()
            s.amount = pending
            s.timestamp = ProcessInfo.processInfo.systemUptime * 1000
            s.seq += 1
            s.hasEvent = true
            s.lock.unlock()
        }
        stateLock.unlock()
        // Retained for refcon; released in teardown below.
        let refcon = UnsafeMutableRawPointer(Unmanaged.passRetained(s).toOpaque())

        let mask: CGEventMask = (1 << CGEventType.keyDown.rawValue) | (1 << CGEventType.flagsChanged.rawValue)
        guard let tap = CGEvent.tapCreate(tap: .cgSessionEventTap, place: .headInsertEventTap,
                                          options: .listenOnly, eventsOfInterest: mask,
                                          callback: Self.tapCallback, userInfo: refcon) else {
            Unmanaged<State>.fromOpaque(refcon).release()
            stateLock.lock()
            if state === s { state = nil }
            stateLock.unlock()
            return false
        }
        self.tap = tap
        let source = CFMachPortCreateRunLoopSource(nil, tap, 0)
        tapSource = source
        CFRunLoopAddSource(CFRunLoopGetCurrent(), source, .defaultMode)
        CGEvent.tapEnable(tap: tap, enable: true)

        timer = CFRunLoopTimerCreateWithHandler(nil, CFAbsoluteTimeGetCurrent(), 1.0 / 60.0, 0, 0) { [weak self] _ in
            self?.tick()
        }
        if let timer { CFRunLoopAddTimer(CFRunLoopGetCurrent(), timer, .defaultMode) }
        ambientStart = ProcessInfo.processInfo.systemUptime * 1000
        KBPAnimator.setBrightness(Float(min(1, max(0, cfg.floor))), withDuration: 2500)
        lastTapCheck = 0
        CFRunLoopRun()

        // Teardown: the run loop stopped because the run became stale.
        if let timer { CFRunLoopRemoveTimer(CFRunLoopGetCurrent(), timer, .defaultMode) }
        if let source { CFRunLoopRemoveSource(CFRunLoopGetCurrent(), source, .defaultMode) }
        CGEvent.tapEnable(tap: tap, enable: false)
        self.tap = nil
        tapSource = nil
        timer = nil
        stateLock.lock()
        if state === s { state = nil }
        stateLock.unlock()
        Unmanaged<State>.fromOpaque(refcon).release()
        // Resting state, matching the breathing loop's shutdown fade.
        KBPAnimator.setBrightness(Float(min(1, max(0, cfg.floor))), withDuration: 2500)
        return true
    }

    private func tick() {
        // Re-arm a tap the system disabled (e.g. after a timeout) now and then.
        let now = ProcessInfo.processInfo.systemUptime * 1000
        if now - lastTapCheck >= 1000 {
            lastTapCheck = now
            if let tap { CGEvent.tapEnable(tap: tap, enable: true) }
        }
        guard let stale = self.stale, !stale() else { CFRunLoopStop(CFRunLoopGetCurrent()); return }
        guard let s = currentState() else {
            os_log("tick dropped: inactive state", log: Self.log, type: .debug)
            CFRunLoopStop(CFRunLoopGetCurrent())
            return
        }
        s.lock.lock()
        let cfg = s.cfg
        let amount = s.amount
        let timestamp = s.timestamp
        let seq = s.seq
        let hasEvent = s.hasEvent
        s.lock.unlock()
        let elapsed = now - timestamp
        let blend = cfg.blend && ambient != nil
        let ambientLevel: Double = {
            guard blend, let timeline = ambient else { return 0 }
            let time = now - ambientStart
            return timeline.brightness(at: timeline.duration > 0 ? time.truncatingRemainder(dividingBy: timeline.duration) : 0)
        }()
        let idle = cfg.idleDim > 0 && elapsed >= cfg.idleDim
        if idle {
            if !s.idleApplied {
                KBPAnimator.setBrightness(0, withDuration: 1200)
                s.idleApplied = true
            }
            return
        }
        guard hasEvent else {
            if blend { KBPAnimator.setBrightness(Float(min(1, max(0, ambientLevel))), withDuration: 0) }
            return
        }
        if elapsed >= Double(cfg.decay) {
            // Write the resting level once, then stop writing until the next
            // event. Keep `hasEvent` if a newer bump landed during this tick.
            let rest = blend ? max(cfg.floor, ambientLevel) : cfg.floor
            KBPAnimator.setBrightness(Float(min(1, max(0, rest))), withDuration: 0)
            s.lock.lock()
            if s.seq == seq { s.hasEvent = false }
            s.lock.unlock()
            return
        }
        let envelope = Self.brightness(elapsedMS: elapsed, amount: amount, floor: cfg.floor, decay: Double(cfg.decay))
        let level = blend ? max(envelope, ambientLevel) : envelope
        KBPAnimator.setBrightness(Float(level), withDuration: 0)
    }

    private static let tapCallback: CGEventTapCallBack = { _, type, event, refcon -> Unmanaged<CGEvent>? in
        guard let refcon else { return nil }
        let s = Unmanaged<State>.fromOpaque(refcon).takeUnretainedValue()
        var cue = HapticCue.tick
        s.lock.lock()
        defer { s.lock.unlock() }
        switch type {
        case .keyDown:
            // Autorepeats fire continuously while a key is held; they would
            // pin the brightness at max, so they don't count as new bumps.
            guard event.getIntegerValueField(.keyboardEventAutorepeat) == 0 else { return nil }
            let code = event.getIntegerValueField(.keyboardEventKeycode)
            switch code {
            case 49: s.amount = s.cfg.spaceBump; cue = .click      // kVK_Space
            case 36, 76: s.amount = s.cfg.enterBump; cue = .click  // kVK_Return, keypad enter
            case 48: s.amount = s.cfg.tabBump                      // kVK_Tab
            case 53: s.amount = s.cfg.escapeBump; cue = .click     // kVK_Escape
            case 51, 117: s.amount = s.cfg.deleteBump              // Delete, forward delete
            case 115, 116, 119, 121, 123, 124, 125, 126:
                s.amount = s.cfg.navigationBump                     // Home/Page/End/Arrows
            default: s.amount = s.cfg.bump
            }
        case .flagsChanged:
            // Fires on press and release; a release that leaves nothing held
            // has empty flags and doesn't count as a bump.
            guard event.flags.rawValue != 0 else { return nil }
            s.amount = s.cfg.modifierBump
            cue = .thump
        default:
            return nil
        }
        s.timestamp = ProcessInfo.processInfo.systemUptime * 1000
        s.seq += 1
        s.hasEvent = true
        s.idleApplied = false
        s.onBump?(cue)
        return nil
    }
}