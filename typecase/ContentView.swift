import AppKit
import CoreImage
import SwiftUI
import UniformTypeIdentifiers

struct ContentView: View {
    @Environment(FontCatalog.self) private var catalog
    @Environment(AppSettings.self) private var settings
    @EnvironmentObject private var mixedPairDraft: MixedPairDraft
    @State private var viewState = LibraryViewState()
    @SceneStorage("sidebarVisible") private var sidebarVisible = true
    @AppStorage("sidebarWidth") private var sidebarWidth = 210.0
    /// Follows `sidebarVisible` frame by frame.
    @State private var sidebarReveal = PanelReveal(visible: true, name: "sidebar")
    /// The column layout observes reveal ticks independently of the page content.
    @State private var inspectorReveal = PanelReveal(visible: true, name: "inspector")
    @State private var comparisonReveal = PanelReveal(visible: false, name: "comparison")
    @SceneStorage("inspectorVisible") private var inspectorVisible = true
    @AppStorage("inspectorWidth") private var inspectorWidth = 320.0
    @AppStorage("comparisonWidth") private var comparisonWidth = 440.0
    @AppStorage("similarityWidth") private var similarityWidth = 440.0
    @State private var window: NSWindow?
    @State private var searchFocused = false
    /// Retains the active similarity anchor until the close reveal finishes so
    /// closing Similar Fonts does not flash an empty ComparisonPanel mid-slide.
    @State private var displayedSimilarityAnchor: SimilarityAnchor?

    private var preferredRightPanelWidth: Double {
        viewState.similarityAnchor == nil ? comparisonWidth : similarityWidth
    }

    /// Each pane retains its own preferred width, independent of temporary
    /// window constraints and the other pane's last resize.
    private var rightPanelWidth: Binding<Double> {
        Binding(get: { preferredRightPanelWidth }, set: { width in
            if viewState.similarityAnchor != nil {
                similarityWidth = width
            } else {
                comparisonWidth = width
            }
        })
    }

    private var toolbarInk: Color {
        settings.previewTextColor ?? .primary
    }

    private var toolbarColor: Color {
        settings.previewBackgroundColor ?? Color(nsColor: .windowBackgroundColor)
    }

    private var columns: some View {
        GeometryReader { geometry in
            LibraryColumnsView(
                availableWidth: geometry.size.width,
                sidebarWidth: $sidebarWidth, rightPanelWidth: rightPanelWidth,
                preferredRightWidth: preferredRightPanelWidth,
                sidebarReveal: sidebarReveal, comparisonReveal: comparisonReveal,
                background: toolbarColor, edgeColor: toolbarInk.opacity(0.06)
            ) {
                // The rows scroll up under the window buttons and blur there,
                // as the library's rows do under its controls.
                Sidebar(catalog: catalog, viewState: viewState)
                    .equatable()
                    .contentMargins(.top, ProgressiveBlur.sidebarBand, for: .scrollContent)
                    .overlay(alignment: .top) {
                        WindowDragArea()
                            .frame(height: ProgressiveBlur.sidebarBand)
                            .overlay(alignment: .topLeading) {
                                WindowButtons()
                                    .frame(width: WindowButtons.size.width, height: LibraryPanel.headerHeight)
                                    .padding(.top, LibraryPanel.margin)
                                    .padding(.leading, 22)
                            }
                    }
            } library: {
                LiveColumnSplit(trailingWidth: { inspectorLiveWidth(available: geometry.size.width) }) {
                    FontLibraryView(catalog: catalog, viewState: viewState,
                                    showsInspector: inspectorReveal.isSettledVisible && !inspectorCovered)
                        .equatable()
                } trailing: {
                    InspectorColumn(
                        width: $inspectorWidth, reveal: inspectorReveal,
                        edgeColor: toolbarInk.opacity(0.08)
                    ) {
                        FontInspector(
                            catalog: catalog,
                            viewState: viewState,
                            isVisible: inspectorReveal.isVisible && !inspectorCovered,
                            isSettled: inspectorReveal.isSettledVisible && !inspectorCovered
                        )
                        .equatable()
                        .scrollContentBackground(.hidden)
                        .frame(maxWidth: .infinity, maxHeight: .infinity)
                        .padding(.top, LibraryPanel.headerHeight)
                        .background { toolbarColor }
                    }
                }
                .overlay(alignment: .top) {
                    LibraryHeaderView(
                        catalog: catalog,
                        viewState: viewState,
                        sidebarVisible: sidebarVisible,
                        sidebarVisibility: $sidebarVisible,
                        inspectorVisible: $inspectorVisible,
                        searchFocused: $searchFocused
                    )
                    .equatable()
                }
            } trailing: {
                if let anchor = viewState.similarityAnchor ?? displayedSimilarityAnchor {
                    SimilarFontsPanel(catalog: catalog, viewState: viewState, anchor: anchor,
                                      isSettled: comparisonReveal.isSettledVisible)
                        .equatable()
                        .id(anchor)
                } else {
                    ComparisonPanel(catalog: catalog, viewState: viewState) {
                        viewState.closeRightPanel()
                    }
                    .equatable()
                }
            }
        }
        // The window has no title bar or toolbar: the sidebar's background is
        // the window's, the library's panel sits on it, and the panel's top
        // carries the library's controls.
        .ignoresSafeArea(.container, edges: .top)
        .background { SidebarBackground(color: settings.previewBackgroundColor).ignoresSafeArea() }
        .environment(\.isColumnRevealing, isColumnRevealing)
        .focusedSceneValue(\.sidebarVisible, $sidebarVisible)
    }

    private var isColumnRevealing: Bool {
        sidebarReveal.isMoving || inspectorReveal.isMoving || comparisonReveal.isMoving
    }

    /// The inspector as the window lays it out: a right panel takes its place.
    private var inspectorShown: Bool { inspectorVisible && !viewState.hasRightPanel }

    /// Whether a right panel has finished sliding over the inspector.
    private var inspectorCovered: Bool {
        viewState.hasRightPanel && comparisonReveal.isSettledVisible
    }

    /// The inspector's width inside the library's panel. A right panel does
    /// not close it: sliding in, the panel first covers the inspector, which
    /// stays where it is and is clipped from its trailing edge, and only once
    /// it has reached the inspector's leading edge pushes the font list.
    /// Closing plays the same backwards.
    private func inspectorLiveWidth(available: CGFloat) -> CGFloat {
        let full = (inspectorWidth + 1) * inspectorReveal.value
        let progress = comparisonReveal.value
        guard full > 0, progress > 0 else { return full }
        let panel = LibraryColumnLayout.comparisonWidth(
            preferred: preferredRightPanelWidth, available: available,
            sidebarWidth: sidebarWidth, sidebarProgress: sidebarReveal.value,
            comparisonProgress: progress
        ) + LibraryColumnLayout.margin
        // A panel narrower than the inspector covers it faster, so the
        // inspector is gone once the panel is in.
        let covered = panel * progress * max(1, full / max(panel, 1))
        return max(0, full - covered)
    }

    /// Moves each column's reveal when it is shown or hidden. A state
    /// restored at launch shows at once; a change animates.
    private func revealing(_ content: some View) -> some View {
        content
            .onChange(of: sidebarVisible, initial: true) { old, visible in
                sidebarReveal.show(visible, in: old == visible ? nil : window?.contentView)
            }
            .onChange(of: inspectorVisible, initial: true) { old, shown in
                inspectorReveal.show(shown, in: old == shown ? nil : window?.contentView)
            }
            .onChange(of: viewState.hasRightPanel, initial: true) { old, comparing in
                comparisonReveal.show(comparing, in: old == comparing ? nil : window?.contentView)
            }
            .onChange(of: viewState.similarityAnchor, initial: true) { _, anchor in
                if let anchor {
                    displayedSimilarityAnchor = anchor
                } else if viewState.isComparing || !comparisonReveal.isVisible {
                    displayedSimilarityAnchor = nil
                }
            }
            .onChange(of: comparisonReveal.isVisible) { _, visible in
                if !visible, viewState.similarityAnchor == nil {
                    displayedSimilarityAnchor = nil
                }
            }
    }

    /// The sidebar is never closed for the window's sake, so an open one
    /// counts toward the window's narrowest width.
    private var minimumWindowWidth: CGFloat {
        let sidebar = sidebarVisible ? sidebarWidth : 0
        if viewState.hasRightPanel {
            return LibraryColumnLayout.minimumWindowWidth(sidebarWidth: sidebar)
        }
        return (inspectorShown ? 560 : 400) + max(0, sidebar - LibraryColumnLayout.margin)
    }

    /// Raises the window's minimum width, widening the window when it is
    /// narrower, so a column that opens always has its room.
    private func applyMinimumWidth(_ width: CGFloat) {
        guard let window else { return }
        window.contentMinSize = NSSize(width: width, height: 520)
        let content = window.contentRect(forFrameRect: window.frame)
        guard content.width < width else { return }
        var frame = window.frame
        frame.size.width += width - content.width
        if let visible = window.screen?.visibleFrame, frame.maxX > visible.maxX {
            frame.origin.x = max(visible.minX, visible.maxX - frame.width)
        }
        window.setFrame(frame, display: true, animate: true)
    }

    var body: some View {
        @Bindable var settings = settings
        revealing(columns)
        .navigationTitle("TypeCase")
        .environment(\.activationTint, Color.activationTint(
            background: settings.previewBackgroundColor, text: settings.previewTextColor
        ))
        // The stored background is read before the app has finished launching.
        .onAppear { settings.applyAppAppearance() }
        // AppKit's focus rings and carets take the specimen text color too.
        .onChange(of: settings.previewTextColor, initial: true) { _, ink in
            SpecimenAccent.ink = ink.map(NSColor.init)
        }
        .onChange(of: settings.previewBackgroundColor, initial: true) { _, canvas in
            SpecimenAccent.canvas = canvas.map(NSColor.init)
        }
        // Preserve room for every open column's controls.
        .frame(minWidth: minimumWindowWidth, minHeight: 520)
        .onChange(of: minimumWindowWidth) { _, width in applyMinimumWidth(width) }
        .onReceive(NotificationCenter.default.publisher(for: .addFontFolder)) { _ in
            // The File menu command is not tied to a window; only the frontmost
            // library window navigates to the newly added folder, even while
            // another window is key.
            guard let window, window === LibraryWindows.frontmost else { return }
            window.makeKeyAndOrderFront(nil)
            catalog.addFolder { url in viewState.librarySelection = .folder(url) }
        }
        .task {
            viewState.restoreStartupState(from: settings)
            viewState.reconcile(with: catalog, settings: settings)
        }
        .background(WindowAccessor {
            window = $0
            if let window = $0 {
                window.contentMinSize = NSSize(width: minimumWindowWidth, height: 520)
                LibraryWindows.register(window)

            }
        })
        .onChange(of: catalog.isLoading) { _, loading in
            if !loading { viewState.reconcileDestination(with: catalog, settings: settings) }
        }
        .onChange(of: catalog.familiesRevision) { _, _ in
            viewState.reconcile(with: catalog, settings: settings)
        }
        .onChange(of: catalog.dataRevision) { _, _ in
            // Renaming or deleting a tag removes the destination the sidebar shows.
            viewState.reconcileDestination(with: catalog, settings: settings)
        }
        .onChange(of: viewState.librarySelection) { _, selection in
            settings.remember(location: selection)
        }
        .onChange(of: viewState.selection) { _, selection in
            settings.remember(selection: selection)
        }
        .onChange(of: mixedPairDraft.savedPairSelectionID) { _, id in
            guard let id, window === mixedPairDraft.originatingWindow else { return }
            if !settings.showMixedSection { settings.showMixedSection = true }
            viewState.searchText = ""
            viewState.librarySelection = .section(.mixed)
            viewState.selection = [id]
        }
        // Every library window observes the catalog; only the frontmost one
        // presents its error, so the alert appears once.
        .alert("TypeCase", isPresented: Binding(
            get: { catalog.errorMessage != nil && window != nil && window === LibraryWindows.frontmost },
            set: { if !$0 { catalog.errorMessage = nil } }
        )) {
            Button(String(localized: "OK")) { catalog.errorMessage = nil }
        } message: {
            Text(catalog.errorMessage ?? "")
        }
    }
}

/// The library's controls, along the top of its panel. Kept behind an
/// `Equatable` boundary so column reveal frames never re-evaluate its controls.
private struct LibraryHeaderView: View, Equatable {
    @Bindable var catalog: FontCatalog
    @Bindable var viewState: LibraryViewState
    @Environment(AppSettings.self) private var settings
    let sidebarVisible: Bool
    let sidebarVisibility: Binding<Bool>
    @Binding var inspectorVisible: Bool
    @Binding var searchFocused: Bool

    static func == (lhs: Self, rhs: Self) -> Bool {
        lhs.catalog === rhs.catalog
            && lhs.viewState === rhs.viewState
            && lhs.sidebarVisible == rhs.sidebarVisible
            && lhs.inspectorVisible == rhs.inspectorVisible
            && lhs.searchFocused == rhs.searchFocused
    }

    private var toolbarInk: Color {
        settings.previewTextColor ?? .primary
    }

    private func searchField(width: CGFloat) -> some View {
        HStack(spacing: 0) {
            ToolbarSearchField(text: $viewState.searchText, isFocused: $searchFocused)
                .frame(maxWidth: .infinity)
            LibraryFilterMenu(viewState: viewState)
                .frame(width: 26, height: 36)
        }
            .padding(.horizontal, 5)
            .frame(minWidth: 58, maxWidth: width)
            .frame(height: 36)
            .glassEffect(.regular, in: .capsule)
            // The field's own focus ring follows its inner bezel, not
            // the capsule, so the capsule draws the focus instead.
            .overlay {
                Capsule()
                    .strokeBorder((settings.previewTextColor ?? .accentColor).opacity(searchFocused ? 0.8 : 0), lineWidth: 3)
                    .animation(.easeOut(duration: 0.15), value: searchFocused)
                    .allowsHitTesting(false)
            }
    }

    var body: some View {
        @Bindable var settings = settings
        GeometryReader { proxy in
            let width = proxy.size.width
            // The slider and the search field give up their 204 pt only once
            // the controls would otherwise meet: at 584 pt with the compare
            // and inspector buttons, 82 pt less while a right panel hides them.
            let fullWidth: CGFloat = viewState.hasRightPanel ? 502 : 584
            let progress = min(1, max(0, (width - (fullWidth - 204)) / 204))
            let sliderWidth = 36 + 48 * progress
            let searchWidth = 84 + 156 * progress
            HStack(spacing: 0) {
                HStack(spacing: 5) {
                    SidebarToggle(isVisible: sidebarVisibility, ink: toolbarInk)
                    PreviewSizeControl(size: $settings.previewSize, sliderWidth: sliderWidth)
                    PreviewColorsControl()
                }
                Spacer(minLength: 6)
                HStack(spacing: 5) {
                    if catalog.isUpdatingActivation {
                        HStack(spacing: 6) {
                            ProgressView()
                                .controlSize(.small)
                            Text(verbatim: "\(catalog.activationCompletedFiles)/\(catalog.activationTotalFiles)")
                                .monospacedDigit()
                                .font(.caption)
                        }
                        .foregroundStyle(toolbarInk)
                        .accessibilityLabel(String(localized: "Change Font Activation"))
                        .help(String(localized: "Change Font Activation"))
                    }
                    // The comparison and similar-fonts panels carry their own
                    // close buttons, so these two step aside while one is open.
                    if !viewState.hasRightPanel {
                        // Beside the inspector's button: the comparison opens in the
                        // inspector's place.
                        Button {
                            viewState.startComparison(catalog: catalog)
                        } label: {
                            Image(systemName: "rectangle.split.2x1")
                                .font(.system(size: 15))
                                .frame(width: 36, height: 36)
                                .contentShape(Circle())
                        }
                        .buttonStyle(.plain)
                        .foregroundStyle(toolbarInk)
                        .glassEffect(.regular.interactive(), in: .circle)
                        .disabled(!viewState.selection.contains(where: { !FontPair.isSelectionID($0) }))
                        .help(String(localized: "Compare"))
                        .accessibilityLabel(String(localized: "Compare"))
                        Button {
                            inspectorVisible.toggle()
                        } label: {
                            Image(systemName: "info.circle")
                                .font(.system(size: 15))
                                .frame(width: 36, height: 36)
                                .contentShape(Circle())
                        }
                        .buttonStyle(.plain)
                        .foregroundStyle(toolbarInk)
                        .glassEffect(.regular.interactive(), in: .circle)
                        .help(String(localized: "Show or hide the inspector"))
                        .accessibilityLabel(String(localized: "Inspector"))
                    }
                    searchField(width: searchWidth)
                }
            }
            .padding(.horizontal, 8)
            .frame(maxWidth: .infinity, maxHeight: .infinity)
        }
        .frame(height: LibraryPanel.headerHeight)
        .background { WindowDragArea() }
    }
}

/// A compact native search field placed with the leading toolbar controls.
/// SwiftUI's toolbar `.searchable` consumes the toolbar's flexible space, which
/// is too wide for this library and sits at the trailing edge.
private struct ToolbarSearchField: NSViewRepresentable {
    @Binding var text: String
    @Binding var isFocused: Bool

    func makeCoordinator() -> Coordinator {
        Coordinator(text: $text, isFocused: $isFocused)
    }

    func makeNSView(context: Context) -> FocusReportingSearchField {
        let field = FocusReportingSearchField()
        field.onFocus = { [coordinator = context.coordinator] in coordinator.isFocused.wrappedValue = true }
        field.placeholderString = String(localized: "Search")
        field.delegate = context.coordinator
        field.sendsSearchStringImmediately = true
        // The clear button and Esc change the text without a text-change
        // notification; they only send the action.
        field.target = context.coordinator
        field.action = #selector(Coordinator.searchChanged(_:))
        // The ring follows the field's inner bezel rather than the glass
        // capsule around it, so the capsule draws the focus instead.
        field.focusRingType = .none
        // The glass capsule is the field's only edge; the field's own bezel,
        // which a toolbar used to hide, would draw a second box inside it.
        field.isBezeled = false
        field.isBordered = false
        field.drawsBackground = false
        field.setContentCompressionResistancePriority(.defaultLow, for: .horizontal)
        field.setContentHuggingPriority(.defaultLow, for: .horizontal)
        return field
    }

    func updateNSView(_ field: FocusReportingSearchField, context: Context) {
        context.coordinator.text = $text
        context.coordinator.isFocused = $isFocused
        if field.stringValue != text {
            field.stringValue = text
        }
    }

    /// Reports a click into the field; AppKit's begin-editing notice waits
    /// for the first keystroke.
    final class FocusReportingSearchField: NSSearchField {
        var onFocus: (() -> Void)?

        override class var cellClass: AnyClass? {
            get { Cell.self }
            set {}
        }

        override func becomeFirstResponder() -> Bool {
            let became = super.becomeFirstResponder()
            if became { onFocus?() }
            return became
        }

        /// `NSSearchFieldCell` drops the leading search-icon inset when the
        /// bezel is disabled, placing the field editor over the magnifying glass.
        final class Cell: NSSearchFieldCell {
            override func edit(
                withFrame rect: NSRect,
                in controlView: NSView,
                editor textObj: NSText,
                delegate: Any?,
                event: NSEvent?
            ) {
                super.edit(
                    withFrame: searchTextRect(forBounds: controlView.bounds),
                    in: controlView,
                    editor: textObj,
                    delegate: delegate,
                    event: event
                )
            }

            override func select(
                withFrame rect: NSRect,
                in controlView: NSView,
                editor textObj: NSText,
                delegate: Any?,
                start selStart: Int,
                length selLength: Int
            ) {
                super.select(
                    withFrame: searchTextRect(forBounds: controlView.bounds),
                    in: controlView,
                    editor: textObj,
                    delegate: delegate,
                    start: selStart,
                    length: selLength
                )
            }
        }
    }

    final class Coordinator: NSObject, NSSearchFieldDelegate {
        var text: Binding<String>
        var isFocused: Binding<Bool>

        init(text: Binding<String>, isFocused: Binding<Bool>) {
            self.text = text
            self.isFocused = isFocused
        }

        func controlTextDidEndEditing(_ notification: Notification) {
            isFocused.wrappedValue = false
        }

        func controlTextDidChange(_ notification: Notification) {
            guard let field = notification.object as? NSSearchField else { return }
            text.wrappedValue = field.stringValue
        }

        @objc func searchChanged(_ field: NSSearchField) {
            if text.wrappedValue != field.stringValue {
                text.wrappedValue = field.stringValue
            }
        }
    }
}

/// Compact preview-size control for the toolbar with a slider and point input.
/// Also used by the mixed-pair window for its own specimen size.
struct PreviewSizeControl: View {
    @Binding var size: Double
    var sliderWidth: CGFloat = 96

    /// A continuous slider keeps the system from drawing step tick marks below
    /// the track; the value still snaps to whole points.
    private var roundedSize: Binding<Double> {
        Binding(
            get: { size },
            set: { size = $0.rounded() }
        )
    }

    var body: some View {
        HStack(spacing: 5) {
            Text("A")
                .font(.system(size: 9, weight: .medium))
                .foregroundStyle(.secondary)

            Slider(value: roundedSize, in: AppSettings.previewSizeRange)
                .controlSize(.small)
                .labelsHidden()
                .frame(width: sliderWidth)
                .accessibilityLabel(String(localized: "Preview size"))
                // Double-clicking the slider returns to the default, as in
                // many design apps; the context menu offers the same.
                .simultaneousGesture(TapGesture(count: 2).onEnded { resetSize() })

            HStack(spacing: 2) {
                PointSizeField(size: $size)
                    .frame(width: 19, height: 14)
                Text(verbatim: "pt")
                    .font(.system(size: 10))
            }
            .foregroundStyle(.secondary)
        }
        .frame(height: 20)
        .padding(.horizontal, 7)
        .padding(.vertical, 8)
        .fixedSize(horizontal: true, vertical: false)
        .glassEffect(.regular, in: .capsule)
        .help(String(localized: "Preview size: \(Int(size)) pt"))
        .contextMenu {
            Button(String(localized: "Reset to Default Size (\(Int(AppSettings.defaultPreviewSize)) pt)")) {
                resetSize()
            }
            .disabled(size == AppSettings.defaultPreviewSize)
        }
    }

