//
//  SystemEventRuntime.swift
//  KBPulseApp
//
//  Reacts to system events that have public macOS APIs:
//    app launched / app terminated — NSWorkspace notifications
//    sleep / wake               — NSWorkspace notifications
//    file appears in Downloads  — FSEvents on the Downloads folder
//    app frontmost change       — NSWorkspace.didActivateApplicationNotification (debounced)
//    screen lock / unlock       — distributed notifications, seeded from CGSession
//    idle threshold             — poll CGEventSource.secondsSinceLastEventType every 10 s
//    music volume               — CoreAudio listener on the default output device
//    music playback             — poll MediaRemote every 2.5 s (no push API exists)
//
//  Notifications from other apps are NOT observable without a system
//  extension (which needs notarization + entitlements), so that category
//  is intentionally absent. Download *progress* is also not exposed by
//  macOS — we flash when the file lands, which is the moment the user
//  actually cares about.
//
//  All three run on the main thread and only touch AppState/engine bindings;
//  the brightness API is never called directly here.
//

import Cocoa
import CoreAudio
import CoreGraphics
import CoreServices
import Darwin
import Foundation

/// Reads the system-wide Now Playing session. The public MediaPlayer API only
/// exposes the calling app's own session, so KBPulse loads MediaRemote the
/// same way it loads CoreBrightness. If the framework or its symbols are not
/// available, playback hooks simply stay dormant.
private enum MediaRemoteClient {
    private typealias GetInfo = @convention(c) (
        DispatchQueue,
        @escaping @convention(block) (CFDictionary?) -> Void
    ) -> Void

    private typealias GetIsPlaying = @convention(c) (
        DispatchQueue,
        @escaping @convention(block) (Bool) -> Void
    ) -> Void

    private enum Key {
        static let title = "kMRMediaRemoteNowPlayingInfoTitle"
        static let artist = "kMRMediaRemoteNowPlayingInfoArtist"
        static let album = "kMRMediaRemoteNowPlayingInfoAlbum"
    }

    private static let frameworkHandle: UnsafeMutableRawPointer? = dlopen(
        "/System/Library/PrivateFrameworks/MediaRemote.framework/MediaRemote",
        RTLD_LAZY)

    private static let getInfo: GetInfo? = {
        guard let frameworkHandle,
              let symbol = dlsym(frameworkHandle, "MRMediaRemoteGetNowPlayingInfo") else {
            return nil
        }
        return unsafeBitCast(symbol, to: GetInfo.self)
    }()

    private static let getIsPlaying: GetIsPlaying? = {
        guard let frameworkHandle,
              let symbol = dlsym(frameworkHandle, "MRMediaRemoteGetNowPlayingApplicationIsPlaying") else {
            return nil
        }
        return unsafeBitCast(symbol, to: GetIsPlaying.self)
    }()

    static var isAvailable: Bool { getInfo != nil }

    /// Fetches the now-playing dictionary and playback state, then calls
    /// completion on the main queue.
    static func fetch(completion: @escaping ([String: Any]?, Bool) -> Void) {
        guard let getInfo else {
            completion(nil, false)
            return
        }
        let callbackQueue = DispatchQueue(label: "com.kbpulse.mediaremote.callback")
        let group = DispatchGroup()
        var info: [String: Any]?
        var isPlaying = false

        group.enter()
        getInfo(callbackQueue) { dictionary in
            info = dictionary as? [String: Any]
            group.leave()
        }

        if let getIsPlaying {
            group.enter()
            getIsPlaying(callbackQueue) { playing in
                isPlaying = playing
                group.leave()
            }
        }

        group.notify(queue: .main) {
            completion(info, isPlaying)
        }
    }

    static func title(from info: [String: Any]?) -> String {
        info?[Key.title] as? String ?? ""
    }

    static func artist(from info: [String: Any]?) -> String {
        info?[Key.artist] as? String ?? ""
    }

    static func album(from info: [String: Any]?) -> String {
        info?[Key.album] as? String ?? ""
    }
}

