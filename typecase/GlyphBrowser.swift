import AppKit
import CoreGraphics
import CoreText
import SwiftUI

/// The identifier of the glyph window scene. The inspector's Browse Glyphs
/// button opens one window per family.
enum GlyphWindow {
    static let id = "glyphBrowser"
}

/// The glyph window's content: resolves the family it was opened for, which
/// can still be loading when the window is restored at launch.
struct GlyphBrowserWindow: View {
    @Bindable var catalog: FontCatalog
    let familyID: FontFamily.ID?

    var body: some View {
        if let family = catalog.families.first(where: { $0.id == familyID }) {
            GlyphBrowser(catalog: catalog, family: family)
        } else if catalog.families.isEmpty {
            ProgressView()
                .frame(minWidth: 860, minHeight: 560)
        } else {
            ContentUnavailableView(
                String(localized: "Font unavailable"),
                systemImage: "textformat",
                description: Text(String(localized: "The font is no longer in the library."))
            )
            .frame(minWidth: 860, minHeight: 560)
        }
    }
}

/// Every character a font can display, in a lazily drawn grid. Fonts that are
/// not activated are drawn straight from their files through `FontResolver`.
struct GlyphBrowser: View {
    let catalog: FontCatalog
    @Environment(AppSettings.self) private var settings
    let family: FontFamily
    @State private var faceID: FontFace.ID?
    @State private var block: GlyphBlock = .all
    @State private var query = ""
    @State private var inventory: GlyphInventory?
    @State private var visibleCodePoints: [UInt32] = []
    @State private var selection: UInt32?
    @State private var gridWidth: CGFloat = 0

    private static let cellMinimumWidth: CGFloat = 68
    private static let cellHeight: CGFloat = 78
    private static let glyphSize: CGFloat = 30
    /// The size the detail specimen reads its outlines and metrics at; the
    /// canvas scales them to fit.
    private static let specimenSize: CGFloat = 100

    init(catalog: FontCatalog, family: FontFamily) {
        self.catalog = catalog
        self.family = family
        _faceID = State(initialValue: family.previewFace?.id)
    }

    private var face: FontFace? {
        family.faces.first { $0.id == faceID } ?? family.previewFace
    }

    private struct FilterKey: Hashable {
        let face: FontFace.ID?
        let block: GlyphBlock
        let query: String
        let isLoaded: Bool
    }

    var body: some View {
        HStack(spacing: 0) {
            grid
                .frame(maxWidth: .infinity, maxHeight: .infinity)
                .background { (settings.previewBackgroundColor ?? .clear).ignoresSafeArea() }
            Divider()
            detail
                .frame(width: 300)
                .frame(maxHeight: .infinity)
                .background(settings.previewBackgroundColor == nil ? Color(nsColor: .controlBackgroundColor) : .clear)
                .specimenChrome(for: settings.previewBackgroundColor)
        }
        .frame(minWidth: 860, minHeight: 560)
        // The window itself takes the canvas color, so nothing white shows
        // under the toolbar above either column.
        .background { WindowCanvas(color: settings.previewBackgroundColor) }
        .navigationTitle(family.name)
        .navigationSubtitle(summary)
        // The controls live in the window's own toolbar, where macOS draws
        // them as Liquid Glass over the glyphs scrolling beneath; the
        // toolbar's scroll edge effect keeps the title legible over them.
        .toolbar {
            ToolbarItem {
                GlyphBlockTabs(selection: $block, counts: blockCounts)
                    .fixedSize()
            }
            if family.faces.count > 1 {
                ToolbarItem(placement: .primaryAction) {
                    Menu {
                        Picker(String(localized: "Style"), selection: $faceID) {
                            ForEach(family.faces) { face in
                                Text(face.styleName).tag(Optional(face.id))
                            }
                        }
                    } label: {
                        HStack(spacing: 8) {
                            Text(face?.styleName ?? String(localized: "Style"))
                                .font(.body)
                            Image(systemName: "chevron.down")
                                .font(.system(size: 10, weight: .semibold))
                        }
                        .fixedSize()
                        .padding(.horizontal, 14)
                        .frame(minWidth: 64, minHeight: 32)
                        .contentShape(.capsule)
                        .glassEffect(.regular.interactive(), in: .capsule)
                    }
                    .menuStyle(.button)
                    .buttonStyle(.plain)
                    .menuIndicator(.hidden)
                    .fixedSize(horizontal: true, vertical: false)
                    .accessibilityLabel(String(localized: "Style"))
                    .help(String(localized: "Style"))
                }
                .sharedBackgroundVisibility(.hidden)
            }
        }
        .searchable(text: $query, placement: .toolbar, prompt: String(localized: "Character, U+, or name"))
        .task(id: face?.id) {
            guard let face else { return }
            inventory = nil
            selection = nil
            let loaded = await catalog.glyphInventory(for: face)
            guard !Task.isCancelled else { return }
            inventory = loaded
            // A style without this group's characters has no tab for it.
            if loaded.codePoints(in: block).isEmpty { block = .all }
        }
        .task(id: FilterKey(face: face?.id, block: block, query: query, isLoaded: inventory != nil)) {
            guard let inventory else {
                visibleCodePoints = []
                return
            }
            // Matching Unicode names across a CJK font takes a moment, so it
            // runs off the main actor and is dropped when the query changes.
            let block = block, query = query
            let matches = await Task.detached(priority: .userInitiated) {
                inventory.codePoints(in: block, matching: query)
            }.value
            guard !Task.isCancelled else { return }
            visibleCodePoints = matches
            if let selection, !matches.contains(selection) {
                self.selection = nil
            }
        }
    }

