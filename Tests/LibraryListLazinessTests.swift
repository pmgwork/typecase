import AppKit
import SwiftUI

@MainActor private final class RowCounter { var families = 0; var styles = 0 }

@MainActor private struct LibraryListProbe: View {
    let rows: FontLibraryRows
    let counter: RowCounter

    func family(_ family: FontFamily) -> some View {
        counter.families += 1
        return Text(family.name)
    }

    func style(_ family: FontFamily, _ face: FontFace, _ isLast: Bool) -> some View {
        counter.styles += 1
        return Text(face.styleName)
    }

    var body: some View {
        List {
            ForEach(rows.entries) { row in
                FontLibraryRowContent(row: row, familyContent: family, styleContent: style)
                    .frame(height: FontLibraryRowLayout.height(for: row, previewSize: 32, expanded: [], styles: []))
                    .tag(row.id)
            }
        }
    }
}

@main struct LibraryListLazinessTests {
    @MainActor static func main() {
        _ = NSApplication.shared
        let faces = [
            FontFace(postScriptName: "Regular", styleName: "Regular", weight: 5,
                     fileURL: nil, isInstalled: true, isManaged: false),
            FontFace(postScriptName: "Bold", styleName: "Bold", weight: 9,
                     fileURL: nil, isInstalled: true, isManaged: false),
        ]
        let families = (0..<10_000).map { index in
            FontFamily(id: "family-\(index)", localizedName: "Family \(index)", languages: [],
                       localizedNames: [:], manufacturer: "Fixture", source: .system,
                       category: .unclassified, faces: faces)
        }
        let familyRow = FontLibraryRow.family(families[0])
        let ordinary = FontLibraryRowLayout.height(for: familyRow, previewSize: 32, expanded: [], styles: [])!
        let largest = FontLibraryRowLayout.height(for: familyRow, previewSize: 72, expanded: [], styles: [])!
        precondition(largest - ordinary == 60, "Row height follows the specimen size without font-dependent measurement")
        precondition(FontLibraryRowLayout.height(for: familyRow, previewSize: 32,
                                                 expanded: [families[0].id], styles: []) == nil,
                     "Variable axes and pending expansion retain adaptive height")
        let heading = FontLibraryRowLayout.height(for: familyRow, previewSize: 32,
                                                  expanded: [families[0].id], styles: [families[0].id])!
        precondition(heading < ordinary, "Expanded static families show only their heading")
        let style = FontLibraryRow.style(family: families[0], face: faces[0], isLast: false)
        let last = FontLibraryRow.style(family: families[0], face: faces[1], isLast: true)
        precondition(FontLibraryRowLayout.height(for: last, previewSize: 32, expanded: [], styles: [])!
                     - FontLibraryRowLayout.height(for: style, previewSize: 32, expanded: [], styles: [])! == 4,
                     "Last-style padding remains unchanged")
        let state = LibraryViewState()
        let output = LibraryViewState.FilterOutput(revision: 1, families: families,
                                                   ids: families.map(\.id), sectionIsEmpty: false)
        let collapsed = state.rows(for: output, expanded: [], styles: [])
        precondition(collapsed.entries.count == 10_000 && collapsed.ids == output.ids)
        let storage = collapsed.entries.withUnsafeBufferPointer { UInt(bitPattern: $0.baseAddress!) }
        state.selection = [families[10].id]
        let same = state.rows(for: output, expanded: [], styles: [])
        precondition(same.entries.withUnsafeBufferPointer { UInt(bitPattern: $0.baseAddress!) } == storage,
                     "Selection changes must reuse row identities")

        let expanded = state.rows(for: output, expanded: [families[0].id, families[1].id], styles: [families[0].id])
        precondition(expanded.entries.count == 10_002, "Only expanded style-list families add rows")
        precondition(Array(expanded.ids.prefix(4)) == [families[0].id,
            StyleSelectionID.make(familyID: families[0].id, face: faces[0]),
            StyleSelectionID.make(familyID: families[0].id, face: faces[1]), families[1].id])
        precondition(Set(expanded.ids).count == expanded.ids.count, "Styles retain unique selectable identities")
        if case .style(_, _, let isLast) = expanded.entries[2] {
            precondition(isLast, "The last style keeps its separator and inset")
        } else { preconditionFailure("Expected final style row") }

        // Shift-selection follows the native lead row, including when the
        // range grows upward and the IDs sort in a different order.
        let selectionState = LibraryViewState()
        let selectionIDs = [families[2].id, families[10].id, expanded.ids[1]]
        selectionState.selection = Set(selectionIDs)
        selectionState.focusNativeSelection(row: 0, selectedRows: IndexSet(0..<3), rowIDs: selectionIDs)
        precondition(selectionState.focusedSelection == [families[2].id],
                     "The native lead row wins over ID order")
        selectionState.focusNativeSelection(row: 2, selectedRows: IndexSet(0..<3), rowIDs: selectionIDs)
        precondition(selectionState.focusedSelection == [expanded.ids[1]],
                     "The lead can move without changing the selected set")
        precondition(selectionState.inspectorSelection == [families[0].id],
                     "A focused style shows its own family in the inspector")
        selectionState.focusNativeSelection(row: 0, selectedRows: IndexSet(integer: 0), rowIDs: selectionIDs)
        precondition(selectionState.focusedSelection == [expanded.ids[1]],
                     "Stale native selection notifications cannot redirect focus")
        selectionState.selection = [families[10].id]
        precondition(selectionState.focusedSelection == [families[10].id])
        selectionState.selection = []
        precondition(selectionState.focusedSelection.isEmpty, "Clearing selection clears focus")

        let filteredOutput = LibraryViewState.FilterOutput(revision: 2, families: [families[1]],
                                                           ids: [families[1].id], sectionIsEmpty: false)
        let filtered = state.rows(for: filteredOutput, expanded: [], styles: [])
        precondition(filtered.ids == [families[1].id], "Destination/filter changes invalidate cached rows")
        state.reconcileVisibleSelection(with: filtered.ids)
        precondition(state.selection == [families[1].id])

        // No window is shown: discovering 10,002 row identities must not
        // execute every expensive preview builder before anything is visible.
        let counter = RowCounter()
        let host = NSHostingView(rootView: LibraryListProbe(rows: expanded, counter: counter))
        host.frame = NSRect(x: 0, y: 0, width: 800, height: 600)
        host.layoutSubtreeIfNeeded()
        precondition(counter.families < 100 && counter.styles < 100,
                     "List metadata enumeration must keep row contents lazy")
        print("PASS: 10,002 row identities; \(counter.families) family and \(counter.styles) style builders before display")
        print("PASS: expansion, stable selection IDs, cached projection, filter change and selection reconciliation")
    }
}
