import AppKit
import CoreGraphics
import CoreText

/// A shaped single line is independent of the current viewport width.
/// Resizing only asks Core Text for tail truncation when the line cannot fit.
/// A new line can be prepared by one background task, then transferred to
/// the UI. Mutable Core Text variants never cross an isolation boundary again.
nonisolated final class CachedSpecimenLine {
    private struct Key: Hashable {
        let text: String
        let name: String?
        let fileURL: URL?
        let size: CGFloat
        let variations: [UInt32: Double]?
        let revision: Int
    }
    @MainActor private static var cache = BoundedCache<Key, CachedSpecimenLine>(
        countLimit: 1024, costLimit: 2_000_000
    )

    @MainActor static func resolve(text: String, name: String?, fileURL: URL?, size: CGFloat,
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

    /// The last measured specimen in a table provides the dimensions and
    /// resolved ink for the next rows. Every field is checked on the normal
    /// cache path, so a resize or appearance change just misses the cache.
    struct Viewport: Sendable {
        let width: CGFloat
        let height: CGFloat
        let red: Float
        let green: Float
        let blue: Float
        let alpha: Float
        let scale: CGFloat
    }

    @MainActor static func prefetch(text: String, face: FontFace, size: CGFloat, viewport: Viewport) async {
        let key = Key(text: text, name: face.postScriptName, fileURL: face.fileURL, size: size,
                      variations: nil, revision: FontResolver.shared.revision)
        guard !Task.isCancelled, cache.value(forKey: key) == nil,
              let (layout, imageKey, image) = await renderPreview(key, viewport),
              !Task.isCancelled, key.revision == FontResolver.shared.revision,
              cache.value(forKey: key) == nil else { return }
        cache.insert(layout, forKey: key, cost: max(1, text.utf16.count * 16))
        images.insert(image, forKey: imageKey, cost: image.bytesPerRow * image.height)
    }

    @concurrent private static func renderPreview(
        _ key: Key, _ viewport: Viewport
    ) async -> sending (CachedSpecimenLine, ImageKey, CGImage)? {
        guard !Task.isCancelled, let name = key.name,
              let font = FontResolver.backgroundFont(postScriptName: name, fileURL: key.fileURL, size: key.size)
        else { return nil }
        let layout = CachedSpecimenLine(text: key.text, font: font as NSFont)
        guard !Task.isCancelled, let (imageKey, line) = layout.imageRequest(viewport),
              let image = layout.draw(line, in: viewport) else { return nil }
        return (layout, imageKey, image)
    }

    let line: CTLine
    let width: CGFloat
    let ascent: CGFloat
    let descent: CGFloat
    private let text: String
    private let attributes: [NSAttributedString.Key: Any]
    private lazy var token = CTLineCreateWithAttributedString(
        NSAttributedString(string: "…", attributes: attributes)
    )
    private lazy var tokenWidth = CGFloat(CTLineGetTypographicBounds(token, nil, nil, nil))

    /// Which line is drawn: the whole specimen, or the specimen cut after a
    /// UTF-16 offset. A live resize moves through a handful of cuts, so
    /// keying by the cut, not the pixel width, shapes and rasterizes each
    /// cut once instead of on every frame.
    private enum Variant: Hashable {
        case full
        case cut(Int)
        /// Bidirectional text keeps Core Text's own truncation, by width.
        case width(Int)
    }
    private var variants = BoundedCache<Variant, CTLine>(countLimit: 16)

    /// Caret positions where a left-to-right line can end before the
    /// ellipsis; `nil` when the line holds right-to-left runs.
    private lazy var cutPoints: [(offset: Int, x: CGFloat)]? = makeCutPoints()

    private struct ImageKey: Hashable {
        let lineID: UUID
        let variant: Variant
        let height: Int
        let red: Float
        let green: Float
        let blue: Float
        let alpha: Float
        let scale: CGFloat
    }
    // Share a bitmap budget across fonts and viewport sizes. A unique
    // identity prevents stale hits after a line is evicted and recreated.
    private let lineID = UUID()
    @MainActor private static var images = BoundedCache<ImageKey, CGImage>(
        countLimit: 1024, costLimit: 64 * 1024 * 1024
    )

    init(text: String, font: NSFont) {
        let attributes: [NSAttributedString.Key: Any] = [
            .font: font,
            NSAttributedString.Key(kCTForegroundColorFromContextAttributeName as String): true
        ]
        self.text = text
        self.attributes = attributes
        line = CTLineCreateWithAttributedString(NSAttributedString(string: text, attributes: attributes))
        var ascent: CGFloat = 0
        var descent: CGFloat = 0
        width = CGFloat(CTLineGetTypographicBounds(line, &ascent, &descent, nil))
        self.ascent = ascent
        self.descent = descent
    }

    func fitting(_ availableWidth: CGFloat) -> CTLine? {
        variant(fitting: availableWidth)?.1
    }

    /// The specimen rasterized at its own width, for a view that clips it to
    /// the available width. Widths that share a cut share one image.
    @MainActor func image(fitting availableWidth: CGFloat, height: CGFloat,
               red: Float, green: Float, blue: Float, alpha: Float, scale: CGFloat) -> CGImage? {
        let viewport = Viewport(width: availableWidth, height: height, red: red, green: green,
                                blue: blue, alpha: alpha, scale: scale)
        guard let (key, line) = imageRequest(viewport) else { return nil }
        if let hit = Self.images.value(forKey: key) { return hit }
        guard let image = draw(line, in: viewport) else { return nil }
        Self.images.insert(image, forKey: key, cost: image.bytesPerRow * image.height)
        return image
    }

    private func imageRequest(_ viewport: Viewport) -> (ImageKey, CTLine)? {
        guard viewport.height.isFinite, viewport.height > 0, viewport.scale.isFinite, viewport.scale > 0,
              let (variant, line) = variant(fitting: viewport.width) else { return nil }
        let key = ImageKey(
            lineID: lineID, variant: variant, height: max(1, Int(ceil(viewport.height))),
            red: viewport.red, green: viewport.green, blue: viewport.blue, alpha: viewport.alpha, scale: viewport.scale
        )
        return (key, line)
    }

    private func draw(_ line: CTLine, in viewport: Viewport) -> CGImage? {
        let scale = viewport.scale
        let height = viewport.height
        // Advances exclude ink outside the first and last glyph's bearings.
        // Translate by whole points to preserve the original pixel alignment.
        let drawing = placement(of: line, height: height)
        let pixelWidth = max(1, Int(ceil((drawing.right - drawing.left + 2) * scale)))
        let pixelHeight = max(1, Int(ceil(ceil(height) * scale)))
        guard let context = CGContext(
            data: nil, width: pixelWidth, height: pixelHeight,
            bitsPerComponent: 8, bytesPerRow: 0,
            space: CGColorSpaceCreateDeviceRGB(),
            bitmapInfo: CGImageAlphaInfo.premultipliedFirst.rawValue | CGImageByteOrderInfo.order32Host.rawValue
        ) else { return nil }
        context.scaleBy(x: scale, y: scale)
        context.setFillColor(CGColor(red: CGFloat(viewport.red), green: CGFloat(viewport.green),
                                     blue: CGFloat(viewport.blue), alpha: CGFloat(viewport.alpha)))
        context.translateBy(x: -drawing.left, y: drawing.baseline)
        context.scaleBy(x: drawing.factor, y: drawing.factor)
        context.textMatrix = .identity
        CTLineDraw(line, context)
        return context.makeImage()
    }

    struct Placement {
        let left: CGFloat
        let right: CGFloat
        let baseline: CGFloat
        let factor: CGFloat
    }

    func placement(of line: CTLine, height: CGFloat) -> Placement {
        let advance = CGFloat(CTLineGetTypographicBounds(line, nil, nil, nil))
        let ink = CTLineGetBoundsWithOptions(line, .useGlyphPathBounds)
        let baseline = (height - ascent - descent) / 2 + descent
        guard !ink.isEmpty else { return Placement(left: 0, right: advance, baseline: baseline, factor: 1) }
        // Keep the usual baseline whenever possible. Some calligraphic
        // faces have swashes taller than the entire fixed-height list row.
        let margin = min(1, height / 4)
        let factor = min(1, (height - 2 * margin) / ink.height)
        let bottom = margin - ink.minY * factor
        let top = height - margin - ink.maxY * factor
        return Placement(left: min(0, floor(ink.minX * factor)), right: max(advance, ink.maxX) * factor,
                         baseline: min(max(baseline, bottom), top), factor: factor)
    }

    private func variant(fitting availableWidth: CGFloat) -> (Variant, CTLine)? {
        guard availableWidth.isFinite, availableWidth > 0 else { return nil }
        if width <= availableWidth { return (.full, line) }
        guard availableWidth >= tokenWidth else { return nil }
        guard let cuts = cutPoints else {
            let key = Variant.width(Int(floor(availableWidth)))
            if let hit = variants.value(forKey: key) { return (key, hit) }
            guard let result = CTLineCreateTruncatedLine(line, Double(floor(availableWidth)), .end, token) else {
                return nil
            }
            variants.insert(result, forKey: key)
            return (key, result)
        }
        // The last cut whose text and ellipsis fit; kerning against the
        // ellipsis can widen a cut slightly, so step back while it overflows.
        var low = 0
        var high = cuts.count
        while low < high {
            let mid = (low + high) / 2
            if cuts[mid].x + tokenWidth <= availableWidth { low = mid + 1 } else { high = mid }
        }
        var index = low - 1
        while true {
            let offset = index >= 0 ? cuts[index].offset : 0
            let candidate = truncatedLine(cutAt: offset)
            if index < 0 || CGFloat(CTLineGetTypographicBounds(candidate, nil, nil, nil)) <= availableWidth {
                return (.cut(offset), candidate)
            }
            index -= 1
        }
    }

    private func truncatedLine(cutAt offset: Int) -> CTLine {
        let key = Variant.cut(offset)
        if let hit = variants.value(forKey: key) { return hit }
        let prefix = (text as NSString).substring(to: offset)
        let result = CTLineCreateWithAttributedString(
            NSAttributedString(string: prefix + "…", attributes: attributes)
        )
        variants.insert(result, forKey: key)
        return result
    }

    private func makeCutPoints() -> [(offset: Int, x: CGFloat)]? {
        let runs = CTLineGetGlyphRuns(line) as? [CTRun] ?? []
        if runs.contains(where: { CTRunGetStatus($0).contains(.rightToLeft) }) { return nil }
        var cuts: [(offset: Int, x: CGFloat)] = []
        var offset = 0
        for character in text.dropLast() {
            offset += character.utf16.count
            // Like Core Text, never leave whitespace before the ellipsis.
            guard !character.isWhitespace else { continue }
            cuts.append((offset, CTLineGetOffsetForStringIndex(line, offset, nil)))
        }
        // Ligature carets are interpolated; keep the positions increasing
        // so the search stays valid.
        var maxX = -CGFloat.infinity
        return cuts.filter { cut in
            guard cut.x > maxX else { return false }
            maxX = cut.x
            return true
        }
    }
}
