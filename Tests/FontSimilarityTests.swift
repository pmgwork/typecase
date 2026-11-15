import CoreText
import Foundation

@main struct FontSimilarityTests {
    static func face(_ name: String, weight: Int = 5, style: String = "Regular") -> FontFace {
        FontFace(postScriptName: name, styleName: style, weight: weight, fileURL: nil,
                 isInstalled: true, isManaged: false)
    }

    static func family(_ name: String, faces: [FontFace]? = nil) -> FontFamily {
        FontFamily(id: name, localizedName: name, languages: [], localizedNames: [:], manufacturer: "",
                   source: .system, category: .sansSerif, faces: faces ?? [face(name)])
    }

    static func main() async throws {
        precondition(FontShape.similarityScore(for: 0) == 100)
        precondition(FontShape.similarityScore(for: 1) == 0)
        precondition(FontShape.similarityScore(for: 10) == 0)
        precondition(FontShape.similarityScore(for: .nan) == nil)
        precondition(FontShape.similarityScore(for: -1) == nil)
        precondition(FontShape.similarityScore(for: 0.01)! > FontShape.similarityScore(for: 0.04)!)
        let helvetica = CTFontCreateWithName("Helvetica" as CFString, 64, nil)
        let times = CTFontCreateWithName("Times-Roman" as CFString, 64, nil)
        let a = FontShape.features(of: helvetica, language: .latin)!
        let b = FontShape.features(of: times, language: .latin)!
        precondition(FontShape.distance(a, a) == 0)
        precondition(FontShape.distance(a, b)! > 0)
        precondition(FontShape.distance(a, b) == FontShape.distance(b, a))
        precondition(FontShape.features(of: helvetica, language: .japanese) == nil,
                     "Missing CJK glyphs must not be measured using font fallback")
        let italic = face("Italic", weight: 9, style: "Italic")
        let regular = face("Regular", weight: 5)
        let bold = face("Bold", weight: 9)
        let styles = family("Styles", faces: [italic, regular, bold])
        precondition(styles.similarityFace(matching: bold)?.id == bold.id)
        precondition(styles.similarityFace(matching: italic)?.id == italic.id)

        let families = [family("Alpha"), family("Beta"), family("Gamma"), family("Unavailable")]
        var distances: [String: Float] = ["Alpha": 0, "Beta": 0.04, "Gamma": 0]
        let ranked = SimilarityResults.ranked(families: families, distances: distances, excluding: "Gamma")
        precondition(ranked.map(\.id) == ["Alpha", "Beta"],
                     "The reference is separate; candidates rank by distance and exclude unmeasurable fonts")
        distances["Beta"] = 0.0401
        precondition(SimilarityResults.ranked(families: families, distances: distances, excluding: "Gamma").map(\.id) == ["Alpha"],
                     "Scores below 80 stay excluded before display rounding")
        precondition(ranked.last?.score ?? 0 >= 80, "The 80-point boundary remains included")

        let snapshot = LibraryFilterSnapshot(
            families: families, familyByID: Dictionary(uniqueKeysWithValues: families.map { ($0.id, $0) }),
            favorites: ["Beta"], userTags: [:], taggedFamilyIDs: [:], familySystemScopes: [:],
            familyFolderAncestors: [:], duplicatesByFamily: [:], files: [:], mixedPairs: []
        )
        let anchor = SimilarityAnchor(familyID: "Gamma", postScriptName: nil)
        let matches = SimilarityResults.listMatches(snapshot: snapshot, distances: distances, anchor: anchor)
        precondition(matches.ids == ["Gamma", "Alpha"],
                     "The shared list keeps the reference first and excludes candidates below 80, even favorites")
        let noCandidates = SimilarityResults.listMatches(snapshot: snapshot, distances: [:], anchor: anchor)
        precondition(noCandidates.ids == ["Gamma"] && !noCandidates.sectionIsEmpty,
                     "The reference remains visible when no similar candidate is available")

        let suite = "TypeCase.SimilarityPanelTests.\(UUID().uuidString)"
        let defaults = UserDefaults(suiteName: suite)!
        defer { defaults.removePersistentDomain(forName: suite) }
        let catalog = FontCatalog(defaults: defaults)
        let state = LibraryViewState()
        state.searchText = "unchanged query"
        state.selection = ["Alpha"]
        let request = state.filterRequest(catalog: catalog, favoritesFirst: true, activatedFirst: true)
        let paneAnchor = SimilarityAnchor(familyID: "Styles", postScriptName: bold.postScriptName)
        state.showSimilarFonts(to: paneAnchor)
        precondition(state.hasRightPanel && !state.isComparing)
        precondition(state.filterRequest(catalog: catalog, favoritesFirst: true, activatedFirst: true) == request,
                     "Opening similarity must not restart or replace the central library's filter")
        let candidateBold = face("Candidate-Bold", weight: 9)
        let candidate = family("Candidate", faces: [face("Candidate-Regular"), candidateBold])
        state.compareSimilarFont(candidate, reference: styles, anchor: paneAnchor)
        precondition(state.isComparing && state.similarityAnchor == nil && state.hasRightPanel)
        precondition(state.comparedFonts.map(\.faceID) == [bold.id, candidateBold.id],
                     "Comparison uses the exact faces that were measured")
        precondition(state.selection == ["Alpha"] && state.searchText == "unchanged query")
        state.closeRightPanel()
        precondition(!state.hasRightPanel && state.selection == ["Alpha"])

        // Public, named comparison fixtures: optional provider fonts are
        // skipped on machines that do not have them installed.
        func japanese(_ name: String) -> FontShape.Features? {
            let font = CTFontCreateWithName(name as CFString, 64, nil)
            guard CTFontCopyPostScriptName(font) as String == name else { return nil }
            return FontShape.features(of: font, language: .japanese)
        }
        if let antique = japanese("PAntiqueANpProN-Regular"),
           let sibling = japanese("PAntiqueAN1pProN-Medium"),
           let gothic = japanese("PGothicMB101Pr6N-Regular") {
            let siblingDistance = FontShape.distance(antique, sibling)!
            let gothicDistance = FontShape.distance(antique, gothic)!
            precondition(siblingDistance < gothicDistance,
                         "Shared gothic kanji must not outweigh the antique kana style")
            precondition(FontShape.similarityScore(for: siblingDistance)! >= 80)
            precondition(FontShape.similarityScore(for: gothicDistance)! < 80)
            print("PASS: antique kana sibling ranks above shared-kanji gothic")
            // Kana-only fonts remain comparable without inventing kanji via fallback.
            let kanaOnly = FontShape.Features(samples: Array(repeating: nil, count: 8) + Array(antique.samples.dropFirst(8)), groups: antique.groups)
            precondition(FontShape.distance(antique, kanaOnly) == 0)
            let kanjiOnly = FontShape.Features(samples: Array(antique.samples.prefix(8)) + Array(repeating: nil, count: 16), groups: antique.groups)
            precondition(FontShape.distance(antique, kanjiOnly) == nil,
                         "Shared kanji alone are insufficient to judge Japanese similarity")
        } else {
            print("SKIP: optional Morisawa comparison fixtures not installed")
        }
        // Even with no provider fonts, same-family weight neighbours should
        // beat a serif/sans substitution using system Japanese faces.
        if let normal = japanese("HiraginoSans-W3"), let neighbour = japanese("HiraginoSans-W4"),
           let serif = japanese("YuMin-Medium") {
            precondition(FontShape.distance(normal, neighbour)! < FontShape.distance(normal, serif)!)
        }
        let engine = FontSimilarity()
        let query = SimilarityFaceQuery(familyID: "Helvetica", postScriptName: "Helvetica", fileURL: nil, language: .latin)
        let same = SimilarityFaceQuery(familyID: "Copy", postScriptName: "Helvetica", fileURL: nil, language: .latin)
        let other = SimilarityFaceQuery(familyID: "Times", postScriptName: "Times-Roman", fileURL: nil, language: .latin)
        let missing = SimilarityFaceQuery(familyID: "Missing", postScriptName: "TypeCase-No-Such-Font", fileURL: nil, language: .latin)
        let first = await engine.distances(from: query, to: [same, other, missing])
        precondition(first["Helvetica"] == 0 && first["Copy"] == 0 && first["Times"]! > 0 && first["Missing"] == nil)
        let cached = await engine.distances(from: query, to: [same, other, missing])
        precondition(first == cached)
        print("Font similarity tests passed")
    }
}
