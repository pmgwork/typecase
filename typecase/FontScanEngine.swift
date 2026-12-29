import CoreText
import Foundation
import Synchronization

/// A font face parsed from a font file or from the installed font set.
///
/// The `installed` flag on the face is a placeholder: the catalog recomputes it
/// from the current activation state when records are applied.
nonisolated struct FaceRecord: Hashable, Codable, Sendable {
    let family: String
    /// The localized family names the face's file provides for the languages
    /// the face declares, by language.
    let localizedNames: [FontLanguage: String]
    let manufacturer: String
    let source: FontSource
    let category: FontCategory
    /// The CJK languages the face declares; empty for Latin-only faces.
    let languages: Set<FontLanguage>
    let face: FontFace

    func withInstalled(_ installed: Bool) -> FaceRecord {
        FaceRecord(
            family: family,
            localizedNames: localizedNames,
            manufacturer: manufacturer,
            source: source,
            category: category,
            languages: languages,
            face: FontFace(
                postScriptName: face.postScriptName,
                styleName: face.styleName,
                weight: face.weight,
                fileURL: face.fileURL,
                isInstalled: installed,
                isManaged: face.isManaged
            )
        )
    }
}

/// A lightweight description of an installed face, produced on the main actor by `NSFontManager`.
nonisolated struct InstalledFaceSeed: Hashable, Codable, Sendable {
    let family: String
    let postScriptName: String
    let styleName: String
    let weight: Int
}

nonisolated struct FontFileStamp: Hashable, Codable, Sendable {
    let modification: TimeInterval
    /// When the file was created, which is when a font was added to a folder.
    /// `0` when the file system does not report it.
    let creation: TimeInterval
    let size: Int64
    /// File writes still advance ctime when a sync tool restores mtime and creation dates.
    var attributeModification: TimeInterval?
    /// Stable across moves on the same volume. A file copy has a different identifier.
    var identifier: Data?
}

nonisolated struct CachedFontFile: Codable, Sendable {
    let stamp: FontFileStamp
    let descriptorNames: Set<String>
    let records: [FaceRecord]

    var isManaged: Bool {
        !records.isEmpty && records.allSatisfy { $0.face.isManaged && $0.source.provider == nil }
    }
}

nonisolated struct FontScanInput: Sendable {
    let roots: [URL]
    let installedSeeds: [InstalledFaceSeed]
    let previousInstalledSeeds: [InstalledFaceSeed]
    let previousInstalledRecords: [FaceRecord]
    let previousFiles: [URL: CachedFontFile]
    let previousRoots: [URL]
    /// The provider manifest names the previous records were classified with;
    /// nil when there are no previous records.
    let previousManifestNames: [String: Set<String>]?
    let localizedNameCache: [URL: [String: FontNameTable.LocalizedFamily]]
    /// nil requests a full recovery scan; otherwise only these paths are inspected.
    var changedPaths: Set<URL>? = nil
    /// Registration changes outside the folders watched by TypeCase.
    var changedInstalledFiles: Set<URL> = []
    /// Available after the catalog has published a scan for these roots.
    var previousFolderRecords: [FaceRecord]? = nil
    var previousFolderTrees: [FontFolderNode]? = nil
}

nonisolated struct FontScanOutput: Sendable {
    let installedRecords: [FaceRecord]
    let folderRecords: [FaceRecord]
    let files: [URL: CachedFontFile]
    let localizedNameCache: [URL: [String: FontNameTable.LocalizedFamily]]
    /// Files that were added or whose modification date or size changed; these need registration.
    let changedFiles: [URL]
    let invalidatedFiles: Set<URL>
    let folderTrees: [FontFolderNode]
    /// The provider manifest names this scan classified sources with.
    let manifestNames: [String: Set<String>]
    let hasChanges: Bool
}

