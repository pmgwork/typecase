import AppKit
import SwiftUI
import UniformTypeIdentifiers

/// Allows the window's motion controller to follow the table across view updates.
@MainActor protocol LibraryTableOwner: AnyObject {
    var table: NSTableView? { get set }
}

/// Native `NSTableView` backing the library and mixed-pair lists.
///
/// Using AppKit's table directly avoids SwiftUI `List`'s per-frame layout pass
/// during live column reveals while retaining `NSHostingView` row reuse,
/// native selection, dragging, and `LibraryRowMotionState` snapshots.
struct LibraryTableView<RowView: View, ContextMenuContent: View>: NSViewRepresentable {
    let rowIDs: [FontFamily.ID]
    let datasetID: AnyHashable
    @Binding var selection: Set<FontFamily.ID>
    let viewState: LibraryViewState
    let rowMotion: any LibraryTableOwner
    let topInset: CGFloat
    let bottomInset: CGFloat
    let appearance: NSAppearance?
    let hidesSelectionHighlight: Bool
    let isEmphasized: Bool
    let footerNote: String?
    let fixedHeight: (Int) -> CGFloat?
    let topRowInset: (Int) -> CGFloat
    let bottomRowInset: (Int) -> CGFloat
    let showsBottomSeparator: (Int) -> Bool
    @ViewBuilder let makeRowView: (Int) -> RowView
    @ViewBuilder let makeContextMenu: (Set<FontFamily.ID>) -> ContextMenuContent
    var onDoubleClickRow: ((Int) -> Void)? = nil
    var pasteboardWriterForRow: ((Int) -> (any NSPasteboardWriting)?)? = nil
    var onSpace: (() -> Void)? = nil
    var onEscape: (() -> Bool)? = nil

    func makeCoordinator() -> Coordinator {
        Coordinator(parent: self)
    }

    func makeNSView(context: Context) -> LibraryScrollView {
        let scrollView = LibraryScrollView()
        scrollView.drawsBackground = false
        scrollView.hasVerticalScroller = true
        scrollView.hasHorizontalScroller = false
        scrollView.autohidesScrollers = true
        scrollView.scrollerStyle = .overlay
        scrollView.automaticallyAdjustsContentInsets = false
        scrollView.appearance = appearance

        let table = LibraryNSTableView()
        table.style = .inset
        table.headerView = nil
        table.backgroundColor = .clear
        table.usesAlternatingRowBackgroundColors = false
        table.allowsMultipleSelection = true
        table.allowsEmptySelection = true
        table.intercellSpacing = NSSize(width: 17, height: 0)
        table.gridStyleMask = []
        table.usesAutomaticRowHeights = false
        table.columnAutoresizingStyle = .uniformColumnAutoresizingStyle
        table.setDraggingSourceOperationMask(.copy, forLocal: true)
        table.setDraggingSourceOperationMask(.copy, forLocal: false)

        let column = NSTableColumn(identifier: NSUserInterfaceItemIdentifier("main"))
        column.resizingMask = .autoresizingMask
        table.addTableColumn(column)

        let coordinator = context.coordinator
        table.dataSource = coordinator
        table.delegate = coordinator
        table.target = coordinator
        table.doubleAction = #selector(Coordinator.handleDoubleClick(_:))
        table.coordinator = coordinator
        ContextMenuHighlight.hide(in: table)

        scrollView.documentView = table
        scrollView.onLayout = { [weak coordinator] in
            coordinator?.syncInsets(scrollToTop: false)
        }
        coordinator.scrollView = scrollView
        coordinator.tableView = table
        rowMotion.table = table
        return scrollView
    }

