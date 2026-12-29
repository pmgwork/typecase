import AppKit
import CoreText
import SwiftUI
import Observation

/// Caches whether a PostScript name resolves to the requested font file.
///
/// `NSFont(name:size:)` performs a Core Text lookup on every call, and previews
/// query it whenever a row is evaluated. Registration changes invalidate the cache.
@MainActor
@Observable
final class FontResolver {
    private(set) var revision = 0
    static let shared = FontResolver()

    @ObservationIgnored private var availability = BoundedCache<FontFaceKey, Bool>(countLimit: 8192)
    // Scrolling the list asks for every row's file again as rows come back
    // into view. A cache smaller than the library evicted the files the next
    // rows needed, so scrolling kept re-reading font files on the main actor.
    @ObservationIgnored private var descriptorsByURL = BoundedCache<URL, [String: CTFontDescriptor]>(countLimit: 4096, costLimit: 65536)
    @ObservationIgnored private var unreadableURLs = BoundedCache<URL, Bool>(countLimit: 4096)
    /// The fonts already made for previews. Handing SwiftUI the same font for
    /// the same face and size lets it reuse its text layout, rather than
    /// building a new Core Text font, and laying the text out again, each
    /// time a row is drawn.
    @ObservationIgnored private var previewFonts = BoundedCache<PreviewFontKey, Font>(countLimit: 2048)

    private struct PreviewFontKey: Hashable {
        let postScriptName: String
        let fileURL: URL?
        let size: CGFloat
        let variations: [UInt32: Double]?
        let features: [String: Bool]
    }

    /// When another file has claimed the name, callers must fall back to
    /// the descriptor of the requested copy.
    nonisolated static func registeredFont(_ name: String, fileURL: URL?, size: CGFloat) -> CTFont? {
        let font = CTFontCreateWithName(name as CFString, size, nil)
        guard (CTFontCopyPostScriptName(font) as String) == name else { return nil }
        if let fileURL {
            guard let resolved = CTFontCopyAttribute(font, kCTFontURLAttribute) as? URL,
                  resolved == fileURL || resolved.standardizedFileURL == fileURL.standardizedFileURL else {
                return nil
            }
        }
        return font
    }

    private func isAvailable(_ postScriptName: String, fileURL: URL?) -> Bool {
        let key = FontFaceKey(postScriptName: postScriptName, fileURL: fileURL)
        if let cached = availability.value(forKey: key) { return cached }
        let available = Self.registeredFont(postScriptName, fileURL: fileURL, size: 12) != nil
        availability.insert(available, forKey: key)
        return available
    }

    /// Whether a face can actually be drawn: installed in the process, or
    /// readable from its font file.
    func isResolvable(postScriptName: String, fileURL: URL?) -> Bool {
        if isAvailable(postScriptName, fileURL: fileURL) { return true }
        guard let fileURL else { return false }
        return descriptor(postScriptName: postScriptName, fileURL: fileURL) != nil
    }

    /// Resolves installed fonts by PostScript name and disabled local fonts
    /// directly from their files. Creating a CTFont from a file descriptor does
    /// not register or activate that font for the process. When `variations` is
    /// set, the font is built as a variable instance with those axis values;
    /// `features` switches OpenType features on (`true`) or off (`false`) by tag.
    func previewFont(
        postScriptName: String?,
        fileURL: URL?,
        size: CGFloat,
        variations: [UInt32: Double]? = nil,
        features: [String: Bool] = [:]
    ) -> Font {
        guard let postScriptName else { return .system(size: size) }
        let key = PreviewFontKey(postScriptName: postScriptName, fileURL: fileURL, size: size,
                                 variations: variations, features: features)
        if let cached = previewFonts.value(forKey: key) { return cached }
        let font = makePreviewFont(postScriptName: postScriptName, fileURL: fileURL, size: size,
                                   variations: variations, features: features)
        previewFonts.insert(font, forKey: key)
        return font
    }