/// Every piece of mutable poll state, reset by one path so start/stop can
/// never drift apart again. Timers, streams and listeners live outside this
/// struct because they hold registrations, not observations.
private struct EventState {
    var wasAsleep = false
    var lastDownloads: Set<String> = []
    var lastFrontmostApp: String?
    var lastScreenLocked = false
    var lastIdleFireByTrigger: [String: Date] = [:]
    /// Nil means no readable baseline yet; the first readable volume only
    /// seeds it, because no crossing can be known from one reading.
    var lastVolumeLevel: Float?
    var lastPlaybackIsPlaying = false
    var lastTrackTitle = ""
    var lastTrackArtist = ""
    var lastTrackAlbum = ""
    var playbackSeeded = false
    var playbackFetchInFlight = false
    var playbackFetchStartedAt: Date?
    var dispatcher = HookDispatcher()

    mutating func reset() {
        self = EventState()
    }
}

/// Lock-guarded start/stop generation. Capture with `current()`, compare
/// with `matches(_:)`; values are monotonic across runs, so a value captured
/// from a previous run never matches again.
private final class GenerationToken {
    private let lock = NSLock()
    private var value = 0

    func bump() {
        lock.lock()
        value += 1
        lock.unlock()
    }

    func current() -> Int {
        lock.lock()
        defer { lock.unlock() }
        return value
    }

    func matches(_ captured: Int) -> Bool {
        current() == captured
    }
}

final class SystemEventRuntime {
    static let shared = SystemEventRuntime()

    private static let partialDownloadSuffixes = [".crdownload", ".download", ".part", ".tmp", ".filepart", ".opdownload"]

    private let workspace = NSWorkspace.shared
    private var eventState = EventState()
    private weak var state: AppState?
    /// Injected by AppState because it owns the engine; weak because the
    /// singleton must never keep an engine alive past its owner.
    weak var engine: Engine?
    /// Bumped on every start/stop so async callbacks scheduled by a previous
    /// run can tell they are stale and drop silently. Behind a lock because
    /// the CoreAudio listener reads it off-main while start/stop bump it on
    /// main; a plain Int here was a data race.
    private let generationToken = GenerationToken()
    /// Serial utility queue for Downloads scans: the main thread never lists
    /// the directory, and serial order keeps scan results publishing in
    /// enqueue order so a later scan cannot overtake an earlier diff.
    private let downloadsQueue = DispatchQueue(label: "com.kbpulse.downloads-scan", qos: .utility)

    private var idleTimer: Timer?
    private var musicPlaybackTimer: Timer?
    private var overrideTimer: Timer?
    private var frontmostDebounceTimer: Timer?
    private var downloadsStream: FSEventStreamRef?
    private var volumeListenerDeviceID = AudioObjectID(kAudioObjectUnknown)
    /// Elements the volume listener is registered on; empty means none.
    private var volumeListenerElements: [AudioObjectPropertyElement] = []
    /// Main thread only: a poll is already queued for this callback burst.
    private var volumePollPending = false
    private var deviceChangeListenerRegistered = false

    // MARK: - Lifecycle