    func updateNSView(_ scrollView: LibraryScrollView, context: Context) {
        let coordinator = context.coordinator
        let previousDataset = coordinator.datasetID
        let previousRowIDs = coordinator.rowIDs
        let previousFooterNote = coordinator.footerNote
        let previousFixedHeights = coordinator.cachedFixedHeights
        coordinator.parent = self
        rowMotion.table = coordinator.tableView

        if scrollView.appearance !== appearance {
            scrollView.appearance = appearance
        }

        let datasetChanged = previousDataset != datasetID
        let rowsChanged = previousRowIDs != rowIDs || previousFooterNote != footerNote
        let nextFixedHeights = (0..<rowIDs.count).map { fixedHeight($0) }
        let heightsChanged = previousFixedHeights != nextFixedHeights

        coordinator.datasetID = datasetID
        coordinator.rowIDs = rowIDs
        coordinator.footerNote = footerNote
        coordinator.cachedFixedHeights = nextFixedHeights
        if rowsChanged {
            coordinator.dynamicHeights.removeAll(keepingCapacity: true)
        }

        if let table = coordinator.tableView {
            table.onSpace = onSpace
            table.onEscape = onEscape

            if datasetChanged || rowsChanged {
                table.reloadData()
                coordinator.syncSelection(from: selection)
            } else {
                if heightsChanged {
                    let changedIndexes = IndexSet(
                        (0..<rowIDs.count).filter { previousFixedHeights[$0] != nextFixedHeights[$0] }
                    )
                    if !changedIndexes.isEmpty {
                        table.noteHeightOfRows(withIndexesChanged: changedIndexes)
                    }
                }
                coordinator.updateVisibleRows()
                coordinator.syncSelection(from: selection)
            }
        }

        coordinator.syncInsets(scrollToTop: datasetChanged)
    }

    static func dismantleNSView(_ scrollView: LibraryScrollView, coordinator: Coordinator) {
        if coordinator.parent.rowMotion.table === coordinator.tableView {
            coordinator.parent.rowMotion.table = nil
        }
    }

    @MainActor
    final class Coordinator: NSObject, NSTableViewDataSource, NSTableViewDelegate {
        var parent: LibraryTableView
        weak var scrollView: LibraryScrollView?
        weak var tableView: LibraryNSTableView?
        var datasetID: AnyHashable?
        var rowIDs: [FontFamily.ID] = []
        var footerNote: String?
        var cachedFixedHeights: [CGFloat?] = []
        var dynamicHeights: [FontFamily.ID: CGFloat] = [:]
        private var isSyncingSelectionFromApp = false
        private var hasConfiguredInitialInsets = false
        private var lastTopInset: CGFloat = -1
        private var lastBottomInset: CGFloat = -1
        private var pendingHeightReload: Set<Int> = []
        private var heightReloadScheduled = false

        init(parent: LibraryTableView) {
            self.parent = parent
        }

        private var hasFooterRow: Bool { footerNote != nil }

        func numberOfRows(in tableView: NSTableView) -> Int {
            rowIDs.count + (hasFooterRow ? 1 : 0)
        }

        func tableView(_ tableView: NSTableView, heightOfRow row: Int) -> CGFloat {
            if row == rowIDs.count, hasFooterRow { return 52 }
            guard row >= 0, row < rowIDs.count else { return 44 }
            let top = parent.topRowInset(row)
            let bottom = parent.bottomRowInset(row)
            if let fixed = cachedFixedHeights[row] ?? parent.fixedHeight(row) {
                return max(1, top + fixed + bottom)
            }
            let id = rowIDs[row]
            if let measured = dynamicHeights[id] {
                return max(1, measured)
            }
            return max(1, top + FontLibraryRowLayout.familyHeadingHeight + 30 + bottom)
        }

        func tableView(_ tableView: NSTableView, shouldSelectRow row: Int) -> Bool {
            row >= 0 && row < rowIDs.count
        }

        func tableView(_ tableView: NSTableView, rowViewForRow row: Int) -> NSTableRowView? {
            let id = NSUserInterfaceItemIdentifier("LibraryRowView")
            let rowView = (tableView.makeView(withIdentifier: id, owner: nil) as? LibraryNSTableRowView)
                ?? LibraryNSTableRowView()
            rowView.identifier = id
            configureRowView(rowView, at: row)
            return rowView
        }

