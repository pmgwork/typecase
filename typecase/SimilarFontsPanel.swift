import Observation
import SwiftUI

/// Ranking belongs to the right pane; presentation uses the ordinary library.
@MainActor @Observable
final class SimilarityPanelContext {
    let anchor: SimilarityAnchor
    private(set) var distances: [FontFamily.ID: Float] = [:]

    init(anchor: SimilarityAnchor) { self.anchor = anchor }

    func measuredFace(for family: FontFamily, catalog: FontCatalog) -> FontFace? {
        guard let reference = catalog.familyByID[anchor.familyID],
              let face = reference.faces.first(where: { $0.postScriptName == anchor.postScriptName })
                ?? reference.previewFace else { return nil }
        return family.id == reference.id ? face : family.similarityFace(matching: face)
    }

    func matches(_ snapshot: LibraryFilterSnapshot, request: LibraryFilterRequest,
                 catalog: FontCatalog) async throws -> LibraryFilterMatches {
        let measured = await catalog.similarityDistances(to: anchor)
        try Task.checkCancellation()
        guard request.catalogRevision == catalog.dataRevision else { throw CancellationError() }
        distances = measured ?? [:]
        return SimilarityResults.listMatches(snapshot: snapshot, distances: distances, anchor: anchor)
    }
}

struct SimilarFontsPanel: View, Equatable {
    let catalog: FontCatalog
    let viewState: LibraryViewState
    let anchor: SimilarityAnchor
    /// Whether the panel has finished sliding open; the results list is
    /// shown only then.
    let isSettled: Bool

    static func == (lhs: Self, rhs: Self) -> Bool {
        lhs.catalog === rhs.catalog && lhs.viewState === rhs.viewState && lhs.anchor == rhs.anchor
            && lhs.isSettled == rhs.isSettled
    }
    @Environment(AppSettings.self) private var settings
    @State private var context: SimilarityPanelContext
    @State private var resultsState: LibraryViewState

    init(catalog: FontCatalog, viewState: LibraryViewState, anchor: SimilarityAnchor, isSettled: Bool) {
        self.catalog = catalog
        self.viewState = viewState
        self.anchor = anchor
        self.isSettled = isSettled
        let context = SimilarityPanelContext(anchor: anchor)
        _context = State(initialValue: context)
        let resultsState = LibraryViewState(compute: { snapshot, request in
            try await context.matches(snapshot, request: request, catalog: catalog)
        })
        resultsState.defersInstall = !isSettled
        resultsState.filtersByCoverage = false
        _resultsState = State(initialValue: resultsState)
    }

    private var ink: Color { settings.previewTextColor ?? Color(nsColor: .labelColor) }
    private var isLoading: Bool {
        resultsState.presentedRequest != resultsState.filterRequest(
            catalog: catalog, favoritesFirst: settings.favoritesFirst, activatedFirst: settings.activatedFirst)
    }

    var body: some View {
        ZStack(alignment: .top) {
            FontLibraryView(catalog: catalog, viewState: resultsState,
                            similarityContext: context, panelOwner: viewState)
                .equatable()

            HStack(spacing: 8) {
                Button { viewState.closeRightPanel() } label: {
                    Image(systemName: "xmark")
                        .font(.system(size: 14))
                        .frame(width: 36, height: 36)
                        .contentShape(Circle())
                }
                .buttonStyle(.plain)
                .glassEffect(.regular.interactive(), in: .circle)
                .help(String(localized: "Close"))
                .accessibilityLabel(String(localized: "Close"))
                Text(String(localized: "Similar Fonts"))
                    .font(.system(size: 13, weight: .semibold))
                Spacer(minLength: 8)
                if isLoading { ProgressView().controlSize(.small) }
            }
            .padding(.horizontal, 10)
            .frame(height: LibraryPanel.headerHeight)
            .foregroundStyle(ink)
            .background { WindowDragArea() }

        }
        // Results are ranked while the panel slides open, and listed once it stops.
        .onChange(of: isSettled) { _, settled in
            resultsState.defersInstall = !settled
        }
        .onChange(of: viewState.listPreviewText, initial: true) { _, text in
            resultsState.previewText = text
        }
    }
}