    func start(in state: AppState) {
        generationToken.bump()
        self.state = state
        engine = state.engine
        stopTimersAndListeners()
        removeObservers()
        eventState.reset()
        // Seeds below replace reset defaults: without them the first real
        // event after a restart looks like a change and flashes spuriously.
        eventState.lastFrontmostApp = workspace.frontmostApplication?.bundleIdentifier
        eventState.lastScreenLocked = currentScreenIsLocked()
        // Baseline scan runs off-main like every later scan; it enqueues
        // before the stream starts, so its publish lands before any diff.
        seedDownloads()
        eventState.lastVolumeLevel = SystemVolumeClient.systemOutputVolume()
        workspace.notificationCenter.addObserver(
            self, selector: #selector(sleepNotification(_:)),
            name: NSWorkspace.willSleepNotification, object: nil)
        workspace.notificationCenter.addObserver(
            self, selector: #selector(wakeNotification(_:)),
            name: NSWorkspace.didWakeNotification, object: nil)
        workspace.notificationCenter.addObserver(
            self, selector: #selector(appLaunched(_:)),
            name: NSWorkspace.didLaunchApplicationNotification, object: nil)
        workspace.notificationCenter.addObserver(
            self, selector: #selector(appTerminated(_:)),
            name: NSWorkspace.didTerminateApplicationNotification, object: nil)
        workspace.notificationCenter.addObserver(
            self, selector: #selector(appDidActivate(_:)),
            name: NSWorkspace.didActivateApplicationNotification, object: nil)
        // Distributed, not workspace: screen lock lives in the login session.
        DistributedNotificationCenter.default().addObserver(
            self, selector: #selector(screenLockedNotification(_:)),
            name: NSNotification.Name("com.apple.screenIsLocked"), object: nil)
        DistributedNotificationCenter.default().addObserver(
            self, selector: #selector(screenUnlockedNotification(_:)),
            name: NSNotification.Name("com.apple.screenIsUnlocked"), object: nil)
        startDownloadsStream()
        startVolumeListener()
        startDeviceChangeListener()
        // Idle and playback poll because neither has a public push API:
        // CGEventSource exposes no idle callback, and MediaRemote is
        // fetch-only. shortcut: polling, upgrade if Apple ships push APIs.
        idleTimer = scheduleRepeatingTimer(interval: 10.0) { [weak self] in
            self?.pollIdle()
        }
        musicPlaybackTimer = scheduleRepeatingTimer(interval: 2.5) { [weak self] in
            self?.pollMusicPlayback()
        }
        // Seed the initial playback state immediately; the first response is
        // recorded without firing a hook.
        pollMusicPlayback()
    }

    func stop() {
        generationToken.bump()
        stopTimersAndListeners()
        removeObservers()
        eventState.reset()
        state?.clearOverride(owner: "system")
        state = nil
        engine = nil
    }

    private func stopTimersAndListeners() {
        idleTimer?.invalidate()
        idleTimer = nil
        musicPlaybackTimer?.invalidate()
        musicPlaybackTimer = nil
        overrideTimer?.invalidate()
        overrideTimer = nil
        frontmostDebounceTimer?.invalidate()
        frontmostDebounceTimer = nil
        stopDownloadsStream()
        removeVolumeListener()
        removeDeviceChangeListener()
    }

    private func removeObservers() {
        DistributedNotificationCenter.default().removeObserver(self)
        workspace.notificationCenter.removeObserver(self)
    }

    private func scheduleRepeatingTimer(interval: TimeInterval, action: @escaping () -> Void) -> Timer {
        let timer = Timer.scheduledTimer(withTimeInterval: interval, repeats: true) { _ in
            action()
        }
        RunLoop.main.add(timer, forMode: .common)
        return timer
    }

    // MARK: - Notifications

    @objc private func appLaunched(_ notification: Notification) {
        guard let app = notification.userInfo?[NSWorkspace.applicationUserInfoKey] as? NSRunningApplication else { return }
        fire(hookType: "appLaunched", trigger: app.bundleIdentifier ?? app.localizedName ?? "")
    }

    @objc private func appTerminated(_ notification: Notification) {
        guard let app = notification.userInfo?[NSWorkspace.applicationUserInfoKey] as? NSRunningApplication else { return }
        fire(hookType: "appTerminated", trigger: app.bundleIdentifier ?? app.localizedName ?? "")
    }

    @objc private func sleepNotification(_ notification: Notification) {
        eventState.wasAsleep = true
    }

    @objc private func wakeNotification(_ notification: Notification) {
        guard eventState.wasAsleep else { return }
        eventState.wasAsleep = false
        fire(hookType: "wake", trigger: "")
    }