    private func makePreviewFont(
        postScriptName: String,
        fileURL: URL?,
        size: CGFloat,
        variations: [UInt32: Double]?,
        features: [String: Bool]
    ) -> Font {
        if let descriptor = customizedDescriptor(
            postScriptName: postScriptName, fileURL: fileURL, size: size,
            variations: variations, features: features
        ) {
            return Font(CTFontCreateWithFontDescriptor(descriptor, size, nil))
        }
        if isAvailable(postScriptName, fileURL: fileURL) {
            return .custom(postScriptName, size: size)
        }
        guard let fileURL,
              let descriptor = descriptor(postScriptName: postScriptName, fileURL: fileURL) else {
            return .system(size: size)
        }
        return Font(CTFontCreateWithFontDescriptor(descriptor, size, nil))
    }

    /// The same resolution as `previewFont`, as an `NSFont` for AppKit text
    /// views. Falls back to the system font while the face cannot be drawn.
    func nsFont(
        postScriptName: String?,
        fileURL: URL?,
        size: CGFloat,
        variations: [UInt32: Double]? = nil,
        features: [String: Bool] = [:]
    ) -> NSFont {
        guard let postScriptName else { return NSFont.systemFont(ofSize: size) }
        if let descriptor = customizedDescriptor(
            postScriptName: postScriptName, fileURL: fileURL, size: size,
            variations: variations, features: features
        ) {
            return CTFontCreateWithFontDescriptor(descriptor, size, nil) as NSFont
        }
        if let installed = Self.registeredFont(postScriptName, fileURL: fileURL, size: size) {
            return installed as NSFont
        }
        guard let fileURL,
              let descriptor = descriptor(postScriptName: postScriptName, fileURL: fileURL) else {
            return NSFont.systemFont(ofSize: size)
        }
        return CTFontCreateWithFontDescriptor(descriptor, size, nil) as NSFont
    }

    /// Inspector lookups can read a large font file. Resolve it away from the
    /// main actor so changing selection never blocks the list's click handling.
    nonisolated static func backgroundVariableInfo(
        postScriptName: String, fileURL: URL?, size: CGFloat
    ) -> VariableFontInfo? {
        backgroundFont(postScriptName: postScriptName, fileURL: fileURL, size: size).flatMap(variationInfo)
    }

    /// Resolve an unmodified face without touching the main-actor caches.
    /// A preview must use the requested file even if a namesake is registered.
    nonisolated static func backgroundFont(
        postScriptName: String, fileURL: URL?, size: CGFloat
    ) -> CTFont? {
        if let registered = registeredFont(postScriptName, fileURL: fileURL, size: size) {
            return registered
        }
        guard let fileURL,
              let descriptors = CTFontManagerCreateFontDescriptorsFromURL(fileURL as CFURL) as? [CTFontDescriptor],
              let descriptor = descriptors.last(where: {
                  (CTFontDescriptorCopyAttribute($0, kCTFontNameAttribute) as? String) == postScriptName
              }) else { return nil }
        return CTFontCreateWithFontDescriptor(descriptor, size, nil)
    }

    nonisolated private static func variationInfo(for font: CTFont) -> VariableFontInfo? {
        guard let rawAxes = CTFontCopyVariationAxes(font) as? [[CFString: Any]] else { return nil }
        let axes = rawAxes.compactMap { axis -> VariableFontAxis? in
            guard let tag = (axis[kCTFontVariationAxisIdentifierKey] as? NSNumber)?.uint32Value,
                  let name = axis[kCTFontVariationAxisNameKey] as? String else { return nil }
            let minimum = (axis[kCTFontVariationAxisMinimumValueKey] as? NSNumber)?.doubleValue ?? 0
            let maximum = (axis[kCTFontVariationAxisMaximumValueKey] as? NSNumber)?.doubleValue ?? 0
            guard maximum > minimum else { return nil }
            let defaultValue = (axis[kCTFontVariationAxisDefaultValueKey] as? NSNumber)?.doubleValue ?? minimum
            return VariableFontAxis(
                tag: tag,
                name: name,
                minimum: minimum,
                maximum: maximum,
                defaultValue: defaultValue
            )
        }
        guard !axes.isEmpty else { return nil }
        let current = (CTFontCopyVariation(font) as? [NSNumber: NSNumber]) ?? [:]
        return VariableFontInfo(
            axes: axes,
            currentValues: Dictionary(uniqueKeysWithValues: current.map { ($0.key.uint32Value, $0.value.doubleValue) })
        )
    }

