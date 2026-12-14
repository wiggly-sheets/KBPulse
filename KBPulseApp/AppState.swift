//
//  AppState.swift
//  KBPulseApp
//
//  Shared state for the menu bar dropdown and Settings window: theme list,
//  engine on/off, selected theme (persisted), transient hook override, plus
//  login-item registration.
//

import Foundation
import ServiceManagement
import SwiftUI
import AppKit
import Combine
import KBPulseEngine

final class AppState: ObservableObject {
    enum IconDisplayMode: String, CaseIterable, Identifiable {
        case dockOnly = "dock"
        case menuBarOnly = "menu"
        case both = "both"
        case none = "none"
        
        var id: String { rawValue }
        var description: String {
            switch self {
            case .dockOnly: return "Dock only"
            case .menuBarOnly: return "Menu bar only"
            case .both: return "Both"
            case .none: return "Neither"
            }
        }
        var showsMenuBar: Bool {
            switch self {
            case .menuBarOnly, .both: return true
            case .dockOnly, .none: return false
            }
        }
        var showsDock: Bool {
            switch self {
            case .dockOnly, .both: return true
            case .menuBarOnly, .none: return false
            }
        }
    }
    
    @Published var iconDisplayMode: IconDisplayMode = .menuBarOnly {
        didSet {
            UserDefaults.standard.set(iconDisplayMode.rawValue, forKey: "iconDisplayMode")
            applyActivationPolicy()
        }
    }

    /// Tracks whether the app has Accessibility permission for key-event capture.
    @Published private(set) var isAccessibilityGranted = false

    /// Lists basenames of active coding agents detected in the process table.
    @Published private(set) var activeAgents: [String] = []
    /// False when the process-table scan itself failed, as opposed to simply
    /// finding no agents. The Settings UI distinguishes the two.
    @Published private(set) var agentScanAvailable = true

    
    @Published private(set) var engineOn = true
    @Published var hapticsEnabled = false {
        didSet { UserDefaults.standard.set(hapticsEnabled, forKey: "hapticsEnabled") }
    }
    @Published var hapticsIntensity = 1.0 {
        didSet { UserDefaults.standard.set(hapticsIntensity, forKey: "hapticsIntensity") }
    }
    @Published private(set) var selectedTheme = ""
    /// Transient hook theme layered over the persisted base theme. Never saved.
    @Published private(set) var overrideTheme: String?
    @Published private(set) var cliInstalledPath: URL?
    @Published private(set) var cliOnPath = false
    /// Non-nil when the latest theme load failed. A selection that fails
    /// to load keeps the previous theme and is never persisted.
    @Published private(set) var themeLoadError: String?
    /// Non-nil when the last login-item change failed.
    @Published private(set) var loginItemError: String?
    /// Last LED effect result, shown in Settings.
    @Published private(set) var ledStatus: String?
    @Published private(set) var capsBlinkInFlight = false
    @Published private(set) var magSafeSupported = false
    @Published private(set) var magSafeSupportResolved = false
    @Published private(set) var magSafeMode: MagSafeLEDMode = .system
    /// Bumped by every MagSafe pick only, so a stale pick completion
    /// and the launch publish never overwrite a newer pick. Hook blinks
    /// deliberately do not bump it: they must not invalidate a pending
    /// pick completion or the launch snapshot.
    private var magSafeGeneration = 0

    let engine = Engine()

    /// Theme names plus the display names stored inside each file.
    let themeCatalog = ThemeCatalog(library: ThemeLibrary(root: AppState.themesDir))
    /// Republished catalog changes so views observing this object redraw.
    private var catalogObservation: AnyCancellable?

    /// Theme basenames, in the catalog's sorted order.
    var themes: [String] { themeCatalog.entries.map(\.name) }

    /// Polling timer for agent detection updates.
    private var agentPollTimer: Timer?

    /// Hook theme per owner (`agent`, `system`), newest application wins.
    private var overrides = OverrideStack()

    /// True while the runtimes and backlight takeover are running.
    private var servicesStarted = false

    /// True only while the engine is actually playing a loaded theme.
    /// False after any stop or load failure, so a later refresh or toggle
    /// can retry starting playback instead of assuming it is running.
    private var engineStarted = false

