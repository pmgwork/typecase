import Observation
import Foundation

/// Identifies a character-coverage computation: the text to cover and the
/// family list it was computed against.
nonisolated struct PreviewCoverageRequest: Hashable, Sendable {
    let text: String
    let familiesRevision: Int
}

/// The base order. Enabled-first and favorites-first layer on top independently.
nonisolated enum LibrarySortOrder: String, CaseIterable, Identifiable, Sendable {
    case name
    case manufacturer
    case dateAdded

    var id: String { rawValue }

    var title: String {
        switch self {
        case .name: String(localized: "Name")
        case .manufacturer: String(localized: "Manufacturer")
        case .dateAdded: String(localized: "Recently Added")
        }
    }
}

/// A window's library UI state: selection, filters, and preview settings.
///
/// Window state is separate from the shared catalog so a window can browse with
/// its own filters, and so preview changes do not invalidate catalog observers.
@MainActor
@Observable
final class LibraryViewState {
    var selection: Set<FontFamily.ID> = [] {
        didSet {
            validatedRows = nil
            // Programmatic changes have no native lead row yet. Keep the
            // current focus if possible; a single selection is unambiguous.
            if selection.count == 1 {
                focusedSelectionID = selection.first
            } else if let focusedSelectionID, !selection.contains(focusedSelectionID) {
                self.focusedSelectionID = nil
            }
        }
    }
    /// AppKit's lead row, independent of the unordered set of selected IDs.
    private(set) var focusedSelectionID: FontFamily.ID?
    /// The native table has already verified membership against this projection.
    @ObservationIgnored private var validatedRows: [FontFamily.ID]?
    /// Set by the inspector's Browse Glyphs: the font list opens Quick Look
    /// on the selection, growing out of the button.
    var quickLookRequest: QuickLookRequest?
    /// The comparison panel beside the library is open, in the inspector's place.
    var isComparing = false
    /// What the comparison panel shows: the fonts selected when it opened,
    /// then those added or removed in it. It does not follow the selection.
    var comparedFonts: [ComparedFont] = []
    /// Quick Look is reading a font's characters before it opens on the
    /// glyph page; the inspector's button shows it is working.
    var isPreparingQuickLook = false
    var searchText = ""
    var librarySelection: LibrarySelection = .section(.all) {
        didSet {
            // A smart filter brings its own criteria; filters left in the
            // toolbar would narrow it further without showing why.
            if case .smartFilter = librarySelection, librarySelection != oldValue { clearFilters() }
        }
    }
    /// Asks the sidebar to name the current filters as a new smart filter.
    var isSavingSmartFilter = false
    var category: FontCategory?
    var activationFilter: ActivationFilter = .all
    var similarityAnchor: SimilarityAnchor?
    var sortOrder: LibrarySortOrder = .name
    var previewText = "" { didSet { syncListPreviewText() } }
    /// The text the list's rows draw. It follows `previewText` once the list
    /// shows the fonts that can draw it, so the fonts the new text hides keep
    /// the text they drew as they go, and rows and list change together.
    private(set) var listPreviewText = ""
    private(set) var coverageRevision = 0

    private(set) var presentedRequest: LibraryFilterRequest? { didSet { syncListPreviewText() } }
    private(set) var presentedOutput: FilterOutput?
    @ObservationIgnored private var preparationSequence: UInt64 = 0
    @ObservationIgnored private var preparedResults = BoundedCache<LibraryFilterRequest, FilterOutput>(countLimit: 8, costLimit: 50_000)
    @ObservationIgnored private let compute: @Sendable (LibraryFilterSnapshot, LibraryFilterRequest) async throws -> LibraryFilterMatches

    init(compute: @escaping @Sendable (LibraryFilterSnapshot, LibraryFilterRequest) async throws -> LibraryFilterMatches = LibraryFilterSnapshot.compute) {
        self.compute = compute
    }

    /// While true, prepared results wait before they are shown. Building the
    /// native list blocks the main thread, so a panel still sliding open
    /// would drop frames.
    @ObservationIgnored var defersInstall = false