    @objc private func appDidActivate(_ notification: Notification) {
        guard let app = notification.userInfo?[NSWorkspace.applicationUserInfoKey] as? NSRunningApplication else { return }
        let bundleID = app.bundleIdentifier ?? app.localizedName ?? ""
        // Debounce 200 ms to avoid flicker when apps activate in quick succession
        frontmostDebounceTimer?.invalidate()
        frontmostDebounceTimer = Timer.scheduledTimer(withTimeInterval: 0.2, repeats: false) { [weak self] _ in
            guard let self else { return }
            if self.eventState.lastFrontmostApp != bundleID {
                self.eventState.lastFrontmostApp = bundleID
                self.fire(hookType: "appFrontmost", trigger: bundleID)
            }
        }
    }

    // MARK: - Downloads (FSEvents push)

    // Info pointer is unretained because this runtime is a permanent
    // singleton; a retained pointer would cycle with the stream.
    private static let downloadsCallback: FSEventStreamCallback = { _, info, _, _, _, _ in
        guard let info else { return }
        let runtime = Unmanaged<SystemEventRuntime>.fromOpaque(info).takeUnretainedValue()
        let capturedGeneration = runtime.generationToken.current()
        DispatchQueue.main.async {
            guard runtime.generationToken.matches(capturedGeneration), runtime.state != nil else { return }
            runtime.handleDownloadsChanged()
        }
    }

    private func startDownloadsStream() {
        guard downloadsStream == nil,
              let downloads = FileManager.default.urls(for: .downloadsDirectory, in: .userDomainMask).first else {
            return
        }
        var context = FSEventStreamContext(
            version: 0,
            info: Unmanaged.passUnretained(self).toOpaque(),
            retain: nil, release: nil, copyDescription: nil)
        guard let stream = FSEventStreamCreate(
            kCFAllocatorDefault,
            Self.downloadsCallback,
            &context,
            [downloads.path] as CFArray,
            FSEventStreamEventId(kFSEventStreamEventIdSinceNow),
            1.0,
            FSEventStreamCreateFlags(0)) else {
            return
        }
        downloadsStream = stream
        FSEventStreamSetDispatchQueue(stream, DispatchQueue.main)
        _ = FSEventStreamStart(stream)
    }

    private func stopDownloadsStream() {
        guard let stream = downloadsStream else { return }
        FSEventStreamStop(stream)
        FSEventStreamInvalidate(stream)
        downloadsStream = nil
    }

    /// Seeds the baseline off-main; publishing happens on main behind the
    /// generation guard, exactly like a diff publish.
    private func seedDownloads() {
        let capturedGeneration = generationToken.current()
        downloadsQueue.async { [weak self] in
            guard let self else { return }
            let scanned = Self.scanDownloads()
            DispatchQueue.main.async {
                guard self.generationToken.matches(capturedGeneration), self.state != nil else { return }
                self.eventState.lastDownloads = scanned
            }
        }
    }

    private func handleDownloadsChanged() {
        let capturedGeneration = generationToken.current()
        downloadsQueue.async { [weak self] in
            guard let self else { return }
            let now = Self.scanDownloads()
            DispatchQueue.main.async {
                guard self.generationToken.matches(capturedGeneration), self.state != nil else { return }
                // A file that exists now but was not in the seeded set is new.
                for name in now where !self.eventState.lastDownloads.contains(name) {
                    self.fire(hookType: "fileDownload", trigger: name)
                }
                self.eventState.lastDownloads = now
            }
        }
    }

    private static func scanDownloads() -> Set<String> {
        let downloads = FileManager.default.urls(for: .downloadsDirectory, in: .userDomainMask).first
        guard let downloads else { return [] }
        let urls = (try? FileManager.default.contentsOfDirectory(
            at: downloads,
            includingPropertiesForKeys: [.isDirectoryKey],
            options: [.skipsHiddenFiles])) ?? []
        var names = Set<String>()
        for url in urls {
            if (try? url.resourceValues(forKeys: [.isDirectoryKey]))?.isDirectory == true { continue }
            let name = url.lastPathComponent
            let lower = name.lowercased()
            if Self.partialDownloadSuffixes.contains(where: { lower.hasSuffix($0) }) { continue }
            names.insert(name)
        }
        return names
    }

