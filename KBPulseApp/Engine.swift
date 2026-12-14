
//
//  Engine.swift
//  KBPulseApp
//
//  In-process animation engine: loops the active theme's animations on a
//  background thread through the CoreBrightness-backed KBPAnimator.
//
//  Hooks submit one effect (flash, perform) onto the engine
//  thread; effects never interleave with animations, so two hooks can't race
//  the brightness value. Reactive mode owns the thread outright; flashes reach
//  it as impulses instead of overlays. All mutable state sits behind one lock
//  so no lock-ordering pair can deadlock.
//

import Foundation
import KBPulseEngine

/// A hook action, typed. init(hookAction:) maps the six persisted hook
/// strings; unknown strings (and "activate", which the engine never handled
/// itself) fall back to .flash, matching the old switch default.
enum EngineAction {
    case pulse, hold, fade, breathing, flash

    init(hookAction: String) {
        switch hookAction {
        case "pulse": self = .pulse
        case "hold": self = .hold
        case "fade": self = .fade
        case "breathing": self = .breathing
        default: self = .flash
        }
    }

    /// Brightness steps for one action, executed by a single loop. dwell is
    /// the sleep after the fade call, in seconds (the old code slept inline
    /// between setBrightness calls; values are unchanged).
    static func steps(for action: EngineAction) -> [(brightness: Float, fadeMs: Int32, dwell: Double)] {
        switch action {
        case .flash:
            [(1, 80, 0.3), (0, 1000, 0)]
        case .pulse:
            [(1, 80, 0.08), (0, 120, 0.12), (1, 80, 0.08), (0, 120, 0.12), (0, 800, 0)]
        case .hold:
            [(1, 80, 2.08), (0, 1500, 0)]
        case .fade:
            [(0, 2000, 3.0)]
        case .breathing:
            [] // No-op here: the caller applies the hook theme override.
        }
    }
}

final class Engine {
    // Every mutable field behind this one lock. The engine thread reads a
    // snapshot each pass; hooks write pending / read the reactive engine.
    private final class State {
        let lock = NSLock()
        var runID = 0
        var stopped = true
        var theme: Theme?
        var thread: Thread?
        var stopSemaphore: DispatchSemaphore?
        var pending: ((Int) -> Void)?
        var reactiveEngine: ReactiveEngine?
    }

    private enum Effect {
        case action(EngineAction)
    }

    private let state = State()
    private let haptics: HapticPlayer

    init(haptics: HapticPlayer = SystemHapticPlayer()) {
        self.haptics = haptics
    }

    /// In-place theme switch: no thread restart while the loop is alive. The
    /// generation bump makes the current pass stale, so a timeline rebuilds
    /// and a running reactive engine stops (its tick sees the stale closure)
    /// and is recreated with the new config on the next pass. A pending
    /// effect is dropped, matching the old stop-then-start behaviour.
    func setTheme(_ theme: Theme) {
        state.lock.lock()
        state.theme = theme
        state.stopped = false
        state.runID += 1
        state.pending = nil
        if theme.reactive == nil { state.reactiveEngine = nil }
        let toStart = ensureThreadLocked()
        state.lock.unlock()
        toStart?.start()
    }

    /// A flash: quick brighten, fade back to rest, then resume the base loop.
    /// While a reactive engine is running, the flash is an impulse instead.
    func flash() {
        _ = dispatch(.action(.flash))
    }

    /// Runs a hook action on the engine thread. While reactive mode is active,
    /// non-breathing actions become a flash impulse. Breathing is handled by
    /// the caller as a theme override, so it is not delivered here.
    /// - Returns: whether the action was delivered. False when stopped, no
    ///   theme is loaded, or the engine dropped it.
    @discardableResult
    func perform(_ action: EngineAction) -> Bool {
        guard action != .breathing else { return false }
        return dispatch(.action(action))
    }

    func stop() {
        state.lock.lock()
        state.runID += 1
        state.stopped = true
        state.theme = nil
        state.pending = nil
        state.reactiveEngine = nil
        let sema = state.stopSemaphore
        state.stopSemaphore = nil
        state.thread = nil
        state.lock.unlock()
        // Outside the lock: the engine thread needs it to wind down.
        _ = sema?.wait(timeout: .now() + 5)
    }

    // MARK: - Submission

    /// Single funnel for every public entry point: reactive mode gets an
    /// impulse, otherwise the effect becomes the pending work.
    /// - Returns: whether the effect was delivered. False when stopped, no
    ///   theme is loaded, reactive mode dropped it, or a pending effect is
    ///   already queued (the queued effect keeps the single slot; this one
    ///   is not delivered, so hook callers fall through unrecorded).
    @discardableResult
    private func dispatch(_ effect: Effect) -> Bool {
        state.lock.lock()
        guard !state.stopped, state.theme != nil else {
            state.lock.unlock()
            return false
        }
        if let reactive = state.reactiveEngine {
            state.lock.unlock()
            switch effect {
            case .action(.breathing):
                return false // Dropped: reactive mode owns the thread.
            case .action:
                reactive.impulse(amount: 1.0)
                return true
            }
        }
        var delivered = true
        switch effect {
        case .action(let action):
            if state.pending != nil {
                // Single pending slot is taken: overwriting would lose the
                // queued effect while both callers reported delivery. This
                // effect is dropped instead; the thread ensure below still
                // runs so the queued effect is never left without a thread.
                delivered = false
            } else {
                state.pending = { [weak self] id in
                    self?.runSteps(EngineAction.steps(for: action), id: id)
                }
            }
        }
        let toStart = ensureThreadLocked()
        state.lock.unlock()
        toStart?.start()
        return delivered
    }