    @ObservationIgnored private var appliedCoverage: AppliedCoverage?
    @ObservationIgnored private var coverageTask: Task<Void, Never>?

    @ObservationIgnored private var coverageResults = BoundedCache<PreviewCoverageRequest, Set<FontFamily.ID>>(countLimit: 8, costLimit: 50_000)

    @ObservationIgnored private var filterRevision: UInt64 = 0
    @ObservationIgnored private var cachedRows: (key: RowKey, output: FontLibraryRows)?

    private struct RowKey: Equatable {
        let revision: UInt64
        let expanded: Set<FontFamily.ID>
        let styles: Set<FontFamily.ID>
    }

    private struct AppliedCoverage {
        let text: String
        let familiesRevision: Int
        let matches: Set<FontFamily.ID>
    }

    typealias FilterOutput = LibraryFilterOutput

    func filterRequest(catalog: FontCatalog, favoritesFirst: Bool, activatedFirst: Bool) -> LibraryFilterRequest {
        LibraryFilterRequest(
            query: searchText.trimmingCharacters(in: .whitespacesAndNewlines),
            selection: librarySelection, category: category, activationFilter: activationFilter,
            sortOrder: sortOrder, favoritesFirst: favoritesFirst, activatedFirst: activatedFirst,
            // The applied coverage, not the text being typed: the list keeps
            // its current fonts until the new text's coverage is known, then
            // changes once.
            catalogRevision: catalog.dataRevision, coverageRevision: coverageRevision,
            coverageText: appliedCoverage?.text ?? ""
        )
    }

    var hasRightPanel: Bool { isComparing || similarityAnchor != nil }

    func showSimilarFonts(to anchor: SimilarityAnchor) {
        isComparing = false
        similarityAnchor = anchor
    }

    func closeRightPanel() {
        isComparing = false
        similarityAnchor = nil
    }

    func compareSimilarFont(_ candidate: FontFamily, reference: FontFamily, anchor: SimilarityAnchor) {
        guard reference.id == anchor.familyID,
              let referenceFace = reference.faces.first(where: { $0.postScriptName == anchor.postScriptName })
                ?? reference.previewFace,
              let candidateFace = candidate.similarityFace(matching: referenceFace) else { return }
        comparedFonts = [
            ComparedFont(familyID: reference.id, faceID: referenceFace.id, choosesStyle: false),
            ComparedFont(familyID: candidate.id, faceID: candidateFace.id, choosesStyle: false)
        ]
        similarityAnchor = nil
        isComparing = true
    }

    func hasPreparedResult(for request: LibraryFilterRequest) -> Bool {
        presentedRequest == request || preparedResults.value(forKey: request) != nil
    }

    func coverageFilter(catalog: FontCatalog) -> Set<FontFamily.ID>? {
        // While the next text's coverage is computed, the last applied one
        // keeps filtering, so fonts do not reappear for a moment.
        guard filtersByCoverage, let appliedCoverage else { return nil }
        return appliedCoverage.matches
    }

    /// Let the sidebar/loading cover update before building the table, without
    /// delaying a ready result by a fixed frame on every navigation.
    /// `install` receives the output about to be shown, with the closure that
    /// shows it.
    func prepare(
        _ request: LibraryFilterRequest,
        snapshot: () -> LibraryFilterSnapshot,
        install: (FilterOutput, () -> Void) -> Void = { $1() }
    ) async {
        guard !Task.isCancelled else { return }
        preparationSequence &+= 1
        let sequence = preparationSequence
        guard presentedRequest != request else { return }
        do {
            await Task.yield()
            try Task.checkCancellation()
            guard sequence == preparationSequence else { return }
            if let cached = preparedResults.value(forKey: request) {
                try await waitWhileInstallDeferred()
                guard sequence == preparationSequence else { return }
                install(cached) {
                    presentedOutput = cached
                    presentedRequest = request
                }
                return
            }
            let input = snapshot()
            let compute = compute
            let worker = Task.detached(priority: .userInitiated) { try await compute(input, request) }
            let matches = try await withTaskCancellationHandler {
                try await worker.value
            } onCancel: {
                worker.cancel()
            }
            try Task.checkCancellation()
            guard sequence == preparationSequence else { return }
            filterRevision &+= 1
            let output = FilterOutput(revision: filterRevision, families: matches.families,
                                      ids: matches.ids, sectionIsEmpty: matches.sectionIsEmpty,
                                      mixedPairs: matches.mixedPairs)
            preparedResults.insert(output, forKey: request, cost: max(1, output.ids.count))
            try await waitWhileInstallDeferred()
            guard sequence == preparationSequence else { return }
            install(output) {
                presentedOutput = output
                presentedRequest = request
            }
        } catch {
            // Filtering has no I/O failure mode; its only thrown error is
            // cancellation. A cancelled request must never publish results.
        }
    }