        func tableView(_ tableView: NSTableView, viewFor tableColumn: NSTableColumn?, row: Int) -> NSView? {
            if row == rowIDs.count, let footerNote {
                let id = NSUserInterfaceItemIdentifier("LibraryFooterNote")
                let host = (tableView.makeView(withIdentifier: id, owner: nil) as? NSHostingView<LibraryFooterNoteView>)
                    ?? NSHostingView(rootView: LibraryFooterNoteView(text: footerNote))
                host.identifier = id
                host.sizingOptions = []
                host.rootView = LibraryFooterNoteView(text: footerNote)
                return host
            }
            guard row >= 0, row < rowIDs.count else { return nil }
            let identifier = NSUserInterfaceItemIdentifier("LibraryCell")
            let host = (tableView.makeView(withIdentifier: identifier, owner: nil) as? CellHostingView<RowView>)
                ?? CellHostingView(rootView: makeWrappedCell(at: row))
            host.identifier = identifier
            host.sizingOptions = []
            host.rootView = makeWrappedCell(at: row)
            return host
        }

        func tableView(_ tableView: NSTableView, pasteboardWriterForRow row: Int) -> (any NSPasteboardWriting)? {
            guard row >= 0, row < rowIDs.count else { return nil }
            return parent.pasteboardWriterForRow?(row)
        }

        func tableView(
            _ tableView: NSTableView,
            draggingSession session: NSDraggingSession,
            endedAt screenPoint: NSPoint,
            operation: NSDragOperation
        ) {
            FontRowDragImage.endSession(session)
        }

        func tableViewSelectionDidChange(_ notification: Notification) {
            guard !isSyncingSelectionFromApp, let tableView else { return }
            let indexes = tableView.selectedRowIndexes
            let selectedIDs = Set(indexes.compactMap { index in
                index >= 0 && index < rowIDs.count ? rowIDs[index] : nil
            })
            if parent.selection != selectedIDs {
                parent.selection = selectedIDs
            }
            parent.viewState.focusNativeSelection(
                row: tableView.selectedRow,
                selectedRows: indexes,
                rowIDs: rowIDs
            )
            updateVisibleRowSelectionStates()
        }

        @objc func handleDoubleClick(_ sender: NSTableView) {
            let row = sender.clickedRow
            guard row >= 0, row < rowIDs.count else { return }
            if let event = NSApp.currentEvent {
                let point = sender.convert(event.locationInWindow, from: nil)
                if let hit = sender.hitTest(point), hit.isInsideInteractiveControl {
                    return
                }
            }
            parent.onDoubleClickRow?(row)
        }

        func contextMenu(forRow row: Int) -> NSMenu? {
            guard row >= 0, row < rowIDs.count else { return nil }
            let clickedID = rowIDs[row]
            let targetIDs: Set<FontFamily.ID> = parent.selection.contains(clickedID)
                ? parent.selection
                : [clickedID]
            return NSHostingMenu(rootView: parent.makeContextMenu(targetIDs))
        }

        func syncSelection(from selection: Set<FontFamily.ID>) {
            guard let tableView else { return }
            var targetIndexes = IndexSet()
            for (index, id) in rowIDs.enumerated() where selection.contains(id) {
                targetIndexes.insert(index)
            }
            if tableView.selectedRowIndexes != targetIndexes {
                isSyncingSelectionFromApp = true
                tableView.selectRowIndexes(targetIndexes, byExtendingSelection: false)
                isSyncingSelectionFromApp = false
            }
            updateVisibleRowSelectionStates()
            // The selection notification was suppressed while restoring rows.
            // Read the resulting lead after the SwiftUI update, unless a later
            // selection or a user gesture has already supplied one.
            guard selection.count > 1, parent.viewState.focusedSelectionID == nil else { return }
            DispatchQueue.main.async { [weak self] in
                guard let self, let table = self.tableView,
                      self.parent.viewState.focusedSelectionID == nil,
                      self.parent.viewState.selection == selection else { return }
                self.parent.viewState.focusNativeSelection(
                    row: table.selectedRow, selectedRows: table.selectedRowIndexes, rowIDs: self.rowIDs
                )
            }
        }

