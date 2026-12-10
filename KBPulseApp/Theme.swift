//
//  Theme.swift
//  KBPulseApp
//
//  The theme document: one tolerant decoder, one strict validator and one
//  encoder. Unknown keys survive a round trip at both the theme and animation
//  level. Durations are milliseconds and stay fractional until playback.
//

import Foundation

struct ThemeIssue: Equatable {
    /// Where a problem lives. Typed so callers stop matching on strings.
    enum Path: Hashable {
        case name
        case animations
        case homepage
        case previewImageURL
        case animation(UUID)
        case reactive
    }

    let path: Path
    let label: String
    let message: String

    var description: String { "\(label): \(message)" }
}

enum HapticCue: String, CaseIterable, Identifiable {
    case none
    case tick
    case click
    case thump

    var id: String { rawValue }

    var title: String {
        switch self {
        case .none: "None"
        case .tick: "Tick"
        case .click: "Click"
        case .thump: "Thump"
        }
    }

    var intensity: Float {
        switch self {
        case .none: 0
        case .tick: 0.55
        case .click: 1.0
        case .thump: 1.0
        }
    }
}

/// Tolerant field readers shared by the theme, animation and reaction decoders.
private enum Field {
    static func string(_ value: Any?) -> String? {
        value as? String
    }

    static func number(_ value: Any?) -> Double? {
        guard let value = (value as? NSNumber)?.doubleValue, value.isFinite else { return nil }
        return value
    }

    static func int(_ value: Any?) -> Int? {
        guard let value = number(value) else { return nil }
        return Int(min(1_000_000, max(-1_000_000, value)))
    }
}

struct Theme {
    static let knownKeys: Set<String> = [
        "Name", "Description", "Author", "Version", "Homepage",
        "Preview Image URL", "Animations", "Reactive", "Haptics",
    ]

    /// Only non-string keys need presence tracking; a nil string is absent.
    static let presentKeys: Set<String> = ["Haptics"]

    /// Links shown on the theme identity card.
    enum URLField: CaseIterable {
        case homepage
        case previewImage

        var label: String {
            switch self {
            case .homepage: "Homepage"
            case .previewImage: "Preview Image URL"
            }
        }

        var path: ThemeIssue.Path {
            switch self {
            case .homepage: .homepage
            case .previewImage: .previewImageURL
            }
        }
    }

    var name = ""
    var comment: String?
    var author: String?
    var version: String?
    var homepage: String?
    var previewImageURL: String?
    var animations: [Animation] = []
    var reactive: ReactiveMode?
    /// Verbatim `Enabled: false` Reactive section from decode. Emitted
    /// unchanged while `reactive` is nil, so saving a disabled section
    /// does not drop keys this version does not understand.
    var disabledReactiveRaw: [String: Any]?
    var haptics = false
    var unknown: [String: Any] = [:]
    var present: Set<String> = []

    struct Animation: Identifiable {
        static let knownKeys: Set<String> = [
            "Name", "Description", "Brightness", "Fade Duration", "Delay",
            "Haptic", "Repeat", "Jitter",
        ]

        static let presentKeys: Set<String> = ["Haptic", "Repeat", "Jitter"]

        let id = UUID()
        var name = ""
        var comment: String?
        var brightness = 0.0
        var fadeDuration = 0.0
        var delay = 0.0
        var haptic: HapticCue = .none
        var repeatCount = 1
        var jitter = 0.0
        var unknown: [String: Any] = [:]
        var present: Set<String> = []

        init(name: String = "", comment: String? = nil, brightness: Double = 0,
             fadeDuration: Double = 0, delay: Double = 0,
             haptic: HapticCue = .none, repeatCount: Int = 1, jitter: Double = 0,
             unknown: [String: Any] = [:], present: Set<String> = []) {
            self.name = name
            self.comment = comment
            self.brightness = brightness
            self.fadeDuration = fadeDuration
            self.delay = delay
            self.haptic = haptic
            self.repeatCount = repeatCount
            self.jitter = jitter
            self.unknown = unknown
            self.present = present
        }

