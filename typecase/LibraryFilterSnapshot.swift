import Foundation

/// All state affecting library membership/order. Selection, colors and specimen
/// size are deliberately absent, so they never restart a library preparation.
nonisolated struct LibraryFilterRequest: Hashable, Sendable {
    let query: String
    let selection: LibrarySelection
    let category: FontCategory?
    let activationFilter: ActivationFilter
    let sortOrder: LibrarySortOrder
    let favoritesFirst: Bool
    let activatedFirst: Bool
    let catalogRevision: Int
    let coverageRevision: Int
    let coverageText: String
    /// Whether the two requests differ only in what they filter out — the
    /// category, activation, or preview text's coverage — so the same list,
    /// in the same order, loses or regains some of its fonts. A search
    /// changes with every key typed, so its results show at once.
    /// Whether the request moves from one category to another, which shows
    /// almost wholly other fonts, rather than narrowing to or widening from
    /// all of them.
    func switchesCategory(from other: Self) -> Bool {
        category != nil && other.category != nil && category != other.category
    }

    /// Whether the two requests show the same fonts in a different order.
    func differsOnlyInOrder(from other: Self) -> Bool {
        self != other && query == other.query && selection == other.selection
            && category == other.category && activationFilter == other.activationFilter
            && catalogRevision == other.catalogRevision && coverageRevision == other.coverageRevision
            && coverageText == other.coverageText
    }

    func differsOnlyInFilters(from other: Self) -> Bool {
        self != other && query == other.query && selection == other.selection
            && sortOrder == other.sortOrder && favoritesFirst == other.favoritesFirst
            && activatedFirst == other.activatedFirst && catalogRevision == other.catalogRevision
    }
}

nonisolated struct LibraryFilterOutput: Sendable {
    let revision: UInt64
    let families: [FontFamily]
    let ids: [FontFamily.ID]
    let sectionIsEmpty: Bool
    let mixedPairs: [FontPair]

    init(revision: UInt64, families: [FontFamily], ids: [FontFamily.ID], sectionIsEmpty: Bool,
         mixedPairs: [FontPair] = []) {
        self.revision = revision
        self.families = families
        self.ids = ids
        self.sectionIsEmpty = sectionIsEmpty
        self.mixedPairs = mixedPairs
    }
}

nonisolated struct LibraryFilterMatches: Sendable {
    let families: [FontFamily]
    let ids: [FontFamily.ID]
    let sectionIsEmpty: Bool
    var mixedPairs: [FontPair] = []
}

