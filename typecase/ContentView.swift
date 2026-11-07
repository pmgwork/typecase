import AppKit
import SwiftUI

struct ContentView: View {
    @Environment(FontCatalog.self) private var catalog
    @Environment(AppSettings.self) private var settings
    @EnvironmentObject private var mixedPairDraft: MixedPairDraft
    @State private var viewState = LibraryViewState()
    @State private var columnVisibility: NavigationSplitViewVisibility = .all
    @State private var inspectorVisible = true
    @State private var comparisonVisible = false
    @State private var window: NSWindow?
    @State private var searchFocused = false
    @State private var isFullScreen = false

    /// Toolbar items live outside the window content, so they do not inherit
    /// the specimen text color and take it here.
    private var toolbarInk: Color {
        settings.previewTextColor ?? .primary
    }

    private var toolbarColor: Color {
        settings.previewBackgroundColor ?? Color(nsColor: .windowBackgroundColor)
    }

    /// AppKit hosts the full-screen toolbar in a window of its own, which
    /// SwiftUI's toolbar background does not reach; it shows black behind
    /// the hidden toolbar background unless it is painted directly.
    private func paintFullScreenToolbar() {
        let color = NSColor(toolbarColor)
        for candidate in NSApp.windows where String(describing: type(of: candidate)).contains("ToolbarFullScreenWindow") {
            candidate.backgroundColor = color
        }
    }