    /// Characters per group, or `nil` while the inventory loads. Groups the
    /// face has nothing in are left out of the tabs.
    private var blockCounts: [GlyphBlock: Int]? {
        guard let inventory else { return nil }
        return Dictionary(uniqueKeysWithValues: GlyphBlock.allCases.map { ($0, inventory.codePoints(in: $0).count) })
    }

    /// "Regular · 1,234 characters", or "12 of 1,234" while a search narrows it.
    private var summary: String {
        let style = face?.styleName ?? ""
        guard let inventory else { return style }
        let total = inventory.codePoints(in: block).count
        let count = query.trimmingCharacters(in: .whitespaces).isEmpty
            ? String(localized: "\(total) characters")
            : String(localized: "\(visibleCodePoints.count) of \(total) characters")
        return style.isEmpty ? count : "\(style) · \(count)"
    }

    // MARK: - Grid

    @ViewBuilder
    private var grid: some View {
        if inventory == nil {
            ProgressView()
        } else if visibleCodePoints.isEmpty {
            if query.trimmingCharacters(in: .whitespaces).isEmpty {
                ContentUnavailableView(
                    String(localized: "No characters"),
                    systemImage: "character",
                    description: Text(String(localized: "This font has no characters in \(block.title)."))
                )
            } else {
                ContentUnavailableView.search(text: query)
            }
        } else {
            let font = cellFont
            ScrollView {
                VStack(alignment: .leading, spacing: 0) {
                    Color.clear
                        .frame(maxWidth: .infinity, maxHeight: 0)
                        .onGeometryChange(for: CGFloat.self) { $0.size.width } action: { gridWidth = $0 }
                    // LazyVGrid only builds the rows on screen, which keeps
                    // fonts with tens of thousands of glyphs responsive.
                    LazyVGrid(columns: gridColumns, spacing: 0) {
                        ForEach(visibleCodePoints, id: \.self) { codePoint in
                            GlyphCell(
                                codePoint: codePoint,
                                font: font,
                                height: Self.cellHeight,
                                isSelected: codePoint == selection,
                                selectedInk: settings.previewBackgroundColor ?? .white
                            )
                            .equatable()
                            .onTapGesture { selection = codePoint }
                            .contextMenu { cellMenu(codePoint) }
                        }
                    }
                    // Each cell draws its trailing and bottom rules; the grid
                    // closes the outer leading and top edges.
                    .overlay(alignment: .top) { GlyphRule(axis: .horizontal) }
                    .overlay(alignment: .leading) { GlyphRule(axis: .vertical) }
                }
                .padding(16)
            }
            // Start each block and search from the top rather than the
            // previous offset.
            .id(FilterKey(face: face?.id, block: block, query: query, isLoaded: true))
        }
    }

    @ViewBuilder
    private func cellMenu(_ codePoint: UInt32) -> some View {
        if let scalar = Unicode.Scalar(codePoint) {
            Button(String(localized: "Copy Character")) { catalog.copyStrings([String(scalar)]) }
            Button(String(localized: "Copy Code Point")) { catalog.copyStrings([Self.codePointText(codePoint)]) }
            if let name = Self.unicodeName(scalar) {
                Button(String(localized: "Copy Unicode Name")) { catalog.copyStrings([name]) }
            }
        }
    }

    /// Whole-point column widths keep every rule on a device pixel; adaptive
    /// columns land on fractions and the hairlines blur away.
    private var gridColumns: [GridItem] {
        let available = max(gridWidth, Self.cellMinimumWidth)
        let count = max(1, Int(available / Self.cellMinimumWidth))
        let width = (available / CGFloat(count)).rounded(.down)
        return Array(repeating: GridItem(.fixed(width), spacing: 0), count: count)
    }

