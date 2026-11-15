import AppKit
import CoreText

/// A shaped single line is independent of the current viewport width.
/// Resizing only asks Core Text for tail truncation when the line cannot fit.
@MainActor final class CachedSpecimenLine {
    private struct Key: Hashable {
        let text: String
        let name: String?
        let fileURL: URL?
        let size: CGFloat
        let variations: [UInt32: Double]?
        let revision: Int
    }
    private static var cache = BoundedCache<Key, CachedSpecimenLine>(
        countLimit: 1024, costLimit: 2_000_000
    )

    static func resolve(text: String, name: String?, fileURL: URL?, size: CGFloat,
                        variations: [UInt32: Double]?) -> CachedSpecimenLine {
        let resolver = FontResolver.shared
        let key = Key(text: text, name: name, fileURL: fileURL, size: size,
                      variations: variations, revision: resolver.revision)
        if let hit = cache.value(forKey: key) { return hit }
        let font = resolver.nsFont(postScriptName: name, fileURL: fileURL, size: size, variations: variations)
        let value = CachedSpecimenLine(text: text, font: font)
        cache.insert(value, forKey: key, cost: max(1, text.utf16.count * 16))
        return value
    }

    let line: CTLine
    let width: CGFloat
    let ascent: CGFloat
    let descent: CGFloat
    private let token: CTLine
    private let tokenWidth: CGFloat
    private var truncated = BoundedCache<CGFloat, CTLine>(countLimit: 4)

    init(text: String, font: NSFont) {
        let attributes: [NSAttributedString.Key: Any] = [
            .font: font,
            NSAttributedString.Key(kCTForegroundColorFromContextAttributeName as String): true
        ]
        line = CTLineCreateWithAttributedString(NSAttributedString(string: text, attributes: attributes))
        token = CTLineCreateWithAttributedString(NSAttributedString(string: "…", attributes: attributes))
        width = CGFloat(CTLineGetTypographicBounds(line, nil, nil, nil))
        tokenWidth = CGFloat(CTLineGetTypographicBounds(token, nil, nil, nil))
        var ascent: CGFloat = 0
        var descent: CGFloat = 0
        CTLineGetTypographicBounds(line, &ascent, &descent, nil)
        self.ascent = ascent
        self.descent = descent
    }

    func fitting(_ availableWidth: CGFloat) -> CTLine? {
        guard availableWidth.isFinite, availableWidth > 0 else { return nil }
        if width <= availableWidth { return line }
        guard availableWidth >= tokenWidth else { return nil }
        if let hit = truncated.value(forKey: availableWidth) { return hit }
        guard let result = CTLineCreateTruncatedLine(line, Double(availableWidth), .end, token) else { return nil }
        truncated.insert(result, forKey: availableWidth)
        return result
    }
}
