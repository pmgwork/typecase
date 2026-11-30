import SwiftUI
import UniformTypeIdentifiers

/// One compared font: the name and style small above the specimen. Shared by
/// the comparison panel beside the library and Quick Look's comparison page.
struct ComparisonRow: View {
    let family: FontFamily
    let face: FontFace
    /// A family row lets its style be chosen here; a style row is that style.
    let choosesStyle: Bool
    let text: String
    let size: Double
    let variations: [UInt32: Double]?
    let textColor: Color
    let chooseFace: (FontFace.ID) -> Void
    let onRemove: (() -> Void)?
    var blursUnderHeader = false
    @State private var isHovered = false

    var body: some View {
        VStack(alignment: .leading, spacing: 6) {
            // Centered: a Menu reports no text baseline.
            HStack(alignment: .center, spacing: 2) {
                Text(family.name)
                    .font(.system(size: 12, weight: .semibold))
                    .foregroundStyle(textColor.opacity(0.75))
                    .lineLimit(1)
                    .progressiveTopBlur(from: .libraryList, height: ProgressiveBlur.listBand,
                                        isEnabled: blursUnderHeader)
                if choosesStyle && family.faces.count > 1 {
                    styleMenu
                } else {
                    ComparisonStyleLabel(style: face.styleName, inkColor: textColor, showsChevron: false)
                        .progressiveTopBlur(from: .libraryList, height: ProgressiveBlur.listBand,
                                            isEnabled: blursUnderHeader)
                }
                Spacer(minLength: 8)
                if let onRemove {
                    // Always there, faint, in the specimen's ink: a window that
                    // is not key gets no hover, so a button shown only on hover
                    // could stay hidden.
                    Button(action: onRemove) {
                        Image(systemName: "xmark.circle.fill")
                            .font(.system(size: 14))
                            .foregroundStyle(textColor.opacity(isHovered ? 0.6 : 0.3))
                            .frame(width: 20, height: 20)
                            .contentShape(.circle)
                    }
                    .buttonStyle(.plain)
                    .help(String(localized: "Remove from comparison"))
                    .accessibilityLabel(String(localized: "Remove from comparison"))
                }
            }
            FontPreviewText(
                text: text,
                postScriptName: face.postScriptName,
                fileURL: face.fileURL,
                size: size,
                lines: 2,
                variations: variations,
                textColor: textColor,
                fixedHeight: false,
                fillsWidth: true
            )
            .progressiveTopBlur(from: .libraryList, height: ProgressiveBlur.listBand,
                                isEnabled: blursUnderHeader)
        }
        .padding(.vertical, 18)
        .contentShape(.rect)
        .onHover { isHovered = $0 }
    }

    private var styleMenu: some View {
        let faces = family.faces.sorted {
            $0.weight != $1.weight
                ? $0.weight < $1.weight
                : $0.styleName.localizedStandardCompare($1.styleName) == .orderedAscending
        }
        return Menu {
            ForEach(faces) { option in
                Toggle(isOn: Binding(
                    get: { option.id == face.id },
                    set: { if $0 { chooseFace(option.id) } }
                )) {
                    Text(option.styleName)
                }
            }
        } label: {
            ComparisonStyleLabel(style: face.styleName, inkColor: textColor, showsChevron: true)
        }
        .menuStyle(.button)
        .buttonStyle(.plain)
        .menuIndicator(.hidden)
        .fixedSize()
        .help(String(localized: "Style"))
        .accessibilityLabel(String(localized: "Style"))
    }
}

/// Fonts set one under another, in a panel of its own beside the library,
/// as a mail app opens a message beside its list. It opens from the band's
/// Compare with the fonts selected then, and from there it is its own: the
/// list's selection can move on while fonts are dropped in and removed
/// with each row's ×. It takes the inspector's place until closed, and
/// follows the list's preview text.
struct ComparisonPanel: View, Equatable {
    @Bindable var catalog: FontCatalog
    @Bindable var viewState: LibraryViewState
    let close: () -> Void

