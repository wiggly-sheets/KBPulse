import Foundation

struct BundledTheme: Identifiable {
    enum Kind {
        case standard
        case reactive
    }

    let id: String
    let kind: Kind
    let theme: Theme

    var summary: String { theme.comment ?? "" }
}

enum BundledThemes {
    static let all: [BundledTheme] = standard + reactive

    private static func standard(_ name: String,
                                 _ summary: String,
                                 _ animations: [Theme.Animation],
                                 haptics: Bool = false) -> BundledTheme {
        var theme = Theme()
        theme.name = name
        theme.comment = summary
        theme.author = "KBPulse"
        theme.version = "1.0.0"
        theme.animations = animations
        theme.haptics = haptics
        return BundledTheme(id: name, kind: .standard, theme: theme)
    }

    private static func reactive(_ name: String,
                                 _ summary: String,
                                 bump: Double,
                                 decay: Double,
                                 floor: Double,
                                 space: Double,
                                 enter: Double,
                                 modifier: Double,
                                 haptics: Bool = false) -> BundledTheme {
        var theme = Theme()
        theme.name = name
        theme.comment = summary
        theme.author = "KBPulse"
        theme.version = "1.0.0"
        theme.reactive = ReactiveMode(bump: bump, decay: decay, floor: floor,
                                      spaceBump: space, enterBump: enter,
                                      modifierBump: modifier)
        theme.haptics = haptics
        return BundledTheme(id: name, kind: .reactive, theme: theme)
    }

    private static let standard: [BundledTheme] = [
        standard("Sunrise", "A slow dawn that holds, then settles into a warm glow.", [
            Theme.Animation(name: "Dawn", brightness: 1.0, fadeDuration: 8000, delay: 4000),
            Theme.Animation(name: "Settle", brightness: 0.15, fadeDuration: 6000, delay: 2000)
        ]),
        standard("Heartbeat", "Two quick thumps, then a quiet pause.", [
            Theme.Animation(name: "First thump", brightness: 0.85, fadeDuration: 80, delay: 120),
            Theme.Animation(name: "First release", brightness: 0.25, fadeDuration: 120, delay: 80),
            Theme.Animation(name: "Second thump", brightness: 0.9, fadeDuration: 90, delay: 250),
            Theme.Animation(name: "Rest", brightness: 0.1, fadeDuration: 400, delay: 800)
        ], haptics: true),
        standard("Sonar", "One bright ping and a long, dark echo.", [
            Theme.Animation(name: "Ping", brightness: 0.9, fadeDuration: 40, delay: 50),
            Theme.Animation(name: "Echo", brightness: 0.1, fadeDuration: 2200, delay: 1800)
        ]),
        standard("Lightning", "A sharp double flash, then darkness.", [
            Theme.Animation(name: "First strike", brightness: 1.0, fadeDuration: 30, delay: 60),
            Theme.Animation(name: "Afterglow", brightness: 0.2, fadeDuration: 50, delay: 80),
            Theme.Animation(name: "Second strike", brightness: 1.0, fadeDuration: 30, delay: 40),
            Theme.Animation(name: "Blackout", brightness: 0.0, fadeDuration: 500, delay: 2500)
        ], haptics: true),
        standard("Morse", "KBP in Morse code: dash-dot-dash, dash-dot-dot-dot, dot-dash-dash-dot.", morseSteps(),
                 haptics: true),
        standard("Metronome", "A four-beat bar with a strong downbeat.", [
            Theme.Animation(name: "Downbeat", brightness: 1.0, fadeDuration: 50, delay: 80),
            Theme.Animation(name: "Offbeat", brightness: 0.2, fadeDuration: 50, delay: 0),
            Theme.Animation(name: "Beat", brightness: 0.6, fadeDuration: 50, delay: 80),
            Theme.Animation(name: "Offbeat", brightness: 0.2, fadeDuration: 50, delay: 0),
            Theme.Animation(name: "Beat", brightness: 0.6, fadeDuration: 50, delay: 80),
            Theme.Animation(name: "Offbeat", brightness: 0.2, fadeDuration: 50, delay: 0),
            Theme.Animation(name: "Weak beat", brightness: 0.4, fadeDuration: 50, delay: 200)
        ], haptics: true),
        standard("Ticker", "A steady two-tap rhythm, like quiet typing.", [
            Theme.Animation(name: "Tick", brightness: 0.5, fadeDuration: 30, delay: 70),
            Theme.Animation(name: "Tick", brightness: 0.5, fadeDuration: 30, delay: 370)
        ]),
        standard("Ember", "A low glow that breathes instead of pulsing.", [
            Theme.Animation(name: "Glow", brightness: 0.35, fadeDuration: 3000, delay: 2000),
            Theme.Animation(name: "Cool", brightness: 0.12, fadeDuration: 3000, delay: 1500)
        ]),
        standard("On Air", "A recording light that blinks between bright and half-lit.", [
            Theme.Animation(name: "On", brightness: 0.9, fadeDuration: 200, delay: 5000),
            Theme.Animation(name: "Dip", brightness: 0.5, fadeDuration: 150, delay: 100),
            Theme.Animation(name: "On", brightness: 0.9, fadeDuration: 200, delay: 5000),
            Theme.Animation(name: "Dip", brightness: 0.5, fadeDuration: 150, delay: 100)
        ]),
        standard("Rain", "Twenty short droplets with uneven gaps.", rainSteps()),
        standard("Tide", "A slow swell that holds, then retreats.", [
            Theme.Animation(name: "Swell", brightness: 0.6, fadeDuration: 4000, delay: 1000),
            Theme.Animation(name: "Retreat", brightness: 0.2, fadeDuration: 3000, delay: 3000)
        ]),
        standard("Nightlight", "Barely-there light for late nights.", [
            Theme.Animation(name: "Dim", brightness: 0.15, fadeDuration: 5000, delay: 10000),
            Theme.Animation(name: "Off", brightness: 0.0, fadeDuration: 5000, delay: 5000)
        ]),
        standard("Disco", "A fast alternating strobe. Off by default.", (0..<8).map { index in
            Theme.Animation(name: index.isMultiple(of: 2) ? "Flash" : "Dark",
                            brightness: index.isMultiple(of: 2) ? 1.0 : 0.0,
                            fadeDuration: 120, delay: 130)
        })
    ]

