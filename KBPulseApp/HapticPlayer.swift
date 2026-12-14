//
//  HapticPlayer.swift
//  KBPulseApp
//
//  Trackpad haptics. Public AppKit taps only work with a finger on the
//  trackpad, so MultitouchSupport is the primary path for background taps.
//

import AppKit
import Foundation
import KBPulseEngine

protocol HapticPlayer: AnyObject {
    func tap(_ cue: HapticCue)
}

/// Private MultitouchSupport taps, with public AppKit as fallback.
/// Off unless the user enables the setting. Rate-limited so a held key
/// cannot buzz the trackpad.
final class SystemHapticPlayer: HapticPlayer {
    /// Actuator tuning for one cue, plus the AppKit fallback used when the
    /// actuator bridge is unavailable. A missing row means "no tap".
    private struct Tuning {
        let frequency: Double
        let duration: Double
        let pattern: NSHapticFeedbackManager.FeedbackPattern
    }

    private static let tuning: [HapticCue: Tuning] = [
        .tick: Tuning(frequency: 0.18, duration: 14, pattern: .alignment),
        .click: Tuning(frequency: 0.12, duration: 28, pattern: .generic),
        .thump: Tuning(frequency: 0.07, duration: 36, pattern: .levelChange),
    ]

    private let lock = NSLock()
    private var lastTap = 0.0
    private let minimumInterval = 0.05

    func tap(_ cue: HapticCue) {
        guard let tuning = Self.tuning[cue] else { return }
        let defaults = UserDefaults.standard
        guard defaults.bool(forKey: "hapticsEnabled") else { return }
        let level = defaults.object(forKey: "hapticsIntensity") as? Double ?? 1.0
        let now = ProcessInfo.processInfo.systemUptime
        lock.lock()
        guard now - lastTap >= minimumInterval else {
            lock.unlock()
            return
        }
        lastTap = now
        lock.unlock()
        // The usable actuator range starts around half strength, so map the
        // whole slider 0...1 onto 0.5...1.0.
        let intensity = (0.5 + 0.5 * level.clamped01) * Double(cue.intensity)
        if KBPHapticActuator.tap(withIntensity: Float(intensity),
                                 frequency: Float(tuning.frequency),
                                 duration: Float(tuning.duration)) { return }
        DispatchQueue.main.async {
            NSHapticFeedbackManager.defaultPerformer.perform(tuning.pattern, performanceTime: .now)
        }
    }
}

final class NoopHapticPlayer: HapticPlayer {
    func tap(_ cue: HapticCue) {}
}