        init(dictionary: [String: Any]) {
            name = Field.string(dictionary["Name"]) ?? ""
            comment = Field.string(dictionary["Description"])
            brightness = Field.number(dictionary["Brightness"]) ?? 0
            fadeDuration = Field.number(dictionary["Fade Duration"]) ?? 0
            delay = Field.number(dictionary["Delay"]) ?? 0
            haptic = HapticCue(rawValue: Field.string(dictionary["Haptic"]) ?? "") ?? .none
            repeatCount = Field.int(dictionary["Repeat"]) ?? 1
            jitter = Field.number(dictionary["Jitter"]) ?? 0
            present = Set(dictionary.keys).intersection(Self.presentKeys)
            var extra: [String: Any] = [:]
            for (key, value) in dictionary where !Self.knownKeys.contains(key) {
                extra[key] = value
            }
            unknown = extra
        }

        /// Copy with a fresh identity, so two rows never share an `id`.
        func duplicated() -> Animation {
            Animation(name: name, comment: comment, brightness: brightness,
                      fadeDuration: fadeDuration, delay: delay, haptic: haptic,
                      repeatCount: repeatCount, jitter: jitter,
                      unknown: unknown, present: present)
        }

        func dictionary() -> [String: Any] {
            var dict = unknown
            dict["Name"] = name
            if let comment {
                dict["Description"] = comment
            }
            dict["Brightness"] = brightness
            dict["Fade Duration"] = fadeDuration
            dict["Delay"] = delay
            if haptic != .none || present.contains("Haptic") {
                dict["Haptic"] = haptic.rawValue
            }
            if repeatCount != 1 || present.contains("Repeat") {
                dict["Repeat"] = repeatCount
            }
            if jitter != 0 || present.contains("Jitter") {
                dict["Jitter"] = jitter
            }
            return dict
        }
    }

    init() {}

    init(dictionary: [String: Any]) {
        name = Field.string(dictionary["Name"]) ?? ""
        comment = Field.string(dictionary["Description"])
        author = Field.string(dictionary["Author"])
        version = Field.string(dictionary["Version"])
        homepage = Field.string(dictionary["Homepage"])
        previewImageURL = Field.string(dictionary["Preview Image URL"])
        animations = ((dictionary["Animations"] as? [[String: Any]]) ?? [])
            .map(Animation.init(dictionary:))
        // Absent section or `Enabled: false` both mean off. A disabled
        // section stays nil but is kept verbatim for encode (see above).
        if let section = dictionary["Reactive"] as? [String: Any] {
            if (section["Enabled"] as? Bool) == false {
                disabledReactiveRaw = section
            } else {
                reactive = ReactiveMode(section: section)
            }
        }
        haptics = (dictionary["Haptics"] as? NSNumber)?.boolValue ?? false
        present = Set(dictionary.keys).intersection(Self.presentKeys)
        var extra: [String: Any] = [:]
        for (key, value) in dictionary where !Self.knownKeys.contains(key) {
            extra[key] = value
        }
        unknown = extra
    }

    /// Reactive values stored in a disabled section, for re-enabling.
    /// `Enabled` is dropped so the restored mode encodes as active.
    func restoredReactiveMode() -> ReactiveMode? {
        guard let disabledReactiveRaw else { return nil }
        var section = disabledReactiveRaw
        section.removeValue(forKey: "Enabled")
        return ReactiveMode(section: section)
    }

    /// The URL for an identity link, or nil when empty or unusable.
    func url(for field: URLField) -> URL? {
        guard let raw = rawURL(field), !raw.isEmpty,
              let url = URL(string: raw), url.scheme != nil else { return nil }
        return url
    }

    /// Identity links that are set but not valid URLs.
    var invalidURLFields: [URLField] {
        URLField.allCases.filter { field in
            guard let raw = rawURL(field), !raw.isEmpty else { return false }
            return url(for: field) == nil
        }
    }

    private func rawURL(_ field: URLField) -> String? {
        let value: String?
        switch field {
        case .homepage: value = homepage
        case .previewImage: value = previewImageURL
        }
        return value?.trimmingCharacters(in: .whitespaces)
    }

