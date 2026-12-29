import Foundation

/// A writing system TypeCase reads font metadata for and previews with.
///
/// The raw values are TypeCase's own identifiers: they key persisted sample
/// texts and the dictionaries the scanner builds, so they stay stable across
/// releases. Latin is the fallback for every other script and never appears in
/// a font's detected language set.
nonisolated enum FontLanguage: String, CaseIterable, Hashable, Identifiable, Codable, Sendable {
    case japanese
    case simplifiedChinese
    case traditionalChinese
    case korean
    case latin

    var id: String { rawValue }

    /// The order preview samples and display names follow when a font carries
    /// more than one of the languages TypeCase shows.
    static let previewPriority: [FontLanguage] = [
        .japanese, .simplifiedChinese, .traditionalChinese, .korean,
    ]

    /// The language's name in the interface and the inspector.
    var title: String {
        switch self {
        case .japanese: String(localized: "Japanese")
        case .simplifiedChinese: String(localized: "Simplified Chinese")
        case .traditionalChinese: String(localized: "Traditional Chinese")
        case .korean: String(localized: "Korean")
        case .latin: String(localized: "Latin / Other")
        }
    }

    /// The built-in specimen sentence shown while the preview text field is
    /// empty.
    var sampleDefault: String {
        switch self {
        case .japanese: "美しい文字は、言葉の表情を豊かにする。"
        case .simplifiedChinese: "优美的文字，让语言的表情更丰富。"
        case .traditionalChinese: "優美的文字，讓語言的表情更豐富。"
        case .korean: "아름다운 글자는 말의 표정을 풍부하게 만든다."
        case .latin: "Typography gives every word a distinct voice."
        }
    }

    /// The CJK languages a font declares. A bare `zh` carries no script
    /// sub-tag; it counts as Simplified only when the font does not also
    /// declare a Traditional script, so a Traditional-only font does not match
    /// both. Accepts Core Text language lists and `meta` design languages.
    static func detected(in codes: [String]) -> Set<FontLanguage> {
        var languages: Set<FontLanguage> = []
        var bareChinese = false
        // Most entries in a Core Text language list aren't CJK. Only fold
        // plausible tags, and inspect each tag once even on multilingual faces.
        for tag in codes {
            switch tag.utf8.first {
            case UInt8(ascii: "J"), UInt8(ascii: "j"), UInt8(ascii: "K"), UInt8(ascii: "k"),
                 UInt8(ascii: "Z"), UInt8(ascii: "z"): break
            default: continue
            }
            let code = tag.lowercased()
            if code == "ja" || code.hasPrefix("ja-") {
                languages.insert(.japanese)
            } else if code == "ko" || code.hasPrefix("ko-") {
                languages.insert(.korean)
            } else if code == "zh" {
                bareChinese = true
            } else if code == "zh-hans" || code.hasPrefix("zh-hans-") || code == "zh-cn" || code == "zh-sg" {
                languages.insert(.simplifiedChinese)
            } else if code == "zh-hant" || code.hasPrefix("zh-hant-")
                        || code == "zh-tw" || code == "zh-hk" || code == "zh-mo" {
                languages.insert(.traditionalChinese)
            }
        }
        if bareChinese, !languages.contains(.traditionalChinese) {
            languages.insert(.simplifiedChinese)
        }
        return languages
    }
}
