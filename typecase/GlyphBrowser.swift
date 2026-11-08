import AppKit
import CoreGraphics
import CoreText
import SwiftUI

/// The selected glyph's outline on its metrics, its names, and its code
/// point: the right column of Quick Look's glyph page.
struct GlyphDetail: View {
    let catalog: FontCatalog
    let face: FontFace?
    let selection: UInt32?
    @Environment(AppSettings.self) private var settings

    /// The size the specimen reads its outlines and metrics at; the canvas
    /// scales them to fit.
    private static let specimenSize: CGFloat = 100

    @ViewBuilder
    var body: some View {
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

    static func codePointText(_ codePoint: UInt32) -> String {
        "U+" + String(format: "%04X", codePoint)
    }

    static func unicodeName(_ scalar: Unicode.Scalar) -> String? {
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

/// Every character of one face in a lazily drawn grid: Quick Look's glyph
/// page. Fonts that are not activated are drawn straight from their files
/// through `FontResolver`. The caller loads the inventory and picks the group
/// and search, so its bar can hold them. Right-click copies a character or
/// its code point.
struct GlyphGrid: View {
    let catalog: FontCatalog
    let face: FontFace
    /// `nil` while it loads.
    let inventory: GlyphInventory?
    let block: GlyphBlock
    /// A character, a code point (U+…), or part of a Unicode name.
    var query: String = ""
    /// The clicked glyph, shown in a `GlyphDetail` beside the grid.
    @Binding var selection: UInt32?
    /// Room left clear above the grid for a bar floating over it.
    var topInset: CGFloat = 0
    @Environment(AppSettings.self) private var settings
    /// The characters the group and search leave, and what they were found
    /// for, so a stale result is never shown for a new face.
    @State private var matches: (key: MatchKey, codePoints: [UInt32])?

    private static let cellMinimumWidth: CGFloat = 80
    private static let cellHeight: CGFloat = 92
    private static let glyphSize: CGFloat = 38

    private struct MatchKey: Hashable {
        let face: FontFace.ID
        let block: GlyphBlock
        let query: String
        let isLoaded: Bool
    }

    private var key: MatchKey {
        MatchKey(face: face.id, block: block, query: query.trimmingCharacters(in: .whitespaces),
                 isLoaded: inventory != nil)
    }

    var body: some View {
        let key = key
        // Without a search the group's characters are at hand, so the first
        // frame already shows them (Quick Look's zoom takes a picture of it).
        let shown = key.query.isEmpty
            ? inventory.map { (key: key, codePoints: $0.codePoints(in: block)) }
            : matches
        Group {
            if inventory != nil, let shown, shown.key.face == key.face, shown.key.block == key.block {
                // While a new search runs, the last one for this face and
                // group stays up rather than blanking.
                if !shown.codePoints.isEmpty {
                    grid(shown.codePoints)
                } else if key.query.isEmpty {
                    ContentUnavailableView(String(localized: "No characters"), systemImage: "character")
                        .frame(maxWidth: .infinity, maxHeight: .infinity)
                } else {
                    ContentUnavailableView.search(text: key.query)
                        .frame(maxWidth: .infinity, maxHeight: .infinity)
                }
            } else {
                DelayedProgress()
            }
        }
        .task(id: key) {
            guard let inventory, !key.query.isEmpty else { return }
            // Matching Unicode names across a CJK font takes a moment, so it
            // runs off the main actor and is dropped when the query changes.
            let block = block, query = key.query
            let found = await Task.detached(priority: .userInitiated) {
                inventory.codePoints(in: block, matching: query)
            }.value
            guard !Task.isCancelled else { return }
            matches = (key, found)
        }
    }

    private func grid(_ codePoints: [UInt32]) -> some View {
        let font = FontResolver.shared.previewFont(
            postScriptName: face.postScriptName,
            fileURL: face.fileURL,
            size: Self.glyphSize
        )
        // The columns come from the width in the same layout pass, not from
        // a width stored after it, so the first frame is already laid out.
        return GeometryReader { proxy in
        ScrollView {
            VStack(alignment: .leading, spacing: 0) {
                LazyVGrid(columns: columns(for: proxy.size.width - 2 * Self.inset), spacing: 0) {
                    ForEach(codePoints, id: \.self) { codePoint in
                        GlyphCell(
                            codePoint: codePoint,
                            font: font,
                            height: Self.cellHeight,
                            isSelected: codePoint == selection,
                            selectedInk: settings.previewBackgroundColor ?? .white
                        )
                        .equatable()
                        .onTapGesture { selection = codePoint }
                        .contextMenu {
                            if let scalar = Unicode.Scalar(codePoint) {
                                Button(String(localized: "Copy Character")) { catalog.copyStrings([String(scalar)]) }
                                Button(String(localized: "Copy Code Point")) {
                                    catalog.copyStrings(["U+" + String(format: "%04X", codePoint)])
                                }
                            }
                        }
                    }
                }
                .overlay(alignment: .top) { GlyphRule(axis: .horizontal) }
                .overlay(alignment: .leading) { GlyphRule(axis: .vertical) }
            }
            .padding(.horizontal, Self.inset)
            .padding(.top, topInset)
            .padding(.bottom, Self.inset)
        }
        // Starts each face and group from the top.
        .id("\(face.id)/\(block.rawValue)/\(key.query)")
        }
    }

    private static let inset: CGFloat = 28

    /// Whole-point column widths keep every rule on a device pixel; adaptive
    /// columns land on fractions and the hairlines blur away.
    private func columns(for width: CGFloat) -> [GridItem] {
        let available = max(width, Self.cellMinimumWidth)
        let count = max(1, Int(available / Self.cellMinimumWidth))
        let width = (available / CGFloat(count)).rounded(.down)
        return Array(repeating: GridItem(.fixed(width), spacing: 0), count: count)
    }
}

/// A spinner that shows only once a load has taken a moment, so a quick one
/// does not flash it.
private struct DelayedProgress: View {
    @State private var shown = false

    var body: some View {
        ProgressView()
            .opacity(shown ? 1 : 0)
            .frame(maxWidth: .infinity, maxHeight: .infinity)
            .task {
                try? await Task.sleep(for: .milliseconds(400))
                withAnimation(.easeOut(duration: 0.2)) { shown = true }
            }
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