    private var cellFont: Font {
        FontResolver.shared.previewFont(
            postScriptName: face?.postScriptName,
            fileURL: face?.fileURL,
            size: Self.glyphSize
        )
    }

    // MARK: - Detail

    @ViewBuilder
    private var detail: some View {
        if let selection, let scalar = Unicode.Scalar(selection), let face {
            let character = String(scalar)
            let codePoint = Self.codePointText(selection)
            let ctFont = FontResolver.shared.nsFont(
                postScriptName: face.postScriptName,
                fileURL: face.fileURL,
                size: Self.specimenSize
            ) as CTFont
            let glyph = Self.glyph(for: character, in: ctFont)
            let name = Self.unicodeName(scalar)
            ScrollView {
                VStack(alignment: .leading, spacing: 16) {
                    GlyphSpecimen(
                        character: character,
                        glyph: glyph?.id,
                        font: ctFont,
                        textFont: FontResolver.shared.previewFont(
                            postScriptName: face.postScriptName,
                            fileURL: face.fileURL,
                            size: 140
                        )
                    )
                    .frame(height: 260)
                    .background(settings.previewBackgroundColor ?? Color(nsColor: .textBackgroundColor), in: RoundedRectangle(cornerRadius: 10))
                    .overlay(RoundedRectangle(cornerRadius: 10).strokeBorder(.separator))

                    VStack(alignment: .leading, spacing: 4) {
                        Text(name.map { Self.displayName($0) } ?? codePoint)
                            .font(.headline)
                            .lineLimit(2)
                            .textSelection(.enabled)
                        Text(GlyphBlock.classify(selection).title)
                            .font(.callout)
                            .foregroundStyle(.secondary)
                    }

                    Divider()

                    Grid(alignment: .leading, horizontalSpacing: 12, verticalSpacing: 12) {
                        GridRow {
                            detailField(String(localized: "Code Point"), codePoint, copy: codePoint)
                            detailField(String(localized: "Glyph ID"), glyph.map { "\($0.id)" } ?? "—", copy: nil)
                        }
                        GridRow {
                            detailField(String(localized: "Glyph Name"), glyph?.name ?? "—", copy: glyph?.name)
                            detailField(String(localized: "Advance"), glyph.map { "\($0.advance.formatted()) u" } ?? "—", copy: nil)
                        }
                    }
                    if let name {
                        detailField(String(localized: "Unicode Name"), name, copy: name)
                    }

                    Button {
                        catalog.copyStrings([character])
                    } label: {
                        Label(String(localized: "Copy Character"), systemImage: "doc.on.doc")
                            .frame(maxWidth: .infinity)
                    }
                    .controlSize(.large)
                }
                .padding(16)
            }
        } else {
            ContentUnavailableView(
                String(localized: "Select a glyph"),
                systemImage: "character.cursor.ibeam",
                description: Text(String(localized: "Its outline, metrics, and names appear here."))
            )
        }
    }

