import CoreText
import Darwin
import Foundation

/// Core Text can list more names than AppKit exposes as family members.
/// Compare the complete registry against itself and use the saved AppKit
/// members only when both the names and the files are unchanged.
nonisolated struct InstalledFontRegistry: Codable, Equatable, Sendable {
    let names: Set<String>
    let fileChanges: [String: TimeInterval]
    let languages: [String]

    /// A font can keep all its AppKit names after the file is replaced.
    /// Count both paths of a move and include newly registered namesakes.
    func changedFiles(since previous: Self?) -> Set<URL> {
        guard let previous, fileChanges != previous.fileChanges else { return [] }
        var paths = Set(previous.fileChanges.keys)
        paths.formUnion(fileChanges.keys)
        return Set(paths.compactMap { path in
            guard previous.fileChanges[path] != fileChanges[path] else { return nil }
            return URL(fileURLWithPath: path, isDirectory: false).standardizedFileURL
        })
    }

    static func current() -> Self? {
        guard let names = CTFontManagerCopyAvailablePostScriptNames() as? [String], !names.isEmpty,
              let urls = CTFontManagerCopyAvailableFontURLs() as? [URL], !urls.isEmpty else { return nil }
        var changes: [String: TimeInterval] = [:]
        changes.reserveCapacity(urls.count)
        for url in urls {
            let path = url.path
            guard changes[path] == nil else { continue }
            // ctime also advances for replacements that preserve a file's mtime.
            var info = stat()
            guard url.isFileURL, stat(path, &info) == 0 else { return nil }
            let stamp = info.st_ctimespec
            changes[path] = Double(stamp.tv_sec) + Double(stamp.tv_nsec) / 1_000_000_000
        }
        return Self(names: Set(names), fileChanges: changes, languages: Locale.preferredLanguages)
    }
}

/// The results of the last scan, kept on disk so a launch with no font changes
/// shows the library without reparsing every installed face and font file.
///
/// The snapshot is only a cache: the launch scan still checks every file's
/// stamp and the installed font list against it, and anything that differs is
/// parsed again.
nonisolated struct FontScanSnapshot: Codable, Sendable {
    /// Bump when the parsed records change shape or meaning, so snapshots
    /// written by an older build are discarded instead of misread.
    static let currentFormatVersion = 5

    var formatVersion = Self.currentFormatVersion
    var appBuild = Self.appBuild
    let roots: [URL]
    let manifestNames: [String: Set<String>]
    let installedSeeds: [InstalledFaceSeed]
    let installedRecords: [FaceRecord]
    let folderRecords: [FaceRecord]
    let files: [URL: CachedFontFile]
    let localizedNameCache: [URL: [String: FontNameTable.LocalizedFamily]]
    let folderTrees: [FontFolderNode]
    // Older snapshots still display immediately, then populate this on verification.
    var installedRegistry: InstalledFontRegistry? = nil

    private static var appBuild: String {
        Bundle.main.object(forInfoDictionaryKey: "CFBundleVersion") as? String ?? ""
    }

    private static var fileURL: URL? {
        guard let support = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask).first
        else { return nil }
        let folder = support.appendingPathComponent(Bundle.main.bundleIdentifier ?? "TypeCase", isDirectory: true)
        return folder.appendingPathComponent("FontScanSnapshot.plist")
    }

    /// The saved snapshot, or nil when there is none or it was written by a
    /// build that parses fonts differently.
    static func load() -> FontScanSnapshot? {
        guard let url = fileURL, let data = try? Data(contentsOf: url),
              let snapshot = try? PropertyListDecoder().decode(FontScanSnapshot.self, from: data),
              snapshot.formatVersion == currentFormatVersion,
              snapshot.appBuild == appBuild else { return nil }
        return snapshot
    }

    fileprivate func write() {
        guard let url = Self.fileURL else { return }
        let encoder = PropertyListEncoder()
        encoder.outputFormat = .binary
        guard let data = try? encoder.encode(self) else { return }
        try? FileManager.default.createDirectory(
            at: url.deletingLastPathComponent(),
            withIntermediateDirectories: true
        )
        try? data.write(to: url, options: .atomic)
    }
}

/// Writes snapshots off the main actor, one at a time. A snapshot that was
/// requested before the last one written is skipped, so a slow write never
/// replaces newer results.
actor FontScanSnapshotStore {
    private var lastWritten = 0

    func save(_ snapshot: FontScanSnapshot, sequence: Int) {
        guard sequence > lastWritten else { return }
        lastWritten = sequence
        snapshot.write()
    }
}