    /// True while an async PATH check is in flight; refreshes coalesce.
    private var cliPathCheckPending = false

    /// Active temporary theme preview. Owns engine takeover and restoration.
    private(set) lazy var preview = PreviewSession(
        player: EnginePreviewPlayer(
            engine: engine,
            onStop: { [weak self] in self?.previewPlaybackStopped() },
            onRestore: { [weak self] in self?.restorePreviewedTheme() }
        )
    )

    static let themesDir = ThemeLocations.themesDir

    init() {
        KBPPulseManager.loadPrivateFrameworks()
        // If a previous run crashed or was force-quit before restoring the
        // user's keyboard settings, put them back before taking control again.
        KBPPulseManager.restoreOrphanedSettings()
        NotificationCenter.default.addObserver(forName: NSApplication.didFinishLaunchingNotification, object: nil, queue: .main) { [weak self] _ in
            // Activation policy cannot be set reliably before the app launches.
            self?.applyActivationPolicy()
        }
        NotificationCenter.default.addObserver(forName: NSApplication.willTerminateNotification, object: nil, queue: nil) { [weak self] _ in
            self?.stopPreview()
            self?.engine.stop()
            LEDService.shared.restoreAll()
            KBPPulseManager.restoreBacklightSettings()
        }
        DistributedNotificationCenter.default().addObserver(
            forName: NSNotification.Name(CLICommand.notificationName),
            object: nil, queue: nil
        ) { [weak self] note in
            guard let self, let command = note.userInfo?[CLICommand.commandKey] as? String else { return }
            DispatchQueue.main.async {
                self.handleCLICommand(command, profile: note.userInfo?[CLICommand.profileKey] as? String)
            }
        }
        try? FileManager.default.createDirectory(at: Self.themesDir, withIntermediateDirectories: true)
        HookStore.ensureFile()
        ThemeStore.seedInitialThemesIfNeeded()
        let defaults = UserDefaults.standard
        engineOn = defaults.object(forKey: "engineEnabled") as? Bool ?? true
        hapticsEnabled = defaults.object(forKey: "hapticsEnabled") as? Bool ?? false
        let storedIntensity = defaults.object(forKey: "hapticsIntensity") as? Double ?? 1.0
        hapticsIntensity = storedIntensity.isFinite ? storedIntensity.clamped01 : 1.0
        iconDisplayMode = IconDisplayMode(rawValue: defaults.string(forKey: "iconDisplayMode") ?? "menu") ?? .menuBarOnly
        // SMC exchange off the main thread; publish when it lands. A
        // crash or force-quit mid-blink can leave the LED hardware-
        // blinking with no process to restore it; clear that on launch,
        // like restoreOrphanedSettings does for the backlight. When the
        // clear does not stick (SMC writes need root), keep the blink
        // mode visible with a status instead of claiming System.
        DispatchQueue.global(qos: .utility).async { [weak self] in
            let magSafe = MagSafeLED()
            var supported = true
            var mode = MagSafeLEDMode.system
            var status: String?
            var needsClear = false
            switch magSafe.supportState() {
            case .supported:
                if let raw = magSafe.currentRawValue() {
                    let isBlink = MagSafeLED.blinkRawValues.contains(raw)
                    if let known = MagSafeLEDMode(rawValue: raw) {
                        mode = known
                    } else if isBlink {
                        // Blink-then-off codes have no mode case.
                        mode = .slowBlink
                    } else {
                        status = "MagSafe LED reports an unknown state at launch. Pick a mode to retry."
                    }
                    needsClear = isBlink
                } else {
                    // Present but unreadable right now; picking a mode
                    // rechecks and reports. Never claim System state.
                    status = "MagSafe LED could not be read at launch. Pick a mode to retry."
                }
            case .unsupported:
                supported = false
            case .unknown:
                // Transient SMC failure: keep the picker (a pick
                // rechecks it) and say the state is unknown, instead
                // of collapsing to "no LED" until relaunch.
                status = "MagSafe LED state unknown at launch (SMC did not answer). Pick a mode to retry."
            }
            let publish: (MagSafeSetResult?) -> Void = { clearResult in
                DispatchQueue.main.async { [weak self] in
                    guard let self else { return }
                    self.magSafeSupportResolved = true
                    if self.magSafeGeneration != 0 {
                        // A pick landed first; its state wins.
                        self.magSafeSupported = supported
                        return
                    }
                    if clearResult == .applied { mode = .system }
                    if clearResult == .unsupported { supported = false }
                    let clearNotStuck: Bool
                    if case .notStuck = clearResult { clearNotStuck = true } else { clearNotStuck = false }
                    if (clearNotStuck || clearResult == .unreadable), status == nil {
                        status = "MagSafe LED is blinking (left over from an earlier session) — Run: sudo kbpulse magsafe system"
                    }
                    self.magSafeSupported = supported
                    self.magSafeMode = mode
                    if let status {
                        self.ledStatus = status
                    } else if self.ledStatus == "MagSafe state not known yet. Try again in a moment." {
                        // A hook failed during the launch probe; its
                        // placeholder is stale now support resolved.
                        self.ledStatus = nil
                    }
                }
            }
            if needsClear {
                // Through LEDService so the clear serializes with picks
                // and hook blinks on the MagSafe queue.
                LEDService.shared.setMagSafe(.system) { publish($0) }
            } else {
                publish(nil)
            }
        }
        catalogObservation = themeCatalog.objectWillChange.sink { [weak self] _ in
            self?.objectWillChange.send()
        }
        refreshThemes()
        refreshCLIStatus()
        updateAccessibilityStatus()
        updateAgentDetection()
        startAccessibilityPolling()
        if engineOn { startEngineServices() }
    }

