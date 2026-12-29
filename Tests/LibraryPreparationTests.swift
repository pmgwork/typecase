import Foundation

private actor PreparationProbe {
    var calls = 0
    private var started: Set<String> = []
    private var waiters: [String: [CheckedContinuation<Void, Never>]] = [:]

    func begin(_ query: String) {
        calls += 1
        started.insert(query)
        for waiter in waiters.removeValue(forKey: query) ?? [] { waiter.resume() }
    }

    func waitFor(_ query: String) async {
        if started.contains(query) { return }
        await withCheckedContinuation { waiters[query, default: []].append($0) }
    }
}

@main struct LibraryPreparationTests {
    nonisolated static func request(_ query: String = "", selection: LibrarySelection = .section(.all),
                                    sort: LibrarySortOrder = .name, favoritesFirst: Bool = false,
                                    activatedFirst: Bool = false, revision: Int = 0,
                                    category: FontCategory? = nil, activation: ActivationFilter = .all) -> LibraryFilterRequest {
        LibraryFilterRequest(query: query, selection: selection, category: category, activationFilter: activation,
                             sortOrder: sort, favoritesFirst: favoritesFirst, activatedFirst: activatedFirst,
                             catalogRevision: revision, coverageRevision: 0, coverageText: "")
    }

    nonisolated static func fixture() -> LibraryFilterSnapshot {
        let root = URL(fileURLWithPath: "/fixtures/fonts", isDirectory: true)
        func family(_ name: String, source: FontSource, enabled: Bool, maker: String) -> FontFamily {
            FontFamily(id: name, localizedName: name, languages: name == "Delta" ? [.japanese] : [],
                       localizedNames: [:], manufacturer: maker,
                       source: source, category: .sansSerif, faces: [
                        FontFace(postScriptName: name, styleName: "Regular", weight: 5,
                                 fileURL: root.appendingPathComponent(name + ".ttf"),
                                 isInstalled: enabled, isManaged: source == .local)
                       ])
        }
        let families = [family("Alpha", source: .system, enabled: true, maker: "Z Maker"),
                        family("Beta", source: .local, enabled: false, maker: "A Maker"),
                        family("Delta", source: .provider(FontProviderRegistry.adobe), enabled: true, maker: "M Maker"),
                        family("Gamma", source: .local, enabled: false, maker: "B Maker")]
        let pairs = [FontPair(japanese: FontFaceReference(familyID: "Beta", postScriptName: "Beta"),
                              latin: FontFaceReference(familyID: "Alpha", postScriptName: "Alpha")),
                     FontPair(japanese: FontFaceReference(familyID: "Gamma", postScriptName: "Gamma"),
                              latin: FontFaceReference(familyID: "Delta", postScriptName: "Delta"))]
        return LibraryFilterSnapshot(
            families: families, familyByID: Dictionary(uniqueKeysWithValues: families.map { ($0.id, $0) }),
            favorites: ["Beta"], userTags: ["Gamma": ["Work"]], taggedFamilyIDs: ["work": ["Gamma"]],
            familySystemScopes: ["Alpha": [.system]], familyFolderAncestors: ["Beta": [root], "Gamma": [root]],
            duplicatesByFamily: ["Delta": [FontDuplicate(postScriptName: "Delta", styleName: "Regular", copies: [])]],
            files: [root.appendingPathComponent("Beta.ttf"): CachedFontFile(
                stamp: FontFileStamp(modification: 3, creation: 0, size: 1), descriptorNames: ["Beta"], records: [])],
            mixedPairs: pairs
        )
    }

