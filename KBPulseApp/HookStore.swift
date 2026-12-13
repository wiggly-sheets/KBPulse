//
//  HookStore.swift
//  KBPulseApp
//
//  Reads/writes ~/Library/Application Support/KBPulse/hooks.json. Settings exposes an editor
//  for this file on its Hooks tab. AgentHookRuntime reacts to coding-agent
//  detection and SystemEventRuntime reacts to app launches/terminations,
//  wake, files landing in Downloads, app frontmost changes, screen lock/
//  unlock, idle threshold, and music volume. See `hookSpecs` for every
//  event class.
//
//  Schema:
//    [ { "hookType": "…", "trigger": "…", "action": "…", "theme": "…",
//        "enabled": true, "cooldown": 2 } ]
//
//    cooldown — optional seconds before the same hook fires again. The key
//               is optional; older files without it decode normally.
//
//    hookType — event class that fired. Menu order, display names, effects
//              and the trigger rule live in `hookSpecs`. What each event
//              means:
//              agentAttention — a monitored agent process is alive and
//                               waiting for input.
//              agentExit      — a monitored agent process just exited.
//              appLaunched    — a foreground app was launched.
//              appTerminated  — an app is quitting.
//              wake           — the Mac woke from sleep.
//              fileDownload   — a new file appeared in Downloads.
//              appFrontmost   — a different app became frontmost.
//              screenLock     — the screen was locked.
//              screenUnlock   — the screen was unlocked.
//              idleThreshold  — the system was idle longer than the trigger.
//              musicVolume    — system output volume crossed the trigger.
//              musicPlayback  — play/pause or track change was observed.
//    trigger  — matcher for the event, validated per spec (`TriggerRule`).
//              Agents: executable basename, exact case-insensitive match.
//              Apps:  bundle identifier or localised name, substring match;
//                      "*" or "?" makes a glob. Empty matches any app.
//              fileDownload: filename, substring match, or a glob such as
//                      "*.zip". Downloads ignores folders, hidden files, and
//                      partial download suffixes (.crdownload, .download,
//                      .part, .tmp, .filepart, .opdownload).
//              idleThreshold: numeric seconds (e.g. "300"); empty uses the
//                      300 s default.
//              musicVolume: percentage 0-100, empty turns the hook off.
//              wake/screenLock/screenUnlock must be empty. musicPlayback
//                      must be empty too: the public MediaPlayer API does not
//                      expose the source app, so a filter would never fire.
//    action   — engine behavior while the hook fires.
//              "flash"   — quick brighten, fade back to rest, restore theme.
//              "pulse"   — two quick brighten/dim beats, then fade out.
//              "hold"    — brighten, hold 2 s, fade out.
//              "fade"    — fade out and hold dark for 1 s.
//              "breathing" — switch to the hook theme (agent while it runs,
//                            system event for 30 seconds).
//              "activate" — make the hook theme the selected theme.
//              "capsBlink" — blink the Caps Lock LED three times.
//              "magsafeBlink" — slow-blink the MagSafe LED via hardware (applying needs root).
//    theme    — profile to switch to while the hook fires; empty string
//               keeps the current one.
//    enabled  — whether the hook runs.
//    unknown  — keys this build does not model are kept and written back, so
//               saving in the editor never drops another version's fields.
//
//  What is NOT observable without a system extension: notifications from
//  other apps, and download *progress*. "fileDownload" fires when the
//  file lands — the moment the user actually cares about.
//

import Foundation

/// Any JSON value, kept so keys this build does not model survive a
/// load → save round trip.
enum HookJSONValue: Codable, Hashable {
    case string(String)
    case int(Int64)
    case uint(UInt64)
    case number(Double)
    case bool(Bool)
    case null
    case array([HookJSONValue])
    case object([String: HookJSONValue])