    /// A muted eyebrow label above its value, like the inspector's details.
    private func detailField(_ title: String, _ value: String, copy: String?) -> some View {
        VStack(alignment: .leading, spacing: 2) {
            Text(title)
                .font(.caption)
                .foregroundStyle(.secondary)
            HStack(spacing: 4) {
                Text(value)
                    .font(.callout.monospaced())
                    .lineLimit(2)
                    .textSelection(.enabled)
                    .help(value)
                if let copy {
                    Button {
                        catalog.copyStrings([copy])
                    } label: {
                        Label(String(localized: "Copy \(title)"), systemImage: "doc.on.doc")
                            .labelStyle(.iconOnly)
                            .font(.caption)
                    }
                    .buttonStyle(.borderless)
                    .foregroundStyle(.secondary)
                    .help(String(localized: "Copy the \(title)"))
                }
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
    }

    private static func codePointText(_ codePoint: UInt32) -> String {
        "U+" + String(format: "%04X", codePoint)
    }

    private static func unicodeName(_ scalar: Unicode.Scalar) -> String? {
        scalar.properties.name ?? scalar.properties.nameAlias
    }

    /// "LATIN CAPITAL LETTER A" as "Latin Capital Letter A".
    private static func displayName(_ name: String) -> String {
        name.lowercased().capitalized
    }

    /// The glyph the font's character map assigns to `character`, with its
    /// PostScript glyph name and advance width in font units.
    private static func glyph(for character: String, in font: CTFont) -> (id: CGGlyph, name: String?, advance: Int)? {
        let utf16 = Array(character.utf16)
        var glyphs = [CGGlyph](repeating: 0, count: utf16.count)
        guard CTFontGetGlyphsForCharacters(font, utf16, &glyphs, utf16.count), glyphs[0] != 0 else {
            return nil
        }
        let graphicsFont = CTFontCopyGraphicsFont(font, nil)
        let name = graphicsFont.name(for: glyphs[0]).map { $0 as String }
        var glyph = glyphs[0]
        let advance = CTFontGetAdvancesForGlyphs(font, .horizontal, &glyph, nil, 1)
        let unitsPerEm = CGFloat(CTFontGetUnitsPerEm(font))
        return (glyph, name, Int((advance * unitsPerEm / CTFontGetSize(font)).rounded()))
    }
}

/// One glyph of the grid with its code point underneath. Equatable so
/// scrolling and selection changes only redraw the cells whose state changed.
private struct GlyphCell: View, Equatable {
    let codePoint: UInt32
    let font: Font
    let height: CGFloat
    let isSelected: Bool
    /// The glyph color on the selected cell's tinted fill: the canvas color
    /// with a chosen specimen palette, white otherwise.
    let selectedInk: Color
    @State private var isHovered = false

    static func == (lhs: GlyphCell, rhs: GlyphCell) -> Bool {
        lhs.codePoint == rhs.codePoint && lhs.font == rhs.font
            && lhs.height == rhs.height && lhs.isSelected == rhs.isSelected
            && lhs.selectedInk == rhs.selectedInk
    }

    var body: some View {
        VStack(spacing: 0) {
            Text(Unicode.Scalar(codePoint).map { String($0) } ?? "")
                .font(font)
                .lineLimit(1)
                .frame(maxWidth: .infinity, maxHeight: .infinity)
                .clipped()
            Text(String(format: "%04X", codePoint))
                .font(.system(size: 9, design: .monospaced))
                .foregroundStyle(isSelected ? AnyShapeStyle(selectedInk.opacity(0.8)) : AnyShapeStyle(.tertiary))
                .padding(.bottom, 6)
        }
        .foregroundStyle(isSelected ? AnyShapeStyle(selectedInk) : AnyShapeStyle(.primary))
        .frame(height: height)
        .background(background)
        .overlay(alignment: .trailing) { GlyphRule(axis: .vertical) }
        .overlay(alignment: .bottom) { GlyphRule(axis: .horizontal) }
        // Cells passing under the toolbar blur toward the window's top edge.
        .progressiveTopBlur(height: ProgressiveBlur.toolbarHeight)
        .contentShape(Rectangle())
        .onHover { isHovered = $0 }
    }

    private var background: AnyShapeStyle {
        if isSelected { return AnyShapeStyle(.tint) }
        return isHovered ? AnyShapeStyle(.primary.opacity(0.07)) : AnyShapeStyle(.clear)
    }
}

/// A one-pixel rule of the glyph grid.
private struct GlyphRule: View {
    let axis: Axis
    @Environment(\.displayScale) private var displayScale

    var body: some View {
        let width = 1 / displayScale
        Rectangle()
            .fill(.primary.opacity(0.14))
            .frame(width: axis == .vertical ? width : nil, height: axis == .horizontal ? width : nil)
    }
}

/// The selected glyph's outline on its metric lines: ascender, cap height,
/// x-height, baseline, and descender, with the advance width as side bearings.
private struct GlyphSpecimen: View {
    let character: String
    let glyph: CGGlyph?
    let font: CTFont
    /// Draws glyphs without an outline, such as color emoji.
    let textFont: Font

    private struct Metric {
        let title: String
        let value: CGFloat
    }

    var body: some View {
        Canvas { context, size in
            let ascent = CTFontGetAscent(font)
            let descent = CTFontGetDescent(font)
            let metrics = [
                Metric(title: String(localized: "Ascender"), value: ascent),
                Metric(title: String(localized: "Cap Height"), value: CTFontGetCapHeight(font)),
                Metric(title: String(localized: "x-Height"), value: CTFontGetXHeight(font)),
                Metric(title: String(localized: "Baseline"), value: 0),
                Metric(title: String(localized: "Descender"), value: -descent),
            ].filter { $0.title == String(localized: "Baseline") || $0.value != 0 }

            var advance: CGFloat = 0
            var bounds = CGRect.zero
            if var glyph {
                advance = CTFontGetAdvancesForGlyphs(font, .horizontal, &glyph, nil, 1)
                bounds = CTFontGetBoundingRectsForGlyphs(font, .horizontal, &glyph, nil, 1)
            }

            // Fit the em box and any overshoot of the outline.
            let top = max(ascent, bounds.maxY)
            let bottom = min(-descent, bounds.minY)
            let left = min(0, bounds.minX)
            let right = max(advance, bounds.maxX)
            let inset = CGSize(width: 28, height: 20)
            let scale = min(
                (size.height - inset.height * 2) / max(top - bottom, 1),
                (size.width - inset.width * 2) / max(right - left, 1)
            )
            let baseline = (size.height - (top - bottom) * scale) / 2 + top * scale
            let origin = (size.width - (right - left) * scale) / 2 - left * scale

            var lastLabelY = -CGFloat.infinity
            for metric in metrics.sorted(by: { $0.value > $1.value }) {
                let y = (baseline - metric.value * scale).rounded() + 0.5
                var line = Path()
                line.move(to: CGPoint(x: 0, y: y))
                line.addLine(to: CGPoint(x: size.width, y: y))
                let isBaseline = metric.value == 0
                context.stroke(
                    line,
                    with: isBaseline ? .style(.tint.opacity(0.7)) : .style(.secondary.opacity(0.3)),
                    lineWidth: isBaseline ? 1 : 0.5
                )
                // Skip labels that would collide with the one above.
                guard y - lastLabelY > 11 else { continue }
                lastLabelY = y
                context.draw(
                    Text(metric.title).font(.system(size: 9)).foregroundStyle(.secondary),
                    at: CGPoint(x: 6, y: y - 2),
                    anchor: .bottomLeading
                )
            }

            if glyph != nil {
                for x in [origin, origin + advance * scale] {
                    var line = Path()
                    let x = x.rounded() + 0.5
                    line.move(to: CGPoint(x: x, y: 0))
                    line.addLine(to: CGPoint(x: x, y: size.height))
                    context.stroke(
                        line,
                        with: .style(.secondary.opacity(0.3)),
                        style: StrokeStyle(lineWidth: 0.5, dash: [3, 3])
                    )
                }
            }

            if let glyph, let outline = CTFontCreatePathForGlyph(font, glyph, nil) {
                let transform = CGAffineTransform(translationX: origin, y: baseline)
                    .scaledBy(x: scale, y: -scale)
                context.fill(Path(outline).applying(transform), with: .foreground)
            } else {
                context.draw(
                    Text(character).font(textFont),
                    at: CGPoint(x: size.width / 2, y: size.height / 2)
                )
            }
        }
        .accessibilityLabel(Text(character))
    }
}

/// Native toolbar segments retain the system's glass selection and tracking.
/// Fit each segment to its label, leaving empty character groups out.
private struct GlyphBlockTabs: NSViewRepresentable {
    @Binding var selection: GlyphBlock
    let counts: [GlyphBlock: Int]?

    private var blocks: [GlyphBlock] {
        guard let counts else { return GlyphBlock.allCases }
        return GlyphBlock.allCases.filter { $0 == .all || (counts[$0] ?? 0) > 0 }
    }

    func makeNSView(context: Context) -> NSSegmentedControl {
        let control = NSSegmentedControl()
        control.segmentStyle = .automatic
        control.segmentDistribution = .fit
        control.trackingMode = .selectOne
        control.target = context.coordinator
        control.action = #selector(Coordinator.select(_:))
        control.setContentHuggingPriority(.required, for: .horizontal)
        control.setContentCompressionResistancePriority(.required, for: .horizontal)
        control.setAccessibilityLabel(String(localized: "Unicode Group"))
        return control
    }

    func updateNSView(_ control: NSSegmentedControl, context: Context) {
        context.coordinator.parent = self
        let blocks = blocks
        control.segmentCount = blocks.count
        for (index, block) in blocks.enumerated() {
            control.setLabel(block.title, forSegment: index)
            control.setWidth(0, forSegment: index)
        }
        control.selectedSegment = blocks.firstIndex(of: selection) ?? 0
        control.invalidateIntrinsicContentSize()
    }

    func sizeThatFits(_ proposal: ProposedViewSize, nsView: NSSegmentedControl, context: Context) -> CGSize? {
        nsView.intrinsicContentSize
    }

    func makeCoordinator() -> Coordinator { Coordinator(parent: self) }

    final class Coordinator: NSObject {
        var parent: GlyphBlockTabs

        init(parent: GlyphBlockTabs) { self.parent = parent }

        @objc func select(_ sender: NSSegmentedControl) {
            let blocks = parent.blocks
            guard blocks.indices.contains(sender.selectedSegment) else { return }
            parent.selection = blocks[sender.selectedSegment]
        }
    }
}