    // MARK: - Screen lock / unlock (distributed push)

    private func currentScreenIsLocked() -> Bool {
        let session = CGSessionCopyCurrentDictionary()
        return (session as? [String: Any])?["CGSSessionScreenIsLocked"] as? Bool ?? false
    }

    @objc private func screenLockedNotification(_ notification: Notification) {
        guard !eventState.lastScreenLocked else { return }
        eventState.lastScreenLocked = true
        fire(hookType: "screenLock", trigger: "")
    }

    @objc private func screenUnlockedNotification(_ notification: Notification) {
        guard eventState.lastScreenLocked else { return }
        eventState.lastScreenLocked = false
        fire(hookType: "screenUnlock", trigger: "")
    }

    // MARK: - Idle threshold polling

    private func pollIdle() {
        guard let state else { return }
        // The any-input sentinel means time since any input (keyboard, mouse,
        // trackpad). Tracking only leftMouseDown meant typing never reset
        // the idle timer, so hooks could fire mid-keystroke.
        let anyInput = CGEventType(rawValue: ~0) ?? .null
        let effectiveIdle = CGEventSource.secondsSinceLastEventType(.combinedSessionState, eventType: anyInput)
        let now = Date()
        let allowed = HookStore.allowedActions(for: "idleThreshold")
        for hook in HookStore.enabledHooks(ofType: "idleThreshold") {
            let trigger = hook.trigger.trimmingCharacters(in: .whitespaces)
            let threshold = trigger.isEmpty ? 300.0 : (Double(trigger) ?? 300.0)
            guard effectiveIdle >= threshold else { continue }
            // Fire once per threshold period, tracked per-hook by trigger so
            // separate idle hooks do not share a single cooldown gate. This
            // gate sits outside the dispatcher because it is not a cooldown.
            let idleKey = hook.hookType + ":" + trigger
            if let last = eventState.lastIdleFireByTrigger[idleKey],
               now.timeIntervalSince(last) < threshold {
                continue
            }
            // Dispatcher per hook: a cooling hook records one skip and the
            // loop still evaluates every later idle hook. Only a successful
            // execution (recorded by the dispatcher) starts the idle gate.
            if eventState.dispatcher.select(
                hooks: [hook],
                matching: { allowed.contains($0.action) },
                now: now,
                execute: { [weak self] candidate in self?.execute(candidate, in: state) ?? false }) != nil {
                eventState.lastIdleFireByTrigger[idleKey] = now
            }
        }
    }

    // MARK: - Music volume (CoreAudio push)

    // Info pointer is unretained because this runtime is a permanent
    // singleton; the listener is always removed before any teardown.
    private static let audioPropertyCallback: AudioObjectPropertyListenerProc = { _, _, address, info in
        guard let info else { return noErr }
        let runtime = Unmanaged<SystemEventRuntime>.fromOpaque(info).takeUnretainedValue()
        let selector = address.pointee.mSelector
        let capturedGeneration = runtime.generationToken.current()
        DispatchQueue.main.async {
            guard runtime.generationToken.matches(capturedGeneration), runtime.state != nil else { return }
            if selector == kAudioHardwarePropertyDefaultOutputDevice {
                runtime.handleDefaultOutputDeviceChanged()
            } else if selector == kAudioDevicePropertyVolumeScalar {
                runtime.scheduleVolumePoll()
            }
        }
        return noErr
    }

    private func defaultOutputDeviceID() -> AudioObjectID? {
        var address = AudioObjectPropertyAddress(
            mSelector: kAudioHardwarePropertyDefaultOutputDevice,
            mScope: kAudioObjectPropertyScopeGlobal,
            mElement: 0)
        var deviceID = AudioObjectID(kAudioObjectUnknown)
        var size = UInt32(MemoryLayout<AudioObjectID>.size)
        guard AudioObjectGetPropertyData(
            AudioObjectID(kAudioObjectSystemObject),
            &address, 0, nil, &size, &deviceID) == noErr,
            deviceID != kAudioObjectUnknown else {
            return nil
        }
        return deviceID
    }