    // MARK: - Resolution

    /// The descriptor of the requested instance before any axis overrides.
    private func baseDescriptor(postScriptName: String, fileURL: URL?, size: CGFloat) -> CTFontDescriptor? {
        if isAvailable(postScriptName, fileURL: fileURL) {
            return CTFontDescriptorCreateWithNameAndSize(postScriptName as CFString, size)
        }
        guard let fileURL else { return nil }
        return descriptor(postScriptName: postScriptName, fileURL: fileURL)
    }

    /// The face with axis values and feature settings applied, or nil when
    /// neither is set and the plain face can be used.
    private func customizedDescriptor(
        postScriptName: String,
        fileURL: URL?,
        size: CGFloat,
        variations: [UInt32: Double]?,
        features: [String: Bool]
    ) -> CTFontDescriptor? {
        var attributes: [CFString: Any] = [:]
        if let variations, !variations.isEmpty {
            attributes[kCTFontVariationAttribute] = variationDictionary(variations)
        }
        if !features.isEmpty {
            attributes[kCTFontFeatureSettingsAttribute] = features.keys.sorted().map { tag in
                [
                    kCTFontOpenTypeFeatureTag as String: tag,
                    kCTFontOpenTypeFeatureValue as String: NSNumber(value: features[tag] == true ? 1 : 0),
                ] as NSDictionary
            } as NSArray
        }
        guard !attributes.isEmpty,
              let base = baseDescriptor(postScriptName: postScriptName, fileURL: fileURL, size: size)
        else { return nil }
        return CTFontDescriptorCreateCopyWithAttributes(base, attributes as CFDictionary)
    }

    private func variationDictionary(_ variations: [UInt32: Double]) -> CFDictionary {
        var values: [NSNumber: NSNumber] = [:]
        values.reserveCapacity(variations.count)
        for (tag, value) in variations {
            values[NSNumber(value: tag)] = NSNumber(value: value)
        }
        return values as CFDictionary
    }

    private func descriptor(postScriptName: String, fileURL: URL) -> CTFontDescriptor? {
        let url = fileURL.standardizedFileURL
        if let cached = descriptorsByURL.value(forKey: url) {
            return cached[postScriptName]
        }
        guard unreadableURLs.value(forKey: url) == nil,
              let descriptors = CTFontManagerCreateFontDescriptorsFromURL(url as CFURL) as? [CTFontDescriptor] else {
            unreadableURLs.insert(true, forKey: url)
            return nil
        }

        var byName: [String: CTFontDescriptor] = [:]
        byName.reserveCapacity(descriptors.count)
        for descriptor in descriptors {
            if let name = CTFontDescriptorCopyAttribute(descriptor, kCTFontNameAttribute) as? String {
                byName[name] = descriptor
            }
        }
        descriptorsByURL.insert(byName, forKey: url, cost: max(1, byName.count))
        return byName[postScriptName]
    }

    func invalidate() {
        revision += 1
        availability.removeAll()
        descriptorsByURL.removeAll()
        unreadableURLs.removeAll()
        previewFonts.removeAll()
    }

    func invalidate(names: Set<String>, urls: Set<URL>) {
        revision += 1
        // A font made before registration changed may now resolve otherwise.
        previewFonts.removeAll()
        availability.remove { names.contains($0.postScriptName) }
        for url in urls {
            let normalized = url.standardizedFileURL
            descriptorsByURL.removeValue(forKey: normalized)
            unreadableURLs.removeValue(forKey: normalized)
        }
    }
}