    func refreshCLIStatus() {
        cliInstalledPath = CLISymlinkManager.installedPath
        guard !cliPathCheckPending else { return }
        cliPathCheckPending = true
        CLISymlinkManager.isOnPATHAsync { [weak self] result in
            guard let self else { return }
            cliPathCheckPending = false
            cliOnPath = result
        }
    }

    /// Updates the accessibility-granted state exposed to the UI.
    func updateAccessibilityStatus() {
        let granted = ReactiveEngine.isAccessibilityGranted(prompt: false)
        if granted != isAccessibilityGranted { isAccessibilityGranted = granted }
    }

    /// Scans the process table and publishes active agent basenames.
    func updateAgentDetection() {
        if let agents = AgentMonitor.activeAgents {
            if activeAgents != agents { activeAgents = agents }
            if !agentScanAvailable { agentScanAvailable = true }
        } else {
            // nil means scan failed; show empty so the UI displays "unavailable".
            if !activeAgents.isEmpty { activeAgents = [] }
            if agentScanAvailable { agentScanAvailable = false }
        }
    }

    /// Starts periodic polling for accessibility status and agent detection.
    private func startAccessibilityPolling() {
        agentPollTimer?.invalidate()
        agentPollTimer = Timer.scheduledTimer(withTimeInterval: 2.0, repeats: true) { [weak self] _ in
            self?.updateAccessibilityStatus()
            self?.updateAgentDetection()
        }
    }

    /// Reloads the catalog and reconciles playback. Returns true when it
    /// (re)started the engine, so callers can avoid starting it twice.
    @discardableResult
    func refreshThemes() -> Bool {
        guard themeCatalog.reload() else {
            // Directory unreadable: keep whatever is playing, but never keep
            // the keyboard settings taken over with nothing playing.
            if !engineStarted, !preview.isPlaying {
                KBPPulseManager.restoreBacklightSettings()
            }
            return false
        }
        let preEffectiveTheme = effectiveTheme
        let loaded = ensureLoadableSelectedTheme()
        let effectiveChangedDuringEnsure = effectiveTheme != preEffectiveTheme
        pruneOverrides()
        // No loadable theme remains: stop playback instead of looping the
        // deleted/corrupt theme still held by the engine thread.
        guard loaded else {
            if engineOn { engine.stop() }
            engineStarted = false
            if !preview.isPlaying { KBPPulseManager.restoreBacklightSettings() }
            return false
        }
        // Restart when the fallback changed the playing theme, or when the
        // engine is not running (e.g. an earlier load failure stopped it),
        // so fixing or deleting theme files externally can recover playback.
        if engineOn, effectiveChangedDuringEnsure || !engineStarted {
            // Services not started yet means this is the launch path, and
            // starting them already starts playback: do not start twice.
            guard servicesStarted else {
                startEngineServices()
                return engineStarted
            }
            return startEngine()
        }
        return false
    }

