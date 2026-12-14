//
//  main.swift
//  kbpulse
//
//  Command-line entry point. Theme listing and validation use the same Theme
//  module and Application Support directory as the app.
//

import AppKit
import Foundation
import KBPulseEngine

private let bundleIdentifier = "com.ethanrdoesmc.kbpulseapp"

private func usage() {
    print("Usage: kbpulse [set <profile> | flash | off | list | validate <file> | magsafe <system|off|green|orange|slow-blink|fast-blink> | capsblink [cycles] | help]")
    print("Run without a command to animate the default profile directly.")
}

private func handleCommand(_ command: String, _ argument: String?) -> Int32 {
    switch command {
    case "help", "-h", "--help":
        usage()
        return 0
    case "list":
        for name in ThemeLibrary(root: ThemeLocations.themesDir).names() {
            print(name)
        }
        return 0
    case "validate":
        guard let argument else {
            print("Usage: kbpulse validate <file>")
            return 1
        }
        let url = URL(fileURLWithPath: (argument as NSString).expandingTildeInPath)
        do {
            let theme = try ThemeStore.loadTheme(at: url)
            let issues = theme.validate()
            guard issues.isEmpty else {
                for issue in issues {
                    print(issue.description)
                }
                return 1
            }
            print("Valid theme.")
            return 0
        } catch {
            print("Invalid theme: \(error.localizedDescription)")
            return 1
        }
    case "magsafe":
        guard let argument, let mode = MagSafeLEDMode(cliName: argument) else {
            print("Usage: kbpulse magsafe <system|off|green|orange|slow-blink|fast-blink>")
            return 1
        }
        switch MagSafeLED().set(mode) {
        case .applied:
            print(mode == .system ? "MagSafe LED: System requested (write acknowledged)." : "MagSafe LED: \(mode.displayName)")
            return 0
        case .unsupported:
            FileHandle.standardError.write(Data("No controllable MagSafe LED (ACLC) on this Mac.\n".utf8))
            return 1
        case .unreadable:
            FileHandle.standardError.write(Data("Could not read MagSafe LED (SMC unavailable). Try again.\n".utf8))
            return 1
        case .notStuck(let raw):
            let now = raw.map(String.init) ?? "?"
            let hint = geteuid() == 0 ? "" : "; SMC writes need root — try: sudo kbpulse magsafe \(mode.cliName)"
            FileHandle.standardError.write(Data("MagSafe LED did not change (now \(now))\(hint)\n".utf8))
            return 1
        }
    case "capsblink":
        guard let cycles = CapsLockLED.blinkCycles(argument: argument) else {
            print("Usage: kbpulse capsblink [cycles 1-10]")
            return 1
        }
        if CapsLockLED.blink(cycles: cycles, interval: 0.5) {
            print("Caps Lock LED blinked.")
            return 0
        }
        FileHandle.standardError.write(Data("Caps Lock LED blink failed (no built-in LED found, read failed, or write denied; Input Monitoring permission may be required).\n".utf8))
        return 1
    case "set", "flash", "off":
        if command == "set" && argument == nil {
            print("Usage: kbpulse set <profile>")
            return 1
        }
        // The app silently drops a profile it cannot load or play, so
        // validate here before posting; otherwise this CLI prints success
        // for a command that did nothing. Playability matches app
        // semantics: animations, or a reactive section.
        if command == "set", let argument {
            let library = ThemeLibrary(root: ThemeLocations.themesDir)
            guard library.names().contains(argument) else {
                print("Unknown theme profile '\(argument)'. Run 'kbpulse list' to see available profiles.")
                return 1
            }
            do {
                let theme = try library.load(argument)
                guard !theme.animations.isEmpty || theme.reactive != nil else {
                    print("Theme profile '\(argument)' has no animations or typing reactions to play.")
                    return 1
                }
            } catch {
                print("Could not load theme profile '\(argument)': \(error.localizedDescription)")
                return 1
            }
        }
        guard !NSRunningApplication.runningApplications(withBundleIdentifier: bundleIdentifier).isEmpty else {
            print("KBPulseApp is not running — launch it first")
            return 1
        }
        // The app flashes the current theme and ignores any profile
        // argument, so warn instead of pretending it selects a theme.
        if command == "flash", argument != nil {
            FileHandle.standardError.write(Data("flash ignores profile; playing flash on current theme\n".utf8))
        }
        var userInfo: [String: String] = [CLICommand.commandKey: command]
        if let argument, command != "flash" { userInfo[CLICommand.profileKey] = argument }
        // Keys are CLICommand.commandKey/profileKey, read by AppState.handleCLICommand; keep both ends in sync.
        DistributedNotificationCenter.default().postNotificationName(
            NSNotification.Name(CLICommand.notificationName),
            object: nil,
            userInfo: userInfo,
            deliverImmediately: true
        )
        print("Sent '\(command)' command to KBPulseApp")
        return 0
    default:
        usage()
        return 1
    }
}