    /// Registers the volume listener on `element`, recording it for removal.
    private func addVolumeListener(deviceID: AudioObjectID, element: AudioObjectPropertyElement) -> Bool {
        var address = AudioObjectPropertyAddress(
            mSelector: kAudioDevicePropertyVolumeScalar,
            mScope: kAudioObjectPropertyScopeOutput,
            mElement: element)
        guard AudioObjectAddPropertyListener(
            deviceID, &address,
            Self.audioPropertyCallback,
            Unmanaged.passUnretained(self).toOpaque()) == noErr else {
            return false
        }
        volumeListenerElements.append(element)
        return true
    }

    private func startVolumeListener() {
        guard volumeListenerElements.isEmpty,
              let deviceID = defaultOutputDeviceID() else { return }
        // Main element first: it reports every output volume change on most
        // devices. Some devices expose only per-channel scalars, so fall back
        // to the channel elements the read path averages (SystemVolumeClient).
        // One set only, never both, so a change cannot fire the callback twice.
        if !addVolumeListener(deviceID: deviceID, element: kAudioObjectPropertyElementMain) {
            let channelElements: [AudioObjectPropertyElement] = [1, 2]
            for element in channelElements {
                _ = addVolumeListener(deviceID: deviceID, element: element)
            }
        }
        guard !volumeListenerElements.isEmpty else { return }
        volumeListenerDeviceID = deviceID
    }

    private func removeVolumeListener() {
        guard !volumeListenerElements.isEmpty else { return }
        for element in volumeListenerElements {
            var address = AudioObjectPropertyAddress(
                mSelector: kAudioDevicePropertyVolumeScalar,
                mScope: kAudioObjectPropertyScopeOutput,
                mElement: element)
            _ = AudioObjectRemovePropertyListener(
                volumeListenerDeviceID, &address,
                Self.audioPropertyCallback,
                Unmanaged.passUnretained(self).toOpaque())
        }
        volumeListenerElements.removeAll()
        volumeListenerDeviceID = AudioObjectID(kAudioObjectUnknown)
    }

    /// Coalesces the callback burst CoreAudio sends for one volume change
    /// (one callback per registered element) into a single poll.
    private func scheduleVolumePoll() {
        guard !volumePollPending else { return }
        volumePollPending = true
        DispatchQueue.main.async { [weak self] in
            guard let self else { return }
            self.volumePollPending = false
            self.pollMusicVolume()
        }
    }

    private func startDeviceChangeListener() {
        guard !deviceChangeListenerRegistered else { return }
        var address = AudioObjectPropertyAddress(
            mSelector: kAudioHardwarePropertyDefaultOutputDevice,
            mScope: kAudioObjectPropertyScopeGlobal,
            mElement: kAudioObjectPropertyElementMain)
        guard AudioObjectAddPropertyListener(
            AudioObjectID(kAudioObjectSystemObject), &address,
            Self.audioPropertyCallback,
            Unmanaged.passUnretained(self).toOpaque()) == noErr else {
            return
        }
        deviceChangeListenerRegistered = true
    }

    private func removeDeviceChangeListener() {
        guard deviceChangeListenerRegistered else { return }
        var address = AudioObjectPropertyAddress(
            mSelector: kAudioHardwarePropertyDefaultOutputDevice,
            mScope: kAudioObjectPropertyScopeGlobal,
            mElement: kAudioObjectPropertyElementMain)
        _ = AudioObjectRemovePropertyListener(
            AudioObjectID(kAudioObjectSystemObject), &address,
            Self.audioPropertyCallback,
            Unmanaged.passUnretained(self).toOpaque())
        deviceChangeListenerRegistered = false
    }

    private func handleDefaultOutputDeviceChanged() {
        // The volume listener is bound to one device, so it must move with
        // the default device or volume hooks silently die on a switch.
        removeVolumeListener()
        startVolumeListener()
        // Reseed rather than crossing-check: a device-switch volume jump is
        // not a threshold crossing the user asked for.
        eventState.lastVolumeLevel = SystemVolumeClient.systemOutputVolume()
    }