        func updateVisibleRows() {
            guard let tableView else { return }
            tableView.enumerateAvailableRowViews { rowView, row in
                if let libraryRowView = rowView as? LibraryNSTableRowView {
                    configureRowView(libraryRowView, at: row)
                }
                guard row >= 0, row < rowIDs.count else { return }
                if let host = tableView.view(atColumn: 0, row: row, makeIfNecessary: false) as? CellHostingView<RowView> {
                    host.rootView = makeWrappedCell(at: row)
                }
            }
        }

        private func updateVisibleRowSelectionStates() {
            guard let tableView else { return }
            tableView.enumerateAvailableRowViews { rowView, _ in
                rowView.needsDisplay = true
            }
        }

        private func configureRowView(_ rowView: LibraryNSTableRowView, at row: Int) {
            let isDataRow = row >= 0 && row < rowIDs.count
            rowView.hidesSelectionHighlight = parent.hidesSelectionHighlight || !isDataRow
            rowView.emphasizedSelection = parent.isEmphasized
            rowView.showsBottomSeparator = isDataRow ? parent.showsBottomSeparator(row) : false
            rowView.needsDisplay = true
        }

        private func makeWrappedCell(at row: Int) -> LibraryTableCell<RowView> {
            let id = rowIDs[row]
            let isDynamic = (cachedFixedHeights[row] ?? parent.fixedHeight(row)) == nil
            return LibraryTableCell(
                rowID: id,
                topInset: parent.topRowInset(row),
                bottomInset: parent.bottomRowInset(row),
                isDynamicHeight: isDynamic,
                content: parent.makeRowView(row),
                onDynamicHeightChange: { [weak self] newHeight in
                    self?.recordDynamicHeight(newHeight, for: id)
                }
            )
        }

        private func recordDynamicHeight(_ height: CGFloat, for id: FontFamily.ID) {
            guard height.isFinite, height > 0 else { return }
            let previous = dynamicHeights[id]
            if let previous, abs(previous - height) <= 0.5 { return }
            dynamicHeights[id] = height
            guard let index = rowIDs.firstIndex(of: id) else { return }
            pendingHeightReload.insert(index)
            guard !heightReloadScheduled else { return }
            heightReloadScheduled = true
            DispatchQueue.main.async { [weak self] in
                guard let self else { return }
                self.heightReloadScheduled = false
                let indexes = self.pendingHeightReload
                self.pendingHeightReload.removeAll(keepingCapacity: true)
                guard let tableView = self.tableView, !indexes.isEmpty else { return }
                let valid = IndexSet(indexes.filter { $0 >= 0 && $0 < tableView.numberOfRows })
                guard !valid.isEmpty else { return }
                tableView.noteHeightOfRows(withIndexesChanged: valid)
            }
        }

        func syncInsets(scrollToTop: Bool) {
            guard let scrollView else { return }
            let topInset = parent.topInset
            let bottomInset = parent.bottomInset
            let insetsChanged = !hasConfiguredInitialInsets
                || abs(lastTopInset - topInset) > 0.5
                || abs(lastBottomInset - bottomInset) > 0.5

            if insetsChanged {
                let previousTop = hasConfiguredInitialInsets ? lastTopInset : topInset
                let clip = scrollView.contentView
                var origin = clip.bounds.origin
                let wasAtTop = !hasConfiguredInitialInsets || origin.y <= -previousTop + 0.5

                scrollView.contentInsets = NSEdgeInsets(top: topInset, left: 0, bottom: bottomInset, right: 0)
                scrollView.scrollerInsets = NSEdgeInsets(top: topInset, left: 0, bottom: bottomInset, right: 0)
                hasConfiguredInitialInsets = true
                lastTopInset = topInset
                lastBottomInset = bottomInset

                if scrollToTop || wasAtTop {
                    origin.y = -topInset
                } else {
                    origin.y += previousTop - topInset
                }
                var proposed = clip.bounds
                proposed.origin = origin
                clip.scroll(to: clip.constrainBoundsRect(proposed).origin)
                scrollView.reflectScrolledClipView(clip)
            } else if scrollToTop {
                let clip = scrollView.contentView
                var proposed = clip.bounds
                proposed.origin.y = -topInset
                clip.scroll(to: clip.constrainBoundsRect(proposed).origin)
                scrollView.reflectScrolledClipView(clip)
            }
        }
    }
}