    private func resetSize() {
        size = AppSettings.defaultPreviewSize
    }
}

/// The preview size as a typed number. An AppKit field draws its text and its
/// field editor in the same frame; SwiftUI's plain field sets the edited text
/// a little apart from the resting text. Return or leaving the field commits a
/// size clamped to the slider's range, and Escape restores the current size.
private struct PointSizeField: NSViewRepresentable {
    @Binding var size: Double

    func makeCoordinator() -> Coordinator { Coordinator(size: $size) }

    func makeNSView(context: Context) -> NSTextField {
        let field = NSTextField()
        field.isBordered = false
        field.drawsBackground = false
        field.focusRingType = .none
        field.font = .monospacedDigitSystemFont(ofSize: 11, weight: .regular)
        field.textColor = .labelColor
        field.alignment = .right
        field.cell?.usesSingleLineMode = true
        field.cell?.isScrollable = true
        field.delegate = context.coordinator
        field.setAccessibilityLabel(String(localized: "Preview size"))
        return field
    }

    func updateNSView(_ field: NSTextField, context: Context) {
        context.coordinator.size = $size
        let text = String(Int(size))
        if field.currentEditor() == nil, field.stringValue != text {
            field.stringValue = text
        }
    }

    final class Coordinator: NSObject, NSTextFieldDelegate {
        var size: Binding<Double>

        init(size: Binding<Double>) {
            self.size = size
        }

        func controlTextDidEndEditing(_ notification: Notification) {
            guard let field = notification.object as? NSTextField else { return }
            if let value = Double(field.stringValue), value.isFinite {
                size.wrappedValue = min(max(value.rounded(), AppSettings.previewSizeRange.lowerBound),
                                        AppSettings.previewSizeRange.upperBound)
            }
            field.stringValue = String(Int(size.wrappedValue))
        }

        func control(_ control: NSControl, textView: NSTextView, doCommandBy selector: Selector) -> Bool {
            guard selector == #selector(NSResponder.cancelOperation(_:)) else { return false }
            textView.string = String(Int(size.wrappedValue))
            control.window?.makeFirstResponder(nil)
            return true
        }
    }
}

/// The copy actions shared by the font row's context menu and the inspector:
/// the names a designer needs when using the font somewhere else.
private struct FontNameCopyItems: View {
    @Environment(FontCatalog.self) private var catalog
    let family: FontFamily

    var body: some View {
        Button(String(localized: "Family Name")) {
            catalog.copyStrings([family.name])
        }
        Button(String(localized: "English Name")) {
            catalog.copyStrings([family.localizedName])
        }
        Button(String(localized: "PostScript Names")) {
            catalog.copyStrings(family.faces.map(\.postScriptName))
        }
        Button(String(localized: "CSS font-family")) {
            catalog.copyStrings(["font-family: \"\(family.name)\";"])
        }
    }
}

/// The specimen colors in the toolbar: the left half of the swatch is the
/// background, the right half the text color. Each half opens a color popover.
private struct PreviewColorsControl: View {
    @Environment(AppSettings.self) private var settings
    var body: some View {
        @Bindable var settings = settings
        swatch
            .overlay {
                HStack(spacing: 0) {
                    SpecimenColorPicker(color: $settings.previewBackgroundColor,
                                        fallback: Color(nsColor: .windowBackgroundColor), title: String(localized: "Background Color"),
                                        counterpart: textSwatch) {
                        Color.clear.frame(width: 24, height: 36).contentShape(.rect)
                    }
                    SpecimenColorPicker(color: $settings.previewTextColor,
                                        fallback: Color(nsColor: .labelColor), title: String(localized: "Text Color"),
                                        counterpart: backgroundSwatch) {
                        Color.clear.frame(width: 24, height: 36).contentShape(.rect)
                    }
                }
            }
            .contextMenu {
                ForEach(PreviewColorPreset.allCases) { preset in
                    // The dark pairs follow the light ones.
                    if preset == .dark { Divider() }
                    Button(preset.title) { settings.apply(preset) }
                }
            }
    }

    /// Shows the system colors while the specimens follow the appearance.
    private var backgroundSwatch: Color {
        settings.previewBackgroundColor ?? Color(nsColor: .windowBackgroundColor)
    }

    private var textSwatch: Color {
        settings.previewTextColor ?? Color(nsColor: .labelColor)
    }

    private var swatch: some View {
        splitSwatch
            .frame(width: 48, height: 36)
            .contentShape(.capsule)
            .glassEffect(.regular.interactive(), in: .capsule)
    }

    /// The specimens' colors as a single rounded swatch: the background on the
    /// left, the text color on the right.
    private var splitSwatch: some View {
        HStack(spacing: 0) {
            Rectangle()
                .fill(backgroundSwatch)
            Rectangle()
                .fill(textSwatch)
        }
        .frame(width: 30, height: 18)
        .clipShape(RoundedRectangle(cornerRadius: 5, style: .continuous))
        .overlay {
            RoundedRectangle(cornerRadius: 5, style: .continuous)
                .strokeBorder(Color.primary.opacity(0.12), lineWidth: 0.5)
        }
        .contentShape(.rect)
    }

}

private extension View {
    /// Shows a sidebar add button only while the pointer is over its row or
    /// header, so the rows read like their neighbors at rest. VoiceOver still
    /// reaches the hidden button.
    func revealedOnHover(_ visible: Bool) -> some View {
        opacity(visible ? 1 : 0)
            .allowsHitTesting(visible)
    }
}

private struct Sidebar: View, Equatable {
    @Bindable var catalog: FontCatalog
    @Bindable var viewState: LibraryViewState

    static func == (lhs: Self, rhs: Self) -> Bool {
        lhs.catalog === rhs.catalog && lhs.viewState === rhs.viewState
    }
    @Environment(AppSettings.self) private var settings
    @AppStorage("systemScopesExpanded") private var systemScopesExpanded = true
    @AppStorage("foldersExpanded") private var foldersExpanded = true
    @AppStorage("tagsExpanded") private var tagsExpanded = true
    @AppStorage("smartFiltersExpanded") private var smartFiltersExpanded = true
    @State private var isDropTargeted = false
    @State private var tagBeingRenamed: String?
    @State private var renamedTagName = ""
    @State private var isMixedRowHovered = false
    /// Subfolders shown in the sidebar, for this window.
    @State private var expandedFolders: Set<URL> = []
    @FocusState private var isFocused: Bool
    @State private var isFoldersHeaderHovered = false
    @State private var isTagsHeaderHovered = false
    @State private var isSmartFiltersHeaderHovered = false
    @State private var smartFilterDraft = SmartFilter(name: "", scope: .section(.all), query: "",
                                                      category: nil, activation: .all)
    @State private var smartFilterBeingRenamed: SmartFilter.ID?
    @State private var renamedSmartFilterName = ""
    @State private var isSavingCollectionAsTag = false
    @State private var collectionTagName = ""

    /// The sidebar's labels and icons take the specimen text color. AppKit
    /// lists reset an inherited foreground style, so rows set it themselves.
    private var sidebarInk: Color {
        settings.previewTextColor ?? Color(nsColor: .labelColor)
    }

    private var sidebarMutedInk: Color {
        settings.previewTextColor?.opacity(0.6) ?? Color(nsColor: .secondaryLabelColor)
    }

    /// Show only detected services that the user has left visible.
    private var providerSections: [LibrarySection] {
        catalog.availableProviders
            .filter { settings.isProviderSectionVisible($0.id) }
            .map { .provider($0) }
    }

    var body: some View {
        let entries = outline.entries
        ScrollViewReader { proxy in
            ScrollView {
                LazyVStack(alignment: .leading, spacing: 0) {
                    ForEach(entries) { entry in
                        row(for: entry)
                            .id(entry)
                            .transition(.opacity)
                    }
                }
                .padding(.top, 2)
                .padding(.bottom, 12)
                // Opening or closing a group fades its rows and slides the
                // rows below, as a folder's disclosure does.
                .animation(SidebarMotion.disclosure, value: groupExpansion)
            }
            // `.never` keeps the bar hidden even when "Show scroll bars" is
            // set to Always; the sidebar still scrolls with the wheel/trackpad.
            .scrollIndicators(.never)
            // The rows' own blur replaces the system's edge effect, which
            // would draw a visible step under the window buttons.
            .scrollEdgeEffectHidden(true, for: .top)
            .environment(\.sidebarRowStyle, SidebarRowStyle(
                ink: sidebarInk,
                highlighted: viewState.librarySelection,
                isFocused: isFocused
            ))
            .focusable()
            .focused($isFocused)
            .focusEffectDisabled()
            .onKeyPress(keys: [.upArrow, .downArrow, .leftArrow, .rightArrow]) { press in
                handleKey(press.key, entries: entries, proxy: proxy)
            }
        }
        // A drag anywhere in the sidebar moves the window. Recognize it
        // alongside row/button gestures so clicks still select or expand.
        .contentShape(Rectangle())
        .simultaneousGesture(WindowDragGesture())
        .allowsWindowActivationEvents(true)
        .onChange(of: systemScopesExpanded) { _, expanded in
            // Collapsing while a scope is visible moves the selection to the
            // parent row so the list and the sidebar still agree.
            if !expanded, case .systemScope = viewState.librarySelection {
                viewState.librarySelection = .section(.system)
            }
        }
        .onChange(of: settings.visibleSidebarSections) { _, sections in
            // Hiding a destination moves the selection to the first row that is
            // still visible.
            guard !settings.isSidebarItemVisible(viewState.librarySelection),
                  let fallback = sections.first(where: { section in
                      guard let provider = section.provider else { return true }
                      return catalog.availableProviders.contains(where: { $0.id == provider.id })
                  }) else { return }
            viewState.librarySelection = .section(fallback)
        }
        .onAppear {
            // A restored system scope must be visible; a collapsed group has no
            // row to select.
            if !systemScopesExpanded, case .systemScope = viewState.librarySelection {
                viewState.librarySelection = .section(.system)
            }
        }
        .dropDestination(for: URL.self) { urls, _ in
            guard let added = catalog.addFolders(urls) else { return false }
            viewState.librarySelection = .folder(added)
            return true
        } isTargeted: { targeted in
            isDropTargeted = targeted
        }
        .sheet(isPresented: $viewState.isSavingSmartFilter) {
            SmartFilterForm(
                filter: $smartFilterDraft,
                scopeGroups: smartFilterScopeGroups(including: smartFilterDraft.scopeSelection),
                scopeTitle: scopeTitle,
                tags: catalog.allTags,
                save: {
                    viewState.isSavingSmartFilter = false
                    viewState.saveSmartFilter(smartFilterDraft, catalog: catalog)
                },
                cancel: { viewState.isSavingSmartFilter = false }
            )
            .specimenSheet(background: settings.previewBackgroundColor, text: settings.previewTextColor)
        }
        .onChange(of: viewState.isSavingSmartFilter) { _, saving in
            guard saving else { return }
            smartFilterDraft = viewState.smartFilterDraft(catalog: catalog)
            // The form opens from the section's header, which must be shown.
            if !settings.showSmartFiltersSection { settings.showSmartFiltersSection = true }
            smartFiltersExpanded = true
        }
        .alert(String(localized: "Rename Smart Filter"), isPresented: renameSmartFilterAlertPresented) {
            TextField(String(localized: "Name"), text: $renamedSmartFilterName)
            Button(String(localized: "Rename")) {
                if let id = smartFilterBeingRenamed { catalog.renameSmartFilter(id, to: renamedSmartFilterName) }
                smartFilterBeingRenamed = nil
            }
            Button(String(localized: "Cancel"), role: .cancel) { smartFilterBeingRenamed = nil }
        }
        .alert(String(localized: "Save as Tag"), isPresented: $isSavingCollectionAsTag) {
            TextField(String(localized: "Name"), text: $collectionTagName)
            Button(String(localized: "Save")) {
                if let tag = catalog.saveQuickCollection(asTag: collectionTagName) {
                    if !settings.showTagsSection { settings.showTagsSection = true }
                    tagsExpanded = true
                    viewState.librarySelection = .tag(tag)
                }
            }
            Button(String(localized: "Cancel"), role: .cancel) {}
        } message: {
            Text(String(localized: "The fonts in the Quick Collection get this tag. An existing tag with the same name is added to."))
        }
        .alert(String(localized: "Rename Tag"), isPresented: renameTagAlertPresented) {
            TextField(String(localized: "Name"), text: $renamedTagName)
            Button(String(localized: "Rename")) { commitTagRename() }
            Button(String(localized: "Cancel"), role: .cancel) { tagBeingRenamed = nil }
        } message: {
            Text(String(localized: "The tag is renamed on every font that uses it."))
        }
        .overlay {
            if isDropTargeted {
                RoundedRectangle(cornerRadius: 8)
                    .stroke(.tint, lineWidth: 2)
                    .padding(4)
                    .allowsHitTesting(false)
            }
        }
    }

    private func sectionRow(
        _ section: LibrarySection,
        addTarget: SidebarAddTarget? = nil,
        acceptingFamilies perform: (@MainActor @Sendable ([FontFamilyDrag]) -> Bool)? = nil
    ) -> some View {
        let selection = LibrarySelection.section(section)
        return SidebarRow(selection: selection, badge: selectedCount(for: selection), select: { choose(selection) }) {
            SidebarLabel(title: section.title, icon: section.icon, pulseTarget: addTarget)
        }
        .modifier(FamilyDropTarget(target: addTarget, isSelected: viewState.librarySelection == selection, perform: perform))
    }

    /// Selecting a row also gives the sidebar the arrow keys.
    private func choose(_ selection: LibrarySelection) {
        isFocused = true
        viewState.librarySelection = selection
    }

    @ViewBuilder
    private func row(for entry: SidebarEntry) -> some View {
        switch entry {
        case .section(.favorites): favoritesRow
        case .section(.quickCollection): quickCollectionRow
        case .section(.system): systemRow
        case .section(.mixed): mixedRow
        case .section(let section): sectionRow(section)
        case .systemScope(let scope): systemScopeRow(scope)
        case .header(let group): groupHeader(group)
        case .foldersPlaceholder:
            SidebarLabel(title: String(localized: "Drop folders here"), systemImage: "plus")
                .padding(.leading, SidebarRowStyle.inset + SidebarRowStyle.gutter)
                .frame(maxWidth: .infinity, minHeight: SidebarRowStyle.height, alignment: .leading)
                .opacity(0.6)
        case .folder(let url, let depth, _, let hasChildren): folderRow(url, depth: depth, hasChildren: hasChildren)
        case .smartFilter(let id):
            if let filter = catalog.smartFilter(withID: id) { smartFilterRow(filter) }
        case .tag(let tag): tagRow(tag)
        }
    }

    private var groupExpansion: [Bool] {
        [systemScopesExpanded, foldersExpanded, smartFiltersExpanded, tagsExpanded]
    }

    private var outline: SidebarOutline {
        SidebarOutline(
            sections: settings.visibleSidebarSections.filter { $0.provider == nil },
            providers: providerSections,
            systemExpanded: systemScopesExpanded,
            folderTrees: catalog.folderTrees,
            foldersExpanded: foldersExpanded,
            expandedFolders: expandedFolders,
            smartFilters: settings.showSmartFiltersSection ? catalog.smartFilters.map(\.id) : nil,
            smartFiltersExpanded: smartFiltersExpanded,
            tags: settings.showTagsSection ? catalog.allTags : nil,
            tagsExpanded: tagsExpanded
        )
    }

    private func isExpanded(_ disclosure: SidebarDisclosure) -> Bool {
        switch disclosure {
        case .system: systemScopesExpanded
        case .folder(let url): expandedFolders.contains(url)
        }
    }

    private func setExpanded(_ disclosure: SidebarDisclosure, _ expanded: Bool) {
        switch disclosure {
        case .system:
            systemScopesExpanded = expanded
        case .folder(let url):
            if expanded {
                expandedFolders.insert(url)
            } else {
                expandedFolders.remove(url)
                // A hidden subfolder has no row to stay selected; its folder
                // takes the selection, as the system group does.
                if case .folder(let selected) = viewState.librarySelection,
                   selected != url, selected.isContained(in: url) {
                    viewState.librarySelection = .folder(url)
                }
            }
        }
    }

    private func expansion(_ disclosure: SidebarDisclosure) -> Binding<Bool> {
        Binding(get: { isExpanded(disclosure) }, set: { setExpanded(disclosure, $0) })
    }

    private func handleKey(_ key: KeyEquivalent, entries: [SidebarEntry], proxy: ScrollViewProxy) -> KeyPress.Result {
        let sidebarKey: SidebarKey
        switch key {
        case .upArrow: sidebarKey = .up
        case .downArrow: sidebarKey = .down
        case .leftArrow: sidebarKey = .left
        case .rightArrow: sidebarKey = .right
        default: return .ignored
        }
        guard let action = SidebarNavigation.action(
            for: sidebarKey, from: viewState.librarySelection, in: entries, isExpanded: isExpanded
        ) else { return .handled }
        switch action {
        case .select(let selection):
            viewState.librarySelection = selection
            if let entry = entries.first(where: { $0.selection == selection }) {
                withAnimation(SidebarMotion.selection) { proxy.scrollTo(entry) }
            }
        case .setExpanded(let disclosure, let expanded):
            withAnimation(SidebarMotion.disclosure) { setExpanded(disclosure, expanded) }
        }
        return .handled
    }

    @ViewBuilder
    private func groupHeader(_ group: SidebarGroup) -> some View {
        switch group {
        case .providers:
            headerRow(String(localized: "Providers"), isHovered: .constant(false)) { EmptyView() }
        case .folders:
            headerRow(String(localized: "Folders"), isHovered: $isFoldersHeaderHovered) {
                Button {
                    catalog.addFolder { url in viewState.librarySelection = .folder(url) }
                } label: {
                    Image(systemName: "folder.badge.plus")
                }
                .frame(width: 24, height: 24)
                .help(String(localized: "Add a font folder"))
                .accessibilityLabel(String(localized: "Add a font folder"))
                .revealedOnHover(isFoldersHeaderHovered)

                disclosureButton(isExpanded: $foldersExpanded, title: String(localized: "Folders"))
            }
        case .smartFilters:
            headerRow(String(localized: "Smart Filters"), isHovered: $isSmartFiltersHeaderHovered) {
                Button {
                    viewState.isSavingSmartFilter = true
                } label: {
                    SmartFilterAddSymbol()
                }
                .frame(width: 24, height: 24)
                .disabled(!viewState.canSaveSmartFilter)
                .help(String(localized: "New Smart Filter"))
                .accessibilityLabel(String(localized: "New Smart Filter"))
                .revealedOnHover(isSmartFiltersHeaderHovered)

                disclosureButton(isExpanded: $smartFiltersExpanded, title: String(localized: "Smart Filters"))
            }
        case .tags:
            headerRow(String(localized: "Tags"), isHovered: $isTagsHeaderHovered) {
                disclosureButton(isExpanded: $tagsExpanded, title: String(localized: "Tags"))
            }
        }
    }

    /// A group's title, with its controls on the trailing side.
    private func headerRow<Controls: View>(
        _ title: String,
        isHovered: Binding<Bool>,
        @ViewBuilder controls: () -> Controls
    ) -> some View {
        HStack(spacing: 8) {
            Text(title)
                .font(.system(size: 11, weight: .semibold))
                .foregroundStyle(sidebarMutedInk)
                .progressiveTopBlur(from: .window, height: ProgressiveBlur.sidebarBand)
            Spacer(minLength: 0)
            headerControls(content: controls)
        }
        .padding(.leading, SidebarRowStyle.inset + 4)
        .padding(.trailing, SidebarRowStyle.inset + 2)
        .frame(height: 28)
        .padding(.top, 12)
        .contentShape(Rectangle())
        .onHover { isHovered.wrappedValue = $0 }
        .accessibilityAddTraits(.isHeader)
    }

    private func folderRow(_ url: URL, depth: Int, hasChildren: Bool) -> some View {
        let selection = LibrarySelection.folder(url)
        return SidebarRow(
            selection: selection,
            depth: depth,
            disclosure: hasChildren ? expansion(.folder(url)) : nil,
            title: url.lastPathComponent,
            badge: selectedCount(for: selection),
            select: { choose(selection) }
        ) {
            Label {
                Text(verbatim: url.lastPathComponent)
                    .foregroundStyle(sidebarInk)
            } icon: {
                FolderActivationControl(catalog: catalog, folder: url)
            }
            .font(.system(size: NSFont.systemFontSize))
        }
        .help(url.path)
        .contextMenu {
            FolderActivationActions(catalog: catalog, folder: url)
            Divider()
            Button(String(localized: "Show in Finder")) { catalog.revealFolder(url) }
            if catalog.folders.contains(where: { $0.standardizedFileURL == url.standardizedFileURL }) {
                Divider()
                Button(String(localized: "Remove"), role: .destructive) {
                    if case .folder(let selected) = viewState.librarySelection,
                       selected.isContained(in: url) {
                        viewState.librarySelection = .section(.local)
                    }
                    catalog.removeFolder(url)
                }
            }
        }
    }

    private func tagRow(_ tag: String) -> some View {
        let selection = LibrarySelection.tag(tag)
        return SidebarRow(selection: selection, badge: selectedCount(for: selection), select: { choose(selection) }) {
            SidebarLabel(title: tag, icon: .symbol("tag"), pulseTarget: .tag(tag))
        }
        .modifier(FamilyDropTarget(target: .tag(tag), isSelected: viewState.librarySelection == selection) {
            dropFamilies($0, onTag: tag)
        })
        .contextMenu {
            Button(String(localized: "Rename Tag…")) { beginRenaming(tag) }
            Divider()
            Button(String(localized: "Delete Tag"), role: .destructive) { deleteTag(tag) }
        }
    }