    /// Resolves the selection to the first loadable theme, trying the saved
    /// name, then the current selection, then catalog order. A loadable
    /// fallback that differs from the saved value is persisted; a name that
    /// failed to load is never persisted. Returns false when no theme loads.
    @discardableResult
    private func ensureLoadableSelectedTheme() -> Bool {
        let names = themes
        let saved = UserDefaults.standard.string(forKey: "selectedTheme")
        var candidates: [String] = []
        if let saved, names.contains(saved) { candidates.append(saved) }
        if names.contains(selectedTheme), !candidates.contains(selectedTheme) {
            candidates.append(selectedTheme)
        }
        for name in names where !candidates.contains(name) { candidates.append(name) }

        var lastError: Error?
        for name in candidates {
            do {
                _ = try themeCatalog.library.load(name)
                selectedTheme = name
                themeLoadError = nil
                if !names.isEmpty, name != saved {
                    UserDefaults.standard.set(name, forKey: "selectedTheme")
                }
                return true
            } catch {
                lastError = error
            }
        }
        selectedTheme = ""
        themeLoadError = names.isEmpty
            ? "No themes available to load."
            : "Could not load any theme: \(lastError?.localizedDescription ?? "unknown error")"
        return false
    }

    // MARK: - Bindings shared by menu and Settings window

    var effectiveTheme: String { overrideTheme ?? selectedTheme }

    var engineBinding: Binding<Bool> {
        Binding(get: { self.engineOn }, set: { self.setEngine($0) })
    }

    var hapticsBinding: Binding<Bool> {
        Binding(get: { self.hapticsEnabled }, set: { self.hapticsEnabled = $0 })
    }

    var hapticsIntensityBinding: Binding<Double> {
        Binding(get: { self.hapticsIntensity }, set: { self.hapticsIntensity = $0 })
    }

    var themeBinding: Binding<String> {
        Binding(get: { self.selectedTheme }, set: { _ = self.selectTheme($0) })
    }

    var loginItemBinding: Binding<Bool> {
        Binding(get: { self.isLoginItemEnabled }, set: { self.setLoginItem($0) })
    }

    func setEngine(_ on: Bool) {
        // Toggling on while already on retries a start that previously
        // failed (engineStarted == false) instead of being a no-op.
        guard on != engineOn || (on && !engineStarted) else { return }
        // Update the desired state first: stopping a preview consults it to
        // decide whether to hand the keyboard settings back or keep them
        // for the playback that follows.
        engineOn = on
        stopPreview()
        UserDefaults.standard.set(on, forKey: "engineEnabled")
        if on {
            if servicesStarted {
                _ = startEngine()
            } else {
                startEngineServices()
            }
        } else {
            stopEngineServices()
        }
    }

    /// User action: picks the persisted base theme and drops any hook override.
    /// Returns true when the theme is active (including already selected);
    /// false when it failed to load, in which case the current selection
    /// is preserved and never persisted over.
    @discardableResult
    func selectTheme(_ name: String) -> Bool {
        guard themes.contains(name) else { return false }
        // Same-name re-selection is a no-op only while that theme is
        // actually playing; when the engine is stopped it retries the start.
        guard name != selectedTheme || overrideTheme != nil || !engineStarted else { return true }
        let theme: Theme
        do {
            theme = try themeCatalog.library.load(name)
        } catch {
            themeLoadError = "Could not load theme \"\(name)\": \(error.localizedDescription)"
            return false
        }
        if let message = unplayableMessage(for: theme, name: name) {
            themeLoadError = message
            return false
        }
        stopPreview()
        overrides.removeAll()
        overrideTheme = nil
        selectedTheme = name
        UserDefaults.standard.set(name, forKey: "selectedTheme")
        themeLoadError = nil
        if engineOn {
            // Take the backlight over before the loop thread can write a
            // brightness, or the saved originals are KBPulse's own values.
            KBPPulseManager.modifyBacklightSettings()
            engine.setTheme(theme)
            engineStarted = true
        }
        AgentHookRuntime.resetForThemeSelection()
        return true
    }