    private func waitWhileInstallDeferred() async throws {
        while defersInstall {
            try await Task.sleep(for: .milliseconds(16))
        }
    }

    func cancelPreparation() {
        preparationSequence &+= 1
    }

    func rows(for output: FilterOutput, expanded: Set<FontFamily.ID>, styles: Set<FontFamily.ID>) -> FontLibraryRows {
        let key = RowKey(revision: output.revision, expanded: expanded, styles: styles)
        if let cachedRows, cachedRows.key == key { return cachedRows.output }
        let rows = FontLibraryRows(families: output.families, familyIDs: output.ids, expanded: expanded, styles: styles)
        cachedRows = (key, rows)
        return rows
    }

    func clearFilters() {
        searchText = ""
        category = nil
        activationFilter = .all
    }

    /// Whether the toolbar's search or filters narrow the list.
    var hasActiveFilters: Bool {
        !searchText.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
            || category != nil || activationFilter != .all
    }

    /// Whether a smart filter can be made here: every destination that lists
    /// fonts can be narrowed.
    var canSaveSmartFilter: Bool {
        librarySelection != .section(.mixed)
    }

    /// A new smart filter for the form to start from: the shown destination
    /// with the toolbar's search and filters. While a smart filter is shown,
    /// its destination and criteria, with any set in the toolbar replacing
    /// its own.
    func smartFilterDraft(catalog: FontCatalog) -> SmartFilter {
        var scope = librarySelection
        var query = searchText.trimmingCharacters(in: .whitespacesAndNewlines)
        var category = category
        var activation = activationFilter
        var base: SmartFilter?
        if case .smartFilter(let id) = librarySelection, let saved = catalog.smartFilter(withID: id) {
            base = saved
            scope = saved.scopeSelection
            query = query.isEmpty ? saved.query : query
            category = category ?? saved.category
            activation = activation == .all ? saved.activationFilter : activation
        }
        var filter = SmartFilter(name: "", scope: scope, query: query, category: category, activation: activation)
        filter.language = base?.language
        filter.tag = base?.tag
        filter.favoritesOnly = base?.favoritesOnly
        // Fonts In names where the fonts come from; a tag and favorites are
        // criteria of their own. Started from one, the filter takes it as
        // its criterion and looks through every font.
        switch filter.scopeSelection {
        case .tag(let tag):
            filter.tag = tag
            filter.scopeSelection = .section(.all)
        case .section(.favorites):
            filter.favoritesOnly = true
            filter.scopeSelection = .section(.all)
        default:
            break
        }
        filter.name = filter.suggestedName
        return filter
    }

    /// Saves the smart filter and shows it.
    @discardableResult
    func saveSmartFilter(_ filter: SmartFilter, catalog: FontCatalog) -> SmartFilter {
        let saved = catalog.addSmartFilter(filter)
        librarySelection = .smartFilter(saved.id)
        return saved
    }

    /// Keep the inspector in sync with the rows currently shown in the list.
    func reconcileVisibleSelection(with ids: [FontFamily.ID]) {
        guard validatedRows != ids else { return }
        let retained = selection.intersection(ids)
        if retained != selection {
            selection = retained.isEmpty ? ids.first.map { [$0] } ?? [] : retained
        } else if selection.isEmpty, let first = ids.first {
            selection = [first]
        }
        if focusedSelectionID == nil, selection.count > 1 {
            focusedSelectionID = ids.last(where: selection.contains)
        }
    }

