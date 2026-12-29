import CoreText
import Foundation

/// A registration belongs to one file. PostScript names identify the contents
/// at that path, but never grant permission to activate a second copy.
nonisolated struct FontActivations: Sendable {
    private static let filesKey = "activeManagedFiles"
    private static let identifiersKey = "activeManagedFileIdentifiers"
    private static let namesKey = "activeManagedFonts"
    private static let temporaryKey = "temporaryActivatedFiles"

    private(set) var lasting: [URL: Set<String>] = [:]
    private(set) var temporary: [URL: Set<String>] = [:]
    private var identifiers: [URL: Data] = [:]
    private var legacyNames: Set<String>
    var pendingRemoval: Set<URL>
    /// The installed list can still contain a file until the next full scan.
    var deactivated: Set<URL> = []

    init(defaults: UserDefaults) {
        let saved = defaults.dictionary(forKey: Self.filesKey) as? [String: [String]] ?? [:]
        let ids = defaults.dictionary(forKey: Self.identifiersKey) as? [String: Data] ?? [:]
        for (path, names) in saved {
            let url = URL(fileURLWithPath: path).standardizedFileURL
            lasting[url] = Set(names)
            identifiers[url] = ids[path]
        }
        legacyNames = Set(defaults.stringArray(forKey: Self.namesKey) ?? [])
            .subtracting(lasting.values.joined())
        pendingRemoval = Set((defaults.stringArray(forKey: Self.temporaryKey) ?? []).map {
            URL(fileURLWithPath: $0).standardizedFileURL
        })
    }

    func save(to defaults: UserDefaults) {
        let files = lasting.reduce(into: [String: [String]]()) { $0[$1.key.path] = $1.value.sorted() }
        let ids = lasting.keys.reduce(into: [String: Data]()) { $0[$1.path] = identifiers[$1] }
        defaults.set(files, forKey: Self.filesKey)
        defaults.set(ids, forKey: Self.identifiersKey)
        defaults.set(legacyNames.union(lasting.values.joined()).sorted(), forKey: Self.namesKey)
        let cleanup = pendingRemoval.union(temporary.keys)
        if cleanup.isEmpty {
            defaults.removeObject(forKey: Self.temporaryKey)
        } else {
            defaults.set(cleanup.map(\.path).sorted(), forKey: Self.temporaryKey)
        }
    }

    func scope(for url: URL, names: Set<String>) -> CTFontManagerScope? {
        if temporary[url]?.isDisjoint(with: names) == false { return .session }
        if lasting[url]?.isDisjoint(with: names) == false { return .user }
        return nil
    }

    func enabledFiles(in installed: [FaceRecord]) -> Set<URL> {
        var enabled = Set(installed.compactMap { $0.face.fileURL?.standardizedFileURL })
        enabled.subtract(deactivated)
        enabled.formUnion(lasting.keys)
        enabled.formUnion(temporary.keys)
        return enabled
    }

    mutating func record(url: URL, names: Set<String>, scope: CTFontManagerScope, identifier: Data? = nil) {
        legacyNames.subtract(names)
        lasting[url] = scope == .user ? names : nil
        temporary[url] = scope == .session ? names : nil
        identifiers[url] = scope.isRegistered ? identifier : nil
        pendingRemoval.remove(url)
        if scope.isRegistered { deactivated.remove(url) } else { deactivated.insert(url) }
    }

    /// Bind legacy name-only preferences once. When copies exist, only an
    /// actual user registration disambiguates the file that was activated.
    mutating func reconcile(files: [URL: CachedFontFile], previous: [URL: CachedFontFile],
                            scope: (URL) -> CTFontManagerScope) -> Bool {
        var changed = false
        if !legacyNames.isEmpty {
            var candidates: [String: [URL]] = [:]
            for (url, file) in files where file.isManaged {
                for name in file.descriptorNames where legacyNames.contains(name) {
                    candidates[name, default: []].append(url)
                }
            }
            for (name, urls) in candidates {
                for url in urls where temporary[url] == nil {
                    guard let file = files[url], urls.count == 1 || scope(url) == .user else { continue }
                    lasting[url] = file.descriptorNames
                }
                legacyNames.remove(name)
                changed = true
            }
        }

        var missing: [Data: URL] = [:]
        for url in Array(lasting.keys) + Array(temporary.keys) {
            if let identifier = identifiers[url] ?? previous[url]?.stamp.identifier,
               identifier != files[url]?.stamp.identifier {
                missing[identifier] = url
            }
        }
        // Follow a rename, including a moved root. A same-name file without
        // the old file's identifier must stay inactive.
        if !missing.isEmpty {
            for (url, file) in files where file.isManaged {
                guard let identifier = file.stamp.identifier, let old = missing[identifier],
                      let oldScope = self.scope(for: old, names: file.descriptorNames),
                      lasting[url] == nil, temporary[url] == nil else { continue }
                if oldScope == .session { pendingRemoval.insert(old) }
                lasting.removeValue(forKey: old)
                temporary.removeValue(forKey: old)
                identifiers.removeValue(forKey: old)
                record(url: url, names: file.descriptorNames, scope: oldScope, identifier: identifier)
                changed = true
            }
        }
        for url in Array(lasting.keys) + Array(temporary.keys) {
            guard let file = files[url] else { continue }
            if !file.isManaged || self.scope(for: url, names: file.descriptorNames) == nil {
                lasting.removeValue(forKey: url)
                identifiers.removeValue(forKey: url)
                if temporary.removeValue(forKey: url) != nil { pendingRemoval.insert(url) }
                changed = true
            } else if identifiers[url] != file.stamp.identifier {
                identifiers[url] = file.stamp.identifier
                changed = true
            }
        }
        return changed
    }
}