    /// Applies a transient hook theme. `owner` lets one hook layer clear
    /// only its own override without disturbing another layer's.
    /// Returns true only when the requested override theme is playing. On
    /// a failed start the owner's previous override is restored (or the
    /// owner removed when it had none), the revealed theme is restarted,
    /// and this returns false unconditionally. Re-applying a theme the
    /// owner already holds but that is buried under another owner promotes
    /// that owner back to the top.
    @discardableResult
    func applyOverrideTheme(_ name: String, owner: String) -> Bool {
        guard themes.contains(name) else { return false }
        guard overrides.current != name else { return true }
        let previous = overrides.theme(for: owner)
        overrides.push(owner: owner, theme: name)
        if updateOverrideTheme() { return true }
        if let previous {
            overrides.push(owner: owner, theme: previous)
        } else {
            overrides.remove(owner: owner)
        }
        _ = updateOverrideTheme()
        return false
    }

    func clearOverride(owner: String) {
        guard overrides.remove(owner: owner) else { return }
        updateOverrideTheme()
    }

    // MARK: - CLI relay

    /// Handles a command posted by the `kbpulse` CLI over a distributed
    /// notification. Unknown or missing profile names are ignored.
    private func handleCLICommand(_ command: String, profile: String?) {
        switch command {
        case "set":
            guard let profile, themes.contains(profile) else { return }
            if !engineOn { setEngine(true) }
            selectTheme(profile)
        case "off":
            setEngine(false)
        case "flash":
            guard engineOn else { return }
            engine.flash()
        default:
            break
        }
    }

    // MARK: - LED effects

    var magSafeBinding: Binding<MagSafeLEDMode> {
        Binding(get: { self.magSafeMode }, set: { self.setMagSafeMode($0) })
    }

    func blinkCapsLock() {
        guard !capsBlinkInFlight else { return }
        capsBlinkInFlight = true
        LEDService.shared.blinkCapsLock { [weak self] ok in
            DispatchQueue.main.async {
                guard let self else { return }
                self.capsBlinkInFlight = false
                self.ledStatus = ok ? "Caps Lock LED blinked." : "Caps Lock LED blink failed (no built-in LED found, or the write was denied — Input Monitoring permission may be required)."
            }
        }
    }

    func setMagSafeMode(_ mode: MagSafeLEDMode) {
        magSafeGeneration += 1
        let generation = magSafeGeneration
        let previous = magSafeMode
        magSafeMode = mode
        LEDService.shared.setMagSafe(mode) { [weak self] result in
            DispatchQueue.main.async {
                guard let self else { return }
                // A newer pick superseded this one; its completion owns the UI.
                guard generation == self.magSafeGeneration else { return }
                switch result {
                case .applied:
                    // For .system the read-back reports the actual
                    // color, not the requested mode; keep the picker
                    // on System instead of snapping it to whatever
                    // color the LED already showed.
                    self.ledStatus = mode == .system
                        ? "MagSafe LED: System requested (write acknowledged)."
                        : "MagSafe LED: \(mode.displayName)."
                case .unsupported:
                    self.magSafeMode = previous
                    self.ledStatus = "No controllable MagSafe LED on this Mac."
                case .notStuck:
                    self.magSafeMode = previous
                    self.ledStatus = "MagSafe did not change — SMC writes need root. Run: sudo kbpulse magsafe \(mode.cliName)"
                case .unreadable:
                    self.magSafeMode = previous
                    self.ledStatus = "MagSafe LED could not be read (SMC unavailable). Try again."
                }
            }
        }
    }

    /// Hook funnel for LED actions. Returns true when delivered to
    /// LEDService; actions run async, so true does not mean the hardware
    /// write verified. The outcome lands in ledStatus on completion.
    @discardableResult
    func performLEDHookAction(_ action: String) -> Bool {
        switch action {
        case "capsBlink":
            guard !capsBlinkInFlight else { return false }
            blinkCapsLock()
            return true
        case "magsafeBlink":
            LEDService.shared.blinkMagSafe { [weak self] ok in
                DispatchQueue.main.async {
                    guard let self else { return }
                    if ok {
                        self.ledStatus = "MagSafe LED blinking (slow)."
                    } else if !self.magSafeSupportResolved {
                        self.ledStatus = "MagSafe state not known yet. Try again in a moment."
                    } else if self.magSafeSupported {
                        self.ledStatus = "MagSafe blink did not apply — SMC writes need root. Run: sudo kbpulse magsafe slow-blink"
                    } else {
                        self.ledStatus = "No controllable MagSafe LED on this Mac."
                    }
                }
            }
            return true
        default:
            return false
        }
    }