    // MARK: - Character coverage

    /// The state changes that require a new coverage computation.
    func coverageRequest(catalog: FontCatalog) -> PreviewCoverageRequest {
        PreviewCoverageRequest(
            text: previewCoverageText,
            familiesRevision: catalog.familiesRevision
        )
    }

    /// Recomputes which fonts can display the preview text. Called by the
    /// library view whenever `coverageRequest(catalog:)` changes. Non-empty
    /// preview text always filters the list.
    func updateCoverage(catalog: FontCatalog) {
        let request = coverageRequest(catalog: catalog)
        guard !request.text.isEmpty else {
            coverageTask?.cancel()
            coverageTask = nil
            if appliedCoverage != nil {
                appliedCoverage = nil
                coverageRevision += 1
            }
            return
        }

        coverageTask?.cancel()
        if appliedCoverage?.text == request.text,
           appliedCoverage?.familiesRevision == request.familiesRevision {
            return
        }

        if let matches = coverageResults.value(forKey: request) {
            appliedCoverage = AppliedCoverage(text: request.text, familiesRevision: request.familiesRevision, matches: matches)
            coverageRevision += 1
            return
        }
        coverageTask = Task { [weak self] in
            do { try await Task.sleep(for: .milliseconds(150)) } catch { return }
            guard let self, !Task.isCancelled,
                  self.coverageRequest(catalog: catalog) == request else { return }
            let queries = catalog.families.compactMap { family -> CoverageFaceQuery? in
                guard let face = family.previewFace else { return nil }
                return CoverageFaceQuery(familyID: family.id, postScriptName: face.postScriptName, fileURL: face.fileURL)
            }
            let matches = await catalog.coverageMatches(
                families: queries, scalars: CoverageText.requiredScalars(in: request.text)
            )
            guard !Task.isCancelled, self.coverageRequest(catalog: catalog) == request else { return }
            self.coverageResults.insert(matches, forKey: request, cost: max(1, matches.count))
            self.appliedCoverage = AppliedCoverage(
                text: request.text, familiesRevision: request.familiesRevision, matches: matches
            )
            self.coverageRevision += 1
        }
    }

    func cancelCoverage() {
        coverageTask?.cancel()
        coverageTask = nil
    }

    /// Whether `previewText` restricts results to fonts covering its characters.
    var filtersByCoverage = true

    private func syncListPreviewText() {
        guard !filtersByCoverage || (presentedRequest.map({ $0.coverageText == previewCoverageText }) ?? true),
              listPreviewText != previewText else { return }
        listPreviewText = previewText
    }

    private var previewCoverageText: String {
        let scalars = CoverageText.requiredScalars(in: previewText.trimmingCharacters(in: .whitespacesAndNewlines))
        return String(String.UnicodeScalarView(scalars.sorted { $0.value < $1.value }))
    }

    /// Keeps the selection valid after the catalog changes and selects the first
    /// font when nothing is selected, matching the behavior of a fresh library.
    func reconcile(with catalog: FontCatalog, settings: AppSettings) {
        // Before the first scan finishes there is nothing to reconcile against;
        // a restored selection must survive until the families arrive.
        reconcileDestination(with: catalog, settings: settings)
        guard !catalog.familyIDs.isEmpty else { return }
        // A saved pair is selected from its own section, so its id stays valid
        // alongside the family ids.
        let pairs = Set(catalog.mixedPairs.map(\.selectionID))
        let retained = Set(selection.compactMap { id -> String? in
            if catalog.familyIDs.contains(id) || pairs.contains(id) { return id }
            guard let style = StyleSelectionID.parse(id),
                  let family = catalog.familyByID[style.familyID] else { return nil }
            return family.faces.contains { $0.postScriptName == style.postScriptName } ? id : family.id
        })
        if selection != retained { selection = retained }
        if selection.isEmpty, let first = catalog.families.first?.id {
            selection = [first]
        }
    }