    static func == (lhs: Self, rhs: Self) -> Bool {
        lhs.catalog === rhs.catalog && lhs.viewState === rhs.viewState
    }
    @Environment(AppSettings.self) private var settings
    @AppStorage("tagsExpanded") private var tagsExpanded = true
    @State private var size: Double?
    @State private var savingAsTag = false
    @State private var tagName = ""
    @State private var isDropTargeted = false

    private var textColor: Color { settings.previewTextColor ?? Color(nsColor: .labelColor) }

    /// The compared fonts that are still in the library.
    private var fonts: [(font: ComparedFont, family: FontFamily, face: FontFace)] {
        viewState.comparedFonts.compactMap { font in
            guard let family = catalog.familyByID[font.familyID],
                  let face = family.faces.first(where: { $0.id == font.faceID }) ?? family.previewFace else { return nil }
            return (font, family, face)
        }
    }

    var body: some View {
        let fonts = fonts
        ZStack(alignment: .top) {
            if fonts.isEmpty {
                ContentUnavailableView {
                    Label(String(localized: "No Font Selected"), systemImage: "textformat")
                } description: {
                    Text(String(localized: "Drag fonts here."))
                }
                .frame(maxWidth: .infinity, maxHeight: .infinity)
                .padding(.top, LibraryPanel.headerHeight)
            } else {
                rows(fonts)
            }
            header(count: fonts.count, familyIDs: fonts.map(\.family.id))
        }
        .foregroundStyle(textColor)
        .contentShape(Rectangle())
        .overlay {
            if isDropTargeted {
                RoundedRectangle(cornerRadius: LibraryPanel.cornerRadius)
                    .fill(textColor.opacity(0.06))
                    .overlay {
                        RoundedRectangle(cornerRadius: LibraryPanel.cornerRadius)
                            .strokeBorder(textColor.opacity(0.4), lineWidth: 2)
                    }
                    .allowsHitTesting(false)
            }
        }
        .onDrop(of: [.typeCaseFontFamily], delegate: FontFamilyDropDelegate(isTargeted: $isDropTargeted) { drops in
            guard viewState.isComparing else { return false }
            return withAnimation(.easeOut(duration: 0.2)) {
                viewState.addComparisonFonts(drops.flatMap { $0.selectionIDs ?? $0.familyIDs },
                                             families: catalog.familyByID)
            }
        })
    }

    private func rows(_ fonts: [(font: ComparedFont, family: FontFamily, face: FontFace)]) -> some View {
        ScrollView {
            LazyVStack(alignment: .leading, spacing: 0) {
                ForEach(Array(fonts.enumerated()), id: \.element.font.id) { index, entry in
                    if index > 0 {
                        Rectangle().fill(textColor.opacity(0.12)).frame(height: 1)
                    }
                    ComparisonRow(
                        family: entry.family,
                        face: entry.face,
                        choosesStyle: entry.font.choosesStyle,
                        text: settings.effectivePreviewText(for: entry.family, entered: viewState.listPreviewText),
                        size: size ?? settings.previewSize,
                        variations: settings.variationValues(for: entry.face),
                        textColor: textColor,
                        chooseFace: { faceID in
                            guard let index = viewState.comparedFonts.firstIndex(where: { $0.id == entry.font.id }) else { return }
                            viewState.comparedFonts[index].faceID = faceID
                        },
                        onRemove: {
                            withAnimation(.easeOut(duration: 0.2)) {
                                viewState.comparedFonts.removeAll { $0.id == entry.font.id }
                            }
                        },
                        blursUnderHeader: true
                    )
                }
            }
            .padding(.horizontal, 22)
            .padding(.bottom, 12)
        }
        .contentMargins(.top, LibraryPanel.headerHeight, for: .scrollContent)
    }