    func validate() -> [ThemeIssue] {
        var issues: [ThemeIssue] = []
        if name.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
            issues.append(ThemeIssue(path: .name, label: "Name",
                                     message: "Theme name is required."))
        }
        if animations.isEmpty && reactive == nil {
            issues.append(ThemeIssue(
                path: .animations,
                label: "Animations",
                message: "Add at least one animation, or enable typing reactions."))
        }
        for field in invalidURLFields {
            issues.append(ThemeIssue(
                path: field.path,
                label: field.label,
                message: "\(field.label) must be a valid URL, or empty."))
        }
        if let url = url(for: .previewImage),
           url.scheme?.lowercased() != "https" || url.host == nil {
            issues.append(ThemeIssue(
                path: URLField.previewImage.path,
                label: URLField.previewImage.label,
                message: "Preview Image URL must be an https URL, or empty."))
        }
        // Non-finite values are rejected alongside the ranges: NaN passes
        // every plain comparison, and the numeric editor can type it in.
        for (index, animation) in animations.enumerated() {
            let label = "Animations[\(index)]"
            let path = ThemeIssue.Path.animation(animation.id)
            func add(_ message: String) {
                issues.append(ThemeIssue(path: path, label: label, message: message))
            }
            if animation.name.trimmingCharacters(in: .whitespaces).isEmpty {
                add("Animation \(index + 1) needs a name.")
            }
            if !animation.brightness.isFinite || animation.brightness < 0 || animation.brightness > 1 {
                add("Animation \(index + 1) brightness must be 0-1.")
            }
            if !animation.fadeDuration.isFinite || animation.fadeDuration < 0 {
                add("Animation \(index + 1) fade duration must be at least 0.")
            }
            if animation.fadeDuration > 60_000 {
                add("Animation \(index + 1) fade duration must be at most 60000.")
            }
            if !animation.delay.isFinite || animation.delay < 0 {
                add("Animation \(index + 1) delay must be at least 0.")
            }
            if animation.delay > 60_000 {
                add("Animation \(index + 1) delay must be at most 60000.")
            }
            if animation.repeatCount < 1 {
                add("Animation \(index + 1) repeat must be at least 1.")
            }
            if animation.repeatCount > 100 {
                add("Animation \(index + 1) repeat must be at most 100.")
            }
            if !animation.jitter.isFinite || animation.jitter < 0 || animation.jitter > 1 {
                add("Animation \(index + 1) jitter must be 0-1.")
            }
        }
        if let reactive {
            let unitValues: [(String, Double)] = [
                ("Bump", reactive.bump),
                ("Floor", reactive.floor),
                ("Space bump", reactive.spaceBump),
                ("Enter bump", reactive.enterBump),
                ("Modifier bump", reactive.modifierBump),
                ("Tab bump", reactive.tabBump),
                ("Escape bump", reactive.escapeBump),
                ("Delete bump", reactive.deleteBump),
                ("Navigation bump", reactive.navigationBump),
            ]
            for (label, value) in unitValues where !value.isFinite || value < 0 || value > 1 {
                issues.append(ThemeIssue(
                    path: .reactive,
                    label: "Reactive",
                    message: "Reactive \(label.lowercased()) must be 0-1."))
            }
            if !reactive.decay.isFinite || reactive.decay < 0 {
                issues.append(ThemeIssue(
                    path: .reactive,
                    label: "Reactive",
                    message: "Reactive decay must be at least 0."))
            }
            if reactive.decay > 60_000 {
                issues.append(ThemeIssue(
                    path: .reactive,
                    label: "Reactive",
                    message: "Reactive decay must be at most 60000."))
            }
            if !reactive.idleDim.isFinite || reactive.idleDim < 0 {
                issues.append(ThemeIssue(
                    path: .reactive,
                    label: "Reactive",
                    message: "Reactive idle dim must be at least 0."))
            }
            if reactive.idleDim > 60_000 {
                issues.append(ThemeIssue(
                    path: .reactive,
                    label: "Reactive",
                    message: "Reactive idle dim must be at most 60000."))
            }
        }
        return issues
    }

    func dictionary() -> [String: Any] {
        var dict = unknown
        dict["Name"] = name
        let strings: [(String, String?)] = [
            ("Description", comment),
            ("Author", author),
            ("Version", version),
            ("Homepage", homepage),
            ("Preview Image URL", previewImageURL),
        ]
        for (key, value) in strings {
            if let value {
                dict[key] = value
            }
        }
        dict["Animations"] = animations.map { $0.dictionary() }
        if let reactive {
            dict["Reactive"] = reactive.dictionary()
        } else if let disabledReactiveRaw {
            dict["Reactive"] = disabledReactiveRaw
        } else {
            dict.removeValue(forKey: "Reactive")
        }
        if haptics || present.contains("Haptics") {
            dict["Haptics"] = haptics
        }
        return dict
    }

    static let defaultYawn: Theme = {
        var theme = Theme()
        theme.name = "Yawn (default)"
        theme.version = "1.0.0"
        theme.comment = "A calm, breath-like animation that somewhat resembles the sleep indicator on older MacBooks."
        theme.author = "EthanRDoesMC"
        theme.homepage = "https://ethanrdoesmc.com/"
        theme.animations = [
            Animation(name: "Fade In", comment: "Fades the keyboard to full brightness",
                      brightness: 1, fadeDuration: 2500, delay: 0),
            Animation(name: "Fade Out", comment: "Fades the keyboard to off",
                      brightness: 0, fadeDuration: 2500, delay: 0),
        ]
        return theme
    }()

    static let reactiveExample: Theme = {
        var theme = Theme()
        theme.name = "Pulse (reactive)"
        theme.version = "1.0.0"
        theme.comment = "Lights up on each keypress and fades back down. Runs instead of the breathing loop."
        theme.author = "EthanRDoesMC"
        theme.reactive = ReactiveMode()
        return theme
    }()

    static func newTheme(named name: String) -> Theme {
        var theme = defaultYawn
        theme.name = name
        theme.comment = nil
        theme.author = nil
        theme.homepage = nil
        theme.previewImageURL = nil
        theme.animations = theme.animations.map { animation in
            var animation = animation
            animation.fadeDuration = 1000
            return animation
        }
        return theme
    }
}

