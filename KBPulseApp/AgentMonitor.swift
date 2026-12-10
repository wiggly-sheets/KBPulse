//
//  AgentMonitor.swift
//  KBPulseApp
//
//  Detects coding agents (codex, claude code, opencode, herdr, pi, …) by
//  scanning the live process table. Two transitions matter:
//    running  → "needs attention": backlight switches to a hook theme override.
//    exit     → "done": the hook's action fires (flash), then the base theme
//               applies again or the remaining agent keeps its override.
//
//  Agents are CLI tools launched inside a terminal, so they never show up in
//  NSWorkspace.runningApplications — we scan the process table instead.
//

import Darwin
import Foundation

enum AgentMonitor {
    /// Basenames currently matched in the process table. Empty when no agent
    /// runs; nil when the process-table scan failed.
    private static let refreshQueue = DispatchQueue(label: "com.kbpulse.agentmonitor")
    private static let cacheLock = NSLock()
    private static var _cachedScanResult: Set<String>? = nil
    private static var _cacheDate: Date?
    private static var _lastFailedScanAt: Date?
    private static var _scanInFlight = false

    /// How long a cached scan is considered fresh. Reads older than this kick
    /// off a background refresh and keep serving the previous result.
    private static let maxCacheAge: TimeInterval = 1.5

    /// How long reads wait after a failed scan before kicking another one.
    private static let failureBackoff: TimeInterval = 5

    static var activeAgents: [String]? {
        let names = Set(HookStore.monitoredNames(from: HookStore.cachedHooks()).map { $0.lowercased() })
        guard !names.isEmpty else { return [] }

        cacheLock.lock()
        let needsInitialScan = _cachedScanResult == nil
        cacheLock.unlock()

        if needsInitialScan {
            // No cached result yet: never block the caller on a scan. Kick a
            // background refresh (coalesced, failure-backed-off) and fall
            // through to nil below until it lands; callers handle nil.
            refreshAsync()
        } else {
            refreshIfStale()
        }

        cacheLock.lock()
        let scanned = _cachedScanResult
        cacheLock.unlock()
        guard let scanned else { return nil }
        return scanned.filter { names.contains($0.lowercased()) }.sorted()
    }

    /// Runs a fresh process-table scan on a background queue and caches the
    /// result so future activeAgents reads do not block the caller's thread.
    /// Coalesces concurrent requests so a slow scan cannot queue up work.
    static func refreshAsync() {
        cacheLock.lock()
        guard !_scanInFlight else {
            cacheLock.unlock()
            return
        }
        if let failedAt = _lastFailedScanAt, Date().timeIntervalSince(failedAt) < failureBackoff {
            cacheLock.unlock()
            return
        }
        _scanInFlight = true
        cacheLock.unlock()

        refreshQueue.async {
            let fresh = scan()
            cacheLock.lock()
            if let fresh {
                _cachedScanResult = fresh
                _cacheDate = Date()
                _lastFailedScanAt = nil
            } else {
                _lastFailedScanAt = Date()
            }
            _scanInFlight = false
            cacheLock.unlock()
        }
    }

    private static func refreshIfStale() {
        cacheLock.lock()
        let age = _cacheDate.map { Date().timeIntervalSince($0) } ?? .infinity
        cacheLock.unlock()
        if age > maxCacheAge {
            refreshAsync()
        }
    }

    // MARK: - Process table scan

    /// mib value for KERN_PROCARGS2. The header defines it as a macro, so
    /// Swift does not import a constant for it; 49 is the sysctl.h value.
    /// On macOS this is a kern-level mib, {CTL_KERN, 49, pid}; the four
    /// element BSD form returns ENOENT here.
    private static let kernProcArgs2: Int32 = 49

    /// Returns the set of executable basenames currently in the process
    /// table, or nil when the process list itself could not be read.
    /// One unreadable process is skipped, never fatal: other users'
    /// processes refuse argument reads, and agents run as the current user.
    private static func scan() -> Set<String>? {
        guard let procData = sysctlData(mib: [CTL_KERN, KERN_PROC, KERN_PROC_ALL]) else {
            return nil
        }
        let stride = MemoryLayout<kinfo_proc>.size
        let count = procData.count / stride
        var names = Set<String>()
        for index in 0..<count {
            let pid = procData.withUnsafeBytes { raw -> pid_t in
                raw.baseAddress!.advanced(by: index * stride)
                    .assumingMemoryBound(to: kinfo_proc.self).pointee.kp_proc.p_pid
            }
            guard pid > 0 else { continue }
            insertExecutablePath(pid: pid, into: &names)
            insertArgv0(pid: pid, into: &names)
        }
        return names
    }