/// Orders animation writes against the final restore: no brightness step
/// can land after the originals are put back.
private final class AnimationGate {
    private let lock = NSLock()
    private var stopped = false

    /// Runs one animation write, or reports false once a stop was requested.
    func runUnlessStopped(_ write: () -> Void) -> Bool {
        lock.lock()
        defer { lock.unlock() }
        guard !stopped else { return false }
        write()
        return true
    }

    /// Blocks further writes, waits for any in-flight one, then restores.
    func stop(then restore: () -> Void) {
        lock.lock()
        stopped = true
        restore()
        lock.unlock()
    }
}

private func animateDefaultProfile() -> Never {
    // The app owns the backlight while it runs. Animating beside it would
    // overwrite the originals it saved with mid-animation brightness.
    if !NSRunningApplication.runningApplications(withBundleIdentifier: bundleIdentifier).isEmpty {
        FileHandle.standardError.write(Data("KBPulseApp is running. Quit it before animating from the CLI.\n".utf8))
        exit(1)
    }
    print("KBPulse by EthanRDoesMC")

    let url = ThemeLocations.themesDir.appendingPathComponent("Yawn.json")
    guard let theme = try? ThemeStore.loadTheme(at: url) else {
        print("No Yawn.json found. Create or select a theme in KBPulse.")
        exit(1)
    }
    // Reactive-only themes (no animations) run only in the app, which
    // owns ReactiveEngine; this CLI path plays timeline steps directly.
    // Fail before configure() instead of spinning with an empty timeline.
    guard !theme.animations.isEmpty else {
        print("Yawn.json has no playable animations. Reactive-only themes run only in KBPulseApp.")
        exit(1)
    }
    // Configure only once the theme loaded: configure() disables idle dim
    // and auto-brightness, and bailing first above would leave them off
    // with nothing animating.
    KBPPulseManager.configure()
    print("Animating keyboard. Press ctrl-c or close terminal to stop.")
    let timeline = ThemeTimeline(animations: theme.animations)
    // Precompute every step up front, then play them on a utility queue:
    // sleeping inside the main RunLoop (the old Timer handler) blocked it.
    let steps = timeline.steps.map { step in
        (
            brightness: Float(min(1, max(0, step.brightness))),
            fadeMs: Int32(step.fadeDuration.clampedInt(in: 0...60_000)),
            dwell: max((step.fadeDuration + step.delay) / 1000, 0.001)
        )
    }
    let gate = AnimationGate()
    DispatchQueue.global(qos: .utility).async {
        while true {
            for step in steps {
                let wrote = gate.runUnlessStopped {
                    KBPAnimator.setBrightness(step.brightness, withDuration: step.fadeMs)
                }
                if !wrote { return }
                Thread.sleep(forTimeInterval: step.dwell)
            }
            if steps.isEmpty { Thread.sleep(forTimeInterval: 1) }
        }
    }

    signal(SIGINT, SIG_IGN)
    signal(SIGTERM, SIG_IGN)
    signal(SIGHUP, SIG_IGN)
    let sources = [SIGINT, SIGTERM, SIGHUP].map { signalNumber in
        let source = DispatchSource.makeSignalSource(signal: signalNumber, queue: .main)
        source.setEventHandler {
            // Stop the animation first: restoring while a step is in flight
            // would leave the final brightness at the animation's value.
            gate.stop {
                KBPPulseManager.restoreBacklightSettings()
            }
            exit(0)
        }
        source.resume()
        return source
    }
    _ = sources

    RunLoop.current.run()
    exit(0)
}

let arguments = CommandLine.arguments
if arguments.count > 1 {
    exit(handleCommand(arguments[1], arguments.count > 2 ? arguments[2] : nil))
}
animateDefaultProfile()
