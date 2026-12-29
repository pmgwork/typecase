import Foundation

@main
struct SavedTypographyTests {
    @MainActor static func main() async throws {
        let suite = "TypeCase.SavedTypographyTests.\(UUID().uuidString)"
        let defaults = UserDefaults(suiteName: suite)!
        defer { defaults.removePersistentDomain(forName: suite) }
        let catalog = FontCatalog(defaults: defaults)
        let japanese = FontFaceReference(familyID: "japanese", postScriptName: "Japanese-W5")
        let latin = FontFaceReference(familyID: "latin", postScriptName: "Latin-Medium")
        let alternate = FontFaceReference(familyID: "latin", postScriptName: "Latin-Bold")
        let unavailable = FontFaceReference(familyID: "unavailable", postScriptName: "Unavailable-Symbols")
        let references: [MixedScript: FontFaceReference] = [.japanese: japanese, .latin: latin, .symbols: unavailable]
        let original = catalog.addMixedPair(references: references)!
        var changed = references
        changed[.latin] = alternate
        var options = TypesettingOptions()
        options.tracking = 80
        let edited = catalog.updateMixedPair(id: original.id, references: changed, typesetting: options)!
        precondition(edited.id == original.id && edited.selectionID == original.selectionID)
        precondition(catalog.mixedPairs.count == 1 && edited.latin == alternate && edited.options == options)
        precondition(edited.symbols == unavailable, "Keep optional fonts that are temporarily unavailable")
        precondition(catalog.updateMixedPair(id: original.id, references: [.latin: latin], typesetting: nil) == nil)
        precondition(catalog.mixedPairs == [edited], "Invalid edits must leave the original unchanged")
        precondition(catalog.updateMixedPair(id: UUID(), references: references, typesetting: nil) == nil)
        let copy = catalog.addMixedPair(references: changed, typesetting: options)!
        precondition(copy.id != edited.id && copy.references.map(\.reference) == edited.references.map(\.reference))
        precondition(copy.options == edited.options && copy.symbols == unavailable && catalog.mixedPairs.count == 2,
                     "A copy keeps typesetting and unavailable references for Quick Look's warning and fallback")

        let viewState = LibraryViewState()
        viewState.selection = [copy.selectionID, edited.selectionID, "unrelated-family"]
        precondition(viewState.selectedMixedPairs(catalog: catalog) == [edited, copy],
                     "Quick Look resolves selected mixes in catalog order, ignoring family IDs")
        viewState.selection = [copy.selectionID]
        precondition(viewState.selectedMixedPairs(catalog: catalog) == [copy],
                     "Changing selection updates the mix shown by Quick Look")
        viewState.selection = ["pair:" + UUID().uuidString, "unrelated-family"]
        precondition(viewState.selectedMixedPairs(catalog: catalog).isEmpty,
                     "Deleted or unavailable pairs never leave a stale Quick Look selection")

        let tag = catalog.saveFamiliesAsTag(name: "  Poster  ", familyIDs: ["japanese", "latin", "latin"])!
        precondition(tag == "Poster")
        precondition(catalog.userTags == ["japanese": ["Poster"], "latin": ["Poster"]],
                     "Different styles of one family become one tag membership")
        precondition(catalog.saveFamiliesAsTag(name: "poster", familyIDs: ["unavailable"]) == tag,
                     "Existing names are reused case-insensitively")
        precondition(catalog.knownTags == ["Poster"])
        precondition(catalog.userTags["japanese"] == [tag] && catalog.userTags["unavailable"] == [tag],
                     "Adding to a tag preserves its members, including unavailable families")
        let revision = catalog.dataRevision
        precondition(catalog.saveFamiliesAsTag(name: "Poster", familyIDs: ["latin", "latin"]) == tag)
        precondition(catalog.dataRevision == revision, "Repeated saves should not invalidate the library")
        precondition(catalog.saveFamiliesAsTag(name: " ", familyIDs: ["latin"]) == nil)
        precondition(catalog.saveFamiliesAsTag(name: "Empty", familyIDs: []) == nil)
        precondition(!catalog.knownTags.contains("Empty"))
        let loaded = FontCatalog(defaults: defaults)
        precondition(loaded.mixedPairs == [edited, copy], "Pair edits and copies survive restart")
        precondition(loaded.userTags == catalog.userTags && loaded.knownTags == catalog.knownTags)

        // The actual former storage shape, including fields no longer used by tags.
        let legacy: [[String: Any]] = [[
            "id": UUID().uuidString, "name": " poster ",
            "fonts": [
                ["familyID": "legacy", "postScriptName": "Legacy-Bold"],
                ["familyID": "legacy", "postScriptName": "Legacy-Regular"],
                ["familyID": "missing", "postScriptName": "Missing-Regular"]
            ], "sampleText": "見本 Aa 123", "previewSize": 48
        ], [
            "id": UUID().uuidString, "name": "Second", "fonts": [
                ["familyID": "japanese", "postScriptName": "Japanese-W5"],
                ["familyID": "latin", "postScriptName": "Latin-Medium"]
            ], "sampleText": "Sample", "previewSize": 32
        ]]
        let legacyData = try JSONSerialization.data(withJSONObject: legacy)
        defaults.set(legacyData, forKey: "savedComparisons")
        let migrated = FontCatalog(defaults: defaults)
        precondition(migrated.knownTags == ["Poster", "Second"])
        precondition(migrated.userTags["legacy"] == ["Poster"] && migrated.userTags["missing"] == ["Poster"])
        precondition(migrated.userTags["latin"] == ["Poster", "Second"])
        precondition(defaults.data(forKey: "savedComparisons") == legacyData, "Retain the original data for recovery")
        precondition(defaults.bool(forKey: "savedComparisonsMigratedToTags"))
        migrated.deleteTag("Poster")
        let restarted = FontCatalog(defaults: defaults)
        precondition(restarted.knownTags == ["Second"] && restarted.userTags["legacy"] == nil,
                     "Migration must not recreate tags deleted by the user")
        defaults.removeObject(forKey: "savedComparisonsMigratedToTags")
        defaults.set(Data("broken".utf8), forKey: "savedComparisons")
        let corrupt = FontCatalog(defaults: defaults)
        precondition(corrupt.knownTags == ["Second"], "Corrupt legacy data leaves tags untouched")
        precondition(!defaults.bool(forKey: "savedComparisonsMigratedToTags"))

        precondition(corrupt.saveFamiliesAsTag(name: "Display", familyIDs: ["japanese"]) == "Display")
        var filter = SmartFilter(name: "Saved", scope: .tag("Display"), query: "",
                                 category: nil, activation: .all)
        filter.tag = "DISPLAY"
        corrupt.addSmartFilter(filter)
        precondition(corrupt.renameTag("Display", to: "Display") == nil, "Identical rename is a no-op")
        precondition(corrupt.renameTag("Display", to: "display") == "display", "Case-only rename keeps requested spelling")
        precondition(corrupt.renameTag("display", to: "SECOND") == "Second",
                     "Merging into an existing tag preserves canonical casing")
        precondition(corrupt.knownTags == ["Second"])
        precondition(corrupt.userTags["japanese"] == ["Second"] && corrupt.userTags["latin"] == ["Second"])
        let refreshed = FontCatalog(defaults: defaults)
        let renamed = refreshed.smartFilter(withID: filter.id)
        precondition(renamed?.tag == "Second" && renamed?.scopeSelection == .tag("Second"),
                     "Both the saved destination and the additional tag follow a merge after relaunch")
        let records = ["A", "B", "C"].map { name in
            FaceRecord(family: name, localizedNames: [:], manufacturer: "", source: .system,
                       category: .sansSerif, languages: [],
                       face: FontFace(postScriptName: "\(name)-Regular", styleName: "Regular", weight: 5,
                                      fileURL: nil, isInstalled: true, isManaged: false))
        }
        await refreshed.adopt(FontScanSnapshot(roots: [], manifestNames: [:], installedSeeds: [],
                                               installedRecords: records, folderRecords: [], files: [:],
                                               localizedNameCache: [:], folderTrees: []))
        refreshed.setInQuickCollection(true, families: refreshed.families)
        let before = refreshed.dataRevision
        precondition(refreshed.saveQuickCollection(asTag: "New") == "New")
        precondition(refreshed.dataRevision == before + 1 && refreshed.fontCount(for: .tag("New")) == 3,
                     "Saving a collection must publish all memberships in one update")
        let style = StyleSelectionID.make(familyID: "b", face: records[1].face)
        viewState.selection = [style]
        viewState.reconcile(with: refreshed, settings: AppSettings(defaults: defaults))
        precondition(viewState.focusedFace(catalog: refreshed)?.face?.postScriptName == "B-Regular",
                     "A refresh keeps the selected style, even outside the first family")
        print("PASS: pair editing, duplication, comparison tags, deduplication, merging, persistence and one-time legacy migration")
    }
}