    var body: some View {
        @Bindable var settings = settings
        NavigationSplitView(columnVisibility: $columnVisibility) {
            Sidebar(catalog: catalog, viewState: viewState)
                .specimenChrome(for: settings.previewBackgroundColor)
                .navigationSplitViewColumnWidth(min: 190, ideal: 210, max: 260)
        } detail: {
            // The inspector belongs to the detail column. Attached to the whole
            // split view, it shifts the sidebar's rows and section headers past
            // the leading edge, clipping the disclosure arrows.
            FontLibraryView(catalog: catalog, viewState: viewState)
                .inspector(isPresented: $inspectorVisible) {
                    FontInspector(catalog: catalog, viewState: viewState, comparisonVisible: $comparisonVisible)
                        .specimenChrome(for: settings.previewBackgroundColor)
                        .inspectorColumnWidth(min: 280, ideal: 320, max: 400)
                }
        }
        .navigationTitle("TypeCase")
        .environment(\.activationTint, Color.activationTint(
            background: settings.previewBackgroundColor, text: settings.previewTextColor
        ))
        // Preserve the principal region so trailing controls stay right-aligned.
        .toolbarTitleDisplayMode(.inline)
        // In full screen the toolbar moves to a window of its own; a visible
        // SwiftUI toolbar background draws the system material there instead
        // of the canvas color, so the background stays hidden and that window
        // is painted directly (see paintFullScreenToolbar).
        .toolbarBackgroundVisibility(.hidden, for: .windowToolbar)
        .onReceive(NotificationCenter.default.publisher(for: NSWindow.willEnterFullScreenNotification)) { note in
            if note.object as? NSWindow === window { isFullScreen = true }
        }
        .onReceive(NotificationCenter.default.publisher(for: NSWindow.didEnterFullScreenNotification)) { _ in
            paintFullScreenToolbar()
        }
        .onChange(of: settings.previewBackgroundColor) {
            if isFullScreen { paintFullScreenToolbar() }
        }
        // The stored background is read before the app has finished launching.
        .onAppear { settings.applyAppAppearance() }
        // AppKit's focus rings and carets take the specimen text color too.
        .onChange(of: settings.previewTextColor, initial: true) { _, ink in
            SpecimenAccent.ink = ink.map(NSColor.init)
        }
        .onChange(of: settings.previewBackgroundColor, initial: true) { _, canvas in
            SpecimenAccent.canvas = canvas.map(NSColor.init)
        }
        .onReceive(NotificationCenter.default.publisher(for: NSWindow.willExitFullScreenNotification)) { note in
            if note.object as? NSWindow === window { isFullScreen = false }
        }
        // Keep the window's minimum size independent of sidebar and inspector visibility.
        // Otherwise AppKit changes the window frame when a split-view column is restored.
        // The width fits every column at its minimum: 190 + 480 + 280.
        .frame(minWidth: 950, minHeight: 520)
        .toolbar {
            ToolbarItem(placement: .principal) {
                Color.clear.frame(width: 1, height: 1)
                    .accessibilityHidden(true)
            }
            .sharedBackgroundVisibility(.hidden)
            // Keep the size control separate from the button groups so it reads
            // as its own control instead of merging into their background.
            ToolbarItem(placement: .navigation) {
                PreviewSizeControl(size: $settings.previewSize)
                    .padding(.trailing, 8)
            }
            .sharedBackgroundVisibility(.hidden)

            // The specimen colors keep their own item so the swatch is not
            // drawn inside the button group's shared background.
            ToolbarItem(placement: .navigation) {
                PreviewColorsControl()
                    .padding(.trailing, 8)
            }
            .sharedBackgroundVisibility(.hidden)

            // On macOS, confirmationAction is the trailing toolbar region;
            // navigation items stay on the leading side.
            ToolbarItem(placement: .confirmationAction) {
                LibraryFilterMenu(viewState: viewState)
                    .foregroundStyle(toolbarInk)
            }

            ToolbarItem(placement: .confirmationAction) {
                if catalog.isUpdatingActivation {
                    HStack(spacing: 6) {
                        ProgressView()
                            .controlSize(.small)
                        Text(verbatim: "\(catalog.activationCompletedFiles)/\(catalog.activationTotalFiles)")
                            .monospacedDigit()
                            .font(.caption)
                    }
                    .accessibilityLabel(String(localized: "Change Font Activation"))
                    .help(String(localized: "Change Font Activation"))
                }
            }

            ToolbarSpacer(.fixed, placement: .confirmationAction)

            ToolbarItem(placement: .confirmationAction) {
                Button {
                    inspectorVisible.toggle()
                } label: {
                    Label(String(localized: "Inspector"), systemImage: "info.circle")
                }
                .foregroundStyle(toolbarInk)
                .help(String(localized: "Show or hide the inspector"))
            }

            ToolbarSpacer(.fixed, placement: .confirmationAction)

            ToolbarItem(placement: .confirmationAction) {
                ToolbarSearchField(text: $viewState.searchText, isFocused: $searchFocused)
                    .frame(width: 220)
                    .padding(.horizontal, 8)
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
                    // The fixed toolbar spacer leaves a narrower gap than the
                    // leading items' 8 pt; this matches them.
                    .padding(.leading, 4)
            }
            .sharedBackgroundVisibility(.hidden)
        }
        .sheet(isPresented: $comparisonVisible) {
            ComparisonView(
                previewText: viewState.previewText,
                previewSize: settings.previewSize,
                entries: viewState.selectedComparisonFaces(catalog: catalog)
            )
        }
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
                LibraryWindows.register(window)
                // The toolbar holds custom controls with no labels, so it stays
                // icon-only and offers no Icon and Text choice. SwiftUI attaches
                // the toolbar after the window, hence the next turn.
                DispatchQueue.main.async {
                    window.toolbar?.allowsDisplayModeCustomization = false
                    window.toolbar?.displayMode = .iconOnly
                }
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

        override func becomeFirstResponder() -> Bool {
            let became = super.becomeFirstResponder()
            if became { onFocus?() }
            return became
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

    /// A continuous slider keeps the system from drawing step tick marks below
    /// the track; the value still snaps to whole points.
    private var roundedSize: Binding<Double> {
        Binding(
            get: { size },
            set: { size = $0.rounded() }
        )
    }

    var body: some View {
        HStack(spacing: 8) {
            Text("A")
                .font(.system(size: 9, weight: .medium))
                .foregroundStyle(.secondary)

            Slider(value: roundedSize, in: AppSettings.previewSizeRange)
                .controlSize(.small)
                .labelsHidden()
                .frame(width: 96)
                .accessibilityLabel(String(localized: "Preview size"))
                // Double-clicking the slider returns to the default, as in
                // many design apps; the context menu offers the same.
                .simultaneousGesture(TapGesture(count: 2).onEnded { resetSize() })

            HStack(spacing: 3) {
                PointSizeField(size: $size)
                    .frame(width: 15, height: 14)
                Text(verbatim: "pt")
                    .font(.system(size: 10))
            }
                .foregroundStyle(.secondary)
        }
        .frame(height: 20)
        .padding(.horizontal, 10)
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
                        Color.clear.frame(width: 27, height: 36).contentShape(.rect)
                    }
                    SpecimenColorPicker(color: $settings.previewTextColor,
                                        fallback: Color(nsColor: .labelColor), title: String(localized: "Text Color"),
                                        counterpart: backgroundSwatch) {
                        Color.clear.frame(width: 27, height: 36).contentShape(.rect)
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
            .frame(width: 54, height: 36)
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
        .frame(width: 34, height: 18)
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

private struct Sidebar: View {
    @Bindable var catalog: FontCatalog
    @Bindable var viewState: LibraryViewState
    @Environment(AppSettings.self) private var settings
    @AppStorage("systemScopesExpanded") private var systemScopesExpanded = true
    @AppStorage("foldersExpanded") private var foldersExpanded = true
    @AppStorage("tagsExpanded") private var tagsExpanded = true
    @AppStorage("smartFiltersExpanded") private var smartFiltersExpanded = true
    @State private var isDropTargeted = false
    @State private var isAddingTag = false
    @State private var newTagName = ""
    @FocusState private var newTagNameFocused: Bool
    @State private var tagBeingRenamed: String?
    @State private var renamedTagName = ""
    @State private var isMixedRowHovered = false
    @State private var isFoldersHeaderHovered = false
    @State private var isTagsHeaderHovered = false
    @State private var isSmartFiltersHeaderHovered = false
    @State private var smartFilterDraft = SmartFilter(name: "", scope: .section(.all), query: "",
                                                      category: nil, activation: .all)
    @State private var smartFilterBeingRenamed: SmartFilter.ID?
    @State private var renamedSmartFilterName = ""
    @State private var isSavingCollectionAsTag = false
    @State private var collectionTagName = ""
    @State private var quickCollectionPulse = 0
    @State private var favoritesPulse = 0
    @State private var tagPulses: [String: Int] = [:]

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
        List(selection: $viewState.librarySelection) {
            Section {
                if settings.showAllSection { sectionRow(.all) }
                if settings.showFavoritesSection { favoritesRow }
                if settings.showQuickCollectionSection { quickCollectionRow }
                if settings.showMixedSection { mixedRow }
                if settings.showDuplicatesSection { sectionRow(.duplicates) }
                if (settings.showAllSection || settings.showFavoritesSection || settings.showQuickCollectionSection
                    || settings.showMixedSection || settings.showDuplicatesSection)
                    && (settings.showSystemSection || settings.showLocalSection) {
                    Divider()
                        .selectionDisabled()
                }
                if settings.showSystemSection { systemGroup }
                if settings.showLocalSection { sectionRow(.local) }
            }

            if !providerSections.isEmpty {
                Section {
                    ForEach(providerSections) { section in
                        sectionRow(section)
                    }
                } header: {
                    Text(String(localized: "Providers"))
                        .foregroundStyle(sidebarMutedInk)
                }
            }

            if settings.showSmartFiltersSection {
                smartFiltersSection
            }

            Section {
                if foldersExpanded {
                    if catalog.folders.isEmpty {
                        SidebarLabel(title: String(localized: "Drop folders here"), systemImage: "plus")
                            .foregroundStyle(sidebarMutedInk)
                            .selectionDisabled()
                    } else {
                        OutlineGroup(catalog.folderTrees, children: \.children) { node in
                            Label {
                                Text(verbatim: node.url.lastPathComponent)
                                    .foregroundStyle(sidebarInk)
                            } icon: {
                                FolderActivationControl(catalog: catalog, folder: node.url)
                            }
                                .font(.system(size: NSFont.systemFontSize))
                                .lineLimit(1)
                                .background(TableRowEmphasisConfigurator())
                                .badge(selectedCount(for: .folder(node.url)))
                                .tag(LibrarySelection.folder(node.url))
                                .help(node.url.path)
                                .contextMenu {
                                    FolderActivationActions(catalog: catalog, folder: node.url)
                                    Divider()
                                    Button(String(localized: "Show in Finder")) { catalog.revealFolder(node.url) }
                                    if catalog.folders.contains(where: { $0.standardizedFileURL == node.url.standardizedFileURL }) {
                                        Divider()
                                        Button(String(localized: "Remove"), role: .destructive) {
                                            if case .folder(let selected) = viewState.librarySelection,
                                               selected.isContained(in: node.url) {
                                                viewState.librarySelection = .section(.local)
                                            }
                                            catalog.removeFolder(node.url)
                                        }
                                    }
                                }
                        }
                    }
                }
            } header: {
                HStack(spacing: 8) {
                    Text(String(localized: "Folders"))
                        .foregroundStyle(sidebarMutedInk)
                    Spacer(minLength: 0)
                    headerControls {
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
                }
                .padding(.trailing, 12)
                .contentShape(Rectangle())
                .onHover { isFoldersHeaderHovered = $0 }
            }

            if settings.showTagsSection {
                Section {
                    if tagsExpanded {
                        ForEach(catalog.allTags, id: \.self) { tag in
                            SidebarLabel(title: tag, icon: .symbol("tag"), pulse: tagPulses[tag] ?? 0)
                                .modifier(FamilyDropTarget(target: .tag(tag)) { dropFamilies($0, onTag: tag) })
                                .background(TableRowEmphasisConfigurator())
                                .badge(selectedCount(for: .tag(tag)))
                                .tag(LibrarySelection.tag(tag))
                                .contextMenu {
                                    Button(String(localized: "Rename Tag…")) { beginRenaming(tag) }
                                    Divider()
                                    Button(String(localized: "Delete Tag"), role: .destructive) { deleteTag(tag) }
                                }
                        }
                    }
                } header: {
                    HStack(spacing: 8) {
                        Text(String(localized: "Tags"))
                            .foregroundStyle(sidebarMutedInk)
                        Spacer(minLength: 0)
                        headerControls {
                            Button {
                                beginCreatingTag()
                            } label: {
                                Image(systemName: "plus")
                            }
                            .frame(width: 24, height: 24)
                            .help(String(localized: "Add a tag"))
                            .accessibilityLabel(String(localized: "Add a tag"))
                            .popover(isPresented: $isAddingTag, arrowEdge: .top) {
                                addTagForm
                            }
                            // Stays visible while its popover is open.
                            .revealedOnHover(isTagsHeaderHovered || isAddingTag)

                            disclosureButton(isExpanded: $tagsExpanded, title: String(localized: "Tags"))
                        }
                    }
                    .padding(.trailing, 12)
                    .contentShape(Rectangle())
                    .onHover { isTagsHeaderHovered = $0 }
                }
            }
        }
        // Keep the native source-list interaction while using its neutral
        // inactive selection appearance instead of an accent-color fill.
        .environment(\.controlActiveState, .inactive)
        .listStyle(.sidebar)
        .onReceive(NotificationCenter.default.publisher(for: .sidebarAddArrived)) { note in
            if case .tag(let tag) = note.object as? SidebarAddTarget { tagPulses[tag, default: 0] += 1 }
        }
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
                scopeTitle: scopeTitle(smartFilterDraft.scopeSelection),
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
        pulse: Int = 0,
        addTarget: SidebarAddTarget? = nil,
        acceptingFamilies perform: (([FontFamilyDrag]) -> Bool)? = nil
    ) -> some View {
        let selection = LibrarySelection.section(section)
        return SidebarLabel(title: section.title, icon: section.icon, pulse: pulse)
            .modifier(FamilyDropTarget(target: addTarget, perform: perform))
            .background(TableRowEmphasisConfigurator())
            .badge(selectedCount(for: selection))
            .tag(selection)
    }

    /// Starring happens on a font row, away from the sidebar, so the row
    /// acknowledges each font it receives the way the Quick Collection does.
    private var favoritesRow: some View {
        sectionRow(.favorites, pulse: favoritesPulse, addTarget: .favorites) { drops in
            let added = droppedFamilies(drops).filter { !catalog.isFavorite($0) }
            catalog.setFavorite(true, families: added)
            AddFeedback.show(added, addedTo: .favorites, title: SidebarAddTarget.favorites.addedTitle)
            return !drops.isEmpty
        }
        .onReceive(NotificationCenter.default.publisher(for: .sidebarAddArrived)) { note in
            if note.object as? SidebarAddTarget == .favorites { favoritesPulse += 1 }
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
        let added = families.filter { catalog.addTag(tag, to: $0) }
        AddFeedback.show(added, addedTo: .tag(tag), title: SidebarAddTarget.tag(tag).addedTitle)
        return true
    }

    /// The Quick Collection row: candidates are added from a font row's
    /// context menu, then kept as a tag or cleared from here.
    private var quickCollectionRow: some View {
        sectionRow(.quickCollection, pulse: quickCollectionPulse, addTarget: .quickCollection) { drops in
            let added = droppedFamilies(drops).filter { !catalog.isInQuickCollection($0) }
            catalog.setInQuickCollection(true, families: added)
            AddFeedback.show(added, addedTo: .quickCollection, title: SidebarAddTarget.quickCollection.addedTitle)
            return !drops.isEmpty
        }
            // Adding happens away from the sidebar, so the row acknowledges
            // what it received when the flying font lands.
            .onReceive(NotificationCenter.default.publisher(for: .sidebarAddArrived)) { note in
                if note.object as? SidebarAddTarget == .quickCollection { quickCollectionPulse += 1 }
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

    private var smartFiltersSection: some View {
        Section {
            // Like Tags, an empty section shows only its header, whose +
            // saves the current filters.
            if smartFiltersExpanded {
                ForEach(catalog.smartFilters) { filter in
                    SidebarLabel(title: filter.name, systemImage: SmartFilter.symbolName)
                        .background(TableRowEmphasisConfigurator())
                        .badge(selectedCount(for: .smartFilter(filter.id)))
                        .tag(LibrarySelection.smartFilter(filter.id))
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
            }
        } header: {
            HStack(spacing: 8) {
                Text(String(localized: "Smart Filters"))
                    .foregroundStyle(sidebarMutedInk)
                Spacer(minLength: 0)
                headerControls {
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
            }
            .padding(.trailing, 12)
            .contentShape(Rectangle())
            .onHover { isSmartFiltersHeaderHovered = $0 }
        }
    }

    /// What a smart filter keeps, for its row's help tag.
    private func smartFilterSummary(_ filter: SmartFilter) -> String {
        var parts = [scopeTitle(filter.scopeSelection)]
        if !filter.query.isEmpty { parts.append(String(localized: "Search: “\(filter.query)”")) }
        if let category = filter.category { parts.append(String(localized: "Category: \(category.title)")) }
        if filter.activationFilter != .all { parts.append(String(localized: "Status: \(filter.activationFilter.title)")) }
        return parts.joined(separator: " · ")
    }

    /// The sidebar name of a destination.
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
        return HStack(spacing: 6) {
            SidebarLabel(title: LibrarySection.mixed.title, icon: LibrarySection.mixed.icon)
            Spacer(minLength: 6)
            NewMixedPairButton(catalog: catalog)
                .labelStyle(.iconOnly)
                .buttonStyle(.borderless)
                .controlSize(.small)
                .foregroundStyle(sidebarMutedInk)
                .frame(width: 20, height: 24)
                .revealedOnHover(isMixedRowHovered)
        }
        .contentShape(Rectangle())
        .onHover { isMixedRowHovered = $0 }
        .background(TableRowEmphasisConfigurator())
        .badge(selectedCount(for: selection))
        .tag(selection)
    }

    /// The System Fonts disclosure group, including its installation scopes.
    private var systemGroup: some View {
        DisclosureGroup(isExpanded: $systemScopesExpanded) {
            ForEach(SystemFontScope.allCases, id: \.self) { scope in
                // Indent with a spacer instead of leading padding: a padded row is
                // treated as a nested sidebar row and rendered with a smaller font.
                HStack(spacing: 0) {
                    Color.clear.frame(width: 20, height: 1)
                    SidebarLabel(title: scope.title, icon: scope.icon)
                }
                .background(TableRowEmphasisConfigurator())
                .badge(selectedCount(for: .systemScope(scope)))
                .tag(LibrarySelection.systemScope(scope))
            }
        } label: {
            HStack(spacing: 6) {
                SidebarLabel(title: LibrarySection.system.title, icon: LibrarySection.system.icon)
                Spacer(minLength: 6)
                if viewState.librarySelection == .section(.system) {
                    Text("\(catalog.fontCount(for: .section(.system)))")
                        .monospacedDigit()
                        .foregroundStyle(sidebarMutedInk)
                }
            }
            .background(TableRowEmphasisConfigurator())
            .tag(LibrarySelection.section(.system))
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
            withAnimation(.easeInOut(duration: 0.18)) {
                isExpanded.wrappedValue.toggle()
            }
        } label: {
            Image(systemName: isExpanded.wrappedValue ? "chevron.down" : "chevron.right")
                .frame(width: 24, height: 24)
        }
        .frame(width: 24, height: 24)
        .help(isExpanded.wrappedValue ? String(localized: "Collapse \(title)") : String(localized: "Expand \(title)"))
        .accessibilityLabel(isExpanded.wrappedValue ? String(localized: "Collapse \(title)") : String(localized: "Expand \(title)"))
    }

    private var addTagForm: some View {
        VStack(alignment: .leading, spacing: 14) {
            VStack(alignment: .leading, spacing: 4) {
                Text(String(localized: "Name"))
                    .font(.callout)
                    .foregroundStyle(.secondary)
                TextField(String(localized: "Name"), text: $newTagName,
                          prompt: Text(String(localized: "e.g. serif, display, favorites")).foregroundStyle(.tertiary))
                    .textFieldStyle(.specimen)
                    .focused($newTagNameFocused)
            }

            HStack {
                Button(String(localized: "Cancel")) { isAddingTag = false }
                    .keyboardShortcut(.cancelAction)
                Spacer(minLength: 8)
                Button(String(localized: "Add")) { addTag() }
                    .keyboardShortcut(.defaultAction)
                    .disabled(trimmedNewTagName.isEmpty)
            }
        }
        .padding(16)
        .frame(width: 280)
        .defaultFocus($newTagNameFocused, true)
    }

    private var trimmedNewTagName: String {
        newTagName.trimmingCharacters(in: .whitespacesAndNewlines)
    }

    private var renameTagAlertPresented: Binding<Bool> {
        Binding(
            get: { tagBeingRenamed != nil },
            set: { if !$0 { tagBeingRenamed = nil } }
        )
    }

    private func beginCreatingTag() {
        newTagName = ""
        isAddingTag = true
    }

    private func beginRenaming(_ tag: String) {
        renamedTagName = tag
        tagBeingRenamed = tag
    }

    private func addTag() {
        guard !trimmedNewTagName.isEmpty else { return }
        catalog.createTag(newTagName)
        isAddingTag = false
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

private struct FontLibraryView: View {
    @Bindable var catalog: FontCatalog
    @Bindable var viewState: LibraryViewState
    @Environment(AppSettings.self) private var settings
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @Environment(\.colorScheme) private var colorScheme
    @Environment(\.undoManager) private var environmentUndoManager
    @FocusState private var listFocused: Bool
    /// The destination whose list has finished its fade-in.
    @State private var revealedSelection: LibrarySelection?
    /// Moves the rows when a filter or the preview text hides or shows fonts.
    @State private var rowMotion = LibraryRowMotionState()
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
    private func familyRowView(_ family: FontFamily, among families: [FontFamily]) -> some View {
        FontFamilyRow(
            family: family,
            isExpanded: expandedFamilyIDs.contains(family.id),
            isUpdatingActivation: catalog.isUpdatingActivation,
            previewText: settings.effectivePreviewText(for: family, entered: viewState.listPreviewText),
            previewSize: settings.previewSize,
            previewTextColor: settings.previewTextColor,
            isSelected: viewState.selection.contains(family.id),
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
            }
        )
            .equatable()
    }

    /// The selectable style rows of an expanded family, below its own row.
    private func styleRowView(family: FontFamily, face: FontFace, isLast: Bool) -> some View {
        let id = StyleSelectionID.make(familyID: family.id, face: face)
        // Neighbouring selected styles join into one veil.
        let faces = styleRows(of: family)
        let index = faces.firstIndex { $0.id == face.id }
        func isSelected(at offset: Int) -> Bool {
            guard let index, faces.indices.contains(index + offset) else { return false }
            return viewState.selection.contains(StyleSelectionID.make(familyID: family.id, face: faces[index + offset]))
        }
        return FontStyleRow(
            family: family,
            face: face,
            isUpdatingActivation: catalog.isUpdatingActivation,
            previewText: settings.effectivePreviewText(for: family, entered: viewState.listPreviewText),
            previewSize: settings.previewSize,
            previewTextColor: settings.previewTextColor,
            isSelected: viewState.selection.contains(id),
            isFamilySelected: viewState.selection.contains(family.id),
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

    @ViewBuilder
    private var presentedContent: some View {
        if let output = viewState.presentedOutput {
            if isMixedSection {
                mixedPairsContent(pairs: output.mixedPairs)
            } else if output.families.isEmpty {
                emptyState(output: output)
            } else {
                List(selection: familySelection) {
                    ForEach(viewState.rows(for: output, expanded: expandedFamilyIDs, styles: styleListFamilyIDs).entries) { row in
                        FontLibraryRowContent(
                            row: row,
                            familyContent: { familyRowView($0, among: output.families) },
                            styleContent: { styleRowView(family: $0, face: $1, isLast: $2) }
                        )
                        .frame(height: FontLibraryRowLayout.height(
                            for: row, previewSize: settings.previewSize,
                            expanded: expandedFamilyIDs, styles: styleListFamilyIDs
                        ), alignment: .topLeading)
                        .tag(row.id)
                        // Dragged into another app, a row drops the font's
                        // name, in the form chosen in Settings.
                        .itemProvider { dragItem(for: row) }
                        .background {
                            if case .family(let family) = row { AddFeedbackSource(familyID: family.id) }
                        }
                        .listRowSeparator(row.isStyle ? .hidden : .automatic, edges: .top)
                        .listRowSeparator(continuesStyleGroup(row) ? .hidden : .automatic, edges: .bottom)
                        .listRowInsets(.top, row.isStyle ? 0 : nil)
                        .listRowInsets(.bottom, continuesStyleGroup(row) ? 0 : nil)
                    }
                }
                // A destination change replaces the dataset, rather than
                // inserting hundreds of rows into the previous native list.
                .id(viewState.presentedRequest?.selection)
                .contextMenu(forSelectionType: FontFamily.ID.self) { ids in
                    fontContextMenu(for: ids, among: output.families)
                }
                .scrollContentBackground(.hidden)
                .listStyle(.inset)
                .environment(\.controlActiveState, .key)
                .background(LibraryTableProbe(state: rowMotion))
                .focused($listFocused)
                // Space toggles Quick Look as in Finder; the panel follows the
                // selection, so the arrow keys keep moving through the list.
                .onKeyPress(.space) {
                    quickLook.toggle(catalog: catalog, viewState: viewState, settings: settings)
                    return .handled
                }
                .onKeyPress(.escape) {
                    guard quickLook.isVisible else { return .ignored }
                    quickLook.close()
                    return .handled
                }
                .simultaneousGesture(TapGesture().onEnded {
                    // A click into a field in a row, such as an axis value,
                    // has already given it the keyboard; don't take it back.
                    if let editor = NSApp.keyWindow?.firstResponder as? NSTextView, editor.isFieldEditor { return }
                    listFocused = true
                })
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
        // A new destination's list is built while still transparent. Building
        // the native list blocks the main thread, so a fade started in that
        // same update would finish before its first frame is drawn. Wait a
        // frame after the list is installed, then fade it in.
        .task(id: presentedSelection) {
            guard revealedSelection != presentedSelection else { return }
            do { try await Task.sleep(for: .milliseconds(16)) } catch { return }
            if reduceMotion {
                revealedSelection = presentedSelection
            } else {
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
        // The preview-text editor stays pinned below the font list area, in
        // every state of the list, so text can always be edited or cleared
        // even while it filters every font out.
        .safeAreaInset(edge: .bottom, spacing: 0) {
            previewTextEditor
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
            viewState.updateCoverage(catalog: catalog)
        }
        .onAppear { reconcileSelection() }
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
        .navigationSplitViewColumnWidth(min: 480, ideal: 640)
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
            Button(String(localized: "Quick Look")) {
                if !ids.isSubset(of: viewState.selection) { viewState.selection = ids }
                quickLook.show(catalog: catalog, viewState: viewState, settings: settings)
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

    /// The drag item of a row: its font's name as plain text for other apps,
    /// and its family for the sidebar's Favorites, Quick Collection and tags.
    /// The list drags each selected row with its own item.
    private func dragItem(for row: FontLibraryRow) -> NSItemProvider {
        let text: String
        switch row {
        case .family(let family): text = settings.dragNameFormat.text(for: family)
        case .style(let family, let face, _): text = settings.dragNameFormat.text(for: family, face: face)
        }
        let provider = NSItemProvider(object: text as NSString)
        provider.register(FontFamilyDrag(familyIDs: [row.family.id]))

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
        return provider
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
    private func mixedPairsContent(pairs: [FontPair]) -> some View {
        if pairs.isEmpty {
            mixedEmptyState
        } else {
            List(selection: mixedPairSelection) {
                ForEach(pairs) { pair in
                    mixedPairRow(pair)
                        .equatable()
                        .tag(pair.selectionID)
                }
            }
            // Like the font list, the menu belongs to the List so secondary-click
            // does not outline the row.
            .contextMenu(forSelectionType: FontFamily.ID.self) { ids in
                let targets = pairs.filter { ids.contains($0.selectionID) }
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
            .scrollContentBackground(.hidden)
            .listStyle(.inset)
            .environment(\.controlActiveState, .key)
            .sheet(item: $adobeExportPair) { pair in
                AdobeCompositeExportView(pair: pair, catalog: catalog)
            }
        }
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
                    let added = families.filter { catalog.addTag(tag, to: $0) }
                    AddFeedback.show(added, addedTo: .tag(tag), title: SidebarAddTarget.tag(tag).addedTitle)
                } else {
                    for family in families { catalog.removeTag(tag, from: family) }
                }
            }
        )
    }

    /// Collapsing a family hands a selection of its style rows back to the
    /// family row, so the selection stays on what the user was looking at.
    private func toggleExpanded(_ family: FontFamily) {
        guard expandedFamilyIDs.contains(family.id) else {
            expandedFamilyIDs.insert(family.id)
            return
        }
        let styleIDs = Set(family.faces.map { StyleSelectionID.make(familyID: family.id, face: $0) })
        if !viewState.selection.isDisjoint(with: styleIDs) {
            viewState.selection.subtract(styleIDs)
            viewState.selection.insert(family.id)
        }
        expandedFamilyIDs.remove(family.id)
    }
}

private extension View {
    /// Double-clicking a row's text or specimen toggles its styles. The row's
    /// buttons stay outside it, so double-clicking the star or an activation
    /// button only toggles that button.
    func togglesOnDoubleClick(_ action: @escaping () -> Void) -> some View {
        contentShape(.rect)
            // Let the List select on the first click without waiting for the
            // double-click recognizer to fail.
            .simultaneousGesture(TapGesture(count: 2).onEnded { action() })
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
final class LibraryRowMotionState {
    /// The list's table, found by `LibraryTableProbe`.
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
}

/// Finds the list's table among the views around the list.
struct LibraryTableProbe: NSViewRepresentable {
    let state: LibraryRowMotionState

    func makeNSView(context: Context) -> Probe {
        let probe = Probe()
        probe.state = state
        return probe
    }

    func updateNSView(_ probe: Probe, context: Context) {
        probe.state = state
        probe.find()
    }

    final class Probe: NSView {
        weak var state: LibraryRowMotionState?

        override func viewDidMoveToWindow() {
            super.viewDidMoveToWindow()
            find()
        }

        override func layout() {
            super.layout()
            find()
        }

        /// The table whose scroll view covers the middle of the probe, which
        /// sits behind the list. The list's scroll view spans the window,
        /// under the sidebar too; the sidebar's own table does not reach
        /// the list's middle.
        func find() {
            guard let state, let window, frame.width > 0 else { return }
            let area = convert(bounds, to: nil)
            let middle = NSPoint(x: area.midX, y: area.midY)
            if let table = state.table, table.window === window,
               let scroll = table.enclosingScrollView,
               scroll.convert(scroll.bounds, to: nil).contains(middle) { return }
            guard let content = window.contentView else { return }
            var pending = [content]
            while let view = pending.popLast() {
                if let table = view as? NSTableView, let scroll = table.enclosingScrollView {
                    if scroll.convert(scroll.bounds, to: nil).contains(middle) {
                        state.table = table
                        return
                    }
                }
                pending.append(contentsOf: view.subviews)
            }
        }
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

/// Makes a smart filter: its name, the search text, category, and status
/// that narrow its destination. It opens with the window's current filters.
private struct SmartFilterForm: View {
    @Binding var filter: SmartFilter
    let scopeTitle: String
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
                LabeledContent(String(localized: "Fonts In")) {
                    Text(scopeTitle)
                        .lineLimit(1)
                        .truncationMode(.middle)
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
                Picker(String(localized: "Status"), selection: activation) {
                    ForEach(ActivationFilter.allCases) { status in
                        Text(status.title).tag(status)
                    }
                }
            }
            Text(String(localized: "Enter search text, or choose a category or status."))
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
                }
                // Only the SwiftUI-drawn text blurs under the toolbar; the
                // row's buttons are AppKit controls the shader cannot draw.
                .progressiveTopBlur(height: ProgressiveBlur.toolbarHeight)
                .togglesOnDoubleClick(toggleExpanded)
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
        .background {
            if isSelected, leadsStyleRows, let groupVeilColor {
                // The table keeps a small gap below every row; the veil runs
                // past it to meet the first style row's.
                StyleGroupVeil(roundsTop: true, roundsBottom: false)
                    .fill(groupVeilColor)
                    .padding(.bottom, -StyleGroupVeil.rowGapOverlap)
            } else if isSelected, let selectionTint {
                RoundedRectangle(cornerRadius: 6, style: .continuous)
                    .fill(selectionTint.opacity(0.22))
            }
        }
        // Use the same row-sized highlight for every specimen palette.
        .background(TableRowEmphasisConfigurator(
            isEmphasized: selectionTint == nil,
            hidesSelectionHighlight: selectionTint != nil
        ))
        .contentShape(.rect)
        .help(isExpanded ? String(localized: "Double-click to hide styles") : String(localized: "Double-click to show styles"))
        // Double-clicking has no VoiceOver equivalent; the action names it.
        .accessibilityAction(named: isExpanded ? String(localized: "Hide Styles") : String(localized: "Show Styles"), toggleExpanded)
        .task(id: isExpanded ? family : nil) { await loadExpandedContent() }
    }

    private var collapsedSpecimen: some View {
        FontPreviewText(
            text: previewText,
            postScriptName: family.previewFace?.postScriptName,
            fileURL: family.previewFace?.fileURL,
            size: previewSize,
            variations: family.previewFace.flatMap { variations[$0.id] },
            textColor: previewTextColor
        )
        .frame(maxWidth: .infinity, alignment: .leading)
        .progressiveTopBlur(height: ProgressiveBlur.toolbarHeight)
        .togglesOnDoubleClick(toggleExpanded)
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
    /// How far the family row's veil reaches below the row to cover the
    /// table's gap before the first style row.
    static let rowGapOverlap: CGFloat = 6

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
                    .progressiveTopBlur(height: ProgressiveBlur.toolbarHeight)
                    .togglesOnDoubleClick(toggleExpanded)
            }
            FontPreviewText(
                text: previewText,
                postScriptName: face.postScriptName,
                fileURL: face.fileURL,
                size: previewSize,
                variations: variations,
                textColor: previewTextColor
            )
            .frame(maxWidth: .infinity, alignment: .leading)
            .progressiveTopBlur(height: ProgressiveBlur.toolbarHeight)
            .togglesOnDoubleClick(toggleExpanded)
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
        .background(TableRowEmphasisConfigurator(
            isEmphasized: selectionTint == nil,
            hidesSelectionHighlight: selectionTint != nil
        ))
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

/// Uses AppKit's native selection paint: gray in the sidebar, emphasized in
/// the font list. While a custom canvas color is set the system paint is
/// suppressed, so the row's own veil is the only selection mark.
struct TableRowEmphasisConfigurator: NSViewRepresentable {
    var isEmphasized = false
    var hidesSelectionHighlight = false

    func makeNSView(context: Context) -> Probe {
        let view = Probe()
        view.isEmphasized = isEmphasized
        view.hidesSelectionHighlight = hidesSelectionHighlight
        return view
    }

    func updateNSView(_ view: Probe, context: Context) {
        view.isEmphasized = isEmphasized
        view.hidesSelectionHighlight = hidesSelectionHighlight
        view.attach()
    }

    static func dismantleNSView(_ view: Probe, coordinator: ()) {
        view.observations = []
    }

    final class Probe: NSView {
        var isEmphasized = false
        var hidesSelectionHighlight = false
        weak var observedRow: NSTableRowView?
        var observations: [NSKeyValueObservation] = []
        private var systemSelectionStyle: NSTableView.SelectionHighlightStyle?

        override func viewDidMoveToWindow() {
            super.viewDidMoveToWindow()
            attach()
        }

        override func viewDidMoveToSuperview() {
            super.viewDidMoveToSuperview()
            attach()
        }

        func attach() {
            var ancestor = superview
            while let current = ancestor {
                if let row = current as? NSTableRowView {
                    if observedRow !== row {
                        observations = []
                        observedRow = row
                        systemSelectionStyle = nil
                        // Observe the actual properties rather than only selection
                        // notifications: AppKit also updates them on focus changes
                        // and may restore its own highlight when the row changes.
                        observations = [\.isEmphasized, \.isSelected].map { keyPath in
                            row.observe(keyPath, options: [.new]) { [weak self] row, _ in
                                MainActor.assumeIsolated { self?.apply(to: row) }
                            }
                        }
                    }
                    apply(to: row)
                    return
                }
                ancestor = current.superview
            }
            observations = []
            observedRow = nil
        }

        private func apply(to row: NSTableRowView) {
            if hidesSelectionHighlight {
                if systemSelectionStyle == nil { systemSelectionStyle = row.selectionHighlightStyle }
                if row.selectionHighlightStyle != .none { row.selectionHighlightStyle = .none }
            } else if let style = systemSelectionStyle, row.selectionHighlightStyle != style {
                row.selectionHighlightStyle = style
                systemSelectionStyle = nil
            }
            if row.isEmphasized != isEmphasized { row.isEmphasized = isEmphasized }
            // The selection already shows what a right-click acts on, so the
            // list draws no ring around the clicked rows.
            if let table = row.superview as? NSTableView {
                ContextMenuHighlight.hide(in: table)
            }
        }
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
                textColor: previewTextColor
            )
            .frame(maxWidth: .infinity, alignment: .leading)
            .togglesOnDoubleClick(toggleExpanded)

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

private struct FontInspector: View {
    @Bindable var catalog: FontCatalog
    @Bindable var viewState: LibraryViewState
    @Environment(AppSettings.self) private var settings
    @Binding var comparisonVisible: Bool
    @State private var missingCharacters: [String] = []
    @State private var variableAxes: VariableAxesState?
    @State private var metadata: FontNameTable.Metadata?
    @Environment(\.openWindow) private var openWindow

    /// The size of the inspector's specimen; also the point size the variable
    /// axis values are read at, so the sliders match what the specimen shows.
    private static let previewSize: CGFloat = 40

    private struct VariableAxesState {
        let faceID: FontFace.ID
        let info: VariableFontInfo
    }

    var body: some View {
        if let pair = catalog.mixedPair(for: viewState.selection) {
            mixedPairInspector(pair)
        } else if let family = catalog.family(for: viewState.inspectorSelection) {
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
                        text: previewText(for: family),
                        postScriptName: family.previewFace?.postScriptName,
                        fileURL: family.previewFace?.fileURL,
                        size: Self.previewSize,
                        lines: 2,
                        variations: settings.variationValues(for: family.previewFace)
                    )

                    if !missingCharacters.isEmpty {
                        missingCharactersNotice
                    }

                    inspectorDetail(String(localized: "Classification"), family.category.title)
                    inspectorDetail(String(localized: "Language"), family.languageDescription)
                    inspectorDetail(String(localized: "Styles"), "\(family.faces.count)")

                    inspectorDetail(String(localized: "Glyphs")) {
                        HStack {
                            Text(metadata?.glyphCount?.formatted() ?? "—")
                                .font(.callout)
                                .textSelection(.enabled)
                            Spacer(minLength: 12)
                            Button(String(localized: "Browse Glyphs")) {
                                openWindow(id: GlyphWindow.id, value: family.id)
                            }
                            .controlSize(.small)
                            .disabled(family.previewFace == nil)
                            .help(String(localized: "Show every character this font can display"))
                        }
                    }

                    if let face = family.previewFace,
                       let variableAxes,
                       variableAxes.faceID == face.id,
                       !variableAxes.info.axes.isEmpty {
                        variableAxesSection(face: face, info: variableAxes.info)
                    }

                    Divider()

                    // Where to manage an unmanaged font is shown on the
                    // row's lock icon, so the inspector names the source only.
                    inspectorDetail(String(localized: "Source"), family.source.title)

                    if let metadata {
                        metadataSection(metadata)
                    }
                }
                .padding(20)
            }
            .task(id: missingCharactersKey(for: family)) {
                let text = previewText(for: family)
                // Clear while checking so the notice never describes the
                // previously selected font.
                missingCharacters = []
                let missing = await catalog.missingCharacters(in: text, for: family)
                guard !Task.isCancelled else { return }
                missingCharacters = missing
            }
            .task(id: family.id) {
                let face = family.previewFace
                variableAxes = nil
                let info = await catalog.variableInfo(for: family, size: Self.previewSize)
                guard !Task.isCancelled else { return }
                variableAxes = face.flatMap { face in
                    info.map { VariableAxesState(faceID: face.id, info: $0) }
                }
            }
            .task(id: family.id) {
                let face = family.previewFace
                metadata = nil
                let loaded = await catalog.fontMetadata(
                    forPostScriptName: face?.postScriptName,
                    fileURL: face?.fileURL
                )
                guard !Task.isCancelled else { return }
                metadata = loaded
            }
        } else if viewState.selection.count > 1 {
            ContentUnavailableView {
                Label(String(localized: "\(viewState.selection.count) fonts selected"), systemImage: "rectangle.split.2x1")
            } description: {
                Text(String(localized: "Compare them side by side, or select a single font to edit its details."))
            } actions: {
                if let sources = catalog.mixedPairSources(in: viewState.selectedFamilies(catalog: catalog)) {
                    Button(String(localized: "Create Mixed Pair")) {
                        viewState.createMixedPair(sources.japanese, sources.latin, catalog: catalog)
                    }
                }
                Button(String(localized: "Compare")) { comparisonVisible = true }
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
            result[entry.script] = PreviewFaceSpec(
                postScriptName: entry.reference.postScriptName,
                fileURL: catalog.face(for: entry.reference)?.fileURL,
                variations: settings.variationValues(for: entry.reference.postScriptName),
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

    private func missingCharactersKey(for family: FontFamily) -> MissingCharactersKey {
        MissingCharactersKey(familyID: family.id, text: previewText(for: family))
    }

    private func previewText(for family: FontFamily) -> String {
        settings.effectivePreviewText(for: family, entered: viewState.previewText)
    }

    /// Characters of the preview text the selected font cannot display. The
    /// inspector is the only place missing coverage is surfaced; list rows stay
    /// unmarked.
    private var missingCharactersNotice: some View {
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
    let familyID: String
    let text: String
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

private struct ComparisonView: View {
    @Environment(AppSettings.self) private var settings
    @State private var items: [ComparisonItem]
    /// The comparison's own sample text and size: they start from the
    /// library's but never write back, so trying them here leaves the list as is.
    @State private var previewText: String
    @State private var previewSize: Double
    @State private var addingFont = false
    @Environment(\.dismiss) private var dismiss

    init(previewText: String, previewSize: Double, entries: [(family: FontFamily, face: FontFace?)]) {
        _previewText = State(initialValue: previewText)
        _previewSize = State(initialValue: previewSize)
        _items = State(initialValue: entries.map { ComparisonItem(family: $0.family, face: $0.face) })
    }

    /// The sheet is the specimen page itself: the chosen background fills it
    /// and the glass header floats above the scrolling specimens.
    private var pageColor: Color {
        settings.previewBackgroundColor ?? Color(nsColor: .windowBackgroundColor)
    }

    private var inkColor: Color {
        settings.previewTextColor ?? .primary
    }

    var body: some View {
        Group {
            if items.isEmpty {
                ContentUnavailableView(String(localized: "Nothing to compare"), systemImage: "rectangle.split.2x1")
                    .foregroundStyle(inkColor)
                    .frame(maxWidth: .infinity, maxHeight: .infinity)
            } else {
                ScrollView {
                    LazyVStack(alignment: .leading, spacing: 0) {
                        ForEach(Array(items.enumerated()), id: \.element.id) { index, item in
                            if index > 0 {
                                Rectangle()
                                    .fill(inkColor.opacity(0.12))
                                    .frame(height: 1)
                            }
                            ComparisonRow(
                                item: item,
                                previewText: previewText,
                                previewSize: previewSize,
                                inkColor: inkColor,
                                onSelectFace: { face in select(face, for: item) },
                                onRemove: { remove(item) }
                            )
                        }
                    }
                    .padding(.horizontal, 28)
                    .padding(.bottom, 12)
                }
                .scrollEdgeEffectStyle(.soft, for: .top)
            }
        }
        .safeAreaInset(edge: .top, spacing: 0) { header }
        .specimenColorScheme(for: settings.previewBackgroundColor)
        .background(pageColor)
        .frame(minWidth: 780, idealWidth: 880, minHeight: 480, idealHeight: 640)
    }

    /// One floating row of glass controls in two groups: the specimen
    /// settings (sample text and size) and the actions (+ and Done).
    private var header: some View {
        GlassEffectContainer(spacing: 10) {
            HStack(spacing: 10) {
                TextField(String(localized: "Sample text"), text: $previewText,
                          prompt: Text(String(localized: "Sample text")).foregroundStyle(.tertiary))
                    .textFieldStyle(.plain)
                    .font(.system(size: 13))
                    .padding(.horizontal, 14)
                    .frame(height: 36)
                    .glassEffect(.regular.interactive(), in: .capsule)

                PreviewSizeControl(size: $previewSize)

                // The actions sit apart from the specimen settings.
                Spacer().frame(width: 6)

                Button {
                    addingFont.toggle()
                } label: {
                    Image(systemName: "plus")
                        .font(.system(size: 13, weight: .medium))
                        .frame(width: 36, height: 36)
                        .contentShape(.circle)
                }
                .buttonStyle(.plain)
                .glassEffect(.regular.interactive(), in: .circle)
                .help(String(localized: "Add Font to Comparison"))
                .accessibilityLabel(String(localized: "Add Font to Comparison"))
                .popover(isPresented: $addingFont, arrowEdge: .bottom) {
                    ComparisonFontPicker(excluded: Set(items.map(\.family.id))) { family in
                        add(family)
                    }
                }

                Button(String(localized: "Done")) { dismiss() }
                    .keyboardShortcut(.defaultAction)
                    .buttonStyle(.glassProminent)
                    .buttonBorderShape(.capsule)
                    .controlSize(.extraLarge)
            }
        }
        .padding(.horizontal, 16)
        .padding(.top, 16)
        .padding(.bottom, 8)
    }

    private func remove(_ item: ComparisonItem) {
        withAnimation(.easeOut(duration: 0.2)) {
            items.removeAll { $0.id == item.id }
        }
    }

    private func add(_ family: FontFamily) {
        guard !items.contains(where: { $0.family.id == family.id }) else { return }
        withAnimation(.easeOut(duration: 0.2)) {
            items.append(ComparisonItem(family: family))
        }
    }

    /// The weight is the sheet's own choice; the library keeps its preview style.
    private func select(_ face: FontFace, for item: ComparisonItem) {
        guard let index = items.firstIndex(where: { $0.id == item.id }) else { return }
        items[index].faceID = face.id
    }
}

/// One row of the comparison: a family and the face it is drawn in. The face
/// starts as the selected style row, or the family's preview style when the
/// family row itself was selected, and can be changed per row. A family can
/// appear on several rows, one per selected style.
private struct ComparisonItem: Identifiable {
    let id = UUID()
    let family: FontFamily
    var faceID: FontFace.ID?

    init(family: FontFamily, face: FontFace? = nil) {
        self.family = family
        faceID = (face ?? family.previewFace)?.id
    }

    var face: FontFace? {
        family.faces.first { $0.id == faceID } ?? family.previewFace
    }

    /// Light to heavy, as in the library's expanded style rows.
    var facesByWeight: [FontFace] {
        family.faces.sorted {
            $0.weight != $1.weight
                ? $0.weight < $1.weight
                : $0.styleName.localizedStandardCompare($1.styleName) == .orderedAscending
        }
    }
}

/// The comparison's “+” popover: a search field over the library's families,
/// each drawn in its own preview face. Clicking a family, or Return for the
/// highlighted one, adds it; the popover stays open so several can be added,
/// and families already compared leave the list.
private struct ComparisonFontPicker: View {
    let excluded: Set<FontFamily.ID>
    let onAdd: (FontFamily) -> Void
    @Environment(FontCatalog.self) private var catalog
    @State private var query = ""
    @State private var highlighted: FontFamily.ID?
    @FocusState private var searchFocused: Bool

    private var matches: [FontFamily] {
        let text = query.trimmingCharacters(in: .whitespacesAndNewlines)
        return catalog.families
            .filter { !excluded.contains($0.id) && $0.previewFace != nil }
            .filter { text.isEmpty || $0.name.localizedCaseInsensitiveContains(text) }
            .sorted { $0.name.localizedStandardCompare($1.name) == .orderedAscending }
    }

    var body: some View {
        let matches = matches
        VStack(spacing: 0) {
            HStack(spacing: 6) {
                Image(systemName: "magnifyingglass")
                    .foregroundStyle(.secondary)
                TextField(String(localized: "Search fonts"), text: $query)
                    .textFieldStyle(.plain)
                    .focused($searchFocused)
                    .onKeyPress(.downArrow, phases: [.down, .repeat]) { _ in
                        move(by: 1, in: matches)
                        return .handled
                    }
                    .onKeyPress(.upArrow, phases: [.down, .repeat]) { _ in
                        move(by: -1, in: matches)
                        return .handled
                    }
                    .onSubmit {
                        if let family = matches.first(where: { $0.id == highlighted }) ?? matches.first {
                            onAdd(family)
                        }
                    }
            }
            .padding(.horizontal, 12)
            .frame(height: 34)

            Divider()

            ScrollViewReader { proxy in
                ScrollView {
                    LazyVStack(spacing: 0) {
                        ForEach(matches) { family in
                            row(family, isHighlighted: family.id == highlighted)
                                .id(family.id)
                                .onHover { if $0 { highlighted = family.id } }
                                .onTapGesture { onAdd(family) }
                        }
                    }
                    .padding(5)
                }
                .overlay {
                    if matches.isEmpty {
                        Text(String(localized: "No matches"))
                            .foregroundStyle(.secondary)
                    }
                }
                .onChange(of: highlighted) { _, id in
                    if let id { proxy.scrollTo(id) }
                }
            }
            .frame(height: 320)
        }
        .frame(width: 320)
        .defaultFocus($searchFocused, true)
        .onChange(of: query) { highlighted = nil }
    }

    private func row(_ family: FontFamily, isHighlighted: Bool) -> some View {
        HStack(alignment: .firstTextBaseline, spacing: 8) {
            Text(family.name)
                .font(FontResolver.shared.previewFont(
                    postScriptName: family.previewFace?.postScriptName,
                    fileURL: family.previewFace?.fileURL,
                    size: 15,
                    variations: nil
                ))
                .lineLimit(1)
            Spacer(minLength: 0)
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .padding(.horizontal, 8)
        .padding(.vertical, 5)
        .foregroundStyle(isHighlighted ? Color.specimenHighlightLabel : Color.primary)
        .background {
            if isHighlighted {
                RoundedRectangle(cornerRadius: 6, style: .continuous)
                    .fill(Color.specimenHighlight)
            }
        }
        .contentShape(.rect)
    }

    private func move(by step: Int, in matches: [FontFamily]) {
        guard !matches.isEmpty else { return }
        let current = matches.firstIndex { $0.id == highlighted } ?? (step > 0 ? -1 : matches.count)
        highlighted = matches[min(max(current + step, 0), matches.count - 1)].id
    }
}

/// One family in the comparison: its name and style above a specimen drawn
/// straight on the sheet's page color.
private struct ComparisonRow: View {
    let item: ComparisonItem
    let previewText: String
    let previewSize: Double
    let inkColor: Color
    let onSelectFace: (FontFace) -> Void
    let onRemove: () -> Void
    @Environment(AppSettings.self) private var settings
    @State private var hovering = false

    var body: some View {
        VStack(alignment: .leading, spacing: 6) {
            // Centered, not baseline-aligned: a Menu reports no text baseline,
            // so baseline alignment drops the weight menu to its bottom edge.
            // The name and style share one size, so centers keep baselines level.
            HStack(alignment: .center, spacing: 2) {
                Text(item.family.name)
                    .font(.system(size: 12, weight: .semibold))
                    .foregroundStyle(inkColor.opacity(0.75))
                    .lineLimit(1)
                weightMenu
                Spacer(minLength: 8)
                Button(action: onRemove) {
                    Image(systemName: "xmark")
                        .font(.system(size: 9, weight: .bold))
                        .frame(width: 20, height: 20)
                }
                .buttonStyle(.plain)
                .foregroundStyle(inkColor.opacity(0.7))
                .glassEffect(.regular.interactive(), in: .circle)
                .opacity(hovering ? 1 : 0)
                .help(String(localized: "Remove from comparison"))
                .accessibilityLabel(String(localized: "Remove from comparison"))
            }
            FontPreviewText(
                text: settings.effectivePreviewText(for: item.family, entered: previewText),
                postScriptName: item.face?.postScriptName,
                fileURL: item.face?.fileURL,
                size: previewSize,
                lines: 2,
                variations: settings.variationValues(for: item.face),
                textColor: inkColor,
                fixedHeight: false,
                fillsWidth: true
            )
        }
        .padding(.vertical, 18)
        .contentShape(Rectangle())
        .onHover { hovering = $0 }
        .transition(.opacity)
    }

    /// The style name doubles as the weight menu. It reads like the plain
    /// style label of a single-style family (same tint and position), with a
    /// small chevron and a faint capsule that appears on hover, so the row
    /// header stays quiet next to the specimen.
    @ViewBuilder
    private var weightMenu: some View {
        let style = item.face?.styleName ?? ""
        if item.family.faces.count > 1 {
            Menu {
                ForEach(item.facesByWeight) { face in
                    Toggle(isOn: Binding(
                        get: { face.id == item.face?.id },
                        set: { if $0 { onSelectFace(face) } }
                    )) {
                        Text(face.styleName)
                    }
                }
            } label: {
                ComparisonStyleLabel(style: style, inkColor: inkColor, showsChevron: true)
            }
            .menuStyle(.button)
            .buttonStyle(.plain)
            .menuIndicator(.hidden)
            .fixedSize()
            .help(String(localized: "Style"))
            .accessibilityLabel(String(localized: "Style"))
        } else if !style.isEmpty {
            ComparisonStyleLabel(style: style, inkColor: inkColor, showsChevron: false)
        }
    }
}

/// A row's style name, shared by the weight menu and single-style families so
/// both sit at the same inset and tint. Quick Look's comparison uses it too.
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
    /// Each increment briefly bounces the icon and draws it in the full label
    /// color, so the row shows that something just arrived in it.
    var pulse = 0
    @State private var isPulsing = false

    init(title: String, systemImage: String) {
        self.title = title
        self.icon = .symbol(systemImage)
    }

    init(title: String, icon: SourceIcon, pulse: Int = 0) {
        self.title = title
        self.icon = icon
        self.pulse = pulse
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
        // Sidebar and OutlineGroup can otherwise reduce nested rows to the
        // smaller hierarchical style. Pin every navigation label to the same
        // AppKit system size while preserving indentation.
        .font(.system(size: NSFont.systemFontSize))
    }
}

/// Lets a sidebar row take font rows dragged from the library. While a drag
/// hovers over it, the whole row is shaded in the shape of its selection.
/// Without an action the row is unchanged.
private struct FamilyDropTarget: ViewModifier {
    @Environment(AppSettings.self) private var settings
    var target: SidebarAddTarget? = nil
    let perform: (([FontFamilyDrag]) -> Bool)?
    @State private var isTargeted = false

    func body(content: Content) -> some View {
        if let perform {
            content
                .frame(maxWidth: .infinity, alignment: .leading)
                .contentShape(Rectangle())
                .background(TableRowDropHighlight(
                    target: target,
                    isTargeted: isTargeted,
                    color: NSColor(settings.previewTextColor ?? Color(nsColor: .labelColor)).withAlphaComponent(0.14)
                ))
                .dropDestination(for: FontFamilyDrag.self) { drops, _ in
                    perform(drops)
                } isTargeted: { targeted in
                    isTargeted = targeted
                }
        } else {
            content
        }
    }
}

/// Shades the enclosing table row behind its content, in the rounded shape
/// of the sidebar's selection. AppKit's own drop-target state is not used:
/// the sidebar list resets it while a drag moves, and the two fought into a
/// flicker.
private struct TableRowDropHighlight: NSViewRepresentable {
    let target: SidebarAddTarget?
    let isTargeted: Bool
    let color: NSColor

    private static let identifier = NSUserInterfaceItemIdentifier("TypeCaseDropHighlight")

    func makeNSView(context: Context) -> Probe {
        let probe = Probe()
        probe.configuration = self
        return probe
    }

    func updateNSView(_ probe: Probe, context: Context) {
        probe.configuration = self
        probe.apply()
    }

    /// Applies the highlight once it sits inside its row; SwiftUI can update
    /// the representable before AppKit has placed it there.
    final class Probe: NSView {
        var configuration: TableRowDropHighlight?

        override func viewDidMoveToWindow() {
            super.viewDidMoveToWindow()
            apply()
        }

        func apply() {
            guard let configuration else { return }
            var ancestor = superview
            while let current = ancestor {
                if let row = current as? NSTableRowView {
                    configuration.apply(to: row)
                    return
                }
                ancestor = current.superview
            }
        }
    }

    fileprivate func apply(to row: NSTableRowView) {
        // The row is also where fonts added to it fly to.
        if let target { AddFeedback.register(row, for: target) }
        let highlight = row.subviews.first { $0.identifier == Self.identifier } ?? {
            let highlight = NSView()
            highlight.identifier = Self.identifier
            highlight.wantsLayer = true
            highlight.layer?.cornerRadius = 8
            highlight.layer?.cornerCurve = .continuous
            highlight.autoresizingMask = [.width, .height]
            // The sidebar's selection is inset 10 pt from each side.
            highlight.frame = row.bounds.insetBy(dx: 10, dy: 0)
            row.addSubview(highlight, positioned: .below, relativeTo: nil)
            return highlight
        }()
        highlight.layer?.backgroundColor = color.cgColor
        // A selected row is already shaded in this shape; adding the drop
        // shade on top of it doubled the fill.
        highlight.isHidden = !isTargeted || row.isSelected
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