    private func header(count: Int, familyIDs: [FontFamily.ID]) -> some View {
        GeometryReader { proxy in
            let progress = min(1, max(0, (proxy.size.width - 272) / 68))
            let sliderWidth = 36 + 48 * progress
            HStack(spacing: 0) {
                HStack(spacing: 6) {
                    glassButton(String(localized: "Close"), systemImage: "xmark", action: close)
                    Text(String(localized: "\(count) fonts"))
                        .font(.system(size: 13, weight: .semibold))
                        .foregroundStyle(textColor.opacity(0.8))
                        .lineLimit(1)
                        .allowsTightening(true)
                        .minimumScaleFactor(0.85)
                        .padding(.leading, 2)
                }
                Spacer(minLength: 4)
                HStack(spacing: 5) {
                    PreviewSizeControl(
                        size: Binding(get: { size ?? settings.previewSize }, set: { size = $0 }),
                        sliderWidth: sliderWidth
                    )
                    addToMenu(familyIDs)
                        .popover(isPresented: $savingAsTag, arrowEdge: .bottom) { saveAsTagForm(familyIDs) }
                }
            }
            .padding(.horizontal, 8)
            .frame(maxWidth: .infinity, maxHeight: .infinity)
        }
        .frame(height: LibraryPanel.headerHeight)
        .background { WindowDragArea() }
    }

    private func addToMenu(_ familyIDs: [FontFamily.ID]) -> some View {
        let families = Set(familyIDs).compactMap { catalog.familyByID[$0] }
        return Menu {
            Button {
                let added = families.filter { !catalog.isInQuickCollection($0) }
                catalog.setInQuickCollection(true, families: added)
                settings.showQuickCollectionSection = true
                AddFeedback.show(added, addedTo: .quickCollection, title: SidebarAddTarget.quickCollection.addedTitle)
            } label: {
                Label(String(localized: "Quick Collection"), systemImage:
                    families.allSatisfy { catalog.isInQuickCollection($0) } ? "checkmark" : "tray")
            }
            .disabled(families.allSatisfy { catalog.isInQuickCollection($0) })

            Divider()
            ForEach(catalog.allTags, id: \.self) { tag in
                Button {
                    let added = families.filter { !catalog.hasTag(tag, in: $0) }
                    _ = catalog.saveFamiliesAsTag(name: tag, familyIDs: familyIDs)
                    settings.showTagsSection = true
                    tagsExpanded = true
                    AddFeedback.show(added, addedTo: .tag(tag), title: SidebarAddTarget.tag(tag).addedTitle)
                } label: {
                    Label(tag, systemImage:
                        families.allSatisfy { catalog.hasTag(tag, in: $0) } ? "checkmark" : "tag")
                }
                .disabled(families.allSatisfy { catalog.hasTag(tag, in: $0) })
            }
            Button {
                tagName = ""
                savingAsTag = true
            } label: {
                Label(String(localized: "New Tag…"), systemImage: "plus")
            }
        } label: {
            Image(systemName: "plus")
                .font(.system(size: 14))
                .frame(width: 36, height: 36)
                .contentShape(Circle())
        }
        .menuStyle(.button)
        .buttonStyle(.plain)
        .menuIndicator(.hidden)
        .foregroundStyle(textColor)
        .glassEffect(.regular.interactive(), in: .circle)
        .disabled(families.isEmpty)
        .help(String(localized: "Add to…"))
        .accessibilityLabel(String(localized: "Add to…"))
    }

    private func glassButton(_ title: String, systemImage: String, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            Image(systemName: systemImage)
                .font(.system(size: 14))
                .frame(width: 36, height: 36)
                .contentShape(Circle())
        }
        .buttonStyle(.plain)
        .foregroundStyle(textColor)
        .glassEffect(.regular.interactive(), in: .circle)
        .help(title)
        .accessibilityLabel(title)
    }

    private func saveAsTagForm(_ familyIDs: [FontFamily.ID]) -> some View {
        VStack(alignment: .leading, spacing: 12) {
            Text(String(localized: "Save as Tag")).font(.headline)
            TextField(String(localized: "Name"), text: $tagName)
                .textFieldStyle(.roundedBorder)
                .onSubmit { saveAsTag(familyIDs) }
            HStack {
                Button(String(localized: "Cancel")) { savingAsTag = false }
                Spacer()
                Button(String(localized: "Save")) { saveAsTag(familyIDs) }
                    .disabled(tagName.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
            }
        }
        .padding(16)
        .frame(width: 280)
    }

    private func saveAsTag(_ familyIDs: [FontFamily.ID]) {
        guard catalog.saveFamiliesAsTag(name: tagName, familyIDs: familyIDs) != nil else { return }
        settings.showTagsSection = true
        tagsExpanded = true
        savingAsTag = false
    }
}