    private func pollMusicVolume() {
        guard let state else { return }
        // Nil means the scalar is unreadable, not silent: reading it as zero
        // would fake a crossing on the next readable value. Skip the poll.
        guard let currentVolume = SystemVolumeClient.systemOutputVolume() else { return }
        guard let previousVolume = eventState.lastVolumeLevel else {
            eventState.lastVolumeLevel = currentVolume
            return
        }
        let allowed = HookStore.allowedActions(for: "musicVolume")
        for hook in HookStore.enabledHooks(ofType: "musicVolume") {
            let trigger = hook.trigger.trimmingCharacters(in: .whitespaces)
            // Empty trigger means hook is disabled
            guard !trigger.isEmpty else { continue }

            // Parse threshold from trigger (0-100)
            guard let threshold = Double(trigger), threshold >= 0, threshold <= 100 else { continue }

            let thresholdRatio = Float(threshold / 100.0)
            guard previousVolume < thresholdRatio && currentVolume >= thresholdRatio else { continue }
            // Execute the crossed hook directly (same shape as the idle
            // path): the threshold text is never passed as a matcher value.
            _ = eventState.dispatcher.select(
                hooks: [hook],
                matching: { allowed.contains($0.action) },
                execute: { [weak self] candidate in self?.execute(candidate, in: state) ?? false })
        }
        eventState.lastVolumeLevel = currentVolume
    }

    // MARK: - Firing

    private func fire(hookType: String, trigger: String) {
        guard let state else { return }
        let allowed = HookStore.allowedActions(for: hookType)
        // First match wins among eligible hooks: the dispatcher skips past
        // cooling or disallowed matches instead of letting them eat the event,
        // and only records the hook that actually executed.
        _ = eventState.dispatcher.select(
            hooks: HookStore.enabledHooks(ofType: hookType),
            matching: { hook in
                triggerMatches(hook, hookType: hookType, trigger: trigger)
                    && allowed.contains(hook.action)
            },
            execute: { [weak self] candidate in self?.execute(candidate, in: state) ?? false })
    }

    private func triggerMatches(_ hook: Hook, hookType: String, trigger: String) -> Bool {
        if hookType == "musicPlayback" {
            // The public MediaPlayer API does not expose the source app,
            // so only an empty trigger (any player) can ever match.
            return hook.trigger.trimmingCharacters(in: .whitespaces).isEmpty
        }
        return matches(hook.trigger, trigger)
    }

    /// - Returns: whether the hook actually executed. A false result means
    ///   the dispatcher records nothing and moves to the next hook.
    private func execute(_ hook: Hook, in state: AppState) -> Bool {
        switch hook.action {
        case "breathing":
            return applySystemOverride(theme: hook.theme, in: state)
        case "activate":
            // AppState covers existence + load: missing theme and load
            // failure are false, already-active is true.
            return state.selectTheme(hook.theme)
        case "capsBlink", "magsafeBlink":
            return state.performLEDHookAction(hook.action)
        default:
            guard let engine else { return false }
            return engine.perform(EngineAction(hookAction: hook.action))
        }
    }

    /// Shows the hook theme for 30 s, then drops only the system layer. A newer
    /// system override replaces the previous timer.
    private func applySystemOverride(theme: String, in state: AppState) -> Bool {
        guard !theme.isEmpty else { return false }
        // False on missing theme or load failure (AppState pops the override
        // and restarts the base theme): record nothing, schedule no timer.
        guard state.applyOverrideTheme(theme, owner: "system") else { return false }
        overrideTimer?.invalidate()
        let timer = Timer(timeInterval: 30, repeats: false) { [weak self, weak state] _ in
            state?.clearOverride(owner: "system")
            self?.overrideTimer = nil
        }
        RunLoop.main.add(timer, forMode: .common)
        overrideTimer = timer
        return true
    }

    // MARK: - Music playback polling

