import AppKit
import Foundation
import SwiftUI

/// A flat list gives SwiftUI one selectable row per identity, including styles.
/// Row counts can be obtained without building any font previews.
nonisolated enum FontLibraryRow: Identifiable, Sendable {
    case family(FontFamily)
    case style(family: FontFamily, face: FontFace, isLast: Bool)

    var isStyle: Bool {
        if case .style = self { return true }
        return false
    }

    /// The family the row belongs to: itself, or the family of a style row.
    var family: FontFamily {
        switch self {
        case .family(let family), .style(let family, _, _): family
        }
    }

    var id: FontFamily.ID {
        switch self {
        case .family(let family): family.id
        case .style(let family, let face, _): StyleSelectionID.make(familyID: family.id, face: face)
        }
    }
}

nonisolated struct FontLibraryRows {
    let entries: [FontLibraryRow]
    let ids: [FontFamily.ID]

    init(families: [FontFamily], familyIDs: [FontFamily.ID], expanded: Set<FontFamily.ID>, styles: Set<FontFamily.ID>) {
        let showingStyles = expanded.intersection(styles)
        guard !showingStyles.isEmpty else {
            entries = families.map(FontLibraryRow.family)
            ids = familyIDs
            return
        }
        var entries: [FontLibraryRow] = []
        var ids: [FontFamily.ID] = []
        entries.reserveCapacity(families.count)
        ids.reserveCapacity(families.count)
        for family in families {
            entries.append(.family(family))
            ids.append(family.id)
            guard showingStyles.contains(family.id) else { continue }
            for (index, face) in family.faces.enumerated() {
                let row = FontLibraryRow.style(family: family, face: face, isLast: index == family.faces.count - 1)
                entries.append(row)
                ids.append(row.id)
            }
        }
        self.entries = entries
        self.ids = ids
    }
}

/// Snapshot these values before entering AppKit so a selection change
/// doesn't read observable settings or expansion state once per row.
struct LibraryRowMetrics: Equatable {
    let previewSize: CGFloat
    var expanded: Set<FontFamily.ID> = []
    var styles: Set<FontFamily.ID> = []

    func height(for row: FontLibraryRow) -> CGFloat? {
        FontLibraryRowLayout.height(for: row, previewSize: previewSize, expanded: expanded, styles: styles)
    }
}

struct LibraryTableLayout {
    private var metrics: LibraryRowMetrics?
    private var indexByID: [FontFamily.ID: Int] = [:]
    private(set) var heights: [CGFloat?] = []

    mutating func update(ids: [FontFamily.ID], rowsChanged: Bool, metrics: LibraryRowMetrics,
                         fixedHeight: (Int) -> CGFloat?) -> IndexSet {
        if rowsChanged || self.metrics == nil {
            indexByID.removeAll(keepingCapacity: true)
            indexByID.reserveCapacity(ids.count)
            for (index, id) in ids.enumerated() { indexByID[id] = index }
            heights = ids.indices.map(fixedHeight)
            self.metrics = metrics
            return []
        }
        guard self.metrics != metrics else { return [] }
        self.metrics = metrics
        var changed = IndexSet()
        for index in ids.indices {
            let height = fixedHeight(index)
            if heights[index] != height {
                heights[index] = height
                changed.insert(index)
            }
        }
        return changed
    }

    func indexes(for selection: Set<FontFamily.ID>) -> IndexSet {
        var indexes = IndexSet()
        for id in selection {
            if let index = indexByID[id] { indexes.insert(index) }
        }
        return indexes
    }
}

/// A concrete view boundary keeps ForEach's element count fixed at one.
/// These builders run when SwiftUI needs a visible row, rather than while
/// List is discovering identities for the entire library.
struct FontLibraryRowContent<FamilyContent: View, StyleContent: View>: View {
    let row: FontLibraryRow
    let familyContent: (FontFamily) -> FamilyContent
    let styleContent: (FontFamily, FontFace, Bool) -> StyleContent

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            switch row {
            case .family(let family): familyContent(family)
            case .style(let family, let face, let isLast): styleContent(family, face, isLast)
            }
        }
    }
}

/// Ordinary rows have a single-line heading and a fixed-size specimen. Give
/// their total height to SwiftUI instead of measuring every font's glyphs.
/// Expanded variable-font controls retain their natural, width-dependent height.
struct FontLibraryRowLayout {
    private static func lineHeight(_ style: NSFont.TextStyle) -> CGFloat {
        let font = NSFont.preferredFont(forTextStyle: style, options: [:])
        return ceil(font.ascender - font.descender + font.leading)
    }

    static let familyHeadingHeight = lineHeight(.body)
    static let styleHeadingHeight = lineHeight(.callout)

    static func height(for row: FontLibraryRow, previewSize: CGFloat,
                       expanded: Set<FontFamily.ID>, styles: Set<FontFamily.ID>) -> CGFloat? {
        switch row {
        case .family(let family):
            if expanded.contains(family.id) {
                // Until the variable-font lookup completes, preserve the
                // specimen and allow the eventual axes panel to size itself.
                guard styles.contains(family.id) else { return nil }
                return 6 + familyHeadingHeight + 4
            }
            return 6 + familyHeadingHeight + 10 + previewSize * 1.5 + 6
        case .style(_, _, let isLast):
            return 6 + styleHeadingHeight + 4 + previewSize * 1.5 + (isLast ? 10 : 6)
        }
    }
}