    /// Starring happens on a font row, away from the sidebar, so the row
    /// acknowledges each font it receives the way the Quick Collection does.
    private var favoritesRow: some View {
        sectionRow(.favorites, addTarget: .favorites) { drops in
            let added = droppedFamilies(drops).filter { !catalog.isFavorite($0) }
            catalog.setFavorite(true, families: added)
            return !drops.isEmpty
        }
    }

    /// The families named by dropped font rows, once each. Rows of a family's
    /// styles name their family, so dropping several styles adds it once.
    private func droppedFamilies(_ drops: [FontFamilyDrag]) -> [FontFamily] {
        var seen = Set<FontFamily.ID>()
        return drops.flatMap(\.familyIDs).compactMap { id in
            guard seen.insert(id).inserted else { return nil }
            return catalog.familyByID[id]
        }
    }

    /// Tags every dropped family and acknowledges the drop on the tag's row
    /// when anything changed.
    private func dropFamilies(_ drops: [FontFamilyDrag], onTag tag: String) -> Bool {
        let families = droppedFamilies(drops)
        guard !families.isEmpty else { return false }
        return catalog.saveFamiliesAsTag(name: tag, familyIDs: families.map(\.id)) != nil
    }

    /// The Quick Collection row: candidates are added from a font row's
    /// context menu, then kept as a tag or cleared from here.
    private var quickCollectionRow: some View {
        sectionRow(.quickCollection, addTarget: .quickCollection) { drops in
            let added = droppedFamilies(drops).filter { !catalog.isInQuickCollection($0) }
            catalog.setInQuickCollection(true, families: added)
            return !drops.isEmpty
        }
            .contextMenu {
                Button(String(localized: "Save as Tag…")) {
                    collectionTagName = ""
                    isSavingCollectionAsTag = true
                }
                .disabled(catalog.fontCount(for: .section(.quickCollection)) == 0)
                Divider()
                Button(String(localized: "Clear Quick Collection"), role: .destructive) {
                    catalog.clearQuickCollection()
                }
                .disabled(catalog.quickCollection.isEmpty)
            }
    }

    /// Like Tags, an empty group shows only its header, whose + saves the
    /// current filters.
    private func smartFilterRow(_ filter: SmartFilter) -> some View {
        let selection = LibrarySelection.smartFilter(filter.id)
        return SidebarRow(selection: selection, badge: selectedCount(for: selection), select: { choose(selection) }) {
            SidebarLabel(title: filter.name, systemImage: SmartFilter.symbolName)
        }
        .help(smartFilterSummary(filter))
        .contextMenu {
            Button(String(localized: "Rename Smart Filter…")) {
                renamedSmartFilterName = filter.name
                smartFilterBeingRenamed = filter.id
            }
            Divider()
            Button(String(localized: "Delete Smart Filter"), role: .destructive) {
                if viewState.librarySelection == .smartFilter(filter.id) {
                    viewState.librarySelection = filter.scopeSelection
                }
                catalog.deleteSmartFilter(filter.id)
            }
        }
    }

    /// What a smart filter keeps, for its row's help tag.
    private func smartFilterSummary(_ filter: SmartFilter) -> String {
        var parts = [scopeTitle(filter.scopeSelection)]
        if !filter.query.isEmpty { parts.append(String(localized: "Search: “\(filter.query)”")) }
        if let category = filter.category { parts.append(String(localized: "Category: \(category.title)")) }
        if let language = filter.language { parts.append(String(localized: "Language: \(language.title)")) }
        if let tag = filter.tag { parts.append(String(localized: "Tag: \(tag)")) }
        if filter.favoritesOnly == true { parts.append(String(localized: "Favorites Only")) }
        if filter.activationFilter != .all { parts.append(String(localized: "Status: \(filter.activationFilter.title)")) }
        return parts.joined(separator: " · ")
    }

    /// The sidebar name of a destination.
    /// Where a smart filter's fonts come from, grouped as in the sidebar: the
    /// library's sections, the system's, the services, and folders. Tags and
    /// favorites are criteria in the form instead, so they are not offered
    /// here. The filter's own destination is always offered, even a nested
    /// folder, or a tag or favorites a filter saved before was narrowing.
    private func smartFilterScopeGroups(including current: LibrarySelection) -> [SmartFilterScopeGroup] {
        var folders = catalog.folders.map(LibrarySelection.folder)
        if case .folder = current, !folders.contains(where: { $0.storageKey == current.storageKey }) {
            folders.append(current)
        }
        var library: [LibrarySelection] = [.section(.all), .section(.quickCollection), .section(.duplicates)]
        if case .tag = current { library.append(current) }
        if current == .section(.favorites) { library.append(current) }
        return [
            SmartFilterScopeGroup(title: nil, scopes: library),
            SmartFilterScopeGroup(title: LibrarySection.system.title,
                                  scopes: [.section(.system)] + SystemFontScope.allCases.map(LibrarySelection.systemScope)),
            SmartFilterScopeGroup(title: nil, scopes: [.section(.local)]),
            SmartFilterScopeGroup(title: String(localized: "Providers"),
                                  scopes: catalog.availableProviders.map { .section(.provider($0)) }),
            SmartFilterScopeGroup(title: String(localized: "Folders"), scopes: folders),
        ].filter { !$0.scopes.isEmpty }
    }

    private func scopeTitle(_ selection: LibrarySelection) -> String {
        switch selection {
        case .section(let section): section.title
        case .systemScope(let scope): scope.title
        case .folder(let url): url.lastPathComponent
        case .tag(let tag): tag
        case .smartFilter(let id): catalog.smartFilter(withID: id)?.name ?? String(localized: "Smart Filter")
        }
    }

    private var renameSmartFilterAlertPresented: Binding<Bool> {
        Binding(
            get: { smartFilterBeingRenamed != nil },
            set: { if !$0 { smartFilterBeingRenamed = nil } }
        )
    }

    /// The Mixed Fonts row carries its add button, like the Folders and Tags
    /// headers, and shows it the same way: on hover.
    private var mixedRow: some View {
        let selection = LibrarySelection.section(.mixed)
        return SidebarRow(selection: selection, badge: selectedCount(for: selection), select: { choose(selection) }) {
            SidebarLabel(title: LibrarySection.mixed.title, icon: LibrarySection.mixed.icon)
        } accessory: {
            NewMixedPairButton(catalog: catalog)
                .labelStyle(.iconOnly)
                .buttonStyle(.borderless)
                .controlSize(.small)
                .foregroundStyle(sidebarMutedInk)
                .frame(width: 20, height: 24)
                .revealedOnHover(isMixedRowHovered)
        }
        .onHover { isMixedRowHovered = $0 }
    }

    /// System Fonts opens onto its installation scopes.
    private var systemRow: some View {
        let selection = LibrarySelection.section(.system)
        return SidebarRow(
            selection: selection,
            disclosure: expansion(.system),
            title: LibrarySection.system.title,
            badge: selectedCount(for: selection),
            select: { choose(selection) }
        ) {
            SidebarLabel(title: LibrarySection.system.title, icon: LibrarySection.system.icon)
        }
    }

    private func systemScopeRow(_ scope: SystemFontScope) -> some View {
        let selection = LibrarySelection.systemScope(scope)
        return SidebarRow(selection: selection, depth: 1, badge: selectedCount(for: selection), select: { choose(selection) }) {
            SidebarLabel(title: scope.title, icon: scope.icon)
        }
    }


    private func selectedCount(for selection: LibrarySelection) -> Int {
        guard viewState.librarySelection == selection else { return 0 }
        if case .smartFilter = selection {
            // A smart filter's count is the list it shows; counting it apart
            // would filter the whole library again.
            guard viewState.presentedRequest?.selection == selection,
                  let output = viewState.presentedOutput, !output.sectionIsEmpty else { return 0 }
            return output.families.count
        }
        return catalog.fontCount(for: selection)
    }

    private func headerControls<Content: View>(
        @ViewBuilder content: () -> Content
    ) -> some View {
        // The buttons' 24pt frames already space the icons apart.
        HStack(spacing: 0) {
            content()
        }
        .buttonStyle(.borderless)
        .controlSize(.small)
        .foregroundStyle(sidebarMutedInk)
    }

    private func disclosureButton(
        isExpanded: Binding<Bool>,
        title: String
    ) -> some View {
        Button {
            // The group's rows animate from the expansion flags below:
            // an @AppStorage write drops this transaction.
            isExpanded.wrappedValue.toggle()
        } label: {
            Image(systemName: isExpanded.wrappedValue ? "chevron.down" : "chevron.right")
                .frame(width: 24, height: 24)
        }
        .frame(width: 24, height: 24)
        .help(isExpanded.wrappedValue ? String(localized: "Collapse \(title)") : String(localized: "Expand \(title)"))
        .accessibilityLabel(isExpanded.wrappedValue ? String(localized: "Collapse \(title)") : String(localized: "Expand \(title)"))
    }

    private var renameTagAlertPresented: Binding<Bool> {
        Binding(
            get: { tagBeingRenamed != nil },
            set: { if !$0 { tagBeingRenamed = nil } }
        )
    }

    private func beginRenaming(_ tag: String) {
        renamedTagName = tag
        tagBeingRenamed = tag
    }

    private func commitTagRename() {
        guard let tag = tagBeingRenamed else { return }
        tagBeingRenamed = nil
        guard let newName = catalog.renameTag(tag, to: renamedTagName) else { return }
        if viewState.librarySelection == .tag(tag) {
            viewState.librarySelection = .tag(newName)
        }
    }

    private func deleteTag(_ tag: String) {
        if viewState.librarySelection == .tag(tag) {
            viewState.librarySelection = .section(.all)
        }
        catalog.deleteTag(tag)
    }
}

/// A slow request reveals its spinner only after a short delay. The cover
/// paints immediately for navigation while the previous native list survives
/// long enough for the sidebar's selected row to reach the display.
private struct LibraryLoadingOverlay: View {
    let request: LibraryFilterRequest
    let background: Color
    let coversContent: Bool
    @State private var showsIndicator = false

    var body: some View {
        ZStack {
            if coversContent { background }
            if showsIndicator {
                VStack(spacing: 12) {
                    ProgressView().controlSize(.small)
                    Text(String(localized: "Loading fonts…"))
                        .foregroundStyle(.secondary)
                }
                .padding(24)
                .background(background)
            }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .task(id: request) {
            showsIndicator = false
            do { try await Task.sleep(for: .milliseconds(120)) } catch { return }
            guard !Task.isCancelled else { return }
            showsIndicator = true
        }
    }
}

struct FontLibraryView: View, Equatable {
    @Bindable var catalog: FontCatalog
    @Bindable var viewState: LibraryViewState
    var showsInspector = false
    var similarityContext: SimilarityPanelContext? = nil
    var panelOwner: LibraryViewState? = nil
    var headerInset: CGFloat = LibraryPanel.headerHeight

    // Column reveal changes the parent's layout every frame, but does not
    // change this list's inputs. Observed state and environment changes still
    // invalidate the list directly.
    static func == (lhs: Self, rhs: Self) -> Bool {
        lhs.catalog === rhs.catalog && lhs.viewState === rhs.viewState
            && lhs.showsInspector == rhs.showsInspector
            && lhs.similarityContext === rhs.similarityContext
            && lhs.panelOwner === rhs.panelOwner && lhs.headerInset == rhs.headerInset
    }
    @Environment(AppSettings.self) private var settings
    @EnvironmentObject private var mixedPairDraft: MixedPairDraft
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @Environment(\.colorScheme) private var colorScheme
    @Environment(\.undoManager) private var environmentUndoManager
    @Environment(\.openWindow) private var openWindow
    @Environment(\.activationTint) private var activationTint
    @Environment(\.isColumnRevealing) private var isColumnRevealing
    @State private var bottomInset: CGFloat = 0
    /// The destination whose list has finished its fade-in.
    @State private var revealedSelection: LibrarySelection?
    /// Moves the rows when a filter or the preview text hides or shows fonts.
    @State private var rowMotion = LibraryRowMotionState()
    @State private var specimenViewport = SpecimenViewport()
    /// Families whose styles are shown. Several can stay open at once so
    /// styles of different families can be selected together.
    @State private var expandedFamilyIDs: Set<FontFamily.ID> = []
    /// The expanded families drawn as a style list (not variable axes); each of
    /// their styles is a selectable list row of its own.
    @State private var styleListFamilyIDs: Set<FontFamily.ID> = []
    @State private var cleanupDuplicates: [FontDuplicate] = []
    @State private var showsDuplicateCleanup = false
    @State private var adobeExportPair: FontPair?
    @State private var quickLook = QuickLookController()

    private var filterRequest: LibraryFilterRequest {
        viewState.filterRequest(catalog: catalog, favoritesFirst: settings.favoritesFirst,
                                activatedFirst: settings.activatedFirst)
    }

    private var visibleIDs: [FontFamily.ID] {
        guard let output = viewState.presentedOutput else { return [] }
        if isMixedSection { return output.ids }
        return viewState.rows(for: output, expanded: expandedFamilyIDs, styles: styleListFamilyIDs).ids
    }

    /// A family's own row; when expanded as a style list, its styles follow
    /// as rows of their own.
    private func familyRowView(_ family: FontFamily, among families: [FontFamily], isSelected: Bool) -> some View {
        FontFamilyRow(
            family: family,
            isExpanded: expandedFamilyIDs.contains(family.id),
            isUpdatingActivation: catalog.isUpdatingActivation,
            previewText: settings.effectivePreviewText(for: family, entered: viewState.listPreviewText),
            previewSize: settings.previewSize,
            previewTextColor: settings.previewTextColor,
            isSelected: isSelected,
            selectionTint: selectionTint,
            leadsStyleRows: !styleRows(of: family).isEmpty,
            groupVeilColor: groupVeilColor,
            isFavorite: catalog.isFavorite(family),
            isTemporarilyActive: catalog.isTemporarilyActive(family),
            variations: settings.variationValues(for: family.faces),
            toggleExpanded: { toggleExpanded(family) },
            toggleFavorite: {
                let targets = viewState.selection.contains(family.id)
                    ? families.filter { viewState.selection.contains($0.id) }
                    : [family]
                catalog.setFavorite(!targets.allSatisfy { catalog.isFavorite($0) }, families: targets)
            },
            toggleEnabled: {
                // Option-click activates only until TypeCase quits.
                setEnabled(!family.isEnabled || family.isPartiallyEnabled, families: [family],
                           temporarily: NSEvent.modifierFlags.contains(.option))
            },
            loadVariableInfo: { await catalog.variableInfo(for: $0) },
            setVariation: { value, tag, face in
                settings.setVariation(value, tag: tag, for: face.postScriptName)
            },
            resetVariations: { settings.resetVariations(for: $0.postScriptName) },
            showsStyleList: { shows in
                if shows {
                    styleListFamilyIDs.insert(family.id)
                } else {
                    styleListFamilyIDs.remove(family.id)
                }
            },
            similarityScore: similarityContext?.distances[family.id].flatMap { FontShape.similarityScore(for: $0) },
            isSimilarityReference: similarityContext?.anchor.familyID == family.id,
            specimenFace: similarityContext?.measuredFace(for: family, catalog: catalog)
        )
            .equatable()
    }

    /// The selectable style rows of an expanded family, below its own row.
    private func styleRowView(family: FontFamily, face: FontFace, isLast: Bool, selected: Set<FontFamily.ID>) -> some View {
        let id = StyleSelectionID.make(familyID: family.id, face: face)
        // Neighbouring selected styles join into one veil.
        let faces = styleRows(of: family)
        let index = faces.firstIndex { $0.id == face.id }
        func isSelected(at offset: Int) -> Bool {
            guard let index, faces.indices.contains(index + offset) else { return false }
            return selected.contains(StyleSelectionID.make(familyID: family.id, face: faces[index + offset]))
        }
        return FontStyleRow(
            family: family,
            face: face,
            isUpdatingActivation: catalog.isUpdatingActivation,
            previewText: settings.effectivePreviewText(for: family, entered: viewState.listPreviewText),
            previewSize: settings.previewSize,
            previewTextColor: settings.previewTextColor,
            isSelected: selected.contains(id),
            isFamilySelected: selected.contains(family.id),
            isPreviousSelected: isSelected(at: -1),
            isNextSelected: isSelected(at: 1),
            isLast: isLast,
            selectionTint: selectionTint,
            groupVeilColor: groupVeilColor,
            isTemporarilyActive: catalog.isTemporarilyActive(face),
            variations: settings.variationValues(for: face),
            toggleExpanded: { toggleExpanded(family) },
            toggleEnabled: {
                setEnabled(!face.isInstalled, faces: [face], in: family,
                           temporarily: NSEvent.modifierFlags.contains(.option))
            }
        )
        .equatable()
    }

    /// The style rows a family shows below its own row: none while collapsed
    /// or while it is adjusted on variable axes instead.
    private func styleRows(of family: FontFamily) -> [FontFace] {
        expandedFamilyIDs.contains(family.id) && styleListFamilyIDs.contains(family.id) ? family.faces : []
    }

    private func continuesStyleGroup(_ row: FontLibraryRow) -> Bool {
        switch row {
        case .family(let family): !styleRows(of: family).isEmpty
        case .style(_, _, let isLast): !isLast
        }
    }

    private func prefetchSpecimen(_ row: FontLibraryRow) async {
        guard let viewport = specimenViewport.last, viewport.width > 0,
              case .family(let family) = row, !expandedFamilyIDs.contains(family.id),
              similarityContext == nil, let face = family.previewFace,
              settings.variationValues(for: face) == nil else { return }
        let text = settings.effectivePreviewText(for: family, entered: viewState.listPreviewText)
        guard !text.contains(where: { $0.isNewline }) else { return }
        await CachedSpecimenLine.prefetch(text: text, face: face, size: settings.previewSize, viewport: viewport)
    }

    private var tableAppearance: NSAppearance? {
        settings.previewBackgroundColor.flatMap {
            NSAppearance(named: $0.specimenColorScheme == .dark ? .darkAqua : .aqua)
        }
    }

    @ViewBuilder
    private var presentedContent: some View {
        if let output = viewState.presentedOutput {
            if isMixedSection {
                mixedPairsContent(pairs: output.mixedPairs, rowIDs: output.ids)
            } else if output.families.isEmpty {
                emptyState(output: output)
            } else {
                let rows = viewState.rows(for: output, expanded: expandedFamilyIDs, styles: styleListFamilyIDs)
                let metrics = LibraryRowMetrics(previewSize: settings.previewSize,
                                                expanded: expandedFamilyIDs, styles: styleListFamilyIDs)
                let noSimilar = similarityContext != nil
                    && output.ids.allSatisfy { $0 == similarityContext?.anchor.familyID }
                LibraryTableView(
                    rowIDs: rows.ids,
                    datasetID: viewState.presentedRequest?.selection,
                    selection: familySelection,
                    viewState: viewState,
                    rowMotion: rowMotion,
                    topInset: headerInset,
                    bottomInset: similarityContext == nil ? bottomInset : 0,
                    appearance: tableAppearance,
                    hidesSelectionHighlight: selectionTint != nil,
                    isEmphasized: selectionTint == nil,
                    footerNote: noSimilar ? String(localized: "No similar fonts found.") : nil,
                    metrics: metrics,
                    presentation: LibraryRowPresentation(
                        revision: output.revision, background: settings.previewBackgroundColor,
                        selectionTint: selectionTint, activationTint: activationTint,
                        isColumnRevealing: isColumnRevealing, showsInspector: showsInspector
                    ),
                    prefetchRow: { await prefetchSpecimen(rows.entries[$0]) },
                    prefetchDetails: { index in
                        guard case .family(let family) = rows.entries[index], let face = family.previewFace else { return }
                        _ = await catalog.fontMetadata(forPostScriptName: face.postScriptName, fileURL: face.fileURL)
                    },
                    fixedHeight: { metrics.height(for: rows.entries[$0]) },
                    topRowInset: { rows.entries[$0].isStyle ? 0 : 4 },
                    bottomRowInset: { continuesStyleGroup(rows.entries[$0]) ? 0 : 4 },
                    showsBottomSeparator: { index in
                        index < rows.entries.count - 1 && !continuesStyleGroup(rows.entries[index])
                    },
                    makeRowView: { index in
                        let row = rows.entries[index]
                        // Capture membership outside the hosted row so it
                        // doesn't subscribe to every other row's selection.
                        let selected = viewState.selection
                        FontLibraryRowContent(
                            row: row,
                            familyContent: { familyRowView($0, among: output.families, isSelected: selected.contains($0.id)) },
                            styleContent: { styleRowView(family: $0, face: $1, isLast: $2, selected: selected) }
                        )
                        .background { AddFeedbackSource(rowID: row.id) }
                        .environment(\.specimenViewport, row.isStyle ? nil : specimenViewport)
                        .environment(\.activationTint, activationTint)
                        .environment(\.isColumnRevealing, isColumnRevealing)
                        .specimenColorScheme(for: settings.previewBackgroundColor)
                    },
                    makeContextMenu: { ids in
                        fontContextMenu(for: ids, among: output.families)
                            .environment(catalog)
                    },
                    onDoubleClickRow: { index in
                        toggleExpanded(rows.entries[index].family)
                    },
                    pasteboardWriterForRow: { index in
                        pasteboardWriter(for: rows.entries[index])
                    },
                    onSpace: {
                        quickLook.toggle(catalog: catalog, viewState: viewState, settings: settings)
                    },
                    onEscape: {
                        guard quickLook.isVisible else { return false }
                        quickLook.close()
                        return true
                    }
                )
            }
        } else {
            Color.clear.frame(maxWidth: .infinity, maxHeight: .infinity)
        }
    }