/// Starting points for a new theme. The sheet shows one curve for each.
enum ThemeTemplate: String, CaseIterable, Identifiable {
    case blank
    case fade
    case pulse
    case reactive

    var id: String { rawValue }

    var title: String {
        switch self {
        case .blank: "Blank"
        case .fade: "Fade In / Out"
        case .pulse: "Pulse"
        case .reactive: "Typing Reactions"
        }
    }

    var summary: String {
        switch self {
        case .blank:
            "One steady animation. Build the rest yourself."
        case .fade:
            "Fade to full brightness, then back to off."
        case .pulse:
            "A quick flash with a slower fade back down."
        case .reactive:
            "Keystrokes light the keyboard instead of a timeline."
        }
    }

    var systemImage: String {
        switch self {
        case .blank: "square.dashed"
        case .fade: "circle.lefthalf.filled"
        case .pulse: "waveform.path.ecg"
        case .reactive: "keyboard"
        }
    }

    func theme(named name: String) -> Theme {
        switch self {
        case .blank:
            var theme = Theme()
            theme.name = name
            theme.animations = [
                Theme.Animation(name: "Steady",
                                brightness: 0.5, fadeDuration: 500, delay: 1000),
            ]
            return theme
        case .fade:
            return Theme.newTheme(named: name)
        case .pulse:
            var theme = Theme.newTheme(named: name)
            theme.animations = [
                Theme.Animation(name: "Pulse Up",
                                brightness: 1, fadeDuration: 120, delay: 60),
                Theme.Animation(name: "Pulse Down",
                                brightness: 0, fadeDuration: 300, delay: 600),
            ]
            return theme
        case .reactive:
            var theme = Theme()
            theme.name = name
            theme.reactive = ReactiveMode()
            return theme
        }
    }
}