    private static let reactive: [BundledTheme] = [
        reactive("Typewriter", "Crisp and quiet, like a mechanical key.", bump: 0.35, decay: 90, floor: 0.05,
                 space: 0.5, enter: 0.6, modifier: 0.2),
        reactive("Thunder", "Every key lands as a deep clap.", bump: 1.0, decay: 900, floor: 0.0,
                 space: 1.0, enter: 1.0, modifier: 0.7, haptics: true),
        reactive("Ember Keys", "Keys leave a warm glow behind.", bump: 0.5, decay: 1200, floor: 0.2,
                 space: 0.7, enter: 0.8, modifier: 0.4),
        reactive("Neon", "Instant, bright flickers with a lit floor.", bump: 0.9, decay: 60, floor: 0.15,
                 space: 1.0, enter: 1.0, modifier: 0.6),
        reactive("Shortcut", "Letters whisper. Shortcut keys shout.", bump: 0.15, decay: 150, floor: 0.0,
                 space: 0.4, enter: 0.5, modifier: 1.0),
        reactive("Long Echo", "Dense typing turns into a wash of light.", bump: 0.6, decay: 2500, floor: 0.0,
                 space: 0.8, enter: 0.8, modifier: 0.5),
        reactive("Whisper", "Almost invisible, for dark rooms.", bump: 0.2, decay: 1800, floor: 0.02,
                 space: 0.35, enter: 0.4, modifier: 0.15),
        reactive("Drum Kit", "Space and Enter hit hard. Letters keep time.", bump: 0.3, decay: 200, floor: 0.1,
                 space: 1.0, enter: 0.9, modifier: 0.7, haptics: true),
        reactive("Deep Work", "Low, steady, and out of the way.", bump: 0.25, decay: 500, floor: 0.12,
                 space: 0.4, enter: 0.5, modifier: 0.3),
        reactive("Midnight", "A dark floor with bright Enter keys.", bump: 0.5, decay: 700, floor: 0.0,
                 space: 0.7, enter: 0.9, modifier: 0.4)
    ]

    private static func morseSteps() -> [Theme.Animation] {
        var steps: [Theme.Animation] = []

        func pulse(_ isLong: Bool) {
            steps.append(Theme.Animation(name: isLong ? "Dash" : "Dot", brightness: 0.9,
                                         fadeDuration: 20, delay: isLong ? 340 : 100))
        }

        func gap(_ isLong: Bool) {
            steps.append(Theme.Animation(name: "Gap", brightness: 0.0,
                                         fadeDuration: 20, delay: isLong ? 340 : 100))
        }

        // K: -.-
        pulse(true); gap(false); pulse(false); gap(false); pulse(true); gap(true)
        // B: -...
        pulse(true); gap(false); pulse(false); gap(false); pulse(false); gap(false); pulse(false); gap(true)
        // P: .--.
        pulse(false); gap(false); pulse(true); gap(false); pulse(true); gap(false); pulse(false); gap(true)
        return steps
    }

    private static func rainSteps() -> [Theme.Animation] {
        let levels = [0.45, 0.7, 0.55, 0.8, 0.35, 0.65, 0.5, 0.75, 0.4, 0.6,
                      0.8, 0.45, 0.7, 0.55, 0.85, 0.5, 0.65, 0.4, 0.75, 0.6]
        let holds = [120.0, 420, 180, 650, 90, 300, 510, 140, 380, 220,
                     600, 110, 460, 250, 90, 540, 160, 330, 480, 200]
        return levels.enumerated().map { index, level in
            Theme.Animation(name: "Drop \(index + 1)", brightness: level,
                            fadeDuration: 40, delay: holds[index])
        }
    }
}