    var body: some View {
        let request = filterRequest
        let pending = viewState.presentedRequest != request
        let presentedSelection = viewState.presentedRequest?.selection
        let hidesContent = (pending && presentedSelection != request.selection)
            || revealedSelection != presentedSelection
        ZStack {
            presentedContent
                // Keep row replacement outside the animation transaction;
                // the reveal below animates only the container's opacity.
                // A filter change moves its rows itself
                // (`LibraryRowMotionState.play`).
                .transaction { $0.animation = nil }
                .opacity(hidesContent ? 0 : 1)
                .disabled(pending)
                .accessibilityHidden(pending)
            if pending && (viewState.presentedRequest?.selection != request.selection
                           || !viewState.hasPreparedResult(for: request)) {
                LibraryLoadingOverlay(
                    request: request, background: canvasColor,
                    coversContent: viewState.presentedRequest?.selection != request.selection
                )
                .id(request)
                .transition(.identity)
                .allowsHitTesting(false)
            }
        }
        // Show the initial library as soon as the rows are ready. Subsequent
        // destinations fade in after the native table has been installed.
        .task(id: presentedSelection) {
            guard revealedSelection != presentedSelection else { return }
            if revealedSelection == nil || reduceMotion {
                revealedSelection = presentedSelection
            } else {
                do { try await Task.sleep(for: .milliseconds(16)) } catch { return }
                withAnimation(.easeOut(duration: 0.2)) { revealedSelection = presentedSelection }
            }
        }
        .task(id: request) {
            let animatesRows = !reduceMotion
                && viewState.presentedRequest.map { request.differsOnlyInFilters(from: $0) } == true
            // A new order, or another category, is a new list: its rows rise
            // in one after another rather than moving from where they were.
            let reordersRows = !reduceMotion && viewState.presentedRequest.map {
                request.differsOnlyInOrder(from: $0)
                    || (request.differsOnlyInFilters(from: $0) && request.switchesCategory(from: $0))
            } == true
            await viewState.prepare(request) {
                catalog.libraryFilterSnapshot(coverageMatches: viewState.coverageFilter(catalog: catalog))
            } install: { output, apply in
                guard animatesRows || reordersRows, let current = viewState.presentedOutput else { return apply() }
                let currentRows = viewState.rows(for: current, expanded: expandedFamilyIDs, styles: styleListFamilyIDs).entries
                let nextRows = viewState.rows(for: output, expanded: expandedFamilyIDs, styles: styleListFamilyIDs).entries
                let places = rowMotion.rowPlaces(currentRows)
                apply()
                if reordersRows {
                    rowMotion.reveal(nextRows, from: places, anchoring: viewState.selection)
                    return
                }
                rowMotion.play(nextRows, from: places,
                               going: LibraryRowMotion.missing(current.ids, from: output.ids),
                               coming: LibraryRowMotion.missing(output.ids, from: current.ids),
                               anchoring: viewState.selection)
            }
        }
        // The central list owns the editor; similarity shares its text.
        .overlay(alignment: .bottom) {
            if similarityContext == nil {
                previewTextEditor
                    .onGeometryChange(for: CGFloat.self) { $0.size.height } action: { bottomInset = $0 }
            }
        }
        // Labels, icons, and the editor follow the canvas: a light background
        // gets light-appearance styles even while the app is dark, and back.
        .specimenColorScheme(for: settings.previewBackgroundColor)
        .sheet(isPresented: $showsDuplicateCleanup) {
            DuplicateCleanupView(catalog: catalog, duplicates: cleanupDuplicates)
        }
        // The chosen background paints the whole font list area, so specimens
        // sit directly on it. The inspector keeps the system surface.
        .background(canvasColor)
        // Coverage depends on the preview text and the family list, so the check
        // is requested here rather than from inside the cached filter.
        .task(id: viewState.coverageRequest(catalog: catalog)) {
            guard similarityContext == nil, viewState.filtersByCoverage else { return }
            viewState.updateCoverage(catalog: catalog)
        }
        .onChange(of: viewState.quickLookRequest) { _, request in
            guard let request else { return }
            quickLook.show(catalog: catalog, viewState: viewState, settings: settings,
                           glyphs: request.glyphs, from: request.origin)
        }
        .onAppear {
            reconcileSelection()
            // A second list can show the same family in the same window.
            // Quick Look must grow from this list's native lead row.
            let motion = rowMotion
            quickLook.sourceRowFrame = { [weak motion] in
                guard let table = motion?.table, let window = table.window,
                      table.selectedRow >= 0 else { return nil }
                let rect = table.rect(ofRow: table.selectedRow).intersection(table.visibleRect)
                guard !rect.isEmpty else { return nil }
                return window.convertToScreen(table.convert(rect, to: nil))
            }
        }
        .onDisappear {
            quickLook.close()
            viewState.cancelCoverage()
            viewState.cancelPreparation()
        }
        .onChange(of: viewState.presentedRequest) { _, _ in reconcileSelection() }
        .onChange(of: visibleIDs) { _, ids in
            reconcileSelection(with: ids)
        }
        .onChange(of: viewState.selection) { _, _ in
            reconcileSelection()
        }
        .onChange(of: catalog.isLoading) { _, _ in
            reconcileSelection()
        }
    }

    /// The Mixed Fonts destination lists saved Japanese + Latin combinations
    /// instead of the library's families.
    private var isMixedSection: Bool {
        viewState.presentedRequest?.selection == .section(.mixed)
    }

    private func reconcileSelection(with ids: [FontFamily.ID]? = nil) {
        guard viewState.presentedRequest == filterRequest else { return }
        guard !catalog.isLoading || !catalog.families.isEmpty else { return }
        viewState.reconcileVisibleSelection(with: ids ?? visibleIDs)
    }

    /// The font list's selection holds family ids only. A pair selected in the
    /// Mixed Fonts section stays in the stored selection but is not offered to
    /// this list, which cannot show it.
    private var familySelection: Binding<Set<FontFamily.ID>> {
        Binding(
            get: { viewState.selection.filter { !FontPair.isSelectionID($0) } },
            set: { viewState.selection = $0 }
        )
    }

    /// A selection-based menu belongs to the List rather than a row's SwiftUI
    /// view. This avoids the extra outlined row preview on secondary-click.
    @ViewBuilder
    private func fontContextMenu(for ids: Set<FontFamily.ID>, among families: [FontFamily]) -> some View {
        // A style row acts for its family: favorites, tags, and files belong
        // to the family, and the row keeps its own activation button.
        let familyIDs = StyleSelectionID.familyIDs(in: ids)
        let targets = families.filter { familyIDs.contains($0.id) }
        let fileURLs = Array(Set(targets.flatMap(\.fileURLs))).sorted { $0.path < $1.path }
        if let family = targets.first {
            if let similarityContext, family.id != similarityContext.anchor.familyID,
               let reference = catalog.familyByID[similarityContext.anchor.familyID] {
                Button(String(localized: "Compare")) {
                    (panelOwner ?? viewState).compareSimilarFont(family, reference: reference,
                                                                 anchor: similarityContext.anchor)
                }
                Divider()
            }
            Button(String(localized: "Quick Look")) {
                if !ids.isSubset(of: viewState.selection) { viewState.selection = ids }
                quickLook.show(catalog: catalog, viewState: viewState, settings: settings)
            }
            if ids.count == 1, family.category != .symbols, family.previewFace != nil {
                Button(String(localized: "Find Similar Fonts")) {
                    let style = ids.first.flatMap { StyleSelectionID.parse($0) }
                    (panelOwner ?? viewState).showSimilarFonts(to: SimilarityAnchor(
                        familyID: family.id, postScriptName: style?.postScriptName
                    ))
                }
            }
            Divider()
            let duplicates = targets.flatMap { catalog.duplicatesByFamily[$0.id] ?? [] }
            if !duplicates.isEmpty {
                Button(String(localized: "Clean Up Duplicates…")) {
                    cleanupDuplicates = duplicates
                    showsDuplicateCleanup = true
                }
                .disabled(catalog.isLoading || catalog.isUpdatingActivation)
                Divider()
            }
            Button(String(localized: "Activate \(targets.count) Fonts")) {
                setEnabled(true, families: targets)
            }
            // Also turns a temporary activation into a lasting one.
            .disabled(catalog.isUpdatingActivation
                      || !(targets.contains(where: \.canActivate) || catalog.hasTemporaryActivation(in: targets)))

            Button(String(localized: "Activate \(targets.count) Fonts Until Quit")) {
                setEnabled(true, families: targets, temporarily: true)
            }
            .disabled(catalog.isUpdatingActivation || !targets.contains(where: \.canActivate))

            Button(String(localized: "Deactivate \(targets.count) Fonts")) {
                setEnabled(false, families: targets)
            }
            .disabled(catalog.isUpdatingActivation || !targets.contains(where: \.canDeactivate))

            Divider()

            Button {
                let added = targets.filter { !catalog.isFavorite($0) }
                catalog.setFavorite(true, families: added)
                AddFeedback.show(added, addedTo: .favorites, title: SidebarAddTarget.favorites.addedTitle)
            } label: {
                Label(String(localized: "Add to Favorites"), systemImage: "star")
            }
            .disabled(targets.allSatisfy { catalog.isFavorite($0) })

            Button {
                catalog.setFavorite(false, families: targets)
            } label: {
                Label(String(localized: "Remove from Favorites"), systemImage: "star.slash")
            }
            .disabled(!targets.contains { catalog.isFavorite($0) })

            Button {
                let added = targets.filter { !catalog.isInQuickCollection($0) }
                catalog.setInQuickCollection(true, families: added)
                AddFeedback.show(added, addedTo: .quickCollection, title: SidebarAddTarget.quickCollection.addedTitle)
            } label: {
                Label(String(localized: "Add to Quick Collection"), systemImage: "tray.and.arrow.down")
            }
            .disabled(targets.allSatisfy { catalog.isInQuickCollection($0) })

            Button {
                catalog.setInQuickCollection(false, families: targets)
            } label: {
                Label(String(localized: "Remove from Quick Collection"), systemImage: "tray.and.arrow.up")
            }
            .disabled(!targets.contains { catalog.isInQuickCollection($0) })

            Divider()

            Menu(String(localized: "Tags")) {
                if catalog.allTags.isEmpty {
                    Text(String(localized: "No Tags"))
                }
                ForEach(catalog.allTags, id: \.self) { tag in
                    Toggle(tag, isOn: tagBinding(tag, families: targets))
                }
            }

            Divider()

            Button(String(localized: "Show in Finder")) {
                catalog.revealFiles(fileURLs)
            }
            .disabled(fileURLs.isEmpty)

            Button(String(localized: "Copy Path")) {
                catalog.copyPaths(fileURLs)
            }
            .disabled(fileURLs.isEmpty)

            Divider()

            Menu(String(localized: "Copy Name")) {
                FontNameCopyItems(family: family)
            }
            .disabled(targets.count != 1)
        }
    }

    /// The pasteboard writer of a row: its font's name as plain text for other
    /// apps, and its family for the sidebar's Favorites, Quick Collection and
    /// tags. The table drags each selected row with its own item.
    private func pasteboardWriter(for row: FontLibraryRow) -> NSPasteboardItem {
        let text: String
        switch row {
        case .family(let family): text = settings.dragNameFormat.text(for: family)
        case .style(let family, let face, _): text = settings.dragNameFormat.text(for: family, face: face)
        }
        let item = NSPasteboardItem()
        item.setString(text, forType: .string)
        if let data = try? JSONEncoder().encode(FontFamilyDrag(familyIDs: [row.family.id], selectionIDs: [row.id])) {
            item.setData(data, forType: NSPasteboard.PasteboardType(UTType.typeCaseFontFamily.identifier))
        }

        let family = row.family
        let face: FontFace?
        let name: String
        switch row {
        case .family:
            face = family.previewFace
            name = family.name
        case .style(_, let styleFace, _):
            face = styleFace
            name = "\(family.name) \(styleFace.styleName)"
        }
        let specimen = settings.effectivePreviewText(for: family, entered: viewState.listPreviewText)
        let background = settings.previewBackgroundColor
        let ink = settings.previewTextColor
        FontRowDragImage.record { count in
            FontDragPreview(
                name: name, text: specimen, face: face, count: count,
                backgroundColor: background, textColor: ink
            )
        }
        return item
    }

    /// The Mixed Fonts list's selection holds pair ids only.
    private var mixedPairSelection: Binding<Set<FontFamily.ID>> {
        Binding(
            get: { viewState.selection.filter(FontPair.isSelectionID) },
            set: { viewState.selection = $0 }
        )
    }

    // MARK: - Mixed pairs

    @ViewBuilder
    private func mixedPairsContent(pairs: [FontPair], rowIDs: [FontFamily.ID]) -> some View {
        if pairs.isEmpty {
            mixedEmptyState
                .padding(.bottom, similarityContext == nil ? bottomInset : 0)
        } else {
            let rowHeight = 6 + FontLibraryRowLayout.familyHeadingHeight + 10 + settings.previewSize * 1.5 + 6
            LibraryTableView(
                rowIDs: rowIDs,
                datasetID: viewState.presentedRequest?.selection,
                selection: mixedPairSelection,
                viewState: viewState,
                rowMotion: rowMotion,
                topInset: headerInset,
                bottomInset: similarityContext == nil ? bottomInset : 0,
                appearance: tableAppearance,
                hidesSelectionHighlight: selectionTint != nil,
                isEmphasized: selectionTint == nil,
                footerNote: nil,
                metrics: LibraryRowMetrics(previewSize: settings.previewSize),
                fixedHeight: { _ in rowHeight },
                topRowInset: { _ in 4 },
                bottomRowInset: { _ in 4 },
                showsBottomSeparator: { $0 < pairs.count - 1 },
                makeRowView: { index in
                    let pair = pairs[index]
                    mixedPairRow(pair)
                        .equatable()
                        .background { AddFeedbackSource(rowID: pair.selectionID) }
                        .environment(\.isColumnRevealing, isColumnRevealing)
                        .specimenColorScheme(for: settings.previewBackgroundColor)
                },
                makeContextMenu: { ids in
                    mixedPairContextMenu(for: ids, among: pairs)
                        .environmentObject(mixedPairDraft)
                },
                onSpace: {
                    quickLook.toggle(catalog: catalog, viewState: viewState, settings: settings)
                },
                onEscape: {
                    guard quickLook.isVisible else { return false }
                    quickLook.close()
                    return true
                }
            )
            .sheet(item: $adobeExportPair) { pair in
                AdobeCompositeExportView(pair: pair, catalog: catalog)
            }
        }
    }

    @ViewBuilder
    private func mixedPairContextMenu(for ids: Set<FontFamily.ID>, among pairs: [FontPair]) -> some View {
        let targets = pairs.filter { ids.contains($0.selectionID) }
        Button(String(localized: "Quick Look")) {
            if !ids.isSubset(of: viewState.selection) { viewState.selection = ids }
            quickLook.show(catalog: catalog, viewState: viewState, settings: settings)
        }
        .disabled(targets.isEmpty)
        if let pair = targets.first, targets.count == 1 {
            EditMixedPairButton(pair: pair, open: { openWindow(id: MixedPairWindow.id) })
            EditMixedPairButton(pair: pair, duplicate: true, open: { openWindow(id: MixedPairWindow.id) })
        }
        Button(String(localized: "Export for Adobe…")) {
            adobeExportPair = targets.first
        }
        .disabled(targets.count != 1)
        Divider()
        Button(targets.count > 1 ? String(localized: "Delete \(targets.count) Pairs") : String(localized: "Delete"), role: .destructive) {
            targets.forEach(deleteMixedPair)
        }
        .disabled(targets.isEmpty)
    }

    private func mixedPairRow(_ pair: FontPair) -> MixedPairRow {
        var faces: [MixedScript: FontFace] = [:]
        for entry in pair.references {
            if let face = catalog.face(for: entry.reference) {
                faces[entry.script] = face
            }
        }
        return MixedPairRow(
            pair: pair,
            japaneseName: japaneseName(for: pair),
            latinName: latinName(for: pair),
            faces: faces,
            variations: settings.variationValues(for: Array(faces.values)),
            sourceLabel: sourceLabel(for: pair),
            previewText: settings.effectiveMixedText(entered: viewState.previewText),
            previewSize: settings.previewSize,
            previewTextColor: settings.previewTextColor,
            isSelected: viewState.selection.contains(pair.selectionID),
            selectionTint: selectionTint,
            isResolvable: faces.count == pair.references.count
        )
    }

    /// The short source labels of a pair's fonts, without repeats. System fonts
    /// carry no label, matching the font rows.
    private func sourceLabel(for pair: FontPair) -> String {
        var labels: [String] = []
        for entry in pair.references {
            guard let family = catalog.familyByID[entry.reference.familyID],
                  family.source != .system else { continue }
            let label = family.source.shortTitle
            if !labels.contains(label) { labels.append(label) }
        }
        return labels.joined(separator: " / ")
    }

    /// The saved pairs, ordered by name and narrowed by the search text, which
    /// also matches the two font names.
    @ViewBuilder
    private var mixedEmptyState: some View {
        if catalog.mixedPairs.isEmpty {
            ContentUnavailableView {
                Label(String(localized: "No mixed pairs yet"), image: "mixed.font")
            } description: {
                Text(String(localized: "Pair a Japanese font with a Latin one."))
            } actions: {
                NewMixedPairButton(catalog: catalog)
                    .labelStyle(.titleOnly)
                Button(String(localized: "Show All Fonts")) { viewState.librarySelection = .section(.all) }
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity)
        } else {
            ContentUnavailableView {
                Label(String(localized: "No pairs match"), systemImage: "line.3.horizontal.decrease.circle")
            } description: {
                Text(String(localized: "Change the search text."))
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity)
        }
    }

    private func japaneseName(for pair: FontPair) -> String {
        catalog.familyByID[pair.japanese.familyID]?.name ?? pair.japanese.postScriptName
    }

    private func latinName(for pair: FontPair) -> String {
        catalog.familyByID[pair.latin.familyID]?.name ?? pair.latin.postScriptName
    }

    private func deleteMixedPair(_ pair: FontPair) {
        let wasSelected = viewState.selection.contains(pair.selectionID)
        catalog.removeMixedPair(pair)
        if wasSelected {
            viewState.selection = []
            viewState.reconcile(with: catalog, settings: settings)
        }
    }

    private var previewTextEditor: some View {
        PreviewTextEditor(viewState: viewState)
            .padding(.horizontal, 16)
            .padding(.top, 28)
            .padding(.bottom, 16)
            .frame(maxWidth: .infinity)
    }

    /// The specimen canvas color: the chosen background, or the window color
    /// while the specimens follow the system appearance.
    private var canvasColor: Color {
        settings.previewBackgroundColor ?? Color(nsColor: .windowBackgroundColor)
    }

    /// The veil of a selected family and its styles, mixed into the canvas
    /// as a solid color: the family row's veil reaches past the row gap into
    /// the first style row, and a solid color shows no darker overlap there.
    private var groupVeilColor: Color? {
        selectionTint.map { canvasColor.mix(with: $0, by: 0.22, in: .device) }
    }

    /// Use the same selection region with the system and custom palettes.
    /// The default dark appearance gets a pure white veil; light appearance
    /// uses black so the selection remains visible on a white canvas.
    private var selectionTint: Color? {
        settings.previewTextColor ?? (canvasColorScheme == .dark ? .white : .black)
    }

    /// The appearance the specimen canvas reads as: the system's while it
    /// follows the system, otherwise derived from the chosen background.
    private var canvasColorScheme: ColorScheme {
        settings.previewBackgroundColor?.specimenColorScheme ?? colorScheme
    }