/// Config for typing-reactive themes. While active, the engine runs this
/// instead of the theme's animation loop. Values are kept as written so the
/// validator can report bad files; playback clamps them.
struct ReactiveMode {
    static let knownKeys: Set<String> = [
        "Enabled", "Bump", "Decay Duration", "Floor", "Space Bump",
        "Enter Bump", "Modifier Bump", "Tab Bump", "Escape Bump",
        "Delete Bump", "Navigation Bump", "Blend", "Idle Dim",
    ]

    var bump: Double           // brightness added on a normal keydown [0, 1]
    var decay: Double          // ms from bump back down to floor
    var floor: Double          // resting brightness
    var spaceBump: Double      // distinct bump for space
    var enterBump: Double      // distinct bump for return / keypad enter
    var modifierBump: Double   // distinct bump for modifier press
    var tabBump: Double
    var escapeBump: Double
    var deleteBump: Double
    var navigationBump: Double
    var blend: Bool            // mix the animation loop under key bumps
    var idleDim: Double        // ms after the last key before dimming to 0; 0 is off
    /// Keys this version does not understand, merged back at encode.
    /// Known keys always win over `unknown`.
    var unknown: [String: Any] = [:]

    init(bump: Double = 0.7, decay: Double = 400, floor: Double = 0,
         spaceBump: Double = 0.9, enterBump: Double = 0.9, modifierBump: Double = 0.5,
         tabBump: Double = 0.5, escapeBump: Double = 0.6, deleteBump: Double = 0.5,
         navigationBump: Double = 0.5, blend: Bool = false, idleDim: Double = 0,
         unknown: [String: Any] = [:]) {
        self.bump = bump
        self.decay = decay
        self.floor = floor
        self.spaceBump = spaceBump
        self.enterBump = enterBump
        self.modifierBump = modifierBump
        self.tabBump = tabBump
        self.escapeBump = escapeBump
        self.deleteBump = deleteBump
        self.navigationBump = navigationBump
        self.blend = blend
        self.idleDim = idleDim
        self.unknown = unknown
    }

    init(section: [String: Any]) {
        self.init()
        if let value = Field.number(section["Bump"]) { bump = value }
        if let value = Field.number(section["Decay Duration"]) { decay = value }
        if let value = Field.number(section["Floor"]) { floor = value }
        if let value = Field.number(section["Space Bump"]) { spaceBump = value }
        if let value = Field.number(section["Enter Bump"]) { enterBump = value }
        if let value = Field.number(section["Modifier Bump"]) { modifierBump = value }
        if let value = Field.number(section["Tab Bump"]) { tabBump = value }
        if let value = Field.number(section["Escape Bump"]) { escapeBump = value }
        if let value = Field.number(section["Delete Bump"]) { deleteBump = value }
        if let value = Field.number(section["Navigation Bump"]) { navigationBump = value }
        if let value = section["Blend"] as? Bool { blend = value }
        if let value = Field.number(section["Idle Dim"]) { idleDim = value }
        var extra: [String: Any] = [:]
        for (key, value) in section where !Self.knownKeys.contains(key) {
            extra[key] = value
        }
        unknown = extra
    }

    /// `Enabled` is never written: presence of the section is the switch.
    /// Unknown keys merge in first, so known keys always win.
    func dictionary() -> [String: Any] {
        var dict = unknown
        dict.removeValue(forKey: "Enabled")
        dict["Bump"] = bump
        dict["Decay Duration"] = decay
        dict["Floor"] = floor
        dict["Space Bump"] = spaceBump
        dict["Enter Bump"] = enterBump
        dict["Modifier Bump"] = modifierBump
        dict["Tab Bump"] = tabBump
        dict["Escape Bump"] = escapeBump
        dict["Delete Bump"] = deleteBump
        dict["Navigation Bump"] = navigationBump
        dict["Blend"] = blend
        dict["Idle Dim"] = idleDim
        return dict
    }

    /// Maps a vertical position in the curve to a bump amount. The top of
    /// the curve is 1, the floor line is 0.
    static func bump(forVerticalFraction fraction: Double, floor: Double) -> Double {
        let floor = min(1, max(0, floor))
        let fraction = min(1, max(0, fraction))
        return min(1, max(0, (1 - fraction - floor) / max(0.01, 1 - floor)))
    }
}
