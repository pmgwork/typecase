import Foundation

/// A PostScript name may refer to different copies, or to new contents
/// at the same path after the catalog has published a scan.
nonisolated struct GlyphInventoryKey: Hashable, Sendable {
    let postScriptName: String
    let fileURL: URL?
    let revision: Int
}

/// The script groups the glyph browser filters by. Ranges follow the Unicode
/// blocks of each group; anything outside them falls under `other`.
nonisolated enum GlyphBlock: String, CaseIterable, Identifiable, Hashable, Sendable {
    case all
    case latin
    case kana
    case cjk
    case symbols
    case other

    var id: String { rawValue }

    var title: String {
        switch self {
        case .all: String(localized: "All")
        case .latin: String(localized: "Latin")
        case .kana: String(localized: "Kana")
        case .cjk: String(localized: "CJK")
        case .symbols: String(localized: "Symbols")
        case .other: String(localized: "Other")
        }
    }

    /// Basic Latin through Latin Extended-B, IPA and spacing modifiers,
    /// Latin Extended Additional, -C, -D, -E, and the Latin ligatures.
    private static let latinRanges: [ClosedRange<UInt32>] = [
        0x0020...0x02FF, 0x1E00...0x1EFF, 0x2C60...0x2C7F,
        0xA720...0xA7FF, 0xAB30...0xAB6F, 0xFB00...0xFB06,
    ]

    /// Hiragana, Katakana, Katakana Phonetic Extensions, halfwidth katakana,
    /// and the historic kana supplements.
    private static let kanaRanges: [ClosedRange<UInt32>] = [
        0x3040...0x30FF, 0x31F0...0x31FF, 0xFF65...0xFF9F, 0x1B000...0x1B16F,
    ]

    /// CJK Unified Ideographs with every extension, the compatibility
    /// ideographs, and the radicals.
    private static let cjkRanges: [ClosedRange<UInt32>] = [
        0x2E80...0x2FDF, 0x3400...0x4DBF, 0x4E00...0x9FFF, 0xF900...0xFAFF,
        0x20000...0x2FA1F, 0x30000...0x323AF,
    ]

    /// Punctuation and symbol blocks: General Punctuation through
    /// Miscellaneous Symbols and Arrows, CJK Symbols and Punctuation,
    /// enclosed CJK and CJK Compatibility, the vertical and fullwidth forms,
    /// and the emoji and pictograph planes.
    private static let symbolRanges: [ClosedRange<UInt32>] = [
        0x2000...0x2BFF, 0x3000...0x303F, 0x3200...0x33FF, 0xFE10...0xFE1F,
        0xFE30...0xFE4F, 0xFF00...0xFFEF, 0x1F000...0x1FBFF,
    ]

    /// The group a code point belongs to; never `all`. Kana is checked first so
    /// halfwidth katakana stay out of the fullwidth forms counted as symbols.
    static func classify(_ codePoint: UInt32) -> GlyphBlock {
        if kanaRanges.contains(where: { $0.contains(codePoint) }) { return .kana }
        if cjkRanges.contains(where: { $0.contains(codePoint) }) { return .cjk }
        if latinRanges.contains(where: { $0.contains(codePoint) }) { return .latin }
        if symbolRanges.contains(where: { $0.contains(codePoint) }) { return .symbols }
        return .other
    }
}

/// A face's drawable characters, grouped by `GlyphBlock`.
nonisolated struct GlyphInventory: Sendable {
    private let all: [UInt32]
    private let byBlock: [GlyphBlock: [UInt32]]

    /// Control and format characters map to empty glyphs, so they are left
    /// out of the grid.
    init(codePoints: [UInt32]) {
        var all: [UInt32] = []
        all.reserveCapacity(codePoints.count)
        var byBlock: [GlyphBlock: [UInt32]] = [:]
        for codePoint in codePoints {
            guard let scalar = Unicode.Scalar(codePoint) else { continue }
            let category = scalar.properties.generalCategory
            guard category != .control, category != .format else { continue }
            all.append(codePoint)
            byBlock[GlyphBlock.classify(codePoint), default: []].append(codePoint)
        }
        self.all = all
        self.byBlock = byBlock
    }

    func codePoints(in block: GlyphBlock) -> [UInt32] {
        block == .all ? all : byBlock[block] ?? []
    }

    /// The block's characters that match `query`: a character it contains, a
    /// hexadecimal code point (`U+3042`, `0x3042`, or `3042`), or — from three
    /// letters on — part of the Unicode name.
    func codePoints(in block: GlyphBlock, matching query: String) -> [UInt32] {
        let codePoints = codePoints(in: block)
        let query = query.trimmingCharacters(in: .whitespaces)
        guard !query.isEmpty else { return codePoints }

        let characters = Set(query.unicodeScalars.map(\.value))
        var hex = query.uppercased()
        for prefix in ["U+", "0X"] where hex.hasPrefix(prefix) {
            hex.removeFirst(prefix.count)
        }
        let codePoint = hex.count <= 6 ? UInt32(hex, radix: 16) : nil
        let name = query.count >= 3 ? query.uppercased() : nil

        return codePoints.filter { value in
            if characters.contains(value) || value == codePoint { return true }
            guard let name, let scalar = Unicode.Scalar(value) else { return false }
            return scalar.properties.name?.contains(name) == true
        }
    }
}