    @ViewBuilder
    private func emptyState(output: LibraryViewState.FilterOutput) -> some View {
        Group {
            if catalog.families.isEmpty && catalog.isLoading {
                VStack(spacing: 12) {
                    ProgressView()
                        .controlSize(.small)
                    Text(String(localized: "Loading fonts…"))
                        .foregroundStyle(.secondary)
                }
                .frame(maxWidth: .infinity, maxHeight: .infinity)
            } else if catalog.families.isEmpty {
                ContentUnavailableView {
                    Label(String(localized: "No fonts in the library"), systemImage: "textformat")
                } description: {
                    Text(String(localized: "Installed fonts are read automatically. Add a folder to include the font files stored on disk."))
                } actions: {
                    Button(String(localized: "Add Font Folder…")) {
                        catalog.addFolder { url in viewState.librarySelection = .folder(url) }
                    }
                    Button(String(localized: "Refresh")) { catalog.refresh() }
                }
            } else if similarityContext != nil {
                ContentUnavailableView {
                    Label(String(localized: "No similar fonts found."), systemImage: "textformat")
                }
            } else if output.sectionIsEmpty {
                ContentUnavailableView {
                    Label {
                        Text(emptySectionTitle)
                    } icon: {
                        SourceIconView(
                            icon: viewState.librarySelection.icon,
                            assetSize: 48
                        )
                    }
                } description: {
                    Text(emptySectionMessage)
                } actions: {
                    if viewState.librarySelection == .section(.local) {
                        Button(String(localized: "Add Font Folder…")) {
                            catalog.addFolder { url in viewState.librarySelection = .folder(url) }
                        }
                    }
                    Button(String(localized: "Show All Fonts")) { viewState.librarySelection = .section(.all) }
                }
            } else {
                ContentUnavailableView {
                    Label(String(localized: "No fonts match"), systemImage: "line.3.horizontal.decrease.circle")
                } description: {
                    Text(filterSummary.isEmpty ? String(localized: "Change the search text or filters.") : filterSummary)
                } actions: {
                    if hasActiveToolbarFilters {
                        Button(String(localized: "Clear Filters")) { viewState.clearFilters() }
                    }
                    if !activeCoverageText.isEmpty {
                        Button(String(localized: "Clear Preview Text")) { viewState.previewText = "" }
                    }
                }
            }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .padding(.bottom, similarityContext == nil ? bottomInset : 0)
    }

    private var filterSummary: String {
        var parts: [String] = []
        let query = viewState.searchText.trimmingCharacters(in: .whitespacesAndNewlines)
        if !query.isEmpty { parts.append(String(localized: "Search: “\(query)”")) }
        if let category = viewState.category { parts.append(String(localized: "Category: \(category.title)")) }
        if viewState.activationFilter != .all { parts.append(String(localized: "Status: \(viewState.activationFilter.title)")) }
        if !activeCoverageText.isEmpty { parts.append(String(localized: "Contains: “\(activeCoverageText)”")) }
        return parts.joined(separator: " · ")
    }

    /// The toolbar filters, excluding the always-on preview-text coverage.
    private var hasActiveToolbarFilters: Bool {
        !viewState.searchText.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
            || viewState.category != nil
            || viewState.activationFilter != .all
    }

    private var activeCoverageText: String {
        viewState.previewText.trimmingCharacters(in: .whitespacesAndNewlines)
    }

    private var emptySectionTitle: String {
        switch viewState.librarySelection {
        case .section(let section):
            if let provider = section.provider { return String(localized: "No \(provider.title)") }
            switch section {
            case .favorites: return String(localized: "No favorites yet")
            case .quickCollection: return String(localized: "The Quick Collection is empty")
            case .local: return String(localized: "No local fonts")
            case .duplicates: return String(localized: "No duplicates")
            default: return String(localized: "No fonts")
            }
        case .folder(let folder): return String(localized: "No fonts in \(folder.lastPathComponent)")
        case .systemScope(let scope): return String(localized: "No fonts for \(scope.title)")
        case .tag(let tag): return String(localized: "No fonts tagged “\(tag)”")
        case .smartFilter(let id):
            let name = catalog.smartFilter(withID: id)?.name ?? String(localized: "Smart Filter")
            return String(localized: "No fonts match “\(name)”")
        }
    }

    private var emptySectionMessage: String {
        switch viewState.librarySelection {
        case .section(let section):
            if let provider = section.provider { return provider.emptyMessage }
            switch section {
            case .favorites: return String(localized: "Select a font and click the star to keep it here.")
            case .quickCollection: return String(localized: "Gather candidates here with Add to Quick Collection in a font’s context menu, then keep them as a tag.")
            case .local: return String(localized: "Add a folder that contains font files to browse them without installing.")
            case .duplicates: return String(localized: "No font file shares a PostScript name with another file.")
            default: return String(localized: "Change the search text or filters.")
            }
        case .folder: return String(localized: "This folder does not contain any supported font files.")
        case .systemScope: return String(localized: "No fonts were found in this installation scope.")
        case .tag: return String(localized: "Assign the tag to a font from the row’s context menu, or delete the tag in the sidebar.")
        case .smartFilter: return String(localized: "No font in its destination matches the saved search and filters.")
        }
    }

    /// The window's undo manager, falling back to the key window while a
    /// context menu action is running.
    private var activeUndoManager: UndoManager? {
        environmentUndoManager ?? NSApp.keyWindow?.undoManager
    }

    /// Enables or disables the managed files behind the families and registers
    /// the change with the window's undo manager.
    private func setEnabled(_ enabled: Bool, families: [FontFamily], temporarily: Bool = false) {
        catalog.setEnabled(enabled, families: families, temporarily: temporarily, undoManager: activeUndoManager)
    }

    private func setEnabled(_ enabled: Bool, faces: [FontFace], in family: FontFamily, temporarily: Bool = false) {
        catalog.setEnabled(enabled, faces: faces, in: family, temporarily: temporarily, undoManager: activeUndoManager)
    }

    /// Toggles an existing tag on every targeted family; the menu shows a
    /// checkmark only while all of them carry it.
    private func tagBinding(_ tag: String, families: [FontFamily]) -> Binding<Bool> {
        Binding(
            get: { families.allSatisfy { catalog.hasTag(tag, in: $0) } },
            set: { isOn in
                if isOn {
                    let added = families.filter { !catalog.hasTag(tag, in: $0) }
                    catalog.saveFamiliesAsTag(name: tag, familyIDs: added.map(\.id))
                    AddFeedback.show(added, addedTo: .tag(tag), title: SidebarAddTarget.tag(tag).addedTitle)
                } else {
                    catalog.removeTag(tag, from: families)
                }
            }
        )
    }

    /// Collapsing a family hands a selection of its style rows back to the
    /// family row, so the selection stays on what the user was looking at.
    private func toggleExpanded(_ family: FontFamily) {
        guard expandedFamilyIDs.contains(family.id) else {
            // Decide between the style list and the axes panel before the
            // row opens. Opening first would draw the row at its collapsed
            // height and then snap it shut over the arriving style rows.
            Task {
                let showsStyles = await showsStyleList(for: family)
                guard !expandedFamilyIDs.contains(family.id) else { return }
                if showsStyles { styleListFamilyIDs.insert(family.id) }
                expandedFamilyIDs.insert(family.id)
            }
            return
        }
        let styleIDs = Set(family.faces.map { StyleSelectionID.make(familyID: family.id, face: $0) })
        if !viewState.selection.isDisjoint(with: styleIDs) {
            viewState.selection.subtract(styleIDs)
            viewState.selection.insert(family.id)
        }
        expandedFamilyIDs.remove(family.id)
    }

    /// Mirrors the row's own choice: a family shows its styles unless every
    /// face is an instance of a variable font. The lookups are cached, so the
    /// row repeats them without reading the files again.
    private func showsStyleList(for family: FontFamily) async -> Bool {
        guard let previewFace = family.previewFace,
              await catalog.variableInfo(for: previewFace) != nil else { return true }
        for face in family.faces where await catalog.variableInfo(for: face) == nil {
            return true
        }
        return false
    }
}

/// How the list moves when a filter — narrowing to or widening from a
/// category, activation, or the preview text's coverage — hides or shows
/// fonts. The whole
/// change runs in Core Animation on one clock, from the moment the list
/// takes its new rows: the rows that go fade where they were, the rows that
/// stay slide to their new places, and the rows that come fade in once the
/// gaps for them have opened. Nothing is redrawn or laid out while it runs.
enum LibraryRowMotion {
    /// How long a going row takes to fade, and the delay from one to the
    /// next down the list, for at most `maxSteps` rows.
    static let fadeOut = 0.22
    static let stagger = 0.025
    static let maxSteps = 8
    /// When the staying rows start to slide, if any row in view goes.
    static let slideStart = 0.14
    static let slideDuration = 0.7
    static let slideTiming = CAMediaTimingFunction(controlPoints: 0.7, 0, 0, 1)
    /// How far into the slide the coming rows start to fade in, and how long
    /// they take.
    static let fadeInAt = 0.55
    static let fadeIn = 0.3

    /// A new order: the old rows fade this fast, and after `reorderDelay`
    /// each row in view rises `reorderRise` points into place, starting
    /// `reorderStagger` after the one above, for at most `reorderMaxSteps`.
    static let reorderFadeOut = 0.15
    static let reorderDelay = 0.06
    static let reorderRise: CGFloat = 28
    static let reorderRiseDuration = 0.45
    static let reorderStagger = 0.035
    static let reorderMaxSteps = 14

    static func delay(step: Int) -> Double { Double(min(step, maxSteps)) * stagger }

    /// The ids among `ids` that are not in `others`.
    static func missing(_ ids: [FontFamily.ID], from others: [FontFamily.ID]) -> Set<FontFamily.ID> {
        Set(ids).subtracting(others)
    }
}

/// Moves the list's rows when a filter changes. See `LibraryRowMotion`.
///
/// The motion is played on pictures of the rows, over the table, while the
/// table itself stays hidden: the table re-lays and re-makes its row views
/// as rows come and go, which would undo motion set on them. When the motion
/// ends, the pictures are where the table draws its rows, and the table
/// shows again.
@MainActor
final class LibraryRowMotionState: LibraryTableOwner {
    /// The native table of this list.
    weak var table: NSTableView?
    private var stage: NSView?
    private var generation = 0

    /// Where the table's rows were drawn before a change, measured from the
    /// top of the view: the rows in view and a few screens around it, with a
    /// picture of each row in view. Farther rows keep only their order, and
    /// whether they were above or below.
    struct RowPlaces {
        var y: [FontFamily.ID: CGFloat] = [:]
        var pictures: [FontFamily.ID: (image: CGImage, frame: NSRect, family: FontFamily.ID)] = [:]
        var above: Set<FontFamily.ID> = []
        var height: CGFloat = 0
    }

    /// `rows` are the table's rows, in order.
    func rowPlaces(_ rows: [FontLibraryRow]) -> RowPlaces {
        finish()
        guard let table, table.numberOfRows == rows.count else { return RowPlaces() }
        let visible = table.visibleRect
        let range = table.rows(in: visible.insetBy(dx: 0, dy: -visible.height * 4))
        var places = RowPlaces(height: visible.height)
        places.above = Set(rows[..<min(range.location, rows.count)].lazy.map(\.id))
        for index in range.location..<min(NSMaxRange(range), rows.count) {
            let row = rows[index]
            let frame = table.rect(ofRow: index).offsetBy(dx: -visible.minX, dy: -visible.minY)
            places.y[row.id] = frame.minY
            guard frame.maxY > 0, frame.minY < visible.height,
                  let image = picture(ofRow: index, in: table) else { continue }
            places.pictures[row.id] = (image, frame, row.family.id)
        }
        return places
    }

    private func picture(ofRow index: Int, in table: NSTableView) -> CGImage? {
        guard let view = table.rowView(atRow: index, makeIfNecessary: true) else { return nil }
        view.layoutSubtreeIfNeeded()
        guard let bitmap = view.bitmapImageRepForCachingDisplay(in: view.bounds) else { return nil }
        view.cacheDisplay(in: view.bounds, to: bitmap)
        return bitmap.cgImage
    }

    /// Scrolls so the anchor row is as far from the top of the view as it
    /// was: a selected row in view, or else the topmost row in view, that
    /// stays. Rows coming or going above it then no longer push it away.
    private func keepInView(_ rows: [FontLibraryRow], from places: RowPlaces, going: Set<FontFamily.ID>,
                            anchoring: Set<FontFamily.ID>, onlyAnchoring: Bool, in scroll: NSScrollView) {
        guard let table else { return }
        let staying = places.pictures
            .filter { !going.contains($0.value.family) && $0.value.frame.minY >= 0 }
            .sorted { $0.value.frame.minY < $1.value.frame.minY }
        guard let anchor = staying.first(where: { anchoring.contains($0.key) }) ?? (onlyAnchoring ? nil : staying.first),
              let index = rows.firstIndex(where: { $0.id == anchor.key }) else { return }
        // Rows the table has not drawn have estimated heights, which become
        // exact once scrolling brings them in and moves the anchor again; a
        // few rounds settle it.
        let clip = scroll.contentView
        for _ in 0..<4 {
            var bounds = clip.bounds
            bounds.origin.y += table.rect(ofRow: index).minY - table.visibleRect.minY - anchor.value.frame.minY
            let origin = clip.constrainBoundsRect(bounds).origin
            guard abs(origin.y - clip.bounds.origin.y) > 0.5 else { return }
            clip.scroll(to: origin)
            scroll.reflectScrolledClipView(clip)
            table.window?.layoutIfNeeded()
        }
    }

    /// Ends the motion at once and shows the table.
    func finish() {
        stage?.removeFromSuperview()
        stage = nil
        table?.alphaValue = 1
    }

    /// Lays the table out with its new `rows` at once, then plays the change
    /// from `places`, where the old rows were drawn. The view keeps following
    /// the fonts being looked at: a row in view that stays, one of
    /// `anchoring` if it can, is kept where it was on screen.
    func play(_ rows: [FontLibraryRow], from places: RowPlaces,
              going: Set<FontFamily.ID>, coming: Set<FontFamily.ID>,
              anchoring: Set<FontFamily.ID> = []) {
        generation += 1
        guard let table, !places.y.isEmpty, let window = table.window,
              let scroll = table.enclosingScrollView else { return }
        window.layoutIfNeeded()
        guard table.numberOfRows == rows.count else { return }
        keepInView(rows, from: places, going: going, anchoring: anchoring, onlyAnchoring: false, in: scroll)

        let visible = table.visibleRect
        let stage = LibraryMotionStage(frame: scroll.contentView.frame)
        stage.wantsLayer = true
        scroll.addSubview(stage)
        self.stage = stage
        stage.blursUnderToolbar()
        guard let host = stage.layer else { return finish() }
        host.masksToBounds = true

        let now = CACurrentMediaTime()
        let anyGoing = places.pictures.values.contains { going.contains($0.family) }
        let slideBegin = now + (anyGoing ? LibraryRowMotion.slideStart : 0)

        func sprite(_ image: CGImage, at frame: NSRect) -> CALayer {
            let layer = CALayer()
            layer.contents = image
            layer.contentsScale = window.backingScaleFactor
            layer.frame = frame
            host.addSublayer(layer)
            return layer
        }
        // y counts downward from the top of the view. Until the slide
        // begins, the picture holds where it starts.
        func slide(_ layer: CALayer, by shift: CGFloat, to end: CGFloat = 0) {
            let slide = CABasicAnimation(keyPath: "transform.translation.y")
            slide.fromValue = end - shift
            slide.toValue = end
            slide.beginTime = slideBegin
            slide.duration = LibraryRowMotion.slideDuration
            slide.timingFunction = LibraryRowMotion.slideTiming
            slide.fillMode = .backwards
            layer.add(slide, forKey: "libraryMotion")
        }

        // Every row that stays moves by its shift, cut to at most the view's
        // height plus two rows: rows in view before and after move all the
        // way, and one from far off comes in from just past the edge instead
        // of flying across screens. Rows keep their order, and the two rows'
        // margin keeps a cut row clear of an uncut one beside it, so no row
        // overlaps another at any point of the slide.
        let range = table.rows(in: visible)
        let tallest = (range.location..<min(NSMaxRange(range), rows.count))
            .map { table.rect(ofRow: $0).height }.max() ?? 0
        let reach = visible.height + 2 * max(tallest, places.pictures.values.map(\.frame.height).max() ?? 0)
        func cut(_ shift: CGFloat) -> CGFloat { max(-reach, min(reach, shift)) }

        var drawn: Set<FontFamily.ID> = []
        var arrivals: [CALayer] = []
        var slides = false
        for index in range.location..<min(NSMaxRange(range), rows.count) {
            let row = rows[index]
            drawn.insert(row.id)
            let frame = table.rect(ofRow: index).offsetBy(dx: -visible.minX, dy: -visible.minY)
            guard let image = picture(ofRow: index, in: table) else { continue }
            let layer = sprite(image, at: frame)
            if coming.contains(row.family.id) {
                arrivals.append(layer)
                continue
            }
            let shift = places.y[row.id].map { frame.minY - $0 }
                ?? (places.above.contains(row.id) ? reach : -reach)
            let travel = cut(shift)
            guard abs(travel) > 0.5 else { continue }
            slide(layer, by: travel)
            slides = true
        }

        // The rows that were in view and are not drawn now.
        let index = Dictionary(rows.enumerated().map { ($1.id, $0) }, uniquingKeysWith: { first, _ in first })
        var step = 0
        for (id, old) in places.pictures.sorted(by: { $0.value.frame.minY < $1.value.frame.minY }) {
            if going.contains(old.family) {
                // Fades where it was, in a wave down the list.
                let layer = sprite(old.image, at: old.frame)
                layer.opacity = 0
                let fade = CABasicAnimation(keyPath: "opacity")
                fade.fromValue = 1
                fade.toValue = 0
                fade.beginTime = now + LibraryRowMotion.delay(step: step)
                fade.duration = LibraryRowMotion.fadeOut
                fade.timingFunction = CAMediaTimingFunction(name: .easeIn)
                fade.fillMode = .backwards
                layer.add(fade, forKey: "libraryMotion")
                step += 1
            } else if !drawn.contains(id), let new = index[id] {
                // Pushed out of view: slides with the others past the edge.
                let travel = cut(table.rect(ofRow: new).minY - visible.minY - old.frame.minY)
                let layer = sprite(old.image, at: old.frame)
                layer.transform = CATransform3DMakeTranslation(0, travel, 0)
                slide(layer, by: travel, to: travel)
                slides = true
            }
        }

        // The coming rows fade in, rising a little, once their gaps open.
        let fadeInBegin = slideBegin + (slides ? LibraryRowMotion.slideDuration * LibraryRowMotion.fadeInAt : 0)
        for (step, layer) in arrivals.enumerated() {
            let rise = CABasicAnimation(keyPath: "transform.translation.y")
            rise.fromValue = 8
            rise.toValue = 0
            let show = CABasicAnimation(keyPath: "opacity")
            show.fromValue = 0
            show.toValue = 1
            let group = CAAnimationGroup()
            group.animations = [rise, show]
            group.beginTime = fadeInBegin + LibraryRowMotion.delay(step: step)
            group.duration = LibraryRowMotion.fadeIn
            group.timingFunction = CAMediaTimingFunction(controlPoints: 0.2, 0, 0, 1)
            group.fillMode = .backwards
            layer.add(group, forKey: "libraryMotion")
        }

        table.alphaValue = 0
        let end = max(
            slides ? slideBegin - now + LibraryRowMotion.slideDuration : 0,
            LibraryRowMotion.fadeOut + LibraryRowMotion.delay(step: step),
            arrivals.isEmpty ? 0 : fadeInBegin - now + LibraryRowMotion.fadeIn
                + LibraryRowMotion.delay(step: arrivals.count - 1)
        )
        let current = generation
        DispatchQueue.main.asyncAfter(deadline: .now() + end) { [weak self] in
            guard let self, generation == current else { return }
            finish()
        }
    }

    /// For a new list — a new order, or another category: the old rows
    /// fade, and the rows in view rise in from below one after another, top
    /// to bottom. A selected row in view that is still listed keeps its
    /// place on screen.
    func reveal(_ rows: [FontLibraryRow], from places: RowPlaces, anchoring: Set<FontFamily.ID> = []) {
        generation += 1
        guard let table, let window = table.window, let scroll = table.enclosingScrollView else { return }
        window.layoutIfNeeded()
        guard table.numberOfRows == rows.count else { return }
        keepInView(rows, from: places, going: [], anchoring: anchoring, onlyAnchoring: true, in: scroll)

        let visible = table.visibleRect
        let stage = LibraryMotionStage(frame: scroll.contentView.frame)
        stage.wantsLayer = true
        scroll.addSubview(stage)
        self.stage = stage
        stage.blursUnderToolbar()
        guard let host = stage.layer else { return finish() }
        host.masksToBounds = true
        let now = CACurrentMediaTime()

        func sprite(_ image: CGImage, at frame: NSRect) -> CALayer {
            let layer = CALayer()
            layer.contents = image
            layer.contentsScale = window.backingScaleFactor
            layer.frame = frame
            host.addSublayer(layer)
            return layer
        }

        for old in places.pictures.values {
            let layer = sprite(old.image, at: old.frame)
            layer.opacity = 0
            let fade = CABasicAnimation(keyPath: "opacity")
            fade.fromValue = 1
            fade.toValue = 0
            fade.duration = LibraryRowMotion.reorderFadeOut
            fade.timingFunction = CAMediaTimingFunction(name: .easeOut)
            layer.add(fade, forKey: "libraryMotion")
        }

        let range = table.rows(in: visible)
        var step = 0
        for index in range.location..<min(NSMaxRange(range), rows.count) {
            guard let image = picture(ofRow: index, in: table) else { continue }
            let frame = table.rect(ofRow: index).offsetBy(dx: -visible.minX, dy: -visible.minY)
            let layer = sprite(image, at: frame)
            let rise = CABasicAnimation(keyPath: "transform.translation.y")
            rise.fromValue = LibraryRowMotion.reorderRise
            rise.toValue = 0
            let show = CABasicAnimation(keyPath: "opacity")
            show.fromValue = 0
            show.toValue = 1
            let group = CAAnimationGroup()
            group.animations = [rise, show]
            group.beginTime = now + LibraryRowMotion.reorderDelay
                + Double(min(step, LibraryRowMotion.reorderMaxSteps)) * LibraryRowMotion.reorderStagger
            group.duration = LibraryRowMotion.reorderRiseDuration
            group.timingFunction = CAMediaTimingFunction(controlPoints: 0.2, 0, 0, 1)
            group.fillMode = .backwards
            layer.add(group, forKey: "libraryMotion")
            step += 1
        }

        table.alphaValue = 0
        let end = LibraryRowMotion.reorderDelay + LibraryRowMotion.reorderRiseDuration
            + Double(min(max(step - 1, 0), LibraryRowMotion.reorderMaxSteps)) * LibraryRowMotion.reorderStagger
        let current = generation
        DispatchQueue.main.asyncAfter(deadline: .now() + end) { [weak self] in
            guard let self, generation == current else { return }
            finish()
        }
    }
}

/// The view the row pictures move on, over the list; y counts downward and
/// clicks pass through to the list.
final class LibraryMotionStage: NSView {
    override var isFlipped: Bool { true }
    override func hitTest(_ point: NSPoint) -> NSView? { nil }