    /// Creates the loop thread when none is alive. Lock held on entry; the
    /// caller starts the returned thread after unlocking. A thread that was
    /// created but not yet started reports isFinished == false, so a second
    /// caller never spawns a duplicate.
    private func ensureThreadLocked() -> Thread? {
        guard state.theme != nil else { return nil }
        if let thread = state.thread, !thread.isFinished { return nil }
        let sema = DispatchSemaphore(value: 0)
        state.stopSemaphore = sema
        state.runID += 1
        let id = state.runID
        let thread = Thread(block: { [weak self] in
            defer {
                self?.threadDidFinish(Thread.current)
                sema.signal()
            }
            self?.run(initialID: id)
        })
        thread.name = state.theme?.reactive == nil ? "KBPEngine" : "KBPReactiveEngine"
        state.thread = thread
        return thread
    }

    private func threadDidFinish(_ thread: Thread?) {
        state.lock.lock()
        if state.thread === thread { state.thread = nil }
        state.lock.unlock()
    }

    // MARK: - Engine loop

    private func run(initialID: Int) {
        var id = initialID
        while true {
            // Adopt the latest generation/theme each pass: this is what makes
            // an in-place setTheme work without restarting the thread. A
            // superseded thread (stop + respawn) bows out via the owner check.
            state.lock.lock()
            let stopped = state.stopped
            let theme = state.theme
            let generation = state.runID
            let isOwner = state.thread === Thread.current
            state.lock.unlock()
            guard isOwner, !stopped, let theme else { return }
            id = generation

            let reactiveMode = theme.reactive
            if reactiveMode != nil { registerReactiveEngine(theme: theme) }

            // Single drain point: a pending effect runs here, once, on the
            // engine thread, before reactive mode or the timeline takes over.
            if let pending = takePending() {
                guard isCurrent(id) else { continue }
                pending(id)
                continue
            }

            if let reactiveMode {
                guard isCurrent(id) else { continue }
                let ambient = reactiveMode.blend && !theme.animations.isEmpty
                    ? ThemeTimeline(animations: theme.animations)
                    : nil
                let ran = runReactive(cfg: reactiveMode, ambient: ambient, id: id)
                guard isCurrent(id) else { continue }
                if ran { return }
                // Tap unavailable (no Accessibility permission, or creation
                // failed): fall back to the theme's animations, or fade off
                // when there are none, then retry reactive mode next pass.
                if theme.animations.isEmpty {
                    KBPAnimator.setBrightness(0, withDuration: 1000)
                    sleepChunks(1.0, id: id)
                    continue
                }
            }

            guard !theme.animations.isEmpty else { return }
            let timeline = ThemeTimeline(animations: theme.animations)
            for step in timeline.steps {
                guard isCurrent(id) else { break }
                if theme.haptics, step.haptic != .none { haptics.tap(step.haptic) }
                let fade = Int32(step.fadeDuration.clampedInt(in: 0...60_000))
                KBPAnimator.setBrightness(Float(step.brightness.clamped01), withDuration: fade)
                sleepChunks(max((step.fadeDuration + step.delay) / 1000, 0.05), id: id)
            }
        }
    }

    /// Registers the reactive engine before the pending-effect drain, so a
    /// submission racing the drain either lands as pending (drained below) or
    /// sees the engine and becomes an impulse. Locking makes both orders safe.
    private func registerReactiveEngine(theme: Theme) {
        state.lock.lock()
        if state.reactiveEngine == nil {
            let player: HapticPlayer = theme.haptics ? haptics : NoopHapticPlayer()
            state.reactiveEngine = ReactiveEngine(haptic: player)
        }
        state.lock.unlock()
    }

    /// Runs the registered reactive engine. Registration happens in
    /// registerReactiveEngine; this only owns unregistration on exit.
    private func runReactive(cfg: ReactiveMode, ambient: ThemeTimeline?, id: Int) -> Bool {
        state.lock.lock()
        let engine = state.reactiveEngine
        state.lock.unlock()
        guard let engine, isCurrent(id) else { return false }
        defer {
            state.lock.lock()
            if state.reactiveEngine === engine { state.reactiveEngine = nil }
            state.lock.unlock()
        }
        // Blocks in CFRunLoopRun until stale turns true: stop() and
        // setTheme bump the generation, and the engine's 60 Hz tick then
        // stops its run loop (at most ~16 ms later).
        return engine.run(cfg: cfg, ambient: ambient,
                          stale: { [weak self] in self?.isCurrent(id) != true })
    }

    private func runSteps(_ steps: [(brightness: Float, fadeMs: Int32, dwell: Double)], id: Int) {
        for step in steps {
            guard isCurrent(id) else { return }
            KBPAnimator.setBrightness(step.brightness, withDuration: step.fadeMs)
            if step.dwell > 0 { sleepChunks(step.dwell, id: id) }
        }
    }

    private func takePending() -> ((Int) -> Void)? {
        state.lock.lock()
        let pending = state.pending
        state.pending = nil
        state.lock.unlock()
        return pending
    }

    private func isCurrent(_ id: Int) -> Bool {
        state.lock.lock()
        let current = state.runID == id && !state.stopped
        state.lock.unlock()
        return current
    }

    /// Sleeps up to duration seconds in 100 ms chunks, stopping early when
    /// the run is invalidated.
    private func sleepChunks(_ duration: Double, id: Int) {
        var remaining = duration
        while remaining > 0, isCurrent(id) {
            Thread.sleep(forTimeInterval: min(remaining, 0.1))
            remaining -= 0.1
        }
    }
}