    // MARK: - Launch at login

    var isLoginItemEnabled: Bool {
        SMAppService.mainApp.status == .enabled
    }

    func setLoginItem(_ on: Bool) {
        do {
            if on {
                try SMAppService.mainApp.register()
            } else {
                try SMAppService.mainApp.unregister()
            }
            loginItemError = nil
        } catch {
            loginItemError = "Could not \(on ? "enable" : "disable") launch at login: \(error.localizedDescription)"
        }
        objectWillChange.send()
    }

    // MARK: - Private

    private func startEngineServices() {
        guard !servicesStarted else { return }
        servicesStarted = true
        _ = ensureLoadableSelectedTheme()
        // startEngine modifies backlight settings only on a successful start.
        _ = startEngine()
        AgentHookRuntime.shared.start(in: self)
        SystemEventRuntime.shared.start(in: self)
    }

    private func stopEngineServices() {
        guard servicesStarted else { return }
        servicesStarted = false
        SystemEventRuntime.shared.stop()
        AgentHookRuntime.shared.stop()
        engine.stop()
        engineStarted = false
        KBPPulseManager.restoreBacklightSettings()
    }

    static let accessibilitySettingsURL = URL(
        string: "x-apple.systempreferences:com.apple.preference.security?Privacy_Accessibility")!

    func openAccessibilitySettings() {
        NSWorkspace.shared.open(Self.accessibilitySettingsURL)
    }

    /// Applies dock visibility for the current mode. Call on the main thread.
    private func applyActivationPolicy() {
        let policy: NSApplication.ActivationPolicy = iconDisplayMode.showsDock ? .regular : .accessory
        guard NSApp.activationPolicy() != policy else { return }
        NSApp.setActivationPolicy(policy)
    }

    /// Why a loaded theme cannot play, or nil when it can. Playability only
    /// (no animations and no reactive section); editor validation issues
    /// must not block playback of an imperfect theme.
    private func unplayableMessage(for theme: Theme, name: String) -> String? {
        guard theme.animations.isEmpty, theme.reactive == nil else { return nil }
        return "Theme \"\(name)\" has no animations or typing reactions to play."
    }

    @discardableResult
    private func startEngine(for requestedTheme: String? = nil) -> Bool {
        let name = requestedTheme ?? effectiveTheme
        guard !name.isEmpty else {
            if themeLoadError == nil {
                themeLoadError = "No themes available to load."
            }
            return failedStart()
        }
        do {
            let theme = try themeCatalog.library.load(name)
            if let message = unplayableMessage(for: theme, name: name) {
                themeLoadError = message
                return failedStart()
            }
            // Take the backlight over before the loop thread starts: it
            // writes brightness immediately, and the saved originals must
            // be the user's values, not KBPulse's own.
            KBPPulseManager.modifyBacklightSettings()
            engine.setTheme(theme)
            themeLoadError = nil
            engineStarted = true
            return true
        } catch {
            themeLoadError = "Could not load theme \"\(name)\": \(error.localizedDescription)"
            return failedStart()
        }
    }

    /// Failure tail for startEngine: nothing is playing, so stop the engine
    /// and hand the keyboard settings back instead of leaving idle dim
    /// disabled. With the engine disabled another owner could still be
    /// playing, so only reconcile what this path actually stopped.
    private func failedStart() -> Bool {
        if engineOn {
            engine.stop()
            KBPPulseManager.restoreBacklightSettings()
        }
        engineStarted = false
        return false
    }

    // MARK: - Temporary theme preview

    /// Plays the current editor contents without changing the persisted
    /// selection, then restores whatever was playing before.
    func previewTheme(_ theme: Theme) {
        preview.play(theme: theme)
    }

