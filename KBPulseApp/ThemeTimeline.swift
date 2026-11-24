import Foundation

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

    /// Haptic taps land when each fade starts.
    var accentTimes: [Double] { steps.map(\.startTime) }

    init(animations: [Theme.Animation]) {
        var brightness: [Double] = []
        var fades: [Double] = []
        var delays: [Double] = []
        var cues: [HapticCue] = []
        for (index, animation) in animations.enumerated() {
            for repeatIndex in 0..<max(1, animation.repeatCount) {
                let jitter = max(0, min(1, animation.jitter))
                let factor = 2 * Self.random(seed: index * 97 + repeatIndex) - 1
                brightness.append(animation.brightness)
                fades.append(animation.fadeDuration)
                delays.append(max(0, animation.delay * (1 + jitter * factor)))
                cues.append(animation.haptic)
            }
        }
        self.init(brightness: brightness, fadeDurations: fades, delays: delays, haptics: cues)
    }

    init(brightness: [Double], fadeDurations: [Double], delays: [Double],
         haptics: [HapticCue] = []) {
        let count = min(brightness.count, fadeDurations.count, delays.count)
        var time = 0.0
        var steps: [Step] = []
        steps.reserveCapacity(count)
        for index in 0..<count {
            let fade = max(0, fadeDurations[index])
            let delay = max(0, delays[index])
            steps.append(Step(
                brightness: brightness[index],
                fadeDuration: fade,
                delay: delay,
                startTime: time,
                haptic: index < haptics.count ? haptics[index] : .none
            ))
            time += fade + delay
        }
        self.steps = steps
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