    init(from decoder: Decoder) throws {
        let c = try decoder.singleValueContainer()
        // Order matters: JSONDecoder fails a type mismatch instead of
        // coercing. Int64/UInt64 come before Double so integer tokens
        // round-trip exactly (integers above 2^53 would lose precision as
        // Double); 1 and 1.0 both land in .int because Foundation accepts
        // 1.0 as Int64, so the two spellings are not distinct cases here.
        if c.decodeNil() { self = .null; return }
        if let value = try? c.decode(Bool.self) { self = .bool(value); return }
        if let value = try? c.decode(Int64.self) { self = .int(value); return }
        if let value = try? c.decode(UInt64.self) { self = .uint(value); return }
        if let value = try? c.decode(Double.self) {
            // A non-finite result cannot be re-encoded; keep a neutral 0.
            self = .number(value.isFinite ? value : 0)
            return
        }
        if let value = try? c.decode(String.self) { self = .string(value); return }
        if let value = try? c.decode([HookJSONValue].self) { self = .array(value); return }
        if let value = try? c.decode([String: HookJSONValue].self) { self = .object(value); return }
        // Only an unrepresentable number reaches here: every other JSON type
        // decoded above, and Foundation throws for overflow like 1e400
        // instead of yielding infinity. Keep the key as 0 so one oversized
        // unknown value cannot drop the key or fail the whole file.
        self = .number(0)
    }

    func encode(to encoder: Encoder) throws {
        var c = encoder.singleValueContainer()
        switch self {
        case .string(let value): try c.encode(value)
        case .int(let value): try c.encode(value)
        case .uint(let value): try c.encode(value)
        // A non-finite Double would make JSONEncoder throw and block every
        // hook save; write 0.0 so one bad unknown value stays local.
        case .number(let value): try c.encode(value.isFinite ? value : 0.0)
        case .bool(let value): try c.encode(value)
        case .null: try c.encodeNil()
        case .array(let value): try c.encode(value)
        case .object(let value): try c.encode(value)
        }
    }
}

/// Coding key for keys outside `Hook.CodingKeys`, so unknown keys and their
/// values can be read back and written out.
private struct HookExtraKey: CodingKey {
    var stringValue: String
    var intValue: Int? { nil }
    init(stringValue: String) { self.stringValue = stringValue }
    init?(intValue: Int) { nil }
}

struct Hook: Codable, Hashable {
    var hookType: String
    var trigger: String
    var action: String
    var theme: String
    var enabled: Bool
    var cooldown: Double?
    /// Keys this build does not model, preserved across save.
    var unknown: [String: HookJSONValue]

    enum CodingKeys: String, CodingKey {
        case hookType, trigger, action, theme, enabled, cooldown
    }

    init(hookType: String, trigger: String = "", action: String = "",
         theme: String = "", enabled: Bool = false, cooldown: Double? = nil,
         unknown: [String: HookJSONValue] = [:]) {
        self.hookType = hookType
        self.trigger = trigger
        self.action = action
        self.theme = theme
        self.enabled = enabled
        self.cooldown = cooldown
        self.unknown = unknown
    }

    // Decode with defaults for missing or wrong-type keys, so one malformed
    // field in one hook does not fail the whole file. Wrong types yield the
    // field default instead of throwing.
    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        hookType = (try? c.decodeIfPresent(String.self, forKey: .hookType)) ?? ""
        trigger = (try? c.decodeIfPresent(String.self, forKey: .trigger)) ?? ""
        action = (try? c.decodeIfPresent(String.self, forKey: .action)) ?? ""
        theme = (try? c.decodeIfPresent(String.self, forKey: .theme)) ?? ""
        enabled = (try? c.decodeIfPresent(Bool.self, forKey: .enabled)) ?? false
        cooldown = try? c.decodeIfPresent(Double.self, forKey: .cooldown)

        let all = try decoder.container(keyedBy: HookExtraKey.self)
        var extra: [String: HookJSONValue] = [:]
        for key in all.allKeys where CodingKeys(stringValue: key.stringValue) == nil {
            if let value = try? all.decode(HookJSONValue.self, forKey: key) {
                extra[key.stringValue] = value
            }
        }
        unknown = extra
    }

    func encode(to encoder: Encoder) throws {
        var c = encoder.container(keyedBy: CodingKeys.self)
        try c.encode(hookType, forKey: .hookType)
        try c.encode(trigger, forKey: .trigger)
        try c.encode(action, forKey: .action)
        try c.encode(theme, forKey: .theme)
        try c.encode(enabled, forKey: .enabled)
        try c.encodeIfPresent(cooldown, forKey: .cooldown)
        var all = encoder.container(keyedBy: HookExtraKey.self)
        for (key, value) in unknown where CodingKeys(stringValue: key) == nil {
            try all.encode(value, forKey: HookExtraKey(stringValue: key))
        }
    }
}