    /// Ends a preview and returns to the previous state.
    func cancelPreview() {
        preview.cancel()
    }

    /// Ends a preview without restoring (used when another action already
    /// takes ownership of the engine).
    func stopPreview() {
        preview.stop()
    }

    private func restorePreviewedTheme() {
        if engineOn, startEngine() { return }
        // Nothing is playing: give the keyboard settings back.
        engine.stop()
        engineStarted = false
        KBPPulseManager.restoreBacklightSettings()
    }

    /// Runs after a preview stopped the engine. Base playback is no longer
    /// running, and with the engine disabled nothing will restart it, so the
    /// keyboard settings go back to the user.
    private func previewPlaybackStopped() {
        engineStarted = false
        if !engineOn { KBPPulseManager.restoreBacklightSettings() }
    }

    /// Recomputes the effective theme after an override change and starts
    /// it when it changed or when the engine is not running. Returns false
    /// only when that start failed.
    @discardableResult
    private func updateOverrideTheme() -> Bool {
        let before = effectiveTheme
        overrideTheme = overrides.current
        guard engineOn else { return true }
        guard effectiveTheme != before || !engineStarted else { return engineStarted }
        return startEngine()
    }

    /// Drops overrides whose theme file disappeared.
    private func pruneOverrides() {
        guard overrides.prune(validNames: Set(themes)) else { return }
        updateOverrideTheme()
    }

    /// Keeps the active theme and overrides attached to a theme whose file
    /// was renamed by the editor.
    func themeRenamed(from oldName: String, to newName: String) {
        if selectedTheme == oldName {
            selectedTheme = newName
            UserDefaults.standard.set(newName, forKey: "selectedTheme")
        }
        overrides.rename(old: oldName, new: newName)
        // The stack now holds the new name, but the published effective
        // override is a separate copy. Left stale, the next start loads the
        // old name, fails, and stops playback.
        if overrideTheme == oldName { overrideTheme = newName }
        themeEdited(newName)
    }

    /// Restarts the loop with a fresh profile after the theme file was saved.
    func themeEdited(_ name: String) {
        stopPreview()
        // Restart the saved theme first when it is the active one: refresh
        // only starts when the engine is not running, so it cannot start it
        // twice.
        if engineOn, effectiveTheme == name { _ = startEngine(for: name) }
        refreshThemes()
    }

    /// Re-reads the theme directory after files were added or removed and
    /// restarts the loop so a deleted theme cannot keep playing from memory.
    func themeFilesChanged() {
        stopPreview()
        let restarted = refreshThemes()
        // A still-running engine holds the pre-refresh theme in memory;
        // refresh only restarts it when the selection changed or it stopped.
        if engineOn, !restarted { _ = startEngine() }
    }
}

/// Hook theme overrides, one per owner. The most recently pushed owner wins.
/// Transient: nothing here is persisted.
struct OverrideStack {
    private var themes: [String: String] = [:]
    private var order: [String] = []

    var entries: [(owner: String, theme: String)] {
        order.compactMap { owner in themes[owner].map { (owner, $0) } }
    }

    var current: String? { entries.last?.theme }

    func theme(for owner: String) -> String? { themes[owner] }

    mutating func push(owner: String, theme: String) {
        themes[owner] = theme
        order.removeAll { $0 == owner }
        order.append(owner)
    }

    @discardableResult
    mutating func remove(owner: String) -> Bool {
        guard themes.removeValue(forKey: owner) != nil else { return false }
        order.removeAll { $0 == owner }
        return true
    }

    mutating func removeAll() {
        themes.removeAll()
        order.removeAll()
    }

    /// Replaces an owner's theme without changing precedence.
    mutating func update(theme: String, forOwner owner: String) {
        guard themes[owner] != nil else { return }
        themes[owner] = theme
    }

    mutating func prune(validNames: Set<String>) -> Bool {
        let stale = entries.filter { !validNames.contains($0.theme) }.map(\.owner)
        for owner in stale { remove(owner: owner) }
        return !stale.isEmpty
    }

    mutating func rename(old: String, new: String) {
        for entry in entries where entry.theme == old {
            update(theme: new, forOwner: entry.owner)
        }
    }
}