    private func pollMusicPlayback() {
        guard state != nil else { return }
        guard MediaRemoteClient.isAvailable else { return }
        // MediaRemote completes asynchronously; skip a tick rather than queue
        // overlapping requests. A fetch that never calls back must not wedge
        // polling until restart: after ~10 s its start time expires, so the
        // next tick clears the flag and starts a fresh fetch.
        if eventState.playbackFetchInFlight {
            guard let startedAt = eventState.playbackFetchStartedAt,
                  Date().timeIntervalSince(startedAt) <= 10 else {
                eventState.playbackFetchInFlight = false
                eventState.playbackFetchStartedAt = nil
                return pollMusicPlayback()
            }
            return
        }
        eventState.playbackFetchInFlight = true
        let fetchStartedAt = Date()
        eventState.playbackFetchStartedAt = fetchStartedAt
        let capturedGeneration = generationToken.current()
        MediaRemoteClient.fetch { [weak self] info, isPlaying in
            guard let self else { return }
            // Stale completion from a previous run: drop silently without
            // clearing the new run in-flight flag or firing a hook. A started
            // timestamp that no longer matches means this fetch already timed
            // out and a newer one is in flight, so it is stale the same way.
            guard self.generationToken.matches(capturedGeneration),
                  self.eventState.playbackFetchStartedAt == fetchStartedAt else { return }
            self.eventState.playbackFetchInFlight = false
            self.eventState.playbackFetchStartedAt = nil
            self.handlePlayback(info: info, isPlaying: isPlaying)
        }
    }

    private func handlePlayback(info: [String: Any]?, isPlaying: Bool) {
        let currentTitle = MediaRemoteClient.title(from: info)
        let currentArtist = MediaRemoteClient.artist(from: info)
        let currentAlbum = MediaRemoteClient.album(from: info)

        // The first response after launch seeds state without firing, so an
        // already-playing track does not flash on startup.
        guard eventState.playbackSeeded else {
            eventState.playbackSeeded = true
            eventState.lastPlaybackIsPlaying = isPlaying
            eventState.lastTrackTitle = currentTitle
            eventState.lastTrackArtist = currentArtist
            eventState.lastTrackAlbum = currentAlbum
            return
        }

        let stateChanged = isPlaying != eventState.lastPlaybackIsPlaying
        let trackChanged = currentTitle != eventState.lastTrackTitle
            || currentArtist != eventState.lastTrackArtist
            || currentAlbum != eventState.lastTrackAlbum

        if stateChanged || trackChanged {
            // Music may be playing through any app. MediaRemote does not
            // reliably expose the source bundle, so an empty trigger matches
            // any player (the editor enforces this).
            let triggerValue = stateChanged
                ? (isPlaying ? "started" : "stopped")
                : "trackChange"
            fire(hookType: "musicPlayback", trigger: triggerValue)
        }

        eventState.lastPlaybackIsPlaying = isPlaying
        eventState.lastTrackTitle = currentTitle
        eventState.lastTrackArtist = currentArtist
        eventState.lastTrackAlbum = currentAlbum
    }

    /// Empty trigger matches anything (used by sleep/wake, which fire for
    /// everyone). Patterns with a star or question mark are globs; otherwise
    /// a case-insensitive substring match.
    private func matches(_ pattern: String, _ value: String) -> Bool {
        guard !pattern.isEmpty else { return true }
        if pattern.contains("*") || pattern.contains("?") {
            return fnmatch(pattern.lowercased(), value.lowercased(), 0) == 0
        }
        return value.localizedCaseInsensitiveContains(pattern)
    }

    static func diagnostics(for hook: Hook) -> HookDiagnostics? {
        // Merged through the dispatcher helper, then filtered: a nil/0 entry
        // carries no information and SettingsView treats it as absent.
        guard let merged = HookDispatcher.mergedDiagnostics(shared.eventState.dispatcher.diagnostics, [:])[hook],
              merged.lastFired != nil || merged.skipped > 0 else {
            return nil
        }
        return merged
    }
}