/// Editor grouping for the hook list.
enum HookCategory: String, CaseIterable {
    case agent = "Agent"
    case system = "System"
    case media = "Media"
}

/// How a hook's trigger string is validated.
enum TriggerRule {
    /// Free text: bundle IDs, names, or a glob.
    case pattern
    /// The trigger carries no meaning; `message` explains why it must be empty.
    case mustBeEmpty(String)
    /// Optional positive number of seconds.
    case seconds
    /// Optional 0-100 percentage.
    case percent
    /// Required executable basename.
    case agentName
}

/// Engine behavior while a hook fires. Raw values are the hooks.json
/// spelling; Hook.action stays a plain String for file compatibility.
enum HookAction: String, CaseIterable {
    case flash, pulse, hold, fade, breathing, activate, capsBlink, magsafeBlink
}

/// One row of the hook type table: the single source for menu order, display
/// names, allowed effects, editor labels and trigger validation.
struct HookSpec {
    let type: String
    let displayName: String
    let category: HookCategory
    let actions: [HookAction]
    let triggerLabel: String
    let triggerHelp: String?
    let isAgent: Bool
    let triggerRule: TriggerRule
}

enum HookStore {
    /// Test seam: when set, hooks.json lives here instead of Application
    /// Support. Production code never sets this.
    static var hooksFileURLOverride: URL?
    static var fileURL: URL { hooksFileURLOverride ?? AppState.themesDir.appendingPathComponent("hooks.json") }

    enum LoadError: LocalizedError {
        case read(String)
        case decode(String)

        var errorDescription: String? {
            switch self {
            case .read(let detail):
                return "Could not read hooks.json: \(detail)"
            case .decode(let detail):
                return "Could not decode hooks.json: \(detail)"
            }
        }
    }

