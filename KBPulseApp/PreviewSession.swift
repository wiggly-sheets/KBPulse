//
//  PreviewSession.swift
//  KBPulseApp
//
//  Owns temporary theme playback: engine takeover, cancellation, restore and
//  published state. The editor previews an in-memory Theme, never a temp file.
//

import Foundation
import KBPulseEngine

protocol PreviewPlayer {
    func play(theme: Theme)
    func stop()
    func restore()
}

struct EnginePreviewPlayer: PreviewPlayer {
    let engine: Engine
    /// Runs once the engine thread has stopped, so the owner can reconcile
    /// playback state and keyboard settings before anything restarts.
    let onStop: () -> Void
    let onRestore: () -> Void

    func play(theme: Theme) {
        engine.stop()
        // Take the backlight over before the loop thread starts: it writes
        // brightness immediately, and the saved originals must be the
        // user's values, not KBPulse's own.
        KBPPulseManager.modifyBacklightSettings()
        engine.setTheme(theme)
    }

    func stop() {
        engine.stop()
        onStop()
    }

    func restore() {
        onRestore()
    }
}

final class PreviewSession: ObservableObject {
    enum State: Equatable {
        case idle
        case playing(themeName: String)
        case failed(String)
    }

    @Published private(set) var state: State = .idle

    /// True while a preview owns the engine.
    var isPlaying: Bool {
        if case .playing = state { return true }
        return false
    }

    private let player: PreviewPlayer
    private var workItem: DispatchWorkItem?

    init(player: PreviewPlayer) {
        self.player = player
    }

    deinit {
        workItem?.cancel()
    }

    /// Plays the current editor contents. Animations play their full timeline;
    /// reactive-only themes use ten seconds because they have no fixed end.
    func play(theme: Theme, duration: TimeInterval? = nil) {
        if let issue = theme.validate().first {
            // A failed validation must not disturb a preview still running.
            if case .playing = state { return }
            state = .failed(issue.description)
            return
        }

        finish(restoring: false, superseded: true)
        let reactive = theme.reactive
        let timelineSeconds = ThemeTimeline(animations: theme.animations).duration / 1000
        let seconds = duration ?? (reactive != nil ? 10 : max(timelineSeconds, 1))

        player.play(theme: theme)
        state = .playing(themeName: theme.name)

        let item = DispatchWorkItem { [weak self] in
            self?.finish(restoring: true)
        }
        workItem = item
        DispatchQueue.main.asyncAfter(deadline: .now() + seconds, execute: item)
    }

    /// Ends a preview and returns to the theme that was playing before it.
    func cancel() {
        finish(restoring: true)
    }

    /// Ends a preview without restoring. Used when another action takes over
    /// the engine or the app is terminating.
    func stop() {
        finish(restoring: false)
    }

    /// Ends the running preview. `superseded` is true when new playback
    /// starts right after: the engine stays taken over and the backlight
    /// settings are not handed back only to be taken again.
    private func finish(restoring: Bool, superseded: Bool = false) {
        workItem?.cancel()
        workItem = nil
        guard case .playing = state else { return }
        if !superseded { player.stop() }
        state = .idle
        if restoring { player.restore() }
    }
}