    nonisolated static func testFiltering() throws {
        func require(_ condition: @autoclosure () throws -> Bool, _ message: String = "") throws {
            let result = try condition()
            precondition(result, message)
        }
        let input = fixture()
        func ids(_ query: LibraryFilterRequest) throws -> [String] { try input.filter(query).ids }
        try require(ids(request()) == ["Alpha", "Beta", "Delta", "Gamma"])
        try require(ids(request(selection: .section(.favorites))) == ["Beta"])
        try require(ids(request(selection: .section(.local))) == ["Beta", "Gamma"])
        try require(ids(request(selection: .section(.system))) == ["Alpha"])
        try require(ids(request(selection: .section(.provider(FontProviderRegistry.adobe)))) == ["Delta"])
        try require(ids(request(selection: .section(.duplicates))) == ["Delta"])
        try require(ids(request(selection: .systemScope(.system))) == ["Alpha"])
        try require(ids(request(selection: .folder(URL(fileURLWithPath: "/fixtures/fonts", isDirectory: true)))) == ["Beta", "Gamma"])
        try require(ids(request(selection: .tag("Work"))) == ["Gamma"])
        try require(ids(request("work")) == ["Gamma"], "Search still includes user tags")
        try require(ids(request(activation: .enabled)) == ["Alpha", "Delta"])
        try require(ids(request(category: .serif)).isEmpty)
        try require(!input.filter(request("missing")).sectionIsEmpty, "No search matches is distinct from an empty destination")
        try require(input.filter(request(selection: .tag("absent"))).sectionIsEmpty)
        try require(ids(request(sort: .manufacturer)) == ["Beta", "Gamma", "Delta", "Alpha"])
        try require(ids(request(sort: .dateAdded)).first == "Beta")
        try require(ids(request(favoritesFirst: true, activatedFirst: true)) == ["Beta", "Alpha", "Delta", "Gamma"])
        var covered = input
        covered.coverageMatches = ["Alpha", "Gamma"]
        try require(covered.filter(request()).ids == ["Alpha", "Gamma"])
        let mixed = try input.filter(request("Gamma", selection: .section(.mixed)))
        precondition(mixed.mixedPairs == [input.mixedPairs[1]] && mixed.ids == [input.mixedPairs[1].selectionID])

        // The Quick Collection lists the gathered families.
        var gathered = input
        gathered.quickCollection = ["Delta", "Beta", "Missing"]
        try require(gathered.filter(request(selection: .section(.quickCollection))).ids == ["Beta", "Delta"])
        try require(input.filter(request(selection: .section(.quickCollection))).sectionIsEmpty)

        // A smart filter narrows its own destination with its saved criteria;
        // the toolbar's filters apply on top, and a deleted one shows nothing.
        let local = SmartFilter(name: "Local", scope: .section(.local), query: "",
                                category: nil, activation: .all)
        let enabled = SmartFilter(name: "Enabled", scope: .section(.all), query: "",
                                  category: .sansSerif, activation: .enabled)
        let tagged = SmartFilter(name: "Work", scope: .tag("Work"), query: "gam",
                                 category: nil, activation: .disabled)
        let serif = SmartFilter(name: "Serif", scope: .section(.all), query: "",
                                category: .serif, activation: .all)
        var saved = input
        var latin = SmartFilter(name: "Latin / Other", scope: .section(.all), query: "",
                                category: nil, activation: .all)
        latin.language = .latin
        saved.smartFilters = Dictionary(uniqueKeysWithValues: [local, enabled, tagged, serif, latin].map { ($0.id, $0) })
        func smart(_ filter: SmartFilter, _ query: String = "") throws -> [String] {
            try saved.filter(request(query, selection: .smartFilter(filter.id))).ids
        }
        try require(smart(local) == ["Beta", "Gamma"])
        try require(smart(local, "Gam") == ["Gamma"])
        try require(smart(enabled) == ["Alpha", "Delta"])
        try require(smart(tagged) == ["Gamma"])
        try require(smart(latin) == ["Alpha", "Beta", "Gamma"])
        try require(saved.filter(request(selection: .smartFilter(serif.id))).sectionIsEmpty,
                    "Fonts the saved criteria exclude do not count toward the destination")
        try require(saved.filter(request(selection: .smartFilter(UUID()))).sectionIsEmpty)

        // A smart filter's destination survives storage, folders included.
        let folder = LibrarySelection.folder(URL(fileURLWithPath: "/fixtures/fonts", isDirectory: true))
        for selection in [LibrarySelection.section(.favorites), .systemScope(.user), folder, .tag("A:B")] {
            try require(selection.storageKey.flatMap(LibrarySelection.init(storageKey:)) == selection)
        }
        try require(LibrarySelection.section(.mixed).storageKey == nil)
        let decoded = try JSONDecoder().decode([SmartFilter].self, from: JSONEncoder().encode([tagged]))
        try require(decoded == [tagged] && decoded[0].scopeSelection == .tag("Work"))
    }