    /// Creates hooks.json with the default agent hooks if none exists, so a
    /// fresh install reacts to coding agents out of the box.
    static func ensureFile() {
        let url = fileURL
        guard !FileManager.default.fileExists(atPath: url.path) else { return }
        let defaults: [Hook] = [
            // Coding agents: attention while alive, flash on exit.
            .init(hookType: "agentAttention", trigger: "claude", action: "breathing", theme: "Yawn", enabled: true),
            .init(hookType: "agentAttention", trigger: "codex", action: "breathing", theme: "Yawn", enabled: true),
            .init(hookType: "agentAttention", trigger: "opencode", action: "breathing", theme: "Yawn", enabled: true),
            .init(hookType: "agentAttention", trigger: "herdr", action: "breathing", theme: "Yawn", enabled: true),
            .init(hookType: "agentAttention", trigger: "pi", action: "breathing", theme: "Yawn", enabled: true),
            .init(hookType: "agentExit", trigger: "claude", action: "flash", theme: "", enabled: true),
            .init(hookType: "agentExit", trigger: "codex", action: "flash", theme: "", enabled: true),
            .init(hookType: "agentExit", trigger: "opencode", action: "flash", theme: "", enabled: true),
            .init(hookType: "agentExit", trigger: "herdr", action: "flash", theme: "", enabled: true),
            .init(hookType: "agentExit", trigger: "pi", action: "flash", theme: "", enabled: true),
            // System events.
            .init(hookType: "wake", trigger: "", action: "flash", theme: "", enabled: true),
            .init(hookType: "fileDownload", trigger: "", action: "flash", theme: "", enabled: true, cooldown: 2),
        ]
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.prettyPrinted, .sortedKeys]
        // Encoding the defaults cannot fail, but never fall back to writing an
        // empty array: that would look like "no hooks" instead of "no file".
        if let data = try? encoder.encode(defaults) {
            try? data.write(to: url, options: .atomic)
        }
    }

    /// Writes the full hook list back to hooks.json.
    static func save(_ hooks: [Hook]) throws {
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.prettyPrinted, .sortedKeys]
        let data = try encoder.encode(hooks)
        try data.write(to: fileURL, options: .atomic)
        // Keep the cached copy in step with what the file now says.
        cacheLock.lock()
        hookCache = modificationDate(of: fileURL).map { ($0, hooks) }
        cacheLock.unlock()
    }

    /// All supported actions.
    static let actions = HookAction.allCases.map(\.rawValue)

    /// User-facing effect names.
    static let actionDisplayNames: [String: String] = [
        "flash": "Quick flash",
        "pulse": "Pulse",
        "hold": "Hold",
        "fade": "Fade out",
        "breathing": "Breathe with theme",
        "activate": "Activate theme",
        "capsBlink": "Blink Caps Lock",
        "magsafeBlink": "Blink MagSafe",
    ]

    static func actionDisplayName(_ action: String) -> String {
        actionDisplayNames[action] ?? action.capitalized
    }

    /// Every hook type, in menu order. One row per type; nothing else may
    /// duplicate this list.
    static let hookSpecs: [HookSpec] = [
        HookSpec(type: "agentAttention", displayName: "Agent is working", category: .agent,
                 actions: [.breathing, .activate], triggerLabel: "Agent command",
                 triggerHelp: "Command name, for example claude or codex. Case-insensitive.",
                 isAgent: true, triggerRule: .agentName),
        HookSpec(type: "agentExit", displayName: "Agent finishes", category: .agent,
                 actions: [.flash, .pulse, .hold, .fade, .capsBlink, .magsafeBlink], triggerLabel: "Agent command",
                 triggerHelp: "Command name, for example claude or codex. Case-insensitive.",
                 isAgent: true, triggerRule: .agentName),
        HookSpec(type: "appLaunched", displayName: "App opens", category: .system,
                 actions: [.flash, .pulse, .hold, .fade, .breathing, .activate, .capsBlink, .magsafeBlink], triggerLabel: "App",
                 triggerHelp: "Bundle ID or app name, substring match. Empty = any app.",
                 isAgent: false, triggerRule: .pattern),
        HookSpec(type: "appTerminated", displayName: "App quits", category: .system,
                 actions: [.flash, .pulse, .hold, .fade, .breathing, .activate, .capsBlink, .magsafeBlink], triggerLabel: "App",
                 triggerHelp: "Bundle ID or app name, substring match. Empty = any app.",
                 isAgent: false, triggerRule: .pattern),
        HookSpec(type: "wake", displayName: "Mac wakes", category: .system,
                 actions: [.flash, .pulse, .hold, .fade, .breathing, .activate, .capsBlink, .magsafeBlink], triggerLabel: "Trigger", triggerHelp: nil, isAgent: false,
                 triggerRule: .mustBeEmpty("Mac wakes does not use a trigger.")),
        HookSpec(type: "fileDownload", displayName: "Download finishes", category: .system,
                 actions: [.flash, .pulse, .hold, .fade, .breathing, .activate, .capsBlink, .magsafeBlink], triggerLabel: "File name",
                 triggerHelp: "Filename or glob pattern (e.g., *.zip). Empty = any download.",
                 isAgent: false, triggerRule: .pattern),
        HookSpec(type: "appFrontmost", displayName: "App comes to front", category: .system,
                 actions: [.flash, .pulse, .hold, .fade, .breathing, .activate, .capsBlink, .magsafeBlink], triggerLabel: "App",
                 triggerHelp: "Bundle ID, app name, or glob pattern. Empty = any app.",
                 isAgent: false, triggerRule: .pattern),
        HookSpec(type: "screenLock", displayName: "Screen locks", category: .system,
                 actions: [.flash, .pulse, .hold, .fade, .breathing, .activate, .capsBlink, .magsafeBlink], triggerLabel: "Trigger", triggerHelp: nil, isAgent: false,
                 triggerRule: .mustBeEmpty("Screen lock and unlock do not use a trigger.")),
        HookSpec(type: "screenUnlock", displayName: "Screen unlocks", category: .system,
                 actions: [.flash, .pulse, .hold, .fade, .breathing, .activate, .capsBlink, .magsafeBlink], triggerLabel: "Trigger", triggerHelp: nil, isAgent: false,
                 triggerRule: .mustBeEmpty("Screen lock and unlock do not use a trigger.")),
        HookSpec(type: "idleThreshold", displayName: "Mac is idle", category: .system,
                 actions: [.flash, .pulse, .hold, .fade, .breathing, .activate, .capsBlink, .magsafeBlink], triggerLabel: "Idle seconds",
                 triggerHelp: "Seconds (e.g., 300). Empty = default 300s.",
                 isAgent: false, triggerRule: .seconds),
        HookSpec(type: "musicVolume", displayName: "Volume changes", category: .media,
                 actions: [.flash, .pulse, .hold, .fade, .breathing, .activate, .capsBlink, .magsafeBlink], triggerLabel: "Volume",
                 triggerHelp: "Volume threshold 0-100. Empty = disabled.",
                 isAgent: false, triggerRule: .percent),
        HookSpec(type: "musicPlayback", displayName: "Music plays or pauses", category: .media,
                 actions: [.flash, .pulse, .hold, .fade, .breathing, .activate, .capsBlink, .magsafeBlink], triggerLabel: "Trigger",
                 triggerHelp: "macOS does not expose the source media app, so leave the trigger empty to match any player.",
                 isAgent: false,
                 triggerRule: .mustBeEmpty("Music playback cannot filter by app. Leave the trigger empty.")),
    ]

    static func spec(for hookType: String) -> HookSpec? {
        hookSpecs.first { $0.type == hookType }
    }

    /// Returns the actions allowed for a hook type. Unknown types allow all,
    /// matching what the engine can perform.
    static func allowedActions(for hookType: String) -> [String] {
        spec(for: hookType)?.actions.map { $0.rawValue } ?? actions
    }

    /// True for hook types that match a coding-agent executable.
    static func isAgentType(_ hookType: String) -> Bool {
        spec(for: hookType)?.isAgent ?? false
    }

    /// Returns a user-facing problem with `hook`, or nil when it is valid.
    static func validationError(for hook: Hook, themes: [String]) -> String? {
        guard let spec = spec(for: hook.hookType) else {
            return "Unknown event \"\(hook.hookType)\"."
        }
        guard spec.actions.contains(where: { $0.rawValue == hook.action }) else {
            let names = spec.actions.map { actionDisplayName($0.rawValue) }.joined(separator: ", ")
            return "Effect must be one of \(names)."
        }
        let trigger = hook.trigger.trimmingCharacters(in: .whitespaces)
        switch spec.triggerRule {
        case .pattern:
            // Bundle ID, name, glob, or empty for any event.
            break
        case .mustBeEmpty(let message):
            if !trigger.isEmpty { return message }
        case .seconds:
            if !trigger.isEmpty, !(Double(trigger).map { $0 > 0 } ?? false) {
                return "Enter a positive number of seconds, or leave empty for 300."
            }
        case .percent:
            if !trigger.isEmpty, !(Double(trigger).map { $0 >= 0 && $0 <= 100 } ?? false) {
                return "Enter a number from 0 to 100, or leave empty to turn this off."
            }
        case .agentName:
            if trigger.isEmpty {
                return "Enter the agent command name."
            }
            if trigger.contains("/") {
                return "Enter a command name, not a path."
            }
        }
        if hook.action == "breathing" || hook.action == "activate" {
            guard !hook.theme.isEmpty else {
                return hook.action == "breathing"
                    ? "Breathe with theme needs a theme."
                    : "Activate theme needs a theme."
            }
            guard themes.contains(hook.theme) else {
                return "Theme \"\(hook.theme)\" does not exist."
            }
        }
        if let cooldown = hook.cooldown, !cooldown.isFinite || cooldown < 0 {
            return "Cooldown must be a finite number of seconds, zero or more."
        }
        return nil
    }

    /// All enabled hooks, or [] when the file is missing/invalid.
    /// Per-field lenient decoding keeps the rest of the file usable when one
    /// hook has a wrong-typed field.
    static func load() -> [Hook] {
        (try? loadForEditing()) ?? []
    }

    private static let cacheLock = NSLock()
    private static var hookCache: (modified: Date, hooks: [Hook])?

    /// Same hooks as `load()`, decoded only when hooks.json changed. Callers
    /// that poll (runtimes, settings rows) use this; the editor keeps `load()`
    /// so a bad file still reports its decode error there.
    static func cachedHooks() -> [Hook] {
        let modified = modificationDate(of: fileURL)
        cacheLock.lock()
        if let modified, let entry = hookCache, entry.modified == modified {
            cacheLock.unlock()
            return entry.hooks
        }
        cacheLock.unlock()
        let hooks = load()
        cacheLock.lock()
        hookCache = modified.map { ($0, hooks) }
        cacheLock.unlock()
        return hooks
    }

    /// Enabled hooks of one type, from the cached list. Shared by both
    /// runtimes; callers needing a contract deviation (the agent runtime
    /// strips cooldown) apply it to the returned copies before selecting.
    static func enabledHooks(ofType hookType: String) -> [Hook] {
        cachedHooks().filter { $0.enabled && $0.hookType == hookType }
    }

    /// Modification date, used as the cache key. Nil when the file is absent.
    private static func modificationDate(of url: URL) -> Date? {
        (try? FileManager.default.attributesOfItem(atPath: url.path))?[.modificationDate] as? Date
    }

    /// Like `load()`, but reports read and decode failures so the editor can
    /// refuse to overwrite a file it could not understand. A missing file
    /// returns [].
    static func loadForEditing() throws -> [Hook] {
        let url = fileURL
        guard FileManager.default.fileExists(atPath: url.path) else { return [] }
        let data: Data
        do {
            data = try Data(contentsOf: url)
        } catch {
            throw LoadError.read(error.localizedDescription)
        }
        do {
            return try JSONDecoder().decode([Hook].self, from: data)
        } catch {
            throw LoadError.decode(error.localizedDescription)
        }
    }

    /// Returns monitored names from a provided hooks array (for testing).
    static func monitoredNames(from hooks: [Hook]) -> [String] {
        hooks
            .filter { $0.enabled && isAgentType($0.hookType) }
            .map(\.trigger)
            .filter { !$0.isEmpty }
            .uniqueSorted()
    }

}