    /// A completed scan may remove the last font of the selected service.
    /// Keep restored navigation during loading, then select a visible fallback.
    func reconcileDestination(with catalog: FontCatalog, settings: AppSettings) {
        guard catalog.hasCompletedInitialScan, !catalog.isLoading else { return }
        let missingProvider: Bool
        if case .section(let section) = librarySelection, let provider = section.provider {
            missingProvider = !catalog.availableProviders.contains(where: { $0.id == provider.id })
        } else {
            missingProvider = false
        }
        let missingTag: Bool
        switch librarySelection {
        case .tag(let tag): missingTag = !catalog.hasTag(tag)
        case .smartFilter(let id): missingTag = catalog.smartFilter(withID: id) == nil
        default: missingTag = false
        }
        guard missingProvider || missingTag else { return }
        if let fallback = settings.visibleSidebarSections.first(where: { section in
            guard let provider = section.provider else { return true }
            return catalog.availableProviders.contains(where: { $0.id == provider.id })
        }) {
            librarySelection = .section(fallback)
        } else if let folder = catalog.folders.first {
            librarySelection = .folder(folder)
        } else {
            librarySelection = .section(.all)
        }
    }

    /// Applies the startup preferences once, before the first reconcile.
    func restoreStartupState(from settings: AppSettings) {
        if !settings.lastSelection.isEmpty {
            selection = Set(settings.lastSelection)
        }
        if let pending = settings.consumePendingLocation() {
            librarySelection = pending
        } else if let location = settings.lastLibrarySelection {
            librarySelection = location
        }
        // A hidden destination has no sidebar row to select.
        if !settings.isSidebarItemVisible(librarySelection),
           let fallback = settings.visibleSidebarSections.first {
            librarySelection = .section(fallback)
        }
    }

    /// The families the selection touches, whether by a family row or by one
    /// of its style rows, in library order.
    func selectedFamilies(catalog: FontCatalog) -> [FontFamily] {
        let ids = StyleSelectionID.familyIDs(in: selection)
        return catalog.families.filter { ids.contains($0.id) }
    }

    /// Saved mixes keep their catalog order, independent of Set iteration.
    func selectedMixedPairs(catalog: FontCatalog) -> [FontPair] {
        catalog.mixedPairs.filter { selection.contains($0.selectionID) }
    }

    /// What the comparison draws: a selected family in its preview style and
    /// each selected style row in its own face, in library order.
    func selectedComparisonFaces(catalog: FontCatalog) -> [(family: FontFamily, face: FontFace?)] {
        catalog.families.flatMap { family -> [(family: FontFamily, face: FontFace?)] in
            var entries: [(family: FontFamily, face: FontFace?)] = []
            if selection.contains(family.id) { entries.append((family, nil)) }
            for face in family.faces where selection.contains(StyleSelectionID.make(familyID: family.id, face: face)) {
                entries.append((family, face))
            }
            return entries
        }
    }

    /// Adds dropped rows in order without changing the library selection.
    /// A family and its individual styles are separate comparison entries.
    @discardableResult
    func addComparisonFonts(_ selectionIDs: [String], families: [FontFamily.ID: FontFamily]) -> Bool {
        var added = false
        for id in selectionIDs {
            let familyID: FontFamily.ID
            let faceID: FontFace.ID?
            let choosesStyle: Bool
            if let style = StyleSelectionID.parse(id) {
                guard let family = families[style.familyID],
                      let face = family.faces.first(where: {
                          StyleSelectionID.make(familyID: family.id, face: $0) == id
                      }) else { continue }
                familyID = family.id
                faceID = face.id
                choosesStyle = false
            } else {
                guard let family = families[id], family.previewFace != nil else { continue }
                familyID = family.id
                faceID = nil
                choosesStyle = true
            }
            guard !comparedFonts.contains(where: {
                $0.familyID == familyID && $0.choosesStyle == choosesStyle
                    && (choosesStyle || $0.faceID == faceID)
            }) else { continue }
            comparedFonts.append(ComparedFont(familyID: familyID, faceID: faceID, choosesStyle: choosesStyle))
            added = true
        }
        return added
    }