    private static func sysctlData(mib: [Int32]) -> Data? {
        var mib = mib
        let mibCount = UInt32(mib.count)
        // Two attempts: the process table can grow between sizing and
        // fetching, which fails the fetch with a larger size left behind.
        for _ in 0..<2 {
            var size = 0
            let query = mib.withUnsafeMutableBufferPointer {
                sysctl($0.baseAddress, mibCount, nil, &size, nil, 0)
            }
            guard query == 0, size > 0 else { return nil }
            var data = Data(count: size)
            var actualSize = size
            let status = mib.withUnsafeMutableBufferPointer { mibPointer in
                data.withUnsafeMutableBytes { raw in
                    sysctl(mibPointer.baseAddress, mibCount, raw.baseAddress, &actualSize, nil, 0)
                }
            }
            if status == 0 {
                return Data(data.prefix(actualSize))
            }
        }
        return nil
    }

    private static func insertExecutablePath(pid: pid_t, into names: inout Set<String>) {
        var buffer = [CChar](repeating: 0, count: 1024)
        let length = buffer.withUnsafeMutableBufferPointer {
            proc_pidpath(pid, $0.baseAddress, UInt32($0.count))
        }
        guard length > 0 else { return }
        let path: String? = buffer.withUnsafeBufferPointer { pointer in
            pointer.baseAddress.map { String(cString: $0) }
        }
        guard let path, !path.isEmpty else { return }
        let base = (path as NSString).lastPathComponent
        if !base.isEmpty { names.insert(base.lowercased()) }
    }

    /// Known language-runtime interpreters. A process launched through
    /// one has the interpreter as exec path/argv[0] and the agent script
    /// as argv[1].
    private static let interpreters: Set<String> = [
        "node", "bun", "deno", "python", "python3", "ruby", "perl", "php",
    ]

    /// Interpreter check by basename, ignoring a trailing version suffix
    /// (python3.11, node18, ruby3.2 all count as their interpreter).
    private static func isInterpreter(_ basename: String) -> Bool {
        var base = basename.lowercased()
        while let last = base.last, last.isNumber || last == "." {
            base.removeLast()
        }
        return interpreters.contains(base)
    }

    /// Only argv[0] counts as the executable: an editor opening a file
    /// named `claude` must not register as the claude agent. The reply
    /// packs the exec path first, then argv, so argv[0] is element 1 when
    /// present (element 0 is the exec path and counts too).
    ///
    /// Exception: when the exec-path basename or argv[0] basename is a
    /// known interpreter, argv[1] (element 2) is the launched script, so
    /// its basename counts too. For non-interpreters argv[1] stays ignored,
    /// keeping the editor-file false positive out.
    private static func insertArgv0(pid: pid_t, into names: inout Set<String>) {
        let arguments = processArguments(pid: pid)
        for string in arguments.prefix(2) {
            let base = (string as NSString).lastPathComponent
            if !base.isEmpty { names.insert(base.lowercased()) }
        }
        guard arguments.count > 2,
              isInterpreter((arguments[0] as NSString).lastPathComponent)
                || isInterpreter((arguments[1] as NSString).lastPathComponent)
        else { return }
        let script = (arguments[2] as NSString).lastPathComponent
        if !script.isEmpty { names.insert(script.lowercased()) }
    }

    /// Argument strings for one process: executable path first, then argv.
    /// The reply buffer packs an argc int followed by NUL-terminated
    /// strings, exec path plus argc argv entries.
    private static func processArguments(pid: pid_t) -> [String] {
        guard let data = sysctlData(mib: [CTL_KERN, kernProcArgs2, pid]) else {
            return []
        }
        let argcSize = MemoryLayout<Int32>.size
        guard data.count > argcSize else { return [] }
        let argc = Int(data.withUnsafeBytes {
            $0.baseAddress!.assumingMemoryBound(to: Int32.self).pointee
        })
        guard argc > 0 else { return [] }
        let bytes = [UInt8](data)
        var strings: [String] = []
        var offset = argcSize
        // Empty runs are padding between the exec path and argv, so only
        // non-empty strings count toward the argc+1 collected strings.
        while offset < bytes.count && strings.count <= argc {
            var end = offset
            while end < bytes.count && bytes[end] != 0 {
                end += 1
            }
            if end > offset {
                strings.append(String(decoding: bytes[offset..<end], as: UTF8.self))
            }
            offset = end + 1
        }
        return strings
    }
}
