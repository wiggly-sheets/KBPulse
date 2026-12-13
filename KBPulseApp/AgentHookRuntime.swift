//
//  AgentHookRuntime.swift
//  KBPulseApp
//
//  Polls the process table for monitored coding agents and applies their
//  attention hooks:
//    agent starts        → "breathing" layers a transient override (the
//                          persisted base theme is untouched); "activate"
//                          selects the hook theme itself.
//    agent exits         → re-evaluate the theme for any remaining agents or
//                          clear the override, then fire its exit hook.
//
//  Polling is coarse (1 s) — agents don't flicker that fast, and the engine
//  thread does the actual brightness work. The runtime is a singleton on
//  the main thread; it only touches AppState/engine bindings, never the
//  brightness API directly.
//

import Foundation

final class AgentHookRuntime {
    static let shared = AgentHookRuntime()

    private var timer: Timer?
    private var previousAgents: Set<String> = []
    /// Set by resetForThemeSelection(): forces one tick re-evaluation even
    /// when the agent set is unchanged.
    private var needsReeval = false
    private weak var state: AppState?
    private var dispatcher = HookDispatcher()
    /// Injected by AppState because it owns the engine; weak because the
    /// singleton must never keep an engine alive past its owner.
    weak var engine: Engine?

    func start(in state: AppState) {
        self.state = state
        engine = state.engine
        previousAgents = []
        needsReeval = false
        dispatcher = HookDispatcher()
        timer?.invalidate()
        timer = nil
        timer = Timer.scheduledTimer(withTimeInterval: 1.0, repeats: true) { [weak self] _ in
            self?.tick()
        }
        if let timer { RunLoop.main.add(timer, forMode: .common) }
        // First tick immediately so the user sees the switch without a 1 s wait.
        tick()
    }

    func stop() {
        timer?.invalidate()
        timer = nil
        previousAgents = []
        needsReeval = false
        dispatcher = HookDispatcher()
        state?.clearOverride(owner: "agent")
        state = nil
        engine = nil
    }

    /// Clears the agent override and forces the next tick to re-evaluate, so
    /// the attention hook re-applies for any still-running agent after a
    /// manual theme selection cleared overrides. previousAgents stays put:
    /// exit hooks for agents that left since the last tick must still fire.
    static func resetForThemeSelection() {
        shared.needsReeval = true
        shared.state?.clearOverride(owner: "agent")
    }

    // MARK: - Tick

    private func tick() {
        guard let state else { return }
        guard let agents = AgentMonitor.activeAgents else { return }
        let current = Set(agents)
        guard current != previousAgents || needsReeval else { return }
        needsReeval = false
        let exited = previousAgents.subtracting(current).sorted()
        previousAgents = current

        // Reconcile theme first: startEngine() wipes a pending flash overlay.
        if current.isEmpty {
            state.clearOverride(owner: "agent")
        } else {
            applyAttentionHook(active: current)
        }
        for name in exited {
            fireExitHook(for: name)
        }
    }

    // MARK: - Attention (agent alive)

    /// Picks the first sorted active agent with a matching hook theme, so the
    /// result is deterministic when multiple agents run.
    private func applyAttentionHook(active: Set<String>) {
        guard let state else { return }
        for name in active.sorted() {
            // Both attention effects are supported: breathing layers a
            // transient override, activate selects the theme (the same
            // meaning it has for system events). Existence + load live in the
            // AppState calls: a hook whose theme is gone or fails to load
            // returns false, is not recorded, and the next candidate gets its
            // chance. Agent hooks ignore cooldown (the editor strips/hides it
            // for agent types), so strip it from the copies before select.
            guard dispatcher.select(
                hooks: HookStore.enabledHooks(ofType: "agentAttention")
                    .map { var hook = $0; hook.cooldown = nil; return hook }
                    .filter {
                        $0.trigger.caseInsensitiveCompare(name) == .orderedSame
                    },
                matching: {
                    ($0.action == "breathing" || $0.action == "activate") && !$0.theme.isEmpty
                },
                execute: { hook in
                    switch hook.action {
                    case "breathing":
                        return state.applyOverrideTheme(hook.theme, owner: "agent")
                    case "activate":
                        return state.selectTheme(hook.theme)
                    default:
                        return false
                    }
                }) != nil else {
                continue
            }
            return
        }
        state.clearOverride(owner: "agent")
    }

    // MARK: - Exit (agent gone)

    private func fireExitHook(for agent: String) {
        let allowed = HookStore.allowedActions(for: "agentExit")
        // First match wins among eligible hooks: a disallowed or cooling
        // hook records its skip and lets a later exit hook take the agent.
        // A nil engine fails execute unrecorded, so a no-effect exit
        // does not count as fired.
        // Agent hooks ignore cooldown: stripped before select, as above.
        _ = dispatcher.select(
            hooks: HookStore.enabledHooks(ofType: "agentExit")
                .map { var hook = $0; hook.cooldown = nil; return hook }
                .filter {
                    $0.trigger.caseInsensitiveCompare(agent) == .orderedSame
                },
            matching: { allowed.contains($0.action) },
            execute: { [weak self] hook in
                if hook.action == "capsBlink" || hook.action == "magsafeBlink" {
                    return self?.state?.performLEDHookAction(hook.action) ?? false
                }
                guard let engine = self?.engine else { return false }
                return engine.perform(EngineAction(hookAction: hook.action))
            })
    }

    static func diagnostics(for hook: Hook) -> HookDiagnostics? {
        // Merged through the dispatcher helper, then filtered: a nil/0 entry
        // carries no information and SettingsView treats it as absent.
        var stripped = hook
        stripped.cooldown = nil
        guard let merged = HookDispatcher.mergedDiagnostics(shared.dispatcher.diagnostics, [:])[stripped],
              merged.lastFired != nil || merged.skipped > 0 else {
            return nil
        }
        return merged
    }
}