    /// Opens the comparison panel on the fonts selected now.
    func startComparison(catalog: FontCatalog) {
        similarityAnchor = nil
        comparedFonts = selectedComparisonFaces(catalog: catalog).map {
            ComparedFont(familyID: $0.family.id, faceID: $0.face?.id, choosesStyle: $0.face == nil)
        }
        isComparing = true
    }

    /// The font of the row selected last: a family in its preview style, or a
    /// style row in its own face.
    func focusedFace(catalog: FontCatalog) -> (family: FontFamily, face: FontFace?)? {
        guard let id = focusedSelectionID else { return nil }
        if let style = StyleSelectionID.parse(id) {
            guard let family = catalog.familyByID[style.familyID] else { return nil }
            return (family, family.faces.first { StyleSelectionID.make(familyID: family.id, face: $0) == id })
        }
        return catalog.familyByID[id].map { ($0, nil) }
    }

    /// The row selected last, which the inspector and Quick Look describe;
    /// the comparison panel is where several are seen together.
    var focusedSelection: Set<String> {
        focusedSelectionID.map { [$0] } ?? []
    }

    /// The selection the inspector describes: the row selected last, where a
    /// style row stands for its family, so selecting one style still shows
    /// the family's details.
    var inspectorSelection: Set<String> {
        guard let id = focusedSelectionID else { return [] }
        return [StyleSelectionID.parse(id)?.familyID ?? id]
    }

    /// Read the native lead row only when its selection and row projection
    /// match SwiftUI's current selection. Delayed notifications from an old
    /// dataset must not redirect the inspector or Quick Look.
    func focusNativeSelection(row: Int, selectedRows: IndexSet, rowIDs: [FontFamily.ID]) {
        guard rowIDs.indices.contains(row), selectedRows.contains(row),
              selectedRows.count == selection.count,
              selectedRows.allSatisfy({ rowIDs.indices.contains($0) && selection.contains(rowIDs[$0]) }) else { return }
        validatedRows = rowIDs
        if focusedSelectionID != rowIDs[row] { focusedSelectionID = rowIDs[row] }
    }
}

/// One font in the comparison panel. A family row can have its style
/// chosen in the panel; a style row stays that style.
struct ComparedFont: Identifiable, Hashable {
    let id = UUID()
    let familyID: FontFamily.ID
    var faceID: FontFace.ID?
    let choosesStyle: Bool
}

/// The list selection value of an expanded style row. Family ids are folded
/// family names and pair ids start with `pair:`, so the `face:` prefix keeps
/// the three kinds of rows apart; a unit separator divides the family id from
/// the face's PostScript name.
nonisolated enum StyleSelectionID {
    private static let prefix = "face:"
    private static let separator: Character = "\u{1F}"

    static func make(familyID: FontFamily.ID, face: FontFace) -> String {
        "\(prefix)\(familyID)\(separator)\(face.postScriptName)"
    }

    static func parse(_ value: String) -> (familyID: FontFamily.ID, postScriptName: String)? {
        guard value.hasPrefix(prefix) else { return nil }
        let body = value.dropFirst(prefix.count)
        guard let split = body.firstIndex(of: separator) else { return nil }
        return (String(body[..<split]), String(body[body.index(after: split)...]))
    }

    /// The family ids a selection names directly or through its style rows.
    static func familyIDs(in selection: Set<String>) -> Set<FontFamily.ID> {
        Set(selection.map { parse($0)?.familyID ?? $0 })
    }
}

/// A request to open Quick Look from the inspector. A new value for each.
struct QuickLookRequest: Equatable {
    let id = UUID()
    /// Opens on the glyph page rather than the specimen; a selection of
    /// several fonts always opens on their comparison.
    var glyphs = false
    /// The button it came from, in its window's SwiftUI global space (from
    /// the top left of the content view).
    let origin: CGRect
}
