//
//  ThemeLibrary.swift
//  KBPulseApp
//
//  One filesystem seam for theme documents. Tests point it at a temporary
//  directory; production points it at Application Support.
//

import Combine
import Foundation

struct ThemeLibrary {
    /// Directory entries that are not themes. `HookStore` owns `hooks.json`
    /// and builds its URL from this constant.
    static let reservedFileNames: Set<String> = ["hooks.json"]

    let root: URL

    init(root: URL) {
        self.root = root
        sweepTemporaryFiles()
    }

    func url(for themeName: String) -> URL {
        root.appendingPathComponent("\(Self.sanitizedFileStem(themeName)).json")
    }

    /// Defense in depth: strip path separators and leading dots so the
    /// result is always a direct child of `root`, never `../` traversal.
    /// Identity for normal names (no separators, no leading dot).
    private static func sanitizedFileStem(_ themeName: String) -> String {
        var stem = ""
        for character in themeName where character != "/" && character != "\\" {
            stem.append(character)
        }
        while stem.hasPrefix(".") { stem.removeFirst() }
        return stem.isEmpty ? "theme" : stem
    }

    /// Theme names in the directory, sorted. Throws when the directory itself
    /// cannot be read.
    func scanNames() throws -> [String] {
        try FileManager.default.contentsOfDirectory(atPath: root.path)
            .filter { filename in
                guard filename.hasSuffix(".json"),
                      !Self.reservedFileNames.contains(filename) else { return false }
                let stem = String(filename.dropLast(5))
                // Exclude stems url(for:) would map to a different file
                // (e.g. ".hidden", "a\\b"); identity for normal names.
                return "\(Self.sanitizedFileStem(stem)).json" == filename
            }
            .map { String($0.dropLast(5)) }
            .sorted()
    }

    /// Convenience wrapper: an unreadable directory is an empty list.
    func names() -> [String] {
        (try? scanNames()) ?? []
    }

    func exists(_ name: String) -> Bool {
        FileManager.default.fileExists(atPath: url(for: name).path)
    }

    func load(_ name: String) throws -> Theme {
        try ThemeStore.loadTheme(at: url(for: name))
    }

    func write(_ theme: Theme, name: String) throws {
        try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
        try ThemeStore.write(theme, to: url(for: name))
    }

    func write(_ theme: Theme, to url: URL) throws {
        try ThemeStore.write(theme, to: url)
    }

    /// Writes the theme to its (possibly renamed) file and removes the old one.
    /// The write is atomic, so a reader never sees a partial file; a crash
    /// between the two steps leaves both files rather than losing the theme.
    func replace(_ name: String, with theme: Theme, renamedTo newName: String) throws {
        try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
        let oldURL = url(for: name)
        let newURL = url(for: newName)
        try ThemeStore.write(theme, to: newURL)
        // Case-only renames address the same file; trashing it would delete the
        // theme that was just written.
        if oldURL.path.compare(newURL.path, options: .caseInsensitive) != .orderedSame {
            try? FileManager.default.trashItem(at: oldURL, resultingItemURL: nil)
        }
    }

    /// Importing never overwrites: the caller rejects an existing name first.
    func importTheme(from source: URL, name: String) throws {
        try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
        try FileManager.default.copyItem(at: source, to: url(for: name))
    }

    func trash(_ name: String) throws {
        try FileManager.default.trashItem(at: url(for: name), resultingItemURL: nil)
    }

    /// Removes temp files left behind by an interrupted write.
    /// Foundation atomic writes (`Data.write(..., options: .atomic)` in
    /// `ThemeStore`) use `<dest>.sb-<8 chars>-<6 chars>` in the same
    /// directory, e.g. `Yawn.json.sb-e2b10321-yCwqvV` (verified empirically:
    /// successful writes rename the temp away, kill -9 mid-write orphans it).
    /// So sweep that real pattern, restricted to `.json` destinations.
    func sweepTemporaryFiles() {
        let fm = FileManager.default
        let entries = (try? fm.contentsOfDirectory(atPath: root.path)) ?? []
        // Only sweep temps older than 60s: a fresh temp may belong to a
        // concurrent writer still mid-write (e.g. `kbpulse list` racing a save).
        let cutoff = Date().addingTimeInterval(-60)
        for entry in entries where Self.isAtomicWriteTemp(entry) {
            let path = root.appendingPathComponent(entry).path
            var isDirectory: ObjCBool = false
            guard fm.fileExists(atPath: path,
                                isDirectory: &isDirectory), !isDirectory.boolValue else { continue }
            guard let modified = (try? fm.attributesOfItem(atPath: path))?[.modificationDate] as? Date,
                  modified < cutoff else { continue }
            try? fm.removeItem(at: root.appendingPathComponent(entry))
        }
    }

    private static func isAtomicWriteTemp(_ entry: String) -> Bool {
        guard let marker = entry.range(of: ".json.sb-", options: .backwards),
              marker.lowerBound > entry.startIndex else { return false }
        let tail = entry[marker.upperBound...]
        let parts = tail.split(separator: "-", omittingEmptySubsequences: false)
        let alphanumerics = CharacterSet.alphanumerics
        return parts.count == 2
            && parts[0].count == 8
            && parts[1].count == 6
            && parts[0].unicodeScalars.allSatisfy { alphanumerics.contains($0) }
            && parts[1].unicodeScalars.allSatisfy { alphanumerics.contains($0) }
    }
}

/// Theme names plus the display name stored inside each file. Published so a
/// picker redraws once per directory scan.
final class ThemeCatalog: ObservableObject {
    struct Entry: Equatable {
        let name: String
        let displayName: String
    }

    @Published private(set) var entries: [Entry] = []
    let library: ThemeLibrary

    init(library: ThemeLibrary) {
        self.library = library
    }

    /// Rescans the directory. Returns false and keeps the current entries when
    /// the directory cannot be read. A file that cannot be parsed still gets an
    /// entry, named after its file.
    @discardableResult
    func reload() -> Bool {
        let names: [String]
        do {
            names = try library.scanNames()
        } catch {
            return false
        }
        entries = names.map { name in
            let dict = try? ThemeStore.rawDictionary(at: library.url(for: name))
            let displayName = (dict?["Name"] as? String).flatMap { $0.isEmpty ? nil : $0 } ?? name
            return Entry(name: name, displayName: displayName)
        }
        return true
    }
}