    /// The pictures are drawn by `cacheDisplay`, which does not run the rows'
    /// progressive blur shader, so they would pass sharp under the toolbar.
    /// The stage blurs them instead, with the shader's curve: strongest at
    /// the panel's top edge and easing out over its control band.
    func blursUnderToolbar() {
        guard let window, let content = window.contentView, let layer else { return }
        let scale = window.backingScaleFactor
        // How far the stage's top lies below the window's top edge.
        let top = content.bounds.height - convert(bounds, to: nil).maxY - ProgressiveBlur.listTop
        let band = ProgressiveBlur.listBand
        let rows = Int((bounds.height * scale).rounded(.up))
        guard top < band, rows > 0, bounds.width > 0 else { return }
        // One column of the mask: the shader's strength, squared as the
        // shader eases it. The stage is flipped, so the filter reads the
        // image's last row at the top; the column is stored bottom up.
        var values = [UInt8](repeating: 0, count: rows)
        for row in 0..<rows {
            let distance = top + (CGFloat(row) + 0.5) / scale
            let strength = min(1, max(0, 1 - distance / band))
            values[rows - 1 - row] = UInt8((strength * strength * 255).rounded())
        }
        guard let provider = CGDataProvider(data: Data(values) as CFData),
              let column = CGImage(
                  width: 1, height: rows, bitsPerComponent: 8, bitsPerPixel: 8, bytesPerRow: 1,
                  space: CGColorSpaceCreateDeviceGray(), bitmapInfo: CGBitmapInfo(rawValue: 0),
                  provider: provider, decode: nil, shouldInterpolate: true, intent: .defaultIntent
              ) else { return }
        let mask = CIImage(cgImage: column)
            .transformed(by: CGAffineTransform(scaleX: bounds.width * scale, y: 1))
        // The shader averages over a disk of up to 14 pt; a Gaussian of half
        // that spreads about as far.
        guard let blur = CIFilter(name: "CIMaskedVariableBlur", parameters: [
            "inputMask": mask,
            kCIInputRadiusKey: 7 * scale,
        ]) else { return }
        layerUsesCoreImageFilters = true
        layer.filters = [blur]
    }
}

/// Fades and blurs a row out, or brings it into focus. List cells update
/// with animations disabled, so a fading row works out each frame from the
/// time; every other row keeps its clock paused. The structure stays the
/// same either way, so a row starting to fade keeps its drawn content.
extension EnvironmentValues {
    /// The tint of an active font's indicator: the complement of the canvas
    /// color (see `Color.activationTint`), or system green on the default
    /// canvas. An inactive one keeps a faint outline in the text color.
    @Entry var activationTint: Color = .green
}

/// The Smart Filters header's add button: the filter symbol with a plus
/// badge, in the manner of `folder.badge.plus` beside it.
private struct SmartFilterAddSymbol: View {
    var body: some View {
        Image(systemName: SmartFilter.symbolName)
            // Cut the badge's place out of the symbol, so the plus reads on
            // any canvas color without a backing fill.
            .mask {
                Rectangle()
                    .overlay(alignment: .bottomTrailing) {
                        Circle()
                            .frame(width: 10, height: 10)
                            .offset(x: 3, y: 3)
                            .blendMode(.destinationOut)
                    }
                    .compositingGroup()
            }
            .overlay(alignment: .bottomTrailing) {
                Image(systemName: "plus.circle.fill")
                    .font(.system(size: 8, weight: .bold))
                    .offset(x: 3, y: 3)
            }
            .accessibilityHidden(true)
    }
}

/// A titled run of destinations in the smart filter's Fonts In menu.
struct SmartFilterScopeGroup {
    let title: String?
    let scopes: [LibrarySelection]
}

/// Makes a smart filter: its name, its destination, and the search text,
/// category, language, tag, favorites, and status that narrow it. It opens
/// with the window's current destination and filters.
private struct SmartFilterForm: View {
    @Binding var filter: SmartFilter
    let scopeGroups: [SmartFilterScopeGroup]
    let scopeTitle: (LibrarySelection) -> String
    let tags: [String]
    let save: () -> Void
    let cancel: () -> Void
    @FocusState private var nameFocused: Bool

    var body: some View {
        VStack(alignment: .leading, spacing: 16) {
            Text(String(localized: "New Smart Filter"))
                .font(.headline)
            Form {
                LabeledContent(String(localized: "Name")) {
                    TextField(String(localized: "Name"), text: $filter.name,
                              prompt: Text(filter.suggestedName.isEmpty ? String(localized: "Smart Filter") : filter.suggestedName)
                                .foregroundStyle(.tertiary))
                        .labelsHidden()
                        .textFieldStyle(.specimen)
                        .focused($nameFocused)
                }
                // By storage key: a folder's URL can be spelled two ways, and
                // the key is how the filter keeps its destination anyway.
                Picker(String(localized: "Fonts In"), selection: $filter.scope) {
                    ForEach(Array(scopeGroups.enumerated()), id: \.offset) { index, group in
                        if index > 0 { Divider() }
                        Section {
                            ForEach(group.scopes, id: \.storageKey) { scope in
                                Text(scopeTitle(scope)).tag(scope.storageKey ?? "")
                            }
                        } header: {
                            if let title = group.title { Text(title) }
                        }
                    }
                }
                LabeledContent(String(localized: "Search")) {
                    TextField(String(localized: "Search"), text: $filter.query,
                              prompt: Text(String(localized: "Name, maker, or tag")).foregroundStyle(.tertiary))
                        .labelsHidden()
                        .textFieldStyle(.specimen)
                }
                Picker(String(localized: "Category"), selection: $filter.category) {
                    Text(String(localized: "All Categories")).tag(FontCategory?.none)
                    Divider()
                    ForEach(FontCategory.allCases) { category in
                        Text(category.title).tag(FontCategory?.some(category))
                    }
                }
                Picker(String(localized: "Language"), selection: $filter.language) {
                    Text(String(localized: "All Languages")).tag(FontLanguage?.none)
                    Divider()
                    ForEach(FontLanguage.allCases) { language in
                        Text(language.title).tag(FontLanguage?.some(language))
                    }
                }
                Picker(String(localized: "Tag"), selection: $filter.tag) {
                    Text(String(localized: "Any Tag")).tag(String?.none)
                    if !tags.isEmpty { Divider() }
                    ForEach(tags, id: \.self) { tag in
                        Text(tag).tag(String?.some(tag))
                    }
                }
                .disabled(tags.isEmpty)
                Picker(String(localized: "Status"), selection: activation) {
                    ForEach(ActivationFilter.allCases) { status in
                        Text(status.title).tag(status)
                    }
                }
                Toggle(String(localized: "Favorites Only"), isOn: favoritesOnly)
            }
            Text(String(localized: "Enter search text, or choose a condition."))
                .font(.callout)
                .foregroundStyle(.secondary)
                .opacity(filter.hasCriteria ? 0 : 1)
                .accessibilityHidden(filter.hasCriteria)
            HStack {
                Spacer()
                Button(String(localized: "Cancel"), action: cancel)
                    .keyboardShortcut(.cancelAction)
                Button(String(localized: "Save")) {
                    filter.query = filter.query.trimmingCharacters(in: .whitespacesAndNewlines)
                    if filter.name.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
                        filter.name = filter.suggestedName
                    }
                    save()
                }
                .keyboardShortcut(.defaultAction)
                .disabled(!filter.hasCriteria)
            }
        }
        .padding(24)
        .frame(width: 420)
        .defaultFocus($nameFocused, true)
    }

    private var activation: Binding<ActivationFilter> {
        Binding(get: { filter.activationFilter }, set: { filter.activation = $0.rawValue })
    }

    private var favoritesOnly: Binding<Bool> {
        Binding(get: { filter.favoritesOnly == true }, set: { filter.favoritesOnly = $0 ? true : nil })
    }
}

/// The activation indicator's temporary state, shared by family and style rows.
private enum ActivationSymbol {
    /// A filled dot inside a dashed ring: active, but not for good.
    static let temporary = "circle.dashed.inset.filled"
    static var temporaryHelp: String {
        String(localized: "Active until TypeCase quits — click to deactivate")
    }
    static var activateHelp: String {
        String(localized: "Activate — Option-click to activate until TypeCase quits")
    }
}

/// An inactive indicator's outline: the text color, faint.
private func inactiveActivationInk(_ text: Color?) -> Color {
    text?.opacity(0.4) ?? .secondary
}

private struct FontFamilyRow: View, Equatable {
    @Environment(\.activationTint) private var activationTint
    let family: FontFamily
    let isExpanded: Bool
    let isUpdatingActivation: Bool
    let previewText: String
    let previewSize: Double
    let previewTextColor: Color?
    let isSelected: Bool
    /// The selected row's veil, shared by default and custom canvas colors.
    let selectionTint: Color?
    /// Whether style rows follow this row; its veil then continues into them
    /// so a selected family reads as one block with its styles.
    let leadsStyleRows: Bool
    let groupVeilColor: Color?
    let isFavorite: Bool
    /// Every active style is active only until TypeCase quits.
    let isTemporarilyActive: Bool
    let variations: [FontFace.ID: [UInt32: Double]]
    let toggleExpanded: () -> Void
    let toggleFavorite: () -> Void
    let toggleEnabled: () -> Void
    let loadVariableInfo: (FontFace) async -> VariableFontInfo?
    let setVariation: (Double, UInt32, FontFace) -> Void
    let resetVariations: (FontFace) -> Void
    /// Reports whether the expanded family is drawn as a style list, whose
    /// styles the list then shows as rows of their own below this one.
    let showsStyleList: (Bool) -> Void
    var similarityScore: Double? = nil
    var isSimilarityReference = false
    var specimenFace: FontFace? = nil
    /// Whether the expanded row shows axis controls instead of the style list.
    @State private var expandedContent: ExpandedContent = .unknown

    private enum ExpandedContent {
        /// Still reading the faces; the row keeps its collapsed specimen.
        case unknown
        case styles
        case axes(VariableFamilyAxes)
    }

    static func == (lhs: FontFamilyRow, rhs: FontFamilyRow) -> Bool {
        lhs.family == rhs.family
            && lhs.isExpanded == rhs.isExpanded
            && lhs.isUpdatingActivation == rhs.isUpdatingActivation
            && lhs.previewText == rhs.previewText
            && lhs.previewSize == rhs.previewSize
            && lhs.previewTextColor == rhs.previewTextColor
            && lhs.isSelected == rhs.isSelected
            && lhs.selectionTint == rhs.selectionTint
            && lhs.leadsStyleRows == rhs.leadsStyleRows
            && lhs.groupVeilColor == rhs.groupVeilColor
            && lhs.isFavorite == rhs.isFavorite
            && lhs.isTemporarilyActive == rhs.isTemporarilyActive
            && lhs.variations == rhs.variations
            && lhs.similarityScore == rhs.similarityScore
            && lhs.isSimilarityReference == rhs.isSimilarityReference
            && lhs.specimenFace == rhs.specimenFace
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack(spacing: 8) {
                activationIndicator
                HStack(spacing: 8) {
                    Text(family.name)
                        .font(.body.weight(.medium))
                        .lineLimit(1)
                    Text(String(localized: "\(family.faces.count) styles"))
                        .font(.callout)
                        .foregroundStyle(.secondary)
                        .lineLimit(1)
                    if family.source != .system {
                        Text(family.source.shortTitle)
                            .font(.callout)
                            .foregroundStyle(.secondary)
                            .lineLimit(1)
                    }
                    Spacer(minLength: 8)
                    if isSimilarityReference {
                        Text(String(localized: "Reference Font"))
                            .font(.callout)
                            .foregroundStyle(.secondary)
                            .fixedSize()
                    } else if let similarityScore {
                        let score = similarityScore.formatted(.number.precision(.fractionLength(1)))
                        Text(String(localized: "Similarity \(score)"))
                            .font(.callout.monospacedDigit())
                            .foregroundStyle(.secondary)
                            .fixedSize()
                            .help(String(localized: "A 0–100 comparison score from sampled glyph shapes and width. Higher is closer; this is not a visual match percentage."))
                    }
                }
                // Only the SwiftUI-drawn text blurs under the toolbar; the
                // row's buttons are AppKit controls the shader cannot draw.
                .progressiveTopBlur(from: .libraryList, height: ProgressiveBlur.listBand)
                Button {
                    toggleFavorite()
                } label: {
                    Image(systemName: isFavorite ? "star.fill" : "star")
                }
                .buttonStyle(.borderless)
                .help(String(localized: "Favorite"))
            }
            if isExpanded {
                switch expandedContent {
                case .unknown:
                    // A recreated list can already have its saved style rows.
                    // Keep their family heading compact while restoring the
                    // classification, rather than drawing a second specimen.
                    if !leadsStyleRows { collapsedSpecimen }
                case .styles:
                    // The styles follow as their own selectable list rows.
                    EmptyView()
                case .axes(let axes):
                    VariableAxesPanel(
                        axes: axes,
                        stored: variations[axes.face.id] ?? [:],
                        previewText: previewText,
                        previewSize: previewSize,
                        previewTextColor: previewTextColor,
                        toggleExpanded: toggleExpanded,
                        setVariation: { value, tag in setVariation(value, tag, axes.face) },
                        reset: { resetVariations(axes.face) }
                    )
                }
            } else {
                collapsedSpecimen
            }
        }
        .padding(.horizontal, 12)
        .padding(.top, 6)
        .padding(.bottom, leadsStyleRows ? 4 : 6)
        // The veil fills the whole table row, even when the heading is a
        // little shorter than the row height reserved for it; otherwise a
        // gap shows between the family and its first style.
        .frame(maxHeight: .infinity, alignment: .top)
        .background {
            if isSelected, leadsStyleRows, let groupVeilColor {
                StyleGroupVeil(roundsTop: true, roundsBottom: false)
                    .fill(groupVeilColor)
            } else if isSelected, let selectionTint {
                RoundedRectangle(cornerRadius: 6, style: .continuous)
                    .fill(selectionTint.opacity(0.22))
            }
        }
        .contentShape(.rect)
        .help(isExpanded ? String(localized: "Double-click to hide styles") : String(localized: "Double-click to show styles"))
        // Double-clicking has no VoiceOver equivalent; the action names it.
        .accessibilityAction(named: isExpanded ? String(localized: "Hide Styles") : String(localized: "Show Styles"), toggleExpanded)
        .task(id: isExpanded ? family : nil) { await loadExpandedContent() }
    }

    private var collapsedSpecimen: some View {
        let face = specimenFace ?? family.previewFace
        return FontPreviewText(
            text: previewText,
            postScriptName: face?.postScriptName,
            fileURL: face?.fileURL,
            size: previewSize,
            variations: face.flatMap { variations[$0.id] },
            textColor: previewTextColor,
            cachesSingleLine: true
        )
        .frame(maxWidth: .infinity, alignment: .leading)
        .progressiveTopBlur(from: .libraryList, height: ProgressiveBlur.listBand)
    }

    /// A family is adjusted on its axes when every style is an instance of a
    /// variable font; a family mixing static files keeps the style list.
    private func loadExpandedContent() async {
        guard isExpanded, let previewFace = family.previewFace else { return }
        guard let info = await loadVariableInfo(previewFace) else {
            showStyles()
            return
        }
        var instances: [VariableInstance] = []
        for face in family.faces {
            guard let faceInfo = await loadVariableInfo(face) else {
                showStyles()
                return
            }
            instances.append(VariableInstance(face: face, values: faceInfo.currentValues))
        }
        guard !Task.isCancelled else { return }
        expandedContent = .axes(VariableFamilyAxes(face: previewFace, info: info, instances: instances))
        showsStyleList(false)
    }

    private func showStyles() {
        guard !Task.isCancelled else { return }
        expandedContent = .styles
        showsStyleList(true)
    }

    @ViewBuilder
    private var activationIndicator: some View {
        if family.isManaged {
            Button {
                toggleEnabled()
            } label: {
                Image(systemName: activationSymbol)
                    .font(.callout)
                    .foregroundStyle(activationColor)
            }
            .buttonStyle(.borderless)
            .disabled(isUpdatingActivation)
            .accessibilityLabel(activationHelp)
            .help(activationHelp)
            .frame(width: 16)
        } else {
            ActivationLock(hint: family.source.managementHint, ink: previewTextColor)
        }
    }

    private var activationSymbol: String {
        if family.isPartiallyEnabled { return "circle.lefthalf.filled" }
        if isTemporarilyActive { return ActivationSymbol.temporary }
        return family.isEnabled ? "circle.fill" : "circle"
    }

    private var activationColor: Color {
        family.isEnabled ? activationTint : inactiveActivationInk(previewTextColor)
    }

    private var activationHelp: String {
        if family.isPartiallyEnabled { return String(localized: "Some styles are disabled — click to enable all") }
        if isTemporarilyActive { return ActivationSymbol.temporaryHelp }
        return family.isEnabled ? String(localized: "Deactivate") : ActivationSymbol.activateHelp
    }

}

/// A selection veil that can leave its top or bottom square, so a family row
/// and its style rows join into one block.
private struct StyleGroupVeil: Shape {
    let roundsTop: Bool
    let roundsBottom: Bool

    func path(in rect: CGRect) -> Path {
        let top: CGFloat = roundsTop ? 6 : 0
        let bottom: CGFloat = roundsBottom ? 6 : 0
        return UnevenRoundedRectangle(
            topLeadingRadius: top,
            bottomLeadingRadius: bottom,
            bottomTrailingRadius: bottom,
            topTrailingRadius: top,
            style: .continuous
        )
        .path(in: rect)
    }
}

/// One style of an expanded family as a list row of its own, so styles can be
/// selected (with ⌘ and ⇧ as usual) and compared like families. It keeps the
/// family row's inset and selection veil, with its activation button or lock
/// and style name above the specimen.
private struct FontStyleRow: View, Equatable {
    @Environment(\.activationTint) private var activationTint
    let family: FontFamily
    let face: FontFace
    let isUpdatingActivation: Bool
    let previewText: String
    let previewSize: Double
    let previewTextColor: Color?
    let isSelected: Bool
    /// The family row is selected: the row continues its veil.
    let isFamilySelected: Bool
    /// The styles right above and below are selected too: the rows touch, so
    /// their veils join square at the shared edge.
    let isPreviousSelected: Bool
    let isNextSelected: Bool
    /// The family's last style, which closes the group's veil.
    let isLast: Bool
    let selectionTint: Color?
    let groupVeilColor: Color?
    let isTemporarilyActive: Bool
    let variations: [UInt32: Double]?
    let toggleExpanded: () -> Void
    let toggleEnabled: () -> Void

    /// Style rows sit under the family name: the activation column's width
    /// plus its spacing.
    static let indent: CGFloat = 24

    static func == (lhs: FontStyleRow, rhs: FontStyleRow) -> Bool {
        lhs.family == rhs.family
            && lhs.face == rhs.face
            && lhs.isUpdatingActivation == rhs.isUpdatingActivation
            && lhs.previewText == rhs.previewText
            && lhs.previewSize == rhs.previewSize
            && lhs.previewTextColor == rhs.previewTextColor
            && lhs.isSelected == rhs.isSelected
            && lhs.isFamilySelected == rhs.isFamilySelected
            && lhs.isPreviousSelected == rhs.isPreviousSelected
            && lhs.isNextSelected == rhs.isNextSelected
            && lhs.isLast == rhs.isLast
            && lhs.selectionTint == rhs.selectionTint
            && lhs.groupVeilColor == rhs.groupVeilColor
            && lhs.isTemporarilyActive == rhs.isTemporarilyActive
            && lhs.variations == rhs.variations
    }

    private var activationSymbol: String {
        if isTemporarilyActive { return ActivationSymbol.temporary }
        return face.isInstalled ? "circle.fill" : "circle"
    }

    private var activationHelp: String {
        if isTemporarilyActive { return ActivationSymbol.temporaryHelp }
        return face.isInstalled ? String(localized: "Deactivate") : ActivationSymbol.activateHelp
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 4) {
            HStack(spacing: 8) {
                if face.isManaged {
                    Button(action: toggleEnabled) {
                        Image(systemName: activationSymbol)
                            .font(.callout)
                            .foregroundStyle(face.isInstalled ? activationTint : inactiveActivationInk(previewTextColor))
                    }
                    .buttonStyle(.borderless)
                    .disabled(isUpdatingActivation)
                    .accessibilityLabel(activationHelp)
                    .help(activationHelp)
                    .frame(width: 16)
                } else {
                    ActivationLock(hint: lockHint, ink: previewTextColor)
                }
                Text(face.styleName)
                    .font(.callout)
                    .foregroundStyle(.secondary)
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .progressiveTopBlur(from: .libraryList, height: ProgressiveBlur.listBand)
            }
            FontPreviewText(
                text: previewText,
                postScriptName: face.postScriptName,
                fileURL: face.fileURL,
                size: previewSize,
                variations: variations,
                textColor: previewTextColor,
                cachesSingleLine: true
            )
            .frame(maxWidth: .infinity, alignment: .leading)
            .progressiveTopBlur(from: .libraryList, height: ProgressiveBlur.listBand)
        }
        .padding(.leading, 12 + Self.indent)
        .padding(.trailing, 12)
        .padding(.top, 6)
        .padding(.bottom, isLast ? 10 : 6)
        .background {
            if let selectionTint {
                ZStack {
                    if isFamilySelected, let groupVeilColor {
                        StyleGroupVeil(roundsTop: false, roundsBottom: isLast)
                            .fill(groupVeilColor)
                    }
                    // A selected style gets its own veil, inset under the
                    // family name so it reads as a part of the family.
                    if isSelected {
                        StyleGroupVeil(roundsTop: !isPreviousSelected, roundsBottom: !isNextSelected)
                            .fill(selectionTint.opacity(0.22))
                            .padding(.leading, Self.indent)
                    }
                }
            }
        }
        .contentShape(.rect)
        .help(String(localized: "Double-click to hide styles"))
    }

    /// A face outside the added folder is installed on this Mac, even when the
    /// family also has folder faces, so it stays locked.
    private var lockHint: String {
        family.source == .local && family.isManaged
            ? FontSource.system.managementHint
            : family.source.managementHint
    }
}

/// The lock shown in place of the radio button for fonts whose activation is
/// managed outside TypeCase. The fixed width keeps names aligned in both the
/// family row and its expanded style rows.
private struct ActivationLock: View {
    let hint: String
    let ink: Color?

    var body: some View {
        // The lock only says the row cannot be toggled here, so it stays
        // quiet in the text color instead of taking the active tint.
        Image(systemName: "lock.fill")
            .font(.callout)
            .foregroundStyle((ink ?? .primary).opacity(0.45))
            .help(hint)
            .frame(width: 16)
    }
}