private extension Sequence where Element == String {
    func uniqueSorted() -> [String] {
        Array(Set(self)).sorted()
    }
}

/// Fire bookkeeping the Hooks tab shows next to each hook.
struct HookDiagnostics {
    var lastFired: Date?
    var skipped = 0
}

/// Cooldown gate and diagnostics shared by the agent and system runtimes.
struct HookDispatcher {
    private(set) var diagnostics: [Hook: HookDiagnostics] = [:]

    /// First hook that matches, has finished cooling down, and executes
    /// successfully. A hook still in its cooldown records a skip and lets
    /// the next hook take the event; a failed execution records nothing, so
    /// one busy or broken hook never swallows an event another hook could
    /// handle. Only a hook whose execute returns true is recorded fired.
    mutating func select(hooks: [Hook], matching predicate: (Hook) -> Bool,
                         now: Date = Date(), execute: (Hook) -> Bool) -> Hook? {
        for hook in hooks where predicate(hook) {
            guard cooldownElapsed(hook, now: now) else {
                let skipped = diagnostics[hook]?.skipped ?? 0
                diagnostics[hook] = HookDiagnostics(lastFired: diagnostics[hook]?.lastFired,
                                                    skipped: skipped + 1)
                continue
            }
            if execute(hook) {
                recordFired(hook, now: now)
                return hook
            }
        }
        return nil
    }

    mutating func recordFired(_ hook: Hook, now: Date) {
        diagnostics[hook] = HookDiagnostics(lastFired: now,
                                            skipped: diagnostics[hook]?.skipped ?? 0)
    }

    func cooldownElapsed(_ hook: Hook, now: Date) -> Bool {
        guard let cooldown = hook.cooldown, let last = diagnostics[hook]?.lastFired else {
            return true
        }
        return now.timeIntervalSince(last) >= cooldown
    }

    /// Merges two runtimes' diagnostics the way the Hooks tab shows them: the
    /// first non-nil lastFired wins, skips add up.
    static func mergedDiagnostics(_ a: [Hook: HookDiagnostics],
                                  _ b: [Hook: HookDiagnostics]) -> [Hook: HookDiagnostics] {
        var merged = a
        for (hook, other) in b {
            merged[hook] = HookDiagnostics(lastFired: merged[hook]?.lastFired ?? other.lastFired,
                                           skipped: (merged[hook]?.skipped ?? 0) + other.skipped)
        }
        return merged
    }
}