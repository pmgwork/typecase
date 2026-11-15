import AppKit
import CoreTransferable
import UniformTypeIdentifiers

@main
struct FontFamilyDropTests {
    @MainActor static func main() async {
        // Use the production drag source's text + Transferable combination.
        let first = NSItemProvider(object: "First Font" as NSString)
        first.register(FontFamilyDrag(familyIDs: ["first"], selectionIDs: ["first-style"]))
        let second = NSItemProvider(object: "Second Font" as NSString)
        second.register(FontFamilyDrag(familyIDs: ["second", "third"]))
        let textOnly = NSItemProvider(object: "Not a font drag" as NSString)
        let malformed = NSItemProvider()
        malformed.registerDataRepresentation(forTypeIdentifier: UTType.typeCaseFontFamily.identifier,
                                             visibility: .all) { completion in
            completion(Data("invalid JSON".utf8), nil)
            return nil
        }
        let delayed = NSItemProvider()
        let payload = try! JSONEncoder().encode(FontFamilyDrag(familyIDs: ["delayed"]))
        delayed.registerDataRepresentation(forTypeIdentifier: UTType.typeCaseFontFamily.identifier,
                                           visibility: .all) { completion in
            DispatchQueue.global().asyncAfter(deadline: .now() + 0.1) {
                completion(payload, nil)
            }
            return nil
        }
        let loaded = await FontFamilyDrop.load([delayed, first, textOnly, malformed, second])
        precondition(loaded.map(\.familyIDs) == [["delayed"], ["first"], ["second", "third"]],
                     "Wait for every row, preserve order, and ignore unrelated or malformed items")
        precondition(loaded[1].selectionIDs == ["first-style"], "Exact style IDs survive the real drag provider")

        let regular = FontFace(postScriptName: "Fixture-Regular", styleName: "Regular", weight: 5,
                               fileURL: nil, isInstalled: true, isManaged: false)
        let bold = FontFace(postScriptName: "Fixture-Bold", styleName: "Bold", weight: 9,
                            fileURL: nil, isInstalled: true, isManaged: false)
        let family = FontFamily(id: "fixture", localizedName: "Fixture", languages: [], localizedNames: [:],
                                manufacturer: "Fixture", source: .system, category: .unclassified,
                                faces: [regular, bold])
        let state = LibraryViewState()
        state.selection = ["source-selection"]
        let boldID = StyleSelectionID.make(familyID: family.id, face: bold)
        let regularID = StyleSelectionID.make(familyID: family.id, face: regular)
        let families = [family.id: family]
        precondition(state.addComparisonFonts([boldID, family.id, regularID, boldID, "missing"], families: families))
        precondition(state.comparedFonts.map(\.faceID) == [bold.id, nil, regular.id],
                     "Drop order and exact style survive; duplicates and missing fonts are skipped")
        precondition(state.comparedFonts.map(\.choosesStyle) == [false, true, false])
        precondition(state.selection == ["source-selection"], "Adding copies does not alter the library selection")
        state.comparedFonts[1].faceID = bold.id
        precondition(!state.addComparisonFonts([family.id, boldID], families: families),
                     "Changing a family's displayed style must not defeat duplicate detection")

        let empty = await FontFamilyDrop.load([])
        precondition(empty.isEmpty)
        let unrelated = await FontFamilyDrop.load([textOnly, malformed])
        precondition(unrelated.isEmpty)
        print("PASS: real text + Transferable providers, multiple selection, delayed completion, invalid and unrelated data")
    }
}
