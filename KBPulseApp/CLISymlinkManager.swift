//
//  CLISymlinkManager.swift
//  KBPulseApp
//
//  Manages the user-facing `kbpulse` symlink in ~/.local/bin so the CLI stays
//  reachable from launchers, keyboard shortcuts, Alfred/Raycast, and the shell.
//  No auth required: ~/.local/bin is user-writable and PATH-friendly on macOS
//  when added to the shell rc (zsh adds it by default on 10.15+).
//

import Darwin
import Foundation

/// Result of a symlink install attempt.
enum CLIInstallResult {
    /// Already installed and pointing at the bundled path; no-op success.
    case alreadyInstalled(URL)
    /// Symlink created successfully.
    case installed(URL)
    /// Bundled binary not found.
    case missingBundledCLI
    /// Existing item is not our symlink — refusing to overwrite user data.
    case protectedFile(URL)
    /// An error occurred.
    case failure(String)

    var isSuccess: Bool {
        switch self {
        case .alreadyInstalled, .installed: return true
        case .missingBundledCLI, .protectedFile, .failure: return false
        }
    }

    var message: String? {
        switch self {
        case .alreadyInstalled(let url):
            return "kbpulse is already installed at \(url.path)"
        case .installed(let url):
            return "Installed kbpulse at \(url.path)"
        case .missingBundledCLI:
            return "Bundled CLI not found"
        case .protectedFile(let url):
            return "Refused to replace \(url.path) — it is not our symlink"
        case .failure(let detail):
            return "Install failed: \(detail)"
        }
    }
}

struct CLISymlinkManager {
    /// Bundled CLI path inside the app bundle. It must not live in
    /// Contents/MacOS: `KBPulse` and `kbpulse` collide on case-insensitive
    /// APFS and the CLI would overwrite the app executable.
    static let bundledCLIPath: URL = {
        Bundle.main.bundleURL
            .appendingPathComponent("Contents/Helpers/kbpulse")
    }()

    /// Where the user-facing symlink lives.
    static let installDir: URL = {
        URL(fileURLWithPath: NSHomeDirectory())
            .appendingPathComponent(".local/bin", isDirectory: true)
    }()

    static let installPath: URL = installDir.appendingPathComponent("kbpulse")

    /// True when a `kbpulse` command resolves on the user's shell PATH.
    ///
    /// A GUI app inherits a minimal PATH (`/usr/bin:/bin:/usr/sbin:/sbin`), so
    /// `/usr/bin/which` reports false even when the user's shell can find the
    /// command. Ask the login shell instead, with a short timeout so a slow
    /// shell profile cannot hang the Settings window.
    static var isOnPATH: Bool {
        let task = Process()
        task.executableURL = URL(fileURLWithPath: "/bin/zsh")
        task.arguments = ["-lc", "command -v kbpulse"]
        // Only the exit status matters. An unread Pipe deadlocks once the child
        // fills the pipe buffer while the main thread busy-waits below.
        task.standardOutput = FileHandle.nullDevice
        task.standardError = FileHandle.nullDevice
        do {
            try task.run()
        } catch {
            return false
        }

        let deadline = Date().addingTimeInterval(3)
        while task.isRunning && Date() < deadline {
            Thread.sleep(forTimeInterval: 0.05)
        }
        if task.isRunning {
            task.terminate()
            return false
        }
        return task.terminationStatus == 0
    }

    /// Async PATH check: runs the shell probe off the main thread and
    /// calls back on main, so a slow shell profile cannot block the UI.
    static func isOnPATHAsync(completion: @escaping (Bool) -> Void) {
        DispatchQueue.global(qos: .utility).async {
            let result = isOnPATH
            DispatchQueue.main.async {
                completion(result)
            }
        }
    }

    /// Current installed path, if any. Returns nil when nothing is installed.
    static var installedPath: URL? {
        guard FileManager.default.fileExists(atPath: installPath.path) else { return nil }
        // Resolve symlink to a real file; ignore if it points nowhere.
        guard let dest = try? FileManager.default.destinationOfSymbolicLink(atPath: installPath.path) else {
            return nil
        }
        let resolved = URL(fileURLWithPath: dest, relativeTo: installPath.deletingLastPathComponent())
            .resolvingSymlinksInPath()
        return FileManager.default.fileExists(atPath: resolved.path) ? resolved : nil
    }

    /// Install or refresh the symlink. Returns rich status on success/failure.
    @discardableResult
    static func installWithStatus() -> CLIInstallResult {
        let fm = FileManager.default
        guard fm.fileExists(atPath: bundledCLIPath.path) else {
            return .missingBundledCLI
        }
        // Check for a symlink even when it is dangling: `fileExists` follows
        // the link and returns false for a broken one, which used to turn a
        // simple upgrade into a generic failure. Earlier builds placed the CLI
        // in Contents/MacOS, so treat that path as ours too and upgrade in place.
        let legacyPath = Bundle.main.bundleURL
            .appendingPathComponent("Contents/MacOS/kbpulse").path
        var needsReplacement = false
        if let existingDest = try? fm.destinationOfSymbolicLink(atPath: installPath.path) {
            let resolved = URL(fileURLWithPath: existingDest, relativeTo: installDir).path
            if resolved == bundledCLIPath.path {
                return .alreadyInstalled(installPath)
            }
            guard resolved == legacyPath else {
                // Existing symlink points elsewhere — refuse to overwrite.
                return .protectedFile(installPath)
            }
            needsReplacement = true
        } else if fm.fileExists(atPath: installPath.path) {
            // Not a symlink at all — likely a user file; refuse to overwrite.
            return .protectedFile(installPath)
        }
        do {
            try fm.createDirectory(at: installDir, withIntermediateDirectories: true)
            if needsReplacement {
                // Link the new target beside the old one first, so the path
                // keeps resolving while the switch happens.
                let temporaryURL = installDir.appendingPathComponent(
                    "\(installPath.lastPathComponent).tmp-\(ProcessInfo.processInfo.processIdentifier)")
                try? fm.removeItem(at: temporaryURL)
                try fm.createSymbolicLink(at: temporaryURL, withDestinationURL: bundledCLIPath)
                // rename(2) swaps symlink-to-symlink atomically (no unlink
                // window); replaceItemAt resolves the link and fails here.
                if rename(temporaryURL.path, installPath.path) != 0 {
                    try fm.removeItem(at: installPath)
                    try fm.createSymbolicLink(at: installPath, withDestinationURL: bundledCLIPath)
                    try? fm.removeItem(at: temporaryURL)
                }
            } else {
                try fm.createSymbolicLink(at: installPath, withDestinationURL: bundledCLIPath)
            }
            return .installed(installPath)
        } catch {
            return .failure(error.localizedDescription)
        }
    }
}