/// Immutable, copy-on-write references captured after the sidebar has painted.
/// Filtering and sorting never access the main-actor catalog or file system.
nonisolated struct LibraryFilterSnapshot: Sendable {
    let families: [FontFamily]
    let familyByID: [FontFamily.ID: FontFamily]
    let favorites: Set<FontFamily.ID>
    let userTags: [FontFamily.ID: Set<String>]
    let taggedFamilyIDs: [String: Set<FontFamily.ID>]
    let familySystemScopes: [FontFamily.ID: Set<SystemFontScope>]
    let familyFolderAncestors: [FontFamily.ID: Set<URL>]
    let duplicatesByFamily: [FontFamily.ID: [FontDuplicate]]
    let files: [URL: CachedFontFile]
    let mixedPairs: [FontPair]
    var smartFilters: [SmartFilter.ID: SmartFilter] = [:]
    var quickCollection: Set<FontFamily.ID> = []
    var coverageMatches: Set<FontFamily.ID>? = nil

    static func compute(_ snapshot: Self, _ request: LibraryFilterRequest) async throws -> LibraryFilterMatches {
        try snapshot.filter(request)
    }

    func filter(_ request: LibraryFilterRequest) throws -> LibraryFilterMatches {
        try Task.checkCancellation()
        if request.selection == .section(.mixed) { return try filterMixedPairs(request) }
        let query = request.query
        let coverageFilter = coverageMatches
        // A smart filter narrows its own destination with its saved criteria;
        // the toolbar's search and filters still apply on top. A deleted one
        // matches nothing.
        let smartFilter: SmartFilter? = {
            if case .smartFilter(let id) = request.selection { return smartFilters[id] }
            return nil
        }()
        let isMissingSmartFilter: Bool = {
            if case .smartFilter = request.selection { return smartFilter == nil }
            return false
        }()
        let selection = smartFilter?.scopeSelection ?? request.selection
        let selectedFolder: URL? = {
            if case .folder(let folder) = selection { return folder.standardizedFileURL }
            return nil
        }()
        let selectedTagIDs: Set<FontFamily.ID>? = {
            if case .tag(let tag) = selection {
                return taggedFamilyIDs[tag.lowercased()] ?? []
            }
            return nil
        }()

        var matches: [FontFamily] = []
        var sectionMatches = 0
        for (index, family) in families.enumerated() where !isMissingSmartFilter {
            if index.isMultiple(of: 64) { try Task.checkCancellation() }
            guard matchesSection(family, selection: selection, folder: selectedFolder, tagIDs: selectedTagIDs) else { continue }
            // A smart filter's own criteria define its destination, so a
            // font they exclude does not count toward it.
            if let smartFilter {
                guard passes(family, query: smartFilter.query, category: smartFilter.category,
                              activation: smartFilter.activationFilter),
                      passesExtraCriteria(family, of: smartFilter) else { continue }
            }
            sectionMatches += 1
            if let coverageFilter, !coverageFilter.contains(family.id) { continue }
            guard passes(family, query: query, category: request.category,
                          activation: request.activationFilter) else { continue }
            matches.append(family)
        }

        // The catalog is already in name order. Other base orders retain a
        // name tiebreaker, then stable partitions add independent priorities.
        if request.sortOrder != .name {
            let addedTimes = request.sortOrder == .dateAdded
                ? Dictionary(uniqueKeysWithValues: matches.map { ($0.id, addedTime(for: $0)) }) : [:]
            var comparisons = 0
            try matches.sort { lhs, rhs in
                comparisons += 1
                if comparisons.isMultiple(of: 256) { try Task.checkCancellation() }
                switch request.sortOrder {
                case .name:
                    break
                case .manufacturer:
                    let comparison = lhs.manufacturer.localizedStandardCompare(rhs.manufacturer)
                    if comparison != .orderedSame { return comparison == .orderedAscending }
                case .dateAdded:
                    let lhsTime = addedTimes[lhs.id] ?? 0
                    let rhsTime = addedTimes[rhs.id] ?? 0
                    if lhsTime != rhsTime { return lhsTime > rhsTime }
                }
                return lhs.name.localizedStandardCompare(rhs.name) == .orderedAscending
            }
        }
        if request.activatedFirst {
            matches = matches.filter(\.isEnabled) + matches.filter { !$0.isEnabled }
        }
        if request.favoritesFirst {
            // Favorites retain priority over enabled status, as before.
            matches = matches.filter { favorites.contains($0.id) }
                + matches.filter { !favorites.contains($0.id) }
        }


        try Task.checkCancellation()
        return LibraryFilterMatches(families: matches, ids: matches.map(\.id), sectionIsEmpty: sectionMatches == 0)
    }

    private func passes(_ family: FontFamily, query: String, category: FontCategory?,
                         activation: ActivationFilter) -> Bool {
        if !query.isEmpty {
            let matchesSearch = family.name.localizedCaseInsensitiveContains(query)
                || family.localizedName.localizedCaseInsensitiveContains(query)
                || family.localizedNames.values.contains { $0.localizedCaseInsensitiveContains(query) }
                || family.manufacturer.localizedCaseInsensitiveContains(query)
                || (userTags[family.id]?.contains { $0.localizedCaseInsensitiveContains(query) } ?? false)
            guard matchesSearch else { return false }
        }
        if let category, family.category != category { return false }
        switch activation {
        case .all: return true
        case .enabled: return family.isEnabled
        case .disabled: return !family.isEnabled
        }
    }

    /// A smart filter's criteria beyond the toolbar's: language, tag, and
    /// favorites.
    private func passesExtraCriteria(_ family: FontFamily, of filter: SmartFilter) -> Bool {
        if let language = filter.language {
            // Latin / Other is also the fallback for fonts with no script metadata.
            let matches = language == .latin ? family.previewLanguage == .latin : family.languages.contains(language)
            if !matches { return false }
        }
        if let tag = filter.tag, !(taggedFamilyIDs[tag.lowercased()]?.contains(family.id) ?? false) { return false }
        if filter.favoritesOnly == true, !favorites.contains(family.id) { return false }
        return true
    }

    private func addedTime(for family: FontFamily) -> TimeInterval {
        family.faces.compactMap { face -> TimeInterval? in
            guard let url = face.fileURL, let file = files[url] else { return nil }
            return file.stamp.creation > 0 ? file.stamp.creation : file.stamp.modification
        }.max() ?? 0
    }

    private func filterMixedPairs(_ request: LibraryFilterRequest) throws -> LibraryFilterMatches {
        func name(_ pair: FontPair) -> String {
            FontPair.defaultName(
                japanese: familyByID[pair.japanese.familyID]?.name ?? pair.japanese.postScriptName,
                latin: familyByID[pair.latin.familyID]?.name ?? pair.latin.postScriptName
            )
        }
        var pairs: [FontPair] = []
        for pair in mixedPairs {
            try Task.checkCancellation()
            let japanese = familyByID[pair.japanese.familyID]?.name ?? pair.japanese.postScriptName
            let latin = familyByID[pair.latin.familyID]?.name ?? pair.latin.postScriptName
            if request.query.isEmpty || name(pair).localizedCaseInsensitiveContains(request.query)
                || japanese.localizedCaseInsensitiveContains(request.query) || latin.localizedCaseInsensitiveContains(request.query) {
                pairs.append(pair)
            }
        }
        try pairs.sort { lhs, rhs in
            try Task.checkCancellation()
            return name(lhs).localizedStandardCompare(name(rhs)) == .orderedAscending
        }
        return LibraryFilterMatches(families: [], ids: pairs.map(\.selectionID),
                                    sectionIsEmpty: mixedPairs.isEmpty, mixedPairs: pairs)
    }

    private func matchesSection(
        _ family: FontFamily, selection: LibrarySelection,
        folder: URL?, tagIDs: Set<FontFamily.ID>?
    ) -> Bool {
        switch selection {
        case .section(let section):
            if let provider = section.provider { return family.source == .provider(provider) }
            switch section {
            case .all: return true
            case .favorites: return favorites.contains(family.id)
            case .quickCollection: return quickCollection.contains(family.id)
            case .system: return family.source == .system
            case .local: return family.source == .local
            case .duplicates: return duplicatesByFamily[family.id] != nil
            default: return false
            }
        case .systemScope(let scope):
            return familySystemScopes[family.id]?.contains(scope) ?? false
        case .folder:
            guard let folder else { return false }
            return familyFolderAncestors[family.id]?.contains(folder) ?? false
        case .tag:
            return tagIDs?.contains(family.id) ?? false
        case .smartFilter:
            // Resolved to the filter's own destination before matching.
            return false
        }
    }
}