private struct LibraryFooterNoteView: View {
    let text: String
    var body: some View {
        Text(text)
            .foregroundStyle(.secondary)
            .padding()
            .frame(maxWidth: .infinity, alignment: .leading)
    }
}

private struct LibraryTableCell<Content: View>: View {
    let rowID: FontFamily.ID
    let topInset: CGFloat
    let bottomInset: CGFloat
    let isDynamicHeight: Bool
    let content: Content
    let onDynamicHeightChange: (CGFloat) -> Void

    var body: some View {
        content
            .id(rowID)
            .padding(.top, topInset)
            .padding(.bottom, bottomInset)
            .fixedSize(horizontal: false, vertical: isDynamicHeight)
            .onGeometryChange(for: CGFloat.self) { $0.size.height } action: { height in
                if isDynamicHeight {
                    onDynamicHeightChange(height)
                }
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
    }
}

private final class CellHostingView<Content: View>: NSHostingView<LibraryTableCell<Content>> {
    override func viewDidMoveToSuperview() {
        super.viewDidMoveToSuperview()
        wantsLayer = true
    }
}

final class LibraryScrollView: NSScrollView {
    var onLayout: (() -> Void)?

    override func layout() {
        super.layout()
        onLayout?()
    }
}

final class LibraryNSTableView: NSTableView {
    weak var coordinator: AnyObject?
    var onSpace: (() -> Void)?
    var onEscape: (() -> Bool)?

    override var acceptsFirstResponder: Bool { true }

    override func keyDown(with event: NSEvent) {
        if event.charactersIgnoringModifiers == " ",
           event.modifierFlags.intersection([.command, .control, .option]).isEmpty,
           !(window?.firstResponder is NSTextView) {
            onSpace?()
            return
        }
        if event.keyCode == 53, onEscape?() == true {
            return
        }
        super.keyDown(with: event)
    }

    override func menu(for event: NSEvent) -> NSMenu? {
        let point = convert(event.locationInWindow, from: nil)
        let row = row(at: point)
        guard row >= 0 else { return nil }
        if let provider = coordinator as? LibraryContextMenuProviding {
            return provider.contextMenu(forRow: row)
        }
        return nil
    }
}

@MainActor
private protocol LibraryContextMenuProviding: AnyObject {
    func contextMenu(forRow row: Int) -> NSMenu?
}

extension LibraryTableView.Coordinator: LibraryContextMenuProviding {}

private final class LibraryNSTableRowView: NSTableRowView {
    var hidesSelectionHighlight = false
    var emphasizedSelection = true
    var showsBottomSeparator = true

    override var selectionHighlightStyle: NSTableView.SelectionHighlightStyle {
        get { hidesSelectionHighlight ? .none : .regular }
        set {}
    }

    override var isEmphasized: Bool {
        get { emphasizedSelection }
        set {}
    }

    override func draw(_ dirtyRect: NSRect) {
        super.draw(dirtyRect)
        guard showsBottomSeparator else { return }
        // Only the native, row-sized highlight covers the separator; a
        // custom selection veil sits inside the row and keeps it.
        if !hidesSelectionHighlight, isSelected || isNextRowSelected { return }
        let pixel = 1.0 / (window?.backingScaleFactor ?? 1.0)
        let rect = NSRect(x: 16, y: bounds.maxY - pixel, width: max(0, bounds.width - 32), height: pixel)
        guard rect.intersects(dirtyRect) else { return }
        NSColor.separatorColor.setFill()
        rect.fill()
    }
}

private extension NSView {
    var isInsideInteractiveControl: Bool {
        var current: NSView? = self
        while let view = current {
            // The cell's root is the row's hosting view, which AppKit can
            // report as a control; only a control inside the cell counts.
            if view.superview is NSTableRowView || view is NSTableView { return false }
            if view is NSControl { return true }
            current = view.superview
        }
        return false
    }
}