    @MainActor static func testPreparation() async {
        let input = fixture()
        let probe = PreparationProbe()
        let state = LibraryViewState { snapshot, query in
            checkBackgroundThread()
            let matches = try snapshot.filter(query)
            await probe.begin(query.query)
            if query.query == "Alpha" {
                // Model a late result from work that cannot stop immediately.
                // Its cancellation-independent delay forces out-of-order completion.
                await Task.detached { try? await Task.sleep(for: .milliseconds(180)) }.value
            }
            return matches
        }
        let old = request("Alpha")
        state.searchText = "Alpha"
        let first = Task { await state.prepare(old) { input } }
        await probe.waitFor("Alpha")
        precondition(state.presentedOutput == nil)
        state.librarySelection = .section(.favorites)
        state.searchText = "Beta"
        let latest = request("Beta", selection: .section(.favorites))
        precondition(state.librarySelection == .section(.favorites), "Sidebar selection changes while older work is running")
        first.cancel()
        await state.prepare(latest) { input }
        precondition(state.presentedRequest == latest && state.presentedOutput?.ids == ["Beta"])
        await first.value
        precondition(state.presentedRequest == latest && state.presentedOutput?.ids == ["Beta"], "Late results must never replace the last click")
        let cachedRevision = state.presentedOutput!.revision
        state.librarySelection = .section(.all)
        state.searchText = "Gamma"
        await state.prepare(request("Gamma")) { input }
        let before = await probe.calls
        precondition(state.hasPreparedResult(for: latest))
        state.librarySelection = .section(.favorites)
        state.searchText = "Beta"
        await state.prepare(latest) { preconditionFailure("Cached navigation must not capture or recompute a catalog snapshot") }
        let after = await probe.calls
        precondition(before == after && state.presentedOutput?.revision == cachedRevision)
        await state.prepare(request("Beta", selection: .section(.favorites), revision: 1)) { input }
        let changed = await probe.calls
        precondition(changed == after + 1, "Catalog edits must invalidate cached results")
        let pending = Task { await state.prepare(request("Alpha")) { input } }
        pending.cancel()
        await pending.value
        precondition(state.presentedOutput?.ids == ["Beta"], "Cancellation before the paint turn leaves the presentation intact")

        // A cancelled SwiftUI task can begin late. It must not invalidate an
        // already-running newer preparation merely by entering the method.
        let gate = PreparationProbe()
        let guarded = LibraryViewState { snapshot, query in
            await gate.begin("new-started")
            await gate.waitFor("release-new")
            return try snapshot.filter(query)
        }
        let newer = Task { await guarded.prepare(request("Beta")) { input } }
        await gate.waitFor("new-started")
        let obsolete = Task {
            await gate.waitFor("release-old")
            await guarded.prepare(request("Alpha")) { input }
        }
        obsolete.cancel()
        await gate.begin("release-old")
        await obsolete.value
        await gate.begin("release-new")
        await newer.value
        precondition(guarded.presentedOutput?.ids == ["Beta"], "An obsolete cancelled task cannot invalidate newer work")

        // A panel still sliding open holds its results back, then shows them
        // once it stops.
        let sliding = LibraryViewState { snapshot, query in try snapshot.filter(query) }
        sliding.defersInstall = true
        let held = Task { await sliding.prepare(request("Beta")) { input } }
        try? await Task.sleep(for: .milliseconds(150))
        precondition(sliding.presentedOutput == nil, "Results must wait while the panel is moving")
        sliding.defersInstall = false
        await held.value
        precondition(sliding.presentedOutput?.ids == ["Beta"], "Held results must be shown once the panel stops")
    }

    nonisolated static func checkBackgroundThread() { precondition(!Thread.isMainThread, "List computation must run away from the UI thread") }

    @MainActor static func main() async throws {
        try testFiltering()
        await testPreparation()
        print("PASS: background filtering, every destination, sorting, coverage and mixed-pair search")
        print("PASS: responsive selection, cancellation, late-result rejection, cached navigation and revision invalidation")
    }
}