/// Parses font files and folder trees away from the main actor.
///
/// The engine keeps no state between scans. Callers pass in the previous file
/// cache and receive an updated one, so unchanged files are never re-parsed and
/// a scan never blocks the UI. Files and installed faces that do need parsing
/// are parsed on every core.
actor FontScanEngine {
    private var manifestCache: [String: (stamp: [Date?], names: Set<String>)] = [:]

    /// The font file names each provider's app records, reread only when a
    /// manifest's modification date changes.
    func providerManifestNames() -> [String: Set<String>] {
        var result: [String: Set<String>] = [:]
        for provider in FontProviderRegistry.all where !provider.manifestURLs.isEmpty {
            let stamp: [Date?] = provider.manifestURLs.map { url in
                (try? url.resourceValues(forKeys: [.contentModificationDateKey]))?.contentModificationDate
            }
            if let cached = manifestCache[provider.id], cached.stamp == stamp {
                result[provider.id] = cached.names
                continue
            }
            let names = FontProviderManifests.installedFontFileNames(for: provider)
            manifestCache[provider.id] = (stamp, names)
            result[provider.id] = names
        }
        return result
    }

    nonisolated struct InitialScan: Sendable {
        let manifestNames: [String: Set<String>]
        var batches: [InstalledBatch] = []
    }

    nonisolated struct InstalledBatch: Sendable {
        let records: [FaceRecord]
        let names: [URL: [String: FontNameTable.LocalizedFamily]]
    }

    func scan(_ input: FontScanInput, initial: InitialScan? = nil) -> FontScanOutput {
        var nameCache = input.localizedNameCache
        let manifestNames = providerManifestNames()
        // Distinct bookmarks can resolve to the same directory after a move.
        var seenRoots: Set<String> = []
        let roots = input.roots.filter { seenRoots.insert($0.standardizedFileURL.path).inserted }
        let incremental = input.changedPaths != nil && roots == input.previousRoots
        var currentStamps = incremental ? input.previousFiles.mapValues(\.stamp) : [:]
        let paths = incremental ? Array(input.changedPaths!) : roots
        let keys: Set<URLResourceKey> = [
            .isDirectoryKey, .isRegularFileKey, .contentModificationDateKey, .creationDateKey, .fileSizeKey,
            .attributeModificationDateKey, .fileResourceIdentifierKey,
        ]
        func collect(_ url: URL) {
            guard FontFileTypes.extensions.contains(url.pathExtension.lowercased()),
                  let values = try? url.resourceValues(forKeys: keys), values.isRegularFile == true else { return }
            currentStamps[url.standardizedFileURL] = FontFileStamp(
                modification: values.contentModificationDate?.timeIntervalSince1970 ?? 0,
                creation: values.creationDate?.timeIntervalSince1970 ?? 0,
                size: Int64(values.fileSize ?? 0),
                attributeModification: values.attributeModificationDate?.timeIntervalSince1970,
                identifier: values.fileResourceIdentifier as? Data
            )
        }
        // Coalesce parent/child events so a directory is never walked twice.
        var excludedPaths: Set<String> = []
        let normalized = Set(paths.flatMap { event -> [URL] in
            let components = event.standardizedFileURL.resolvingSymlinksInPath().pathComponents
            return roots.compactMap { root -> URL? in
                let root = root.standardizedFileURL
                let rootComponents = root.resolvingSymlinksInPath().pathComponents
                guard components.starts(with: rootComponents) else { return nil }
                // FSEvents reports physical paths (e.g. /private/tmp), while
                // a user-selected root can use an alias (e.g. /tmp). Keep the
                // same spelling as the full scan's cache keys.
                var path = root
                for component in components.dropFirst(rootComponents.count) {
                    path.appendPathComponent(component)
                }
                var ancestor = path
                while ancestor.path != root.path {
                    let values = try? ancestor.resourceValues(forKeys: [.isHiddenKey, .isPackageKey])
                    if ancestor.lastPathComponent.hasPrefix(".") || values?.isHidden == true || values?.isPackage == true {
                        // A formerly visible file or subtree must leave the cache
                        // even though the enumerator must no longer visit it.
                        excludedPaths.insert(ancestor.path)
                        return nil
                    }
                    let parent = ancestor.deletingLastPathComponent()
                    guard parent.path != ancestor.path else { return nil }
                    ancestor = parent
                }
                return path.standardizedFileURL
            }
        })
        let normalizedPaths = Set(normalized.map(\.path))
        func isCovered(_ url: URL, by paths: Set<String>, includingSelf: Bool) -> Bool {
            var path = includingSelf ? url.path : url.deletingLastPathComponent().path
            while true {
                if paths.contains(path) { return true }
                let parent = (path as NSString).deletingLastPathComponent
                if parent == path || path.isEmpty { return false }
                path = parent
            }
        }
        let scanPaths = normalized.filter { !isCovered($0, by: normalizedPaths, includingSelf: false) }
        if incremental {
            let scopes = excludedPaths.union(scanPaths.map(\.path))
            currentStamps = currentStamps.filter { !isCovered($0.key, by: scopes, includingSelf: true) }
        }
        for path in scanPaths {
            if (try? path.resourceValues(forKeys: [.isDirectoryKey]))?.isDirectory == true {
                if let enumerator = FileManager.default.enumerator(
                    at: path, includingPropertiesForKeys: Array(keys),
                    options: [.skipsHiddenFiles, .skipsPackageDescendants]
                ) {
                    for case let url as URL in enumerator { collect(url) }
                }
            } else {
                collect(path)
            }
        }
        // A record's source depends on the provider manifests, so a changed
        // manifest reparses every file instead of reusing stale sources.
        let manifestsChanged = input.previousManifestNames.map { $0 != manifestNames } ?? false
        var files = manifestsChanged ? [:] : input.previousFiles
        var changed: [URL] = []
        var removed: [URL] = []
        let currentURLs = Set(currentStamps.keys)
        for url in files.keys where !currentURLs.contains(url) {
            removed.append(url)
        }
        for (url, stamp) in currentStamps {
            if let cached = files[url], cached.stamp == stamp,
               !(incremental && normalizedPaths.contains(url.path)) { continue }
            changed.append(url)
        }
        changed.sort { $0.path < $1.path }
        removed.sort { $0.path < $1.path }

        // A recovery scan still checks every stamp and manifest. If those and
        // the installed list match, reuse the published order and trees too.
        let sameSeeds = input.installedSeeds == input.previousInstalledSeeds
        let touchedURLs = Set(changed + removed).union(input.changedInstalledFiles)
        if sameSeeds, roots == input.previousRoots, !manifestsChanged, touchedURLs.isEmpty,
           let records = input.previousFolderRecords, let trees = input.previousFolderTrees {
            return FontScanOutput(
                installedRecords: input.previousInstalledRecords, folderRecords: records,
                files: files, localizedNameCache: nameCache, changedFiles: [], invalidatedFiles: [],
                folderTrees: trees, manifestNames: manifestNames, hasChanges: false
            )
        }

        // A changed or removed file invalidates its localized name mapping.
        for url in touchedURLs { nameCache.removeValue(forKey: url) }
        for url in removed { files.removeValue(forKey: url) }
        // Each file reads only its own name table, so files parse independently.
        let stamps = currentStamps
        let parsedFiles = Self.concurrentMap(changed) { url in
            var fileNames: [URL: [String: FontNameTable.LocalizedFamily]] = [:]
            let file = Self.parseFontFile(
                url,
                stamp: stamps[url] ?? FontFileStamp(modification: 0, creation: 0, size: 0),
                manifestNames: manifestNames,
                nameCache: &fileNames
            )
            return (file: file, names: fileNames[url])
        }
        for (url, parsed) in zip(changed, parsedFiles) {
            files[url] = parsed.file
            if let names = parsed.names { nameCache[url] = names }
        }

        let previousSeeds = Set(input.previousInstalledSeeds)
        let installedChanged = !sameSeeds && previousSeeds != Set(input.installedSeeds)
        let rootsChanged = input.previousRoots != roots
        let hasChanges = installedChanged || rootsChanged || manifestsChanged || !touchedURLs.isEmpty

        // Reuse installed records independently. A local file change must not
        // force metadata extraction for unrelated installed faces.
        let previousByName = Dictionary(input.previousInstalledRecords.map {
            ($0.face.postScriptName, $0)
        }, uniquingKeysWith: { first, _ in first })
        var touchedNames: Set<String> = []
        for url in touchedURLs {
            touchedNames.formUnion(input.previousFiles[url]?.descriptorNames ?? [])
            touchedNames.formUnion(files[url]?.descriptorNames ?? [])
            // A newly registered copy can take over an existing name even
            // while the old file remains in place and has the same stamp.
            if input.changedInstalledFiles.contains(url), files[url] == nil,
               let descriptors = CTFontManagerCreateFontDescriptorsFromURL(url as CFURL) as? [CTFontDescriptor] {
                touchedNames.formUnion(descriptors.compactMap { Self.attribute($0, key: kCTFontNameAttribute) })
            }
        }
        let seedsToParse = input.installedSeeds.filter { seed in
            guard !manifestsChanged, previousSeeds.contains(seed),
                  let record = previousByName[seed.postScriptName] else { return true }
            guard !touchedURLs.isEmpty else { return false }
            return touchedNames.contains(seed.postScriptName)
                || record.face.fileURL.map { touchedURLs.contains($0.standardizedFileURL) } == true
        }
        let parsedChunks: [InstalledBatch]
        if let initial, previousSeeds.isEmpty, initial.manifestNames == manifestNames {
            parsedChunks = initial.batches
        } else {
            let chunks = stride(from: 0, to: seedsToParse.count, by: Self.installedChunkSize).map {
                seedsToParse[$0..<min($0 + Self.installedChunkSize, seedsToParse.count)]
            }
            let knownNames = nameCache
            parsedChunks = Self.concurrentMap(chunks) { chunk in
                Self.parseInstalled(chunk, manifestNames: manifestNames, knownNames: knownNames)
            }
        }
        let parsedByName = Dictionary(parsedChunks.flatMap(\.records).map {
            ($0.face.postScriptName, $0)
        }, uniquingKeysWith: { first, _ in first })
        let reparsedNames = Set(seedsToParse.map(\.postScriptName))
        let installedRecords = input.installedSeeds.compactMap { seed in
            reparsedNames.contains(seed.postScriptName)
                ? parsedByName[seed.postScriptName] : previousByName[seed.postScriptName]
        }
        for parsed in parsedChunks { nameCache.merge(parsed.names) { current, _ in current } }

        let filesByRoot = Dictionary(uniqueKeysWithValues: roots.map { root in
            let components = root.standardizedFileURL.pathComponents
            return (root, currentStamps.keys.filter { $0.pathComponents.starts(with: components) }
                .sorted { $0.path < $1.path })
        })
        var folderRecords: [FaceRecord] = []
        for root in roots {
            for url in filesByRoot[root] ?? [] {
                if let cached = files[url] {
                    folderRecords.append(contentsOf: cached.records)
                }
            }
        }

        let folderTrees = roots
            .map { makeFolderTree(root: $0, fontFiles: filesByRoot[$0] ?? []) }
            .sorted { $0.url.lastPathComponent.localizedStandardCompare($1.url.lastPathComponent) == .orderedAscending }

        return FontScanOutput(
            installedRecords: installedRecords,
            folderRecords: folderRecords,
            files: files,
            localizedNameCache: nameCache,
            changedFiles: changed,
            invalidatedFiles: touchedURLs,
            folderTrees: folderTrees,
            manifestNames: manifestNames,
            hasChanges: hasChanges
        )
    }

    // MARK: - Parsing

    /// Installed faces parsed per task. Large enough to amortize a chunk's
    /// name cache, small enough to spread the work across every core.
    static let installedChunkSize = 64

    nonisolated static func parseInstalled(
        _ seeds: ArraySlice<InstalledFaceSeed>, manifestNames: [String: Set<String>],
        knownNames: [URL: [String: FontNameTable.LocalizedFamily]] = [:]
    ) -> InstalledBatch {
        var names: [URL: [String: FontNameTable.LocalizedFamily]] = [:]
        let records = seeds.compactMap { seed in
            makeRecord(
                descriptor: CTFontDescriptorCreateWithNameAndSize(seed.postScriptName as CFString, 0),
                fallbackFamily: seed.family, fallbackStyle: seed.styleName, fallbackWeight: seed.weight,
                managed: false, manifestNames: manifestNames, nameCache: &names, knownNames: knownNames
            )
        }
        return InstalledBatch(records: records, names: names)
    }

    /// Maps the elements on every core, keeping their order.
    nonisolated private static func concurrentMap<Element: Sendable, Result: Sendable>(
        _ elements: [Element],
        _ transform: @Sendable (Element) -> Result
    ) -> [Result] {
        guard elements.count > 1 else { return elements.map(transform) }
        let results = Mutex([Result?](repeating: nil, count: elements.count))
        DispatchQueue.concurrentPerform(iterations: elements.count) { index in
            // Parse concurrently. Only publishing the completed result needs the lock.
            let result = transform(elements[index])
            results.withLock { $0[index] = result }
        }
        return results.withLock { slots in slots.map { $0! } }
    }

    nonisolated private static func parseFontFile(
        _ url: URL,
        stamp: FontFileStamp,
        manifestNames: [String: Set<String>],
        nameCache: inout [URL: [String: FontNameTable.LocalizedFamily]]
    ) -> CachedFontFile {
        var names: Set<String> = []
        var records: [FaceRecord] = []
        if let descriptors = CTFontManagerCreateFontDescriptorsFromURL(url as CFURL) as? [CTFontDescriptor] {
            for descriptor in descriptors {
                if let name = attribute(descriptor, key: kCTFontNameAttribute) {
                    names.insert(name)
                }
                if let record = makeRecord(
                    descriptor: descriptor,
                    fallbackURL: url,
                    managed: true,
                    manifestNames: manifestNames,
                    nameCache: &nameCache
                ) {
                    records.append(record)
                }
            }
        }
        return CachedFontFile(stamp: stamp, descriptorNames: names, records: records)
    }

    nonisolated private static func makeRecord(
        descriptor: CTFontDescriptor,
        fallbackURL: URL? = nil,
        fallbackFamily: String? = nil,
        fallbackStyle: String? = nil,
        fallbackWeight: Int = 5,
        managed: Bool,
        manifestNames: [String: Set<String>],
        nameCache: inout [URL: [String: FontNameTable.LocalizedFamily]],
        knownNames: [URL: [String: FontNameTable.LocalizedFamily]] = [:]
    ) -> FaceRecord? {
        let family = attribute(descriptor, key: kCTFontFamilyNameAttribute) ?? fallbackFamily
        let name = attribute(descriptor, key: kCTFontNameAttribute)
        guard let family, let name else { return nil }
        let style = attribute(descriptor, key: kCTFontStyleNameAttribute) ?? fallbackStyle ?? "Regular"
        let font = CTFontCreateWithFontDescriptor(descriptor, 12, nil)
        // `CTFontDescriptorCreateWithNameAndSize` yields a fallback descriptor
        // when the font has been unregistered; reject Core Text substitution.
        if fallbackURL == nil, (CTFontCopyPostScriptName(font) as String) != name {
            return nil
        }
        let manufacturer = CTFontCopyName(font, kCTFontManufacturerNameKey) as String? ?? "Unknown"
        let url = fallbackURL
            ?? (CTFontDescriptorCopyAttribute(descriptor, kCTFontURLAttribute) as? URL)
            ?? (CTFontCopyAttribute(font, kCTFontURLAttribute) as? URL)
        let source = fontSource(url: url, manufacturer: manufacturer, managed: managed, manifestNames: manifestNames)
        let languageCodes = CTFontDescriptorCopyAttribute(descriptor, kCTFontLanguagesAttribute) as? [String] ?? []
        let declaredLanguages = FontLanguage.detected(in: languageCodes)
        // Only fonts that declare a CJK language can carry localized family
        // names, so skip the name table for the rest. The design languages
        // decide what the font is for when the file records them; a Chinese
        // font with a Japanese alias name is told apart this way.
        let localization = declaredLanguages.isEmpty
            ? nil
            : localizedFamily(for: url, family: family, nameCache: &nameCache, knownNames: knownNames)
        let languages = localization.flatMap { $0.designLanguages.isEmpty ? nil : $0.designLanguages }
            ?? declaredLanguages
        let localizedNames = (localization?.names ?? [:]).filter { languages.contains($0.key) }
        let traits = CTFontDescriptorCopyAttribute(descriptor, kCTFontTraitsAttribute) as? [CFString: Any]
        let category = FontClassifier.classify(
            font: font, family: family, localizedNames: Array(localizedNames.values)
        )
        // Core Text normalizes weight to [-1, 1]; scale it so styles sort
        // light-to-heavy no matter where the face came from.
        let normalizedWeight = (traits?[kCTFontWeightTrait] as? NSNumber)?.doubleValue
        let weight = normalizedWeight.map { Int(($0 * 1000).rounded()) } ?? fallbackWeight
        let face = FontFace(
            postScriptName: name,
            styleName: style,
            weight: weight,
            fileURL: url,
            isInstalled: false,
            isManaged: managed && source.provider == nil
        )
        return FaceRecord(
            family: family,
            localizedNames: localizedNames,
            manufacturer: manufacturer,
            source: source,
            category: category,
            languages: languages,
            face: face
        )
    }

    /// The localized family names and design languages the face's file carries
    /// for the requested family name.
    nonisolated private static func localizedFamily(
        for url: URL?,
        family: String,
        nameCache: inout [URL: [String: FontNameTable.LocalizedFamily]],
        knownNames: [URL: [String: FontNameTable.LocalizedFamily]]
    ) -> FontNameTable.LocalizedFamily? {
        guard let url else { return nil }
        let mapping: [String: FontNameTable.LocalizedFamily]
        if let cached = nameCache[url] ?? knownNames[url] {
            mapping = cached
        } else {
            mapping = FontNameTable.localizedFamilies(inFontAt: url)
            nameCache[url] = mapping
        }
        return mapping[family.lowercased()]
    }

    nonisolated private static func attribute(_ descriptor: CTFontDescriptor, key: CFString) -> String? {
        CTFontDescriptorCopyAttribute(descriptor, key) as? String
    }

    nonisolated private static func fontSource(
        url: URL?,
        manufacturer: String,
        managed: Bool,
        manifestNames: [String: Set<String>]
    ) -> FontSource {
        if let provider = FontProviderRegistry.match(
            path: url?.path ?? "",
            manufacturer: manufacturer,
            manifestNames: manifestNames,
            fileName: url?.lastPathComponent
        ) {
            return .provider(provider)
        }
        return managed ? .local : .system
    }

    private func makeFolderTree(root: URL, fontFiles: [URL]) -> FontFolderNode {
        let normalizedRoot = root.standardizedFileURL
        var childrenByFolder: [URL: Set<URL>] = [:]
        let rootComponents = normalizedRoot.pathComponents

        for file in fontFiles {
            var child = file.standardizedFileURL.deletingLastPathComponent()
            while child.path != normalizedRoot.path, child.pathComponents.starts(with: rootComponents) {
                let parent = child.deletingLastPathComponent()
                childrenByFolder[parent, default: []].insert(child)
                child = parent
            }
        }

        func makeNode(_ url: URL) -> FontFolderNode {
            let children = (childrenByFolder[url] ?? [])
                .sorted { $0.lastPathComponent.localizedStandardCompare($1.lastPathComponent) == .orderedAscending }
                .map(makeNode)
            return FontFolderNode(url: url, children: children.isEmpty ? nil : children)
        }

        return makeNode(normalizedRoot)
    }
}