/// A named instance of a variable family and its own axis coordinates.
private struct VariableInstance: Identifiable {
    let face: FontFace
    let values: [UInt32: Double]

    var id: FontFace.ID { face.id }
}

/// The axes an expanded variable family is adjusted on. The adjustments are
/// stored on the preview face, the one the collapsed row and inspector draw.
private struct VariableFamilyAxes {
    let face: FontFace
    let info: VariableFontInfo
    let instances: [VariableInstance]
}

/// The expanded row of a variable family: a live specimen, the named
/// instances to start from, and a slider per axis.
private struct VariableAxesPanel: View {
    let axes: VariableFamilyAxes
    /// The stored adjustments of the preview face; empty at its own instance.
    let stored: [UInt32: Double]
    let previewText: String
    let previewSize: Double
    let previewTextColor: Color?
    let toggleExpanded: () -> Void
    let setVariation: (Double, UInt32) -> Void
    let reset: () -> Void

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            FontPreviewText(
                text: previewText,
                postScriptName: axes.face.postScriptName,
                fileURL: axes.face.fileURL,
                size: previewSize,
                variations: stored.isEmpty ? nil : stored,
                textColor: previewTextColor,
                cachesSingleLine: true
            )
            .frame(maxWidth: .infinity, alignment: .leading)

            HStack(spacing: 8) {
                if axes.instances.count > 1 {
                    ScrollView(.horizontal, showsIndicators: false) {
                        HStack(spacing: 6) {
                            ForEach(axes.instances) { instance in
                                instanceButton(instance)
                            }
                        }
                    }
                } else {
                    Spacer(minLength: 0)
                }
                Button(String(localized: "Reset")) { reset() }
                    .controlSize(.small)
                    .disabled(stored.isEmpty)
                    .help(String(localized: "Return to the style's own axis values"))
            }

            // Axes flow into as many columns as the row is wide, so wide
            // windows show them side by side instead of leaving the right
            // half empty.
            LazyVGrid(
                columns: [GridItem(.adaptive(minimum: 280), spacing: 40, alignment: .leading)],
                alignment: .leading,
                spacing: 10
            ) {
                ForEach(axes.info.axes) { axis in
                    axisRow(axis)
                }
            }
            .padding(.top, 6)
            .padding(.bottom, 4)
        }
    }

    /// One axis: its name, a slider, and a field to type an exact value.
    private func axisRow(_ axis: VariableFontAxis) -> some View {
        HStack(spacing: 8) {
            Text(axis.name)
                .font(.callout)
                .foregroundStyle(.secondary)
                .lineLimit(1)
                .truncationMode(.tail)
                .frame(width: 88, alignment: .leading)
                .help(axis.tagString)
            Slider(value: binding(for: axis), in: axis.minimum...axis.maximum)
                .controlSize(.small)
                .labelsHidden()
                .accessibilityLabel(axis.name)
            AxisValueField(
                axis: axis,
                value: value(for: axis),
                display: valueText,
                commit: { setVariation($0, axis.tag) }
            )
        }
    }

    /// Starts from a named instance: the preview face's own instance clears
    /// the adjustments, any other copies its coordinates onto the shared axes.
    @ViewBuilder
    private func instanceButton(_ instance: VariableInstance) -> some View {
        let button = Button(instance.face.styleName) {
            if instance.face.id == axes.face.id {
                reset()
            } else {
                for axis in axes.info.axes {
                    if let value = instance.values[axis.tag] { setVariation(value, axis.tag) }
                }
            }
        }
        .controlSize(.small)
        if matches(instance) {
            button.buttonStyle(.borderedProminent)
        } else {
            button.buttonStyle(.bordered)
        }
    }

    private func matches(_ instance: VariableInstance) -> Bool {
        axes.info.axes.allSatisfy { axis in
            let target = instance.values[axis.tag] ?? axis.defaultValue
            return abs(value(for: axis) - target) < 0.5
        }
    }

    private func value(for axis: VariableFontAxis) -> Double {
        stored[axis.tag] ?? axes.info.currentValues[axis.tag] ?? axis.defaultValue
    }

    private func binding(for axis: VariableFontAxis) -> Binding<Double> {
        Binding(
            get: { value(for: axis) },
            // Typed values can fall outside the axis.
            set: { setVariation(min(max($0, axis.minimum), axis.maximum), axis.tag) }
        )
    }

    private func valueText(_ value: Double) -> String {
        value.rounded() == value ? String(Int(value)) : String(format: "%.1f", value)
    }
}

/// The exact value of one axis. Only a number can be typed; it is applied,
/// within the axis, on Return or when the field loses focus, and anything
/// that doesn't read as a number returns to the current value.
private struct AxisValueField: View {
    let axis: VariableFontAxis
    let value: Double
    let display: (Double) -> String
    let commit: (Double) -> Void

    @State private var text = ""
    @FocusState private var isFocused: Bool

    var body: some View {
        TextField(axis.name, text: $text)
            .textFieldStyle(.plain)
            .font(.callout)
            .monospacedDigit()
            .multilineTextAlignment(.trailing)
            .labelsHidden()
            .frame(width: 44)
            .focused($isFocused)
            .help("\(display(axis.minimum))–\(display(axis.maximum))")
            .accessibilityLabel(axis.name)
            .onAppear { text = display(value) }
            .onChange(of: value) { _, newValue in
                if !isFocused { text = display(newValue) }
            }
            .onChange(of: text) { _, newText in
                let filtered = Self.numeric(newText)
                if filtered != newText { text = filtered }
            }
            .onChange(of: isFocused) { _, focused in
                if !focused { apply() }
            }
            .onSubmit(apply)
            .onExitCommand {
                text = display(value)
                isFocused = false
            }
    }

    private func apply() {
        if let typed = Double(text) {
            let clamped = min(max(typed, axis.minimum), axis.maximum)
            if clamped != value { commit(clamped) }
            text = display(clamped)
        } else {
            text = display(value)
        }
    }

    /// Keeps digits, one decimal point, and a minus sign at the start.
    private static func numeric(_ text: String) -> String {
        var result = ""
        for character in text {
            if character.isASCII, character.isNumber {
                result.append(character)
            } else if character == "." || character == "．", !result.contains(".") {
                result.append(".")
            } else if character == "-" || character == "−", result.isEmpty {
                result.append("-")
            }
        }
        return result
    }
}

/// Stores an element's latest global frame without invalidating SwiftUI state
/// during column animations or scrolling.
@MainActor
private final class InspectorFrameBox {
    var rect: CGRect = .zero
}

private struct FontInspector: View, Equatable {
    @Bindable var catalog: FontCatalog
    @Bindable var viewState: LibraryViewState
    let isVisible: Bool
    let isSettled: Bool
    @Environment(AppSettings.self) private var settings
    @State private var missingCharacters: MissingCharactersState?
    @State private var variableAxes: VariableAxesState?
    @State private var metadata: MetadataState?
    @State private var browseGlyphsFrame = InspectorFrameBox()
    @State private var mixedPreviewFrame = InspectorFrameBox()

    static func == (lhs: Self, rhs: Self) -> Bool {
        lhs.catalog === rhs.catalog
            && lhs.viewState === rhs.viewState
            && lhs.isVisible == rhs.isVisible
            && lhs.isSettled == rhs.isSettled
    }

    /// The size of the inspector's specimen; also the point size the variable
    /// axis values are read at, so the sliders match what the specimen shows.
    private static let previewSize = FontCatalog.variableInfoSize

    private struct VariableAxesState {
        let key: GlyphInventoryKey
        let info: VariableFontInfo
    }

    private struct MetadataState {
        let key: GlyphInventoryKey
        let metadata: FontNameTable.Metadata
    }

    private struct MissingCharactersState {
        let key: MissingCharactersKey
        let characters: [String]
    }

    var body: some View {
        if !isVisible {
            Color.clear
        } else if let pair = catalog.mixedPair(for: viewState.focusedSelection) {
            mixedPairInspector(pair)
        } else if let family = catalog.family(for: viewState.inspectorSelection) {
            let face = family.previewFace
            let key = face.map { catalog.glyphInventoryKey(for: $0) }
            let sample = previewText(for: family)
            let missingKey = MissingCharactersKey(face: key, text: sample)
            let activeMetadata = metadata?.key == key ? metadata?.metadata
                : catalog.cachedMetadata(forPostScriptName: face?.postScriptName, fileURL: face?.fileURL)
            ScrollView {
                VStack(alignment: .leading, spacing: 20) {
                    HStack(alignment: .top, spacing: 8) {
                        VStack(alignment: .leading, spacing: 4) {
                            Text(family.name)
                                .font(.title3.weight(.semibold))
                                .textSelection(.enabled)
                            if family.localizedName != family.name {
                                Text(family.localizedName)
                                    .foregroundStyle(.secondary)
                                    .textSelection(.enabled)
                            }
                            Text(family.manufacturer == "Unknown" ? String(localized: "Unknown") : family.manufacturer)
                                .foregroundStyle(.secondary)
                                .textSelection(.enabled)
                        }

                        Spacer(minLength: 8)

                        // Both header actions share one row and a 24 pt slot so
                        // they line up. A Menu ignores a dimmed foreground
                        // style, so neither label sets one.
                        HStack(spacing: 2) {
                            if let duplicates = catalog.duplicatesByFamily[family.id] {
                                DuplicateFilesSection(catalog: catalog, duplicates: duplicates)
                            }

                            Menu {
                                FontNameCopyItems(family: family)
                            } label: {
                                InspectorHeaderIcon(Image(systemName: "doc.on.doc"), title: String(localized: "Copy Name"))
                            }
                            .menuStyle(.button)
                            .buttonStyle(.borderless)
                            .menuIndicator(.hidden)
                            .fixedSize()
                            .frame(width: 24, height: 24)
                            .help(String(localized: "Copy the font names"))
                        }
                    }

                    // The inspector's specimen always follows the system
                    // appearance; the chosen specimen colors paint the list.
                    FontPreviewText(
                        text: sample,
                        postScriptName: face?.postScriptName,
                        fileURL: face?.fileURL,
                        size: Self.previewSize,
                        lines: 2,
                        variations: settings.variationValues(for: face)
                    )

                    if let missingCharacters,
                       missingCharacters.key == missingKey,
                       !missingCharacters.characters.isEmpty {
                        missingCharactersNotice(missingCharacters.characters)
                    }

                    inspectorDetail(String(localized: "Classification"), family.category.title)
                    inspectorDetail(String(localized: "Language"), family.languageDescription)
                    inspectorDetail(String(localized: "Styles"), "\(family.faces.count)")

                    inspectorDetail(String(localized: "Glyphs")) {
                        HStack {
                            Text(activeMetadata?.glyphCount?.formatted() ?? "—")
                                .font(.callout)
                                .textSelection(.enabled)
                            Spacer(minLength: 12)
                            Button {
                                viewState.quickLookRequest = QuickLookRequest(glyphs: true, origin: browseGlyphsFrame.rect)
                            } label: {
                                WorkingLabel(String(localized: "Browse Glyphs"), working: viewState.isPreparingQuickLook)
                            }
                            .disabled(viewState.isPreparingQuickLook)
                            .controlSize(.small)
                            // Quick Look grows out of the button.
                            .onGeometryChange(for: CGRect.self) { $0.frame(in: .global) } action: {
                                browseGlyphsFrame.rect = $0
                            }
                            .disabled(face == nil)
                            .help(String(localized: "Show every character this font can display"))
                        }
                    }

                    if let face, let variableAxes,
                       variableAxes.key == key,
                       !variableAxes.info.axes.isEmpty {
                        variableAxesSection(face: face, info: variableAxes.info)
                    }

                    Divider()

                    // Where to manage an unmanaged font is shown on the
                    // row's lock icon, so the inspector names the source only.
                    inspectorDetail(String(localized: "Source"), family.source.title)

                    if let activeMetadata {
                        metadataSection(activeMetadata)
                    }
                }
                .padding(20)
            }
            .task(id: InspectorSettledKey(isSettled: isSettled, value: missingKey)) {
                guard isSettled else { return }
                let missing = await catalog.missingCharacters(in: sample, for: family)
                guard !Task.isCancelled, !missing.isEmpty else { return }
                missingCharacters = MissingCharactersState(key: missingKey, characters: missing)
            }
            .task(id: InspectorSettledKey(isSettled: isSettled, value: key)) {
                guard isSettled, let face, let key, variableAxes?.key != key else { return }
                guard let info = await catalog.variableInfo(for: face), !Task.isCancelled else { return }
                variableAxes = VariableAxesState(key: key, info: info)
            }
            .task(id: InspectorSettledKey(isSettled: isSettled, value: key)) {
                guard isSettled, activeMetadata == nil, let face, let key else { return }
                let loaded = await catalog.fontMetadata(
                    forPostScriptName: face.postScriptName, fileURL: face.fileURL
                )
                guard !Task.isCancelled, let loaded else { return }
                metadata = MetadataState(key: key, metadata: loaded)
            }
        } else {
            ContentUnavailableView(String(localized: "Select a font"), systemImage: "textformat")
        }
    }

    // MARK: - Mixed pair

    /// The inspector for a saved pair: its fonts and a specimen that draws each
    /// part of the text with its own face.
    private func mixedPairInspector(_ pair: FontPair) -> some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 20) {
                Text(FontPair.defaultName(
                    japanese: pairName(for: pair.japanese),
                    latin: pairName(for: pair.latin)
                ))
                .font(.title3.weight(.semibold))
                .textSelection(.enabled)

                MixedFontPreview(
                    text: settings.effectiveMixedText(entered: viewState.previewText),
                    size: Self.previewSize,
                    lines: 2,
                    fonts: fonts(for: pair),
                    typesetting: pair.options
                )

                Group {
                    ForEach(pair.references, id: \.script) { entry in
                        inspectorDetail(entry.script.title, pairName(for: entry.reference))
                    }
                }

                if pair.references.contains(where: { !catalog.canResolve($0.reference) }) {
                    Label(String(localized: "One of the fonts is no longer in the library."), systemImage: "exclamationmark.triangle")
                        .font(.callout)
                        .foregroundStyle(.secondary)
                }

                Divider()

                Button(String(localized: "Quick Look")) {
                    viewState.quickLookRequest = QuickLookRequest(origin: mixedPreviewFrame.rect)
                }
                .onGeometryChange(for: CGRect.self) { $0.frame(in: .global) } action: { mixedPreviewFrame.rect = $0 }

                EditMixedPairButton(pair: pair)
                EditMixedPairButton(pair: pair, duplicate: true)
                AdobeCompositeExportButton(pair: pair, catalog: catalog)

                Button(String(localized: "Delete Pair"), role: .destructive) {
                    catalog.removeMixedPair(pair)
                    viewState.selection = []
                    viewState.reconcile(with: catalog, settings: settings)
                }
            }
            .padding(20)
        }
    }

    /// The pair's faces as drawable specs, keyed by the part they draw.
    private func fonts(for pair: FontPair) -> [MixedScript: PreviewFaceSpec] {
        pair.references.reduce(into: [:]) { result, entry in
            let face = catalog.face(for: entry.reference)
            let name = face?.postScriptName ?? entry.reference.postScriptName
            result[entry.script] = PreviewFaceSpec(
                postScriptName: name,
                fileURL: face?.fileURL,
                variations: settings.variationValues(for: name),
                features: pair.options.features(for: entry.script)
            )
        }
    }

    private func pairName(for reference: FontFaceReference) -> String {
        guard let family = catalog.familyByID[reference.familyID] else { return reference.postScriptName }
        guard let face = family.faces.first(where: { $0.postScriptName == reference.postScriptName }) else {
            return family.name
        }
        return "\(family.name) \(face.styleName)"
    }

    // MARK: - File metadata

    /// The details read from the font file: version, glyph count, embedding
    /// permission, designer, and the legal notices. Fields the file does not
    /// carry are omitted.
    @ViewBuilder
    private func metadataSection(_ metadata: FontNameTable.Metadata) -> some View {
        let hasSummary = metadata.versionNumber != nil
            || metadata.embedding != nil
            || metadata.designer != nil
        if hasSummary {
            Group {
                if let version = metadata.versionNumber {
                    inspectorDetail(String(localized: "Version"), version)
                }
                if let embedding = metadata.embedding {
                    inspectorDetail(String(localized: "Embedding"), embedding.title)
                }
                if let designer = metadata.designer {
                    inspectorDetail(String(localized: "Designer"), designer)
                }
            }
        }
        if let copyright = metadata.copyright {
            inspectorDetail(String(localized: "Copyright"), copyright, lineLimit: 4)
        }
        if let license = metadata.license, license != metadata.copyright {
            inspectorDetail(String(localized: "License"), license, lineLimit: 4)
        }
    }

    private func inspectorDetail<Content: View>(
        _ title: String,
        @ViewBuilder content: () -> Content
    ) -> some View {
        VStack(alignment: .leading, spacing: 2) {
            Text(title)
                .font(.callout)
                .foregroundStyle(.secondary)
            content()
        }
        .frame(maxWidth: .infinity, alignment: .leading)
    }

    private func inspectorDetail(
        _ title: String,
        _ text: String,
        lineLimit: Int? = nil
    ) -> some View {
        inspectorDetail(title) {
            Text(text)
                .font(.callout)
                .textSelection(.enabled)
                .lineLimit(lineLimit)
                .help(text)
        }
    }

    // MARK: - Variable axes

    private func variableAxesSection(face: FontFace, info: VariableFontInfo) -> some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack {
                Text(String(localized: "Variable Axes"))
                    .font(.headline)
                Spacer(minLength: 8)
                Button(String(localized: "Reset")) {
                    settings.resetVariations(for: face.postScriptName)
                }
                .controlSize(.small)
                .disabled(settings.variationValues(for: face.postScriptName).isEmpty)
                .help(String(localized: "Return to the style's own axis values"))
            }
            ForEach(info.axes) { axis in
                let binding = axisBinding(axis, face: face, info: info)
                VStack(alignment: .leading, spacing: 2) {
                    HStack {
                        Text(axis.name)
                            .lineLimit(1)
                        Spacer(minLength: 8)
                        Text(axisValueText(binding.wrappedValue))
                            .monospacedDigit()
                            .foregroundStyle(.secondary)
                    }
                    .font(.callout)
                    Slider(value: binding, in: axis.minimum...axis.maximum)
                        .controlSize(.small)
                        .labelsHidden()
                        .accessibilityLabel(axis.name)
                }
            }
        }
    }

    /// The slider value: the stored adjustment, the instance's own coordinate,
    /// or the axis default.
    private func axisBinding(_ axis: VariableFontAxis, face: FontFace, info: VariableFontInfo) -> Binding<Double> {
        Binding(
            get: {
                settings.variationValues(for: face.postScriptName)[axis.tag]
                    ?? info.currentValues[axis.tag]
                    ?? axis.defaultValue
            },
            set: { settings.setVariation($0, tag: axis.tag, for: face.postScriptName) }
        )
    }

    private func axisValueText(_ value: Double) -> String {
        value.rounded() == value ? String(Int(value)) : String(format: "%.1f", value)
    }

    private func previewText(for family: FontFamily) -> String {
        settings.effectivePreviewText(for: family, entered: viewState.previewText)
    }

    /// Characters of the preview text the selected font cannot display. The
    /// inspector is the only place missing coverage is surfaced; list rows stay
    /// unmarked.
    private func missingCharactersNotice(_ missingCharacters: [String]) -> some View {
        let visible = missingCharacters.prefix(16)
        let remaining = missingCharacters.count - visible.count
        let list = visible.joined(separator: " ")
        return Label {
            Text(remaining > 0
                ? String(localized: "Missing characters: \(list) … (+\(remaining))")
                : String(localized: "Missing characters: \(list)"))
        } icon: {
            Image(systemName: "exclamationmark.triangle")
        }
        .font(.callout)
        .foregroundStyle(.secondary)
        .textSelection(.enabled)
        .help(String(localized: "The selected font cannot display these characters of the preview text"))
    }
}

/// Re-checks the inspector's missing characters only when the font or the
/// preview text changes.
private struct MissingCharactersKey: Equatable {
    let face: GlyphInventoryKey?
    let text: String
}

/// Defers async inspector loads until the open slide animation settles so
/// metadata insertion never stutters the reveal.
private struct InspectorSettledKey<Value: Equatable>: Equatable {
    let isSettled: Bool
    let value: Value
}

/// The icon-only label of the inspector header's actions, one size for both.
private struct InspectorHeaderIcon: View {
    let image: Image
    let title: String

    init(_ image: Image, title: String) {
        self.image = image
        self.title = title
    }

    var body: some View {
        Label { Text(title) } icon: { image }
            .labelStyle(.iconOnly)
            .font(.system(size: 14, weight: .regular))
            .imageScale(.medium)
            .frame(width: 24, height: 24)
            .contentShape(Rectangle())
    }
}

/// A compact entry point to review duplicate files in the cleanup sheet.
private struct DuplicateFilesSection: View {
    @Bindable var catalog: FontCatalog
    let duplicates: [FontDuplicate]
    @State private var showsCleanup = false

    var body: some View {
        Button { showsCleanup = true } label: {
            // The 14 pt cut keeps its strokes on whole pixels beside doc.on.doc.
            InspectorHeaderIcon(Image("font.duplicate.small"), title: String(localized: "Duplicates"))
                // A borderless button draws its icon in the secondary color;
                // the Copy Name menu beside it draws in the primary one.
                .foregroundStyle(.primary)
        }
        .buttonStyle(.plain)
        .fixedSize()
        .frame(width: 24, height: 24)
        .disabled(catalog.isLoading || catalog.isUpdatingActivation)
        .help(String(localized: "Clean Up Duplicates…"))
        .sheet(isPresented: $showsCleanup) {
            DuplicateCleanupView(catalog: catalog, duplicates: duplicates)
        }
    }
}

