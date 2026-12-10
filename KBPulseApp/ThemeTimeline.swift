import Foundation

/// UI ranges matching the validator caps in Theme.validate() (Theme.swift).
/// Millisecond caps are all 60000 (fade, delay, decay, idle dim); the named
/// aliases keep each call site tied to its validated field.
enum ThemeRange {
    static let millisecondMs: ClosedRange<Double> = 0...60_000
    static let fadeMs = millisecondMs
    static let delayMs = millisecondMs
    static let decayMs = millisecondMs
    static let idleDimMs = millisecondMs
    static let repeatCount: ClosedRange<Int> = 1...100
    static let brightnessPercent: ClosedRange<Int> = 0...100
    static let unit: ClosedRange<Double> = 0...1
}

struct ThemeTimeline: Equatable {
    struct Step: Equatable {
        let brightness: Double
        let fadeDuration: Double
        let delay: Double
        let startTime: Double
        let haptic: HapticCue

        var fadeEnd: Double { startTime + fadeDuration }
        var endTime: Double { fadeEnd + delay }
    }

    let steps: [Step]

    var duration: Double { steps.last?.endTime ?? 0 }

    init(animations: [Theme.Animation]) {
        var steps: [Step] = []
        var time = 0.0
        for (index, animation) in animations.enumerated() {
            let fade = Self.clampedMS(animation.fadeDuration)
            let repeats = max(ThemeRange.repeatCount.lowerBound,
                              min(ThemeRange.repeatCount.upperBound, animation.repeatCount))
            for repeatIndex in 0..<repeats {
                let jitter = animation.jitter.clamped01
                let factor = 2 * Self.random(seed: index * 97 + repeatIndex) - 1
                let delay = Self.clampedMS(animation.delay * (1 + jitter * factor))
                steps.append(Step(
                    brightness: animation.brightness,
                    fadeDuration: fade,
                    delay: delay,
                    startTime: time,
                    haptic: animation.haptic
                ))
                time += fade + delay
            }
        }
        self.steps = steps
    }

    /// Milliseconds clamped to 0...60000. Non-finite values become 0, matching
    /// clampedInt's lower-bound fallback, so step counts and times stay bounded
    /// even for programmatically built animations that bypass the decoder.
    private static func clampedMS(_ value: Double) -> Double {
        guard value.isFinite else { return 0 }
        return min(ThemeRange.millisecondMs.upperBound,
                   max(ThemeRange.millisecondMs.lowerBound, value))
    }

    private static func random(seed: Int) -> Double {
        let value = (seed &* 1103515245 &+ 12345) & 0x7fffffff
        return Double(value) / Double(0x7fffffff)
    }

    /// Brightness at a time in milliseconds, assuming playback starts at 0.
    func brightness(at time: Double) -> Double {
        guard time > 0 else { return 0 }
        var current = 0.0
        for step in steps {
            if time < step.startTime { return current }
            if time < step.fadeEnd {
                let progress = step.fadeDuration > 0
                    ? (time - step.startTime) / step.fadeDuration
                    : 1
                return current + (step.brightness - current) * min(1, max(0, progress))
            }
            current = step.brightness
            if time < step.endTime { return current }
        }
        return current
    }
}

extension BinaryFloatingPoint {
    /// Keeps a value inside 0...1 without changing its type. NaN compares
    /// false to everything and would pass through unchanged, so non-finite
    /// values settle on 0 like clampedInt's lower bound.
    var clamped01: Self {
        guard isFinite else { return 0 }
        return self < 0 ? 0 : (self > 1 ? 1 : self)
    }

    /// Rounded value clamped into `range`. Non-finite values return
    /// `range.lowerBound`: callers feed this into Int32/sleep paths where a
    /// huge or NaN duration would trap or freeze. Clamping happens in the
    /// floating-point domain first, so no finite input can trap Int().
    func clampedInt(in range: ClosedRange<Int>) -> Int {
        guard isFinite else { return range.lowerBound }
        let clamped = min(Self(Double(range.upperBound)), max(Self(Double(range.lowerBound)), rounded()))
        if clamped >= 9.223372036854776e18 { return range.upperBound }
        if clamped <= -9.223372036854776e18 { return range.lowerBound }
        return Int(clamped)
    }
}
