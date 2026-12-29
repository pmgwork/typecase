import AppKit
import SwiftUI

@MainActor private final class RowCounter: LibraryTableOwner {
    weak var table: NSTableView?
    var families = 0
    var styles = 0
}

@MainActor private struct LibraryListProbe: View {
    let rows: FontLibraryRows
    let counter: RowCounter
    let state: LibraryViewState
    let metrics: LibraryRowMetrics

    func family(_ family: FontFamily) -> some View {
        counter.families += 1
        return Text(family.name)
    }

    func style(_ family: FontFamily, _ face: FontFace, _ isLast: Bool) -> some View {
        counter.styles += 1
        return Text(face.styleName)
    }

    var body: some View {
        LibraryTableView(
            rowIDs: rows.ids, datasetID: "library",
            selection: Binding(get: { state.selection }, set: { state.selection = $0 }),
            viewState: state, rowMotion: counter, topInset: 0, bottomInset: 0,
            appearance: nil, hidesSelectionHighlight: false, isEmphasized: true, footerNote: nil,
            metrics: metrics, fixedHeight: { metrics.height(for: rows.entries[$0]) },
            topRowInset: { _ in 0 }, bottomRowInset: { _ in 0 }, showsBottomSeparator: { _ in true },
            makeRowView: { index in
                FontLibraryRowContent(row: rows.entries[index], familyContent: family, styleContent: style)
            },
            makeContextMenu: { _ in EmptyView() }
        )
    }
}

@main struct LibraryListLazinessTests {
    @MainActor static func main() {
        let app = NSApplication.shared
        precondition(app.setActivationPolicy(.prohibited) || app.activationPolicy() == .prohibited)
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

        var layout = LibraryTableLayout()
        let metrics = LibraryRowMetrics(previewSize: 32)
        _ = layout.update(ids: collapsed.ids, rowsChanged: true, metrics: metrics) {
            metrics.height(for: collapsed.entries[$0])
        }
        let unchanged = layout.update(ids: same.ids, rowsChanged: false, metrics: metrics) { _ in
            preconditionFailure("Selecting a row must not measure the entire library")
        }
        precondition(unchanged.isEmpty && layout.indexes(for: state.selection) == IndexSet(integer: 10))
        let pending = LibraryRowMetrics(previewSize: 32, expanded: [families[0].id])
        let changed = layout.update(ids: same.ids, rowsChanged: false, metrics: pending) {
            pending.height(for: same.entries[$0])
        }
        precondition(changed == IndexSet(integer: 0) && layout.heights[0] == nil,
                     "Expanding axes changes height even when IDs stay the same")

        let expanded = state.rows(for: output, expanded: [families[0].id, families[1].id], styles: [families[0].id])
        precondition(expanded.entries.count == 10_002, "Only expanded style-list families add rows")
        precondition(Array(expanded.ids.prefix(4)) == [families[0].id,
            StyleSelectionID.make(familyID: families[0].id, face: faces[0]),
            StyleSelectionID.make(familyID: families[0].id, face: faces[1]), families[1].id])
        precondition(Set(expanded.ids).count == expanded.ids.count, "Styles retain unique selectable identities")
        let showingStyles = LibraryRowMetrics(previewSize: 32, expanded: [families[0].id, families[1].id],
                                              styles: [families[0].id])
        _ = layout.update(ids: expanded.ids, rowsChanged: true, metrics: showingStyles) {
            showingStyles.height(for: expanded.entries[$0])
        }
        precondition(layout.indexes(for: [expanded.ids[1], families[10].id, "missing"]) == IndexSet([1, 12]),
                     "Inserting styles moves selected families and drops absent IDs")
        let larger = LibraryRowMetrics(previewSize: 72, expanded: showingStyles.expanded, styles: showingStyles.styles)
        let resized = layout.update(ids: expanded.ids, rowsChanged: false, metrics: larger) {
            larger.height(for: expanded.entries[$0])
        }
        precondition(resized.count == 10_000 && !resized.contains(0) && !resized.contains(3),
                     "Resizing skips the heading and the dynamically measured row")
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
        selectionState.reconcileVisibleSelection(with: Array(selectionIDs.prefix(2)))
        precondition(selectionState.selection == Set(selectionIDs.prefix(2))
                     && selectionState.inspectorSelection == [selectionIDs[1]],
                     "Filtering the lead row keeps the inspector on a remaining selected row")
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
        state.selection = Set(expanded.ids[1...2])
        let host = NSHostingView(rootView: LibraryListProbe(rows: expanded, counter: counter,
                                                           state: state, metrics: showingStyles))
        host.sizingOptions = []
        host.frame = NSRect(x: 0, y: 0, width: 800, height: 600)
        host.layoutSubtreeIfNeeded()
        guard let table = counter.table else { preconditionFailure("The native table was not created") }
        precondition(table.numberOfRows == expanded.ids.count && table.window == nil)
        let deadline = ContinuousClock.now + .seconds(1)
        while state.focusedSelectionID == nil && ContinuousClock.now < deadline {
            RunLoop.main.run(until: Date(timeIntervalSinceNow: 0.005))
        }
        precondition(table.selectedRowIndexes == IndexSet(1...2) && table.selectedRow >= 0)
        precondition(state.focusedSelectionID == expanded.ids[table.selectedRow],
                     "Restored multiple selection must populate the inspector from AppKit's lead row")
        for index in [0, 1, 9_999] {
            let cell = table.view(atColumn: 0, row: index, makeIfNecessary: true)!
            cell.frame = table.rect(ofRow: index)
            cell.layoutSubtreeIfNeeded()
        }
        precondition((1..<100).contains(counter.families) && (1..<100).contains(counter.styles),
                     "Requesting a few native cells must not build previews for the entire list")
        print("PASS: 10,002 row identities; \(counter.families) family and \(counter.styles) style builders before display")
        print("PASS: expansion, stable selection IDs, cached projection, filter change and selection reconciliation")
    }
}