/// A Quick Look comparison row's style name, shared by the style menu and
/// single-style families so both sit at the same inset and tint.
struct ComparisonStyleLabel: View {
    let style: String
    let inkColor: Color
    let showsChevron: Bool
    @State private var hovering = false

    var body: some View {
        HStack(spacing: 3) {
            Text(style)
                .font(.system(size: 12))
                .lineLimit(1)
            if showsChevron {
                Image(systemName: "chevron.down")
                    .font(.system(size: 7, weight: .bold))
                    .opacity(hovering ? 1 : 0.7)
            }
        }
        .foregroundStyle(inkColor.opacity(showsChevron && hovering ? 0.85 : 0.5))
        .padding(.horizontal, 6)
        .padding(.vertical, 2)
        .background {
            if showsChevron {
                Capsule()
                    .fill(inkColor.opacity(hovering ? 0.1 : 0))
            }
        }
        .contentShape(.capsule)
        .onHover { if showsChevron { hovering = $0 } }
        .animation(.easeOut(duration: 0.12), value: hovering)
    }
}

#Preview {
    ContentView()
        .environment(FontCatalog())
        .environment(AppSettings())
        .environmentObject(MixedPairDraft())
}

/// The open library windows, so app-wide commands and alerts reach exactly one
/// of them even while another window (Settings, a mixed pair) is key.
@MainActor
enum LibraryWindows {
    static let id = "library"
    private static let windows = NSHashTable<NSWindow>.weakObjects()

    static func register(_ window: NSWindow) {
        windows.add(window)
    }

    /// The library window nearest the front, or nil when none is open.
    static var frontmost: NSWindow? {
        NSApp.orderedWindows.first { windows.contains($0) && $0.isVisible }
    }
}

/// Reports the hosting `NSWindow` so menu commands can be routed to the key window.
private struct WindowAccessor: NSViewRepresentable {
    let onWindow: (NSWindow?) -> Void

    func makeNSView(context: Context) -> Probe {
        let view = Probe()
        DispatchQueue.main.async { onWindow(view.window) }
        return view
    }

    func updateNSView(_ nsView: Probe, context: Context) {
        nsView.hideTitle()
        DispatchQueue.main.async { onWindow(nsView.window) }
    }

    final class Probe: NSView {
        private var titleObservation: NSKeyValueObservation?

        override func viewDidMoveToWindow() {
            super.viewDidMoveToWindow()
            titleObservation = nil
            hideTitle()
            titleObservation = window?.observe(\.titleVisibility, options: [.new]) { window, _ in
                MainActor.assumeIsolated {
                    if window.titleVisibility != .hidden {
                        window.titleVisibility = .hidden
                    }
                }
            }
        }

        // Apply synchronously before drawing; only the SwiftUI state callback
        // above is deferred to avoid publishing changes during a view update.
        func hideTitle() {
            if let window, window.titleVisibility != .hidden {
                window.titleVisibility = .hidden
            }
        }
    }
}

/// Sidebar rows keep their icons neutral; the accent color stays reserved for
/// selection and activation states.
private struct SidebarLabel: View {
    @Environment(AppSettings.self) private var settings
    let title: String
    let icon: SourceIcon
    /// The row fonts can be added to. Each arrival there briefly bounces
    /// the icon and draws it in the full label color, so the row shows that
    /// something just arrived in it.
    var pulseTarget: SidebarAddTarget?
    @State private var isPulsing = false

    /// Read here rather than handed down: the sidebar's rows are built
    /// lazily and never see a count their parent passes them change.
    private var pulse: Int {
        pulseTarget.map { SidebarArrivals.shared.count(for: $0) } ?? 0
    }

    init(title: String, systemImage: String) {
        self.title = title
        self.icon = .symbol(systemImage)
    }

    init(title: String, icon: SourceIcon, pulseTarget: SidebarAddTarget? = nil) {
        self.title = title
        self.icon = icon
        self.pulseTarget = pulseTarget
    }

    private var ink: Color {
        settings.previewTextColor ?? Color(nsColor: .labelColor)
    }

    private var mutedInk: Color {
        settings.previewTextColor?.opacity(0.6) ?? Color(nsColor: .secondaryLabelColor)
    }

    var body: some View {
        Label {
            Text(title)
                .foregroundStyle(ink)
        } icon: {
            SidebarIcon(icon: icon)
                .foregroundStyle(isPulsing ? ink : mutedInk)
                .symbolEffect(.bounce, options: .nonRepeating, value: pulse)
        }
        .task(id: pulse) {
            guard pulse > 0 else { return }
            withAnimation(.easeOut(duration: 0.12)) { isPulsing = true }
            try? await Task.sleep(for: .seconds(0.6))
            guard !Task.isCancelled else { return }
            withAnimation(.easeOut(duration: 0.4)) { isPulsing = false }
        }
        // Every navigation label, nested or not, uses the AppKit system size.
        .font(.system(size: NSFont.systemFontSize))
    }
}

/// Lets a sidebar row take font rows dragged from the library. While a drag
/// hovers over it, the whole row is shaded in the shape of its selection, and
/// dropping draws the card into the row's icon.
/// Without an action the row is unchanged.
private struct FamilyDropTarget: ViewModifier {
    @Environment(AppSettings.self) private var settings
    var target: SidebarAddTarget? = nil
    var isSelected = false
    let perform: (@MainActor @Sendable ([FontFamilyDrag]) -> Bool)?
    @State private var isTargeted = false
    @State private var isCatching = false
    @State private var dropPulse = 0

    private var highlightOpacity: Double {
        if isCatching { return isSelected ? 0.14 : 0.22 }
        if isTargeted && !isSelected { return 0.14 }
        return 0
    }

    func body(content: Content) -> some View {
        if let perform {
            content
                .background {
                    // In the shape of the selection, which already shades a
                    // selected row; shading it again would double the fill.
                    RoundedRectangle(cornerRadius: SidebarRowStyle.cornerRadius, style: .continuous)
                        .fill((settings.previewTextColor ?? Color(nsColor: .labelColor))
                            .opacity(highlightOpacity))
                        .animation(
                            .easeOut(duration: isCatching ? 0.08 : (isTargeted ? 0.12 : 0.26)),
                            value: highlightOpacity
                        )
                        // The row is also where fonts added to it fly to.
                        .background { if let target { SidebarAddAnchor(target: target) } }
                        .padding(.horizontal, SidebarRowStyle.inset)
                }
                .overlay {
                    FamilyDropReceiver(isTargeted: $isTargeted) { drops, cardScreenRect in
                        isTargeted = false
                        dropPulse += 1
                        if let target {
                            AddFeedback.absorbDrop(into: target, from: cardScreenRect)
                        }
                        _ = perform(drops)
                    }
                    .padding(.horizontal, SidebarRowStyle.inset)
                }
                .task(id: dropPulse) {
                    guard dropPulse > 0 else { return }
                    isCatching = true
                    try? await Task.sleep(for: .seconds(0.11))
                    guard !Task.isCancelled else { return }
                    isCatching = false
                }
                .onDisappear {
                    isTargeted = false
                    isCatching = false
                }
        } else {
            content
        }
    }
}

/// AppKit dragging destination for sidebar rows: suppresses the system's own
/// drop animation and hands the card's exact screen frame to `AddFeedback`,
/// which draws it into the row's icon. Inactive (`hitTest == nil`) whenever
/// no font drag is in flight.
private struct FamilyDropReceiver: NSViewRepresentable {
    @Binding var isTargeted: Bool
    let onDrop: @MainActor ([FontFamilyDrag], NSRect?) -> Void

    func makeNSView(context: Context) -> DropView {
        let view = DropView()
        view.onTargetedChange = { targeted in
            if isTargeted != targeted { isTargeted = targeted }
        }
        view.onDrop = onDrop
        return view
    }

    func updateNSView(_ view: DropView, context: Context) {
        view.onTargetedChange = { targeted in
            if isTargeted != targeted { isTargeted = targeted }
        }
        view.onDrop = onDrop
    }

    final class DropView: NSView {
        private static let dragType = NSPasteboard.PasteboardType(UTType.typeCaseFontFamily.identifier)
        var onTargetedChange: ((Bool) -> Void)?
        var onDrop: (@MainActor ([FontFamilyDrag], NSRect?) -> Void)?

        override init(frame frameRect: NSRect) {
            super.init(frame: frameRect)
            registerForDraggedTypes([Self.dragType])
        }

        required init?(coder: NSCoder) { fatalError() }

        override func hitTest(_ point: NSPoint) -> NSView? {
            FontRowDragImage.isDragging ? super.hitTest(point) : nil
        }

        private func accepts(_ sender: any NSDraggingInfo) -> Bool {
            sender.draggingPasteboard.types?.contains(Self.dragType) == true
        }

        override func draggingEntered(_ sender: any NSDraggingInfo) -> NSDragOperation {
            guard accepts(sender) else { return [] }
            sender.animatesToDestination = false
            if let window { AddFeedback.prepareForDrop(in: window) }
            onTargetedChange?(true)
            return .copy
        }

        override func draggingUpdated(_ sender: any NSDraggingInfo) -> NSDragOperation {
            guard accepts(sender) else { return [] }
            sender.animatesToDestination = false
            return .copy
        }

        override func draggingExited(_ sender: (any NSDraggingInfo)?) {
            if let window { AddFeedback.cancelDrop(in: window) }
            onTargetedChange?(false)
        }

        override func prepareForDragOperation(_ sender: any NSDraggingInfo) -> Bool {
            accepts(sender)
        }

        override func performDragOperation(_ sender: any NSDraggingInfo) -> Bool {
            let items = sender.draggingPasteboard.pasteboardItems ?? []
            let drops: [FontFamilyDrag] = items.compactMap { item in
                guard let data = item.data(forType: Self.dragType) else { return nil }
                return try? JSONDecoder().decode(FontFamilyDrag.self, from: data)
            }
            guard !drops.isEmpty else {
                onTargetedChange?(false)
                return false
            }

            // Where the card is drawn right now, in screen coordinates. It
            // is the one item with a real frame (the others are 1×1, see
            // `FontRowDragImage`). Asked for this view instead, AppKit hands
            // over no items at all; `draggedImageLocation` is the origin of
            // the whole drag image, not of the card.
            var cardScreenRect: NSRect?
            sender.animatesToDestination = false
            sender.enumerateDraggingItems(
                options: [],
                for: nil,
                classes: [NSPasteboardItem.self],
                searchOptions: [:]
            ) { item, _, _ in
                let frame = item.draggingFrame
                if frame.width > 1 { cardScreenRect = frame }
                // The overlay takes the card over from here.
                item.imageComponentsProvider = { [] }
            }

            onDrop?(drops, cardScreenRect)
            return true
        }
    }
}

/// A user-defined preset: the chip's name and the preview text it inserts.
private struct PreviewPreset: Identifiable, Equatable {
    let name: String
    var text: String

    /// Names are unique within the custom presets, so the name identifies the
    /// chip; saving a name again updates that preset instead of adding a
    /// duplicate.
    var id: String { name }
}

/// Persistent preview-text editor with quick presets, pinned below the font
/// list: a text field with a compact preset menu and add button.
private struct PreviewTextEditor: View {
    @Bindable var viewState: LibraryViewState
    @State private var customPresets = PreviewTextEditor.loadCustomPresets()
    @State private var isAddingPreset = false
    @State private var newPresetName = ""
    @State private var newPresetText = ""
    @State private var selectedPreset: (name: String, text: String, isCustom: Bool)?
    @FocusState private var newPresetNameFocused: Bool

    private static let presetsKey = "previewTextPresets"

    private static let builtInPresets: [(title: String, text: String)] = [
        ("123", "0123456789"),
        ("ABC", "ABCDEFGHIJKLMNOPQRSTUVWXYZ"),
        ("abc", "abcdefghijklmnopqrstuvwxyz"),
        ("lorem", "Lorem ipsum dolor sit amet, consectetur adipiscing elit."),
        ("fox", "The quick brown fox jumps over the lazy dog."),
        ("deutsch", "Zwölf Boxkämpfer jagen Eva quer über den großen Sylter Deich."),
        ("français", "Portez ce vieux whisky au juge blond qui fume."),
        ("日本語", FontLanguage.japanese.sampleDefault),
        ("简体中文", FontLanguage.simplifiedChinese.sampleDefault),
        ("繁體中文", FontLanguage.traditionalChinese.sampleDefault),
        ("한국어", FontLanguage.korean.sampleDefault),
        ("symbols", "→ ← ↑ ↓ ★ ☆ ♠ ♥ ♦ ♣ € £ ¥ © ® ™"),
    ]

    var body: some View {
        HStack(spacing: 12) {
            TextField(String(localized: "Preview text"), text: $viewState.previewText,
                      prompt: Text(String(localized: "Enter preview text…")).foregroundStyle(.tertiary))
                .textFieldStyle(.plain)
                .accessibilityLabel(String(localized: "Preview text"))

            HStack(spacing: 10) {
                Menu {
                    ForEach(Self.builtInPresets, id: \.title) { preset in
                        Button(preset.title) {
                            selectedPreset = (preset.title, preset.text, false)
                            viewState.previewText = preset.text
                        }
                    }

                    if !customPresets.isEmpty {
                        Divider()
                        ForEach(customPresets) { preset in
                            Button(preset.name) {
                                selectedPreset = (preset.name, preset.text, true)
                                viewState.previewText = preset.text
                            }
                        }
                        Divider()
                        Menu(String(localized: "Remove Preset")) {
                            ForEach(customPresets) { preset in
                                Button(preset.name, role: .destructive) {
                                    removePreset(preset)
                                }
                            }
                        }
                    }
                } label: {
                    Text(presetMenuTitle)
                        .lineLimit(1)
                        .truncationMode(.tail)
                }
                .menuStyle(.borderlessButton)
                .fixedSize()
                .help(String(localized: "Choose preview text"))

                Button {
                    presentAddPreset()
                } label: {
                    Image(systemName: "plus")
                        .frame(width: 24, height: 24)
                        .contentShape(.rect)
                }
                .buttonStyle(.plain)
                .help(String(localized: "Add a preset with a name and preview text"))
                .accessibilityLabel(String(localized: "Add a preset with a name and preview text"))
                .popover(isPresented: $isAddingPreset, arrowEdge: .top) {
                    addPresetForm
                }
            }
        }
        .padding(.horizontal, 16)
        .padding(.vertical, 10)
        .frame(maxWidth: 720)
        .glassEffect(.regular, in: .rect(cornerRadius: 14))
        // Each library window has its own editor; follow presets saved by the
        // others.
        .onReceive(NotificationCenter.default.publisher(for: UserDefaults.didChangeNotification)) { _ in
            let stored = Self.loadCustomPresets()
            if stored != customPresets { customPresets = stored }
        }
    }

    private var trimmedPreviewText: String {
        viewState.previewText.trimmingCharacters(in: .whitespacesAndNewlines)
    }

    private var presetMenuTitle: String {
        let text = viewState.previewText
        // Preserve the actual choice when multiple presets contain the same text.
        if let selectedPreset, selectedPreset.text == text {
            let exists = selectedPreset.isCustom
                ? customPresets.contains { $0.name == selectedPreset.name && $0.text == text }
                : Self.builtInPresets.contains { $0.title == selectedPreset.name && $0.text == text }
            if exists { return selectedPreset.name }
        }
        if let preset = customPresets.first(where: { $0.text == text }) {
            return preset.name
        }
        if let preset = Self.builtInPresets.first(where: { $0.text == text }) {
            return preset.title
        }
        return trimmedPreviewText.isEmpty ? String(localized: "Presets") : String(localized: "Custom")
    }

    /// The form behind the “+” button: a preset name and the preview text it
    /// inserts, starting from the text that is already in the field.
    private var addPresetForm: some View {
        VStack(alignment: .leading, spacing: 14) {
            presetField(String(localized: "Name"), prompt: String(localized: "e.g. abc, lorem, symbols"), text: $newPresetName)
                .focused($newPresetNameFocused)
            presetField(String(localized: "Preview Text"), prompt: String(localized: "Sample preview text"), text: $newPresetText)

            HStack {
                Button(String(localized: "Cancel")) { isAddingPreset = false }
                    .keyboardShortcut(.cancelAction)
                Spacer(minLength: 8)
                Button(String(localized: "Save")) { savePreset() }
                    .keyboardShortcut(.defaultAction)
                    .disabled(trimmedNewPresetName.isEmpty || trimmedNewPresetText.isEmpty)
            }
        }
        .padding(16)
        .frame(width: 300)
        .defaultFocus($newPresetNameFocused, true)
    }

    private func presetField(_ title: String, prompt: String, text: Binding<String>) -> some View {
        VStack(alignment: .leading, spacing: 4) {
            Text(title)
                .font(.callout)
                .foregroundStyle(.secondary)
            TextField(title, text: text, prompt: Text(prompt).foregroundStyle(.tertiary))
                .textFieldStyle(.specimen)
        }
    }

    private var trimmedNewPresetName: String {
        newPresetName.trimmingCharacters(in: .whitespacesAndNewlines)
    }

    private var trimmedNewPresetText: String {
        newPresetText.trimmingCharacters(in: .whitespacesAndNewlines)
    }

    /// Opens the form with the current text as its starting point, so the
    /// common case is only a name away.
    private func presentAddPreset() {
        newPresetName = ""
        newPresetText = trimmedPreviewText
        isAddingPreset = true
    }

    private func savePreset() {
        let name = trimmedNewPresetName
        let text = trimmedNewPresetText
        guard !name.isEmpty, !text.isEmpty else { return }
        if let index = customPresets.firstIndex(where: { $0.name == name }) {
            customPresets[index].text = text
        } else {
            customPresets.append(PreviewPreset(name: name, text: text))
        }
        storeCustomPresets()
        isAddingPreset = false
    }

    private func removePreset(_ preset: PreviewPreset) {
        customPresets.removeAll { $0.id == preset.id }
        storeCustomPresets()
    }

    /// Loads the stored presets, migrating the text-only ones that predated
    /// names: they keep showing their text as the chip name.
    private static func loadCustomPresets() -> [PreviewPreset] {
        let defaults = UserDefaults.standard
        if let stored = defaults.array(forKey: presetsKey) as? [[String: String]] {
            return stored.compactMap { entry in
                guard let name = entry["name"], let text = entry["text"],
                      !name.isEmpty, !text.isEmpty else { return nil }
                return PreviewPreset(name: name, text: text)
            }
        }
        return (defaults.stringArray(forKey: presetsKey) ?? []).map {
            PreviewPreset(name: $0, text: $0)
        }
    }

    private func storeCustomPresets() {
        UserDefaults.standard.set(
            customPresets.map { ["name": $0.name, "text": $0.text] },
            forKey: Self.presetsKey
        )
    }
}

/// A three-state control toggles every file in the folder with one click.
private struct FolderActivationControl: View {
    @Environment(\.activationTint) private var activationTint
    @Bindable var catalog: FontCatalog
    let folder: URL
    @Environment(\.undoManager) private var undoManager

    private var files: [FontActivationState] { catalog.activationStates(in: folder) }
    private var activeCount: Int { files.filter(\.enabled).count }
    private var status: String {
        if files.isEmpty { return String(localized: "No Fonts") }
        if activeCount == files.count { return String(localized: "All Active") }
        if activeCount == 0 { return String(localized: "All Inactive") }
        return String(localized: "Partially Active")
    }
    private var symbol: String {
        if files.isEmpty || activeCount == 0 { return "circle" }
        return activeCount == files.count ? "circle.fill" : "circle.lefthalf.filled"
    }

    var body: some View {
        Button {
            catalog.setEnabled(activeCount != files.count, in: folder, undoManager: undoManager)
        } label: {
            SidebarIcon(icon: .symbol(symbol))
                .foregroundStyle(activeCount > 0 ? activationTint : Color.secondary)
                .contentShape(.rect)
        }
        .buttonStyle(.plain)
        .disabled(files.isEmpty || catalog.isLoading || catalog.isUpdatingActivation)
        .help(String(localized: "Active font files: \(activeCount) / \(files.count)"))
        .accessibilityLabel(Text(verbatim: folder.lastPathComponent + ": " + status))
        .accessibilityValue(Text(String(localized: "Active font files: \(activeCount) / \(files.count)")))
    }
}

private struct FolderActivationActions: View {
    @Bindable var catalog: FontCatalog
    let folder: URL
    @Environment(\.undoManager) private var undoManager

    var body: some View {
        let files = catalog.activationStates(in: folder)
        Button(String(localized: "Activate All Fonts")) {
            catalog.setEnabled(true, in: folder, undoManager: undoManager)
        }
        .disabled(catalog.isLoading || catalog.isUpdatingActivation || !files.contains { !$0.enabled || $0.temporary })
        Button(String(localized: "Activate All Fonts Until Quit")) {
            catalog.setEnabled(true, in: folder, temporarily: true, undoManager: undoManager)
        }
        .disabled(catalog.isLoading || catalog.isUpdatingActivation || !files.contains { !$0.enabled })
        Button(String(localized: "Deactivate All Fonts")) {
            catalog.setEnabled(false, in: folder, undoManager: undoManager)
        }
        .disabled(catalog.isLoading || catalog.isUpdatingActivation || !files.contains(where: \.enabled))
    }
}

/// A button's title that turns into a small spinner while its action works,
/// once the work has taken a moment, so a quick one does not flash it. The
/// title keeps its room, so the button does not change size.
private struct WorkingLabel: View {
    let title: String
    let working: Bool
    @State private var showsSpinner = false

    init(_ title: String, working: Bool) {
        self.title = title
        self.working = working
    }

    var body: some View {
        Text(title)
            .opacity(showsSpinner ? 0 : 1)
            .overlay {
                if showsSpinner {
                    ProgressView()
                        .controlSize(.mini)
                }
            }
            .task(id: working) {
                guard working else {
                    showsSpinner = false
                    return
                }
                try? await Task.sleep(for: .milliseconds(150))
                if !Task.isCancelled { showsSpinner = true }
            }
            .accessibilityLabel(title)
    }
}
