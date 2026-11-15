import SwiftUI

/// Only this layout reads the per-frame reveal values. Page contents arrive
/// as stored views, so a reveal tick does not reconstruct the library or rows.
struct LibraryColumnsView<Sidebar: View, Library: View, Trailing: View>: View {
    let availableWidth: CGFloat
    @Binding var sidebarWidth: Double
    @Binding var rightPanelWidth: Double
    let preferredRightWidth: CGFloat
    let sidebarReveal: PanelReveal
    let comparisonReveal: PanelReveal
    let background: Color
    let edgeColor: Color
    @ViewBuilder let sidebar: Sidebar
    @ViewBuilder let library: Library
    @ViewBuilder let trailing: Trailing

    var body: some View {
        let fittedWidth = LibraryColumnLayout.comparisonWidth(
            preferred: preferredRightWidth, available: availableWidth,
            sidebarWidth: sidebarWidth, sidebarProgress: sidebarReveal.value,
            comparisonProgress: comparisonReveal.value
        )
        let libraryWidth = LibraryColumnLayout.libraryWidth(
            available: availableWidth, sidebarWidth: sidebarWidth, sidebarProgress: sidebarReveal.value,
            comparisonWidth: fittedWidth, comparisonProgress: comparisonReveal.value
        )
        let comparisonRevealedWidth = (fittedWidth + LibraryPanel.margin) * comparisonReveal.value
        HStack(spacing: 0) {
            SidebarColumn(width: $sidebarWidth, reveal: sidebarReveal) { sidebar }
            library
                .frame(width: libraryWidth, alignment: .leading)
                .background(background)
                .libraryPanel(edgeColor: edgeColor)
            ComparisonColumn(width: $rightPanelWidth, fittedWidth: fittedWidth,
                             revealedWidth: comparisonRevealedWidth, reveal: comparisonReveal) {
                trailing
                    .frame(width: fittedWidth, alignment: .leading)
                    .background(background)
                    .libraryPanel(edgeColor: edgeColor)
            }
        }
    }
}

/// The inspector's column at the trailing side of the library's panel,
/// behind a hairline. The user widens or narrows it from its leading edge,
/// and it narrows to nothing when hidden, so the list widens in step.
///
/// Drawn here rather than with SwiftUI's `.inspector`, whose split view lays
/// its content out from the window's top edge and so does not sit inside a
/// panel that starts below it.
struct InspectorColumn<Content: View>: View {
    static var minWidth: CGFloat { 280 }
    static var maxWidth: CGFloat { 400 }

    @Binding var width: Double
    let reveal: PanelReveal
    let edgeColor: Color
    @ViewBuilder let content: Content
    @State private var dragStartWidth: Double?

    var body: some View {
        let width = CGFloat(width)
        HStack(spacing: 0) {
            Rectangle()
                .fill(edgeColor)
                .frame(width: 1)
            content
                .frame(width: width)
                .frame(maxHeight: .infinity)
        }
        // LiveColumnSplit clips this column to its live width from the leading
        // edge, so the inspector keeps its width and slides out past the edge
        // without re-evaluating its contents on every reveal frame.
        .frame(width: width + 1)
        .overlay(alignment: .leading) { if reveal.isSettledVisible { resizeHandle } }
        .allowsHitTesting(reveal.isVisible)
        .accessibilityHidden(!reveal.isVisible)
    }

    private var resizeHandle: some View {
        Color.clear
            .frame(width: 8)
            .contentShape(Rectangle())
            .offset(x: -4)
            .pointerStyle(.frameResize(position: .leading))
            .gesture(
                DragGesture(minimumDistance: 1, coordinateSpace: .global)
                    .onChanged { drag in
                        let start = dragStartWidth ?? self.width
                        dragStartWidth = start
                        // Dragging left widens the column.
                        self.width = min(max(start - drag.translation.width, Self.minWidth), Self.maxWidth)
                    }
                    .onEnded { _ in dragStartWidth = nil }
            )
    }
}

/// The comparison panel keeps its own width and reveals in step with the list.
/// Its leading edge resizes the panel without changing the open/close motion.
struct ComparisonColumn<Content: View>: View {
    static var minWidth: CGFloat { LibraryColumnLayout.minimumComparisonWidth }

    @Binding var width: Double
    let fittedWidth: CGFloat
    let revealedWidth: CGFloat
    let reveal: PanelReveal
    @ViewBuilder let content: Content
    @State private var dragStartWidth: Double?

    var body: some View {
        let totalWidth = fittedWidth + LibraryPanel.margin
        if reveal.isVisible {
            content
                .frame(width: totalWidth)
                .frame(width: revealedWidth, alignment: .leading)
                .clipped()
                .overlay(alignment: .leading) {
                    if reveal.isSettledVisible {
                        Color.clear
                            .frame(width: 8)
                            .contentShape(Rectangle())
                            .offset(x: -4)
                            .padding(.vertical, LibraryPanel.margin)
                            .pointerStyle(.frameResize(position: .leading))
                            .gesture(
                                DragGesture(minimumDistance: 1, coordinateSpace: .global)
                                    .onChanged { drag in
                                        let start = dragStartWidth ?? Double(fittedWidth)
                                        dragStartWidth = start
                                        width = min(max(start - drag.translation.width, Self.minWidth),
                                                    LibraryColumnLayout.maximumComparisonWidth)
                                    }
                                    .onEnded { _ in dragStartWidth = nil }
                            )
                    }
                }
                .allowsHitTesting(reveal.isVisible)
                .accessibilityHidden(!reveal.isVisible)
        }
    }
}
