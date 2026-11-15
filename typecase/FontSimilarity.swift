import CoreGraphics
import CoreText
import Foundation

/// The right pane's similarity reference: a family, measured in one of its
/// faces (a style row's own face, or the family's preview face).
nonisolated struct SimilarityAnchor: Hashable, Sendable {
    let familyID: FontFamily.ID
    /// The face measured; nil for the family's preview face.
    let postScriptName: String?
}

/// A right-pane result is independent of the library's current filters.
nonisolated enum SimilarityResults {
    struct Entry: Identifiable, Sendable {
        let family: FontFamily
        let distance: Float
        var id: FontFamily.ID { family.id }
        var score: Double { FontShape.similarityScore(for: distance) ?? 0 }
    }

    static func listMatches(snapshot: LibraryFilterSnapshot, distances: [FontFamily.ID: Float],
                            anchor: SimilarityAnchor) -> LibraryFilterMatches {
        let reference = snapshot.familyByID[anchor.familyID].map { [$0] } ?? []
        let candidates = ranked(families: snapshot.families, distances: distances, excluding: anchor.familyID)
        let families = reference + candidates.map(\.family)
        return LibraryFilterMatches(families: families, ids: families.map(\.id), sectionIsEmpty: families.isEmpty)
    }

    static func ranked(families: [FontFamily], distances: [FontFamily.ID: Float],
                       excluding anchorID: FontFamily.ID) -> [Entry] {
        families.compactMap { family -> Entry? in
            guard family.id != anchorID, let distance = distances[family.id],
                  let score = FontShape.similarityScore(for: distance), score >= 80 else { return nil }
            return Entry(family: family, distance: distance)
        }.sorted {
            if $0.distance != $1.distance { return $0.distance < $1.distance }
            return $0.family.name.localizedStandardCompare($1.family.name) == .orderedAscending
        }
    }
}

/// One family's face as needed for a similarity measurement.
nonisolated struct SimilarityFaceQuery: Sendable, Hashable {
    let familyID: FontFamily.ID
    let postScriptName: String
    let fileURL: URL?
    let language: FontLanguage
}

/// How alike two faces look, from the shapes of a few sample characters.
///
/// Each sample is drawn at a common em size into a small grayscale picture,
/// centered on its advance and standing on a shared baseline, so the pictures
/// carry x-height, proportions, weight, contrast, and serifs together. Two
/// faces are compared on the samples both can draw, at two resolutions so
/// strokes that sit a little apart still count as alike, plus the difference
/// of their average advance, which the centered pictures leave out.
nonisolated enum FontShape {
    /// A fixed, monotone display scale for the shape/width distance: 100 for
    /// zero distance, decreasing with its root error to 0 at distance >= 1.
    /// This is a comparison aid, not a calibrated visual match percentage.
    static func similarityScore(for distance: Float) -> Double? {
        guard distance.isFinite, distance >= 0 else { return nil }
        return 100 * max(0, 1 - sqrt(Double(distance)))
    }

    /// Pictures are drawn at `canvas` pixels and averaged down to `fine`
    /// and `coarse` cells per side.
    static let canvas = 96
    static let fine = 24
    static let coarse = 12
    /// The picture covers 1.25 em: from 0.25 em below the baseline to 1 em
    /// above it, which holds Latin descenders and a CJK em box alike.
    static let emSpan: CGFloat = 1.25
    static let baseline: CGFloat = 0.25

    struct Features: Sendable {
        /// Per sample character, its fine and coarse pictures (0…255), or nil
        /// when the face has no glyph for it.
        let samples: [Sample?]
        /// Script groups are averaged independently so dense kanji do not drown out kana.
        let groups: [[Int]]

        var byteCost: Int { samples.count * (FontShape.fine * FontShape.fine + FontShape.coarse * FontShape.coarse + 4) }
    }

    struct Sample: Sendable {
        let fine: [UInt8]
        let coarse: [UInt8]
        let advance: Float
    }

    /// The characters measured for a family's script. Latin samples mix round,
    /// straight, and descending letters; CJK samples mix kana or hangul with
    /// dense and open ideographs.
    static func sampleCharacters(for language: FontLanguage) -> [String] {
        switch language {
        case .japanese: ["永", "国", "東", "字", "愛", "風", "語", "心",
                         "あ", "い", "う", "え", "お", "な", "の", "ゆ",
                         "ア", "イ", "ウ", "エ", "オ", "ナ", "ノ", "ユ"]
        case .simplifiedChinese: ["永", "国", "东", "字", "的", "书", "我", "爱"]
        case .traditionalChinese: ["永", "國", "東", "字", "的", "書", "我", "愛"]
        case .korean: ["한", "글", "가", "나", "의", "를", "이", "永"]
        default: ["H", "O", "R", "M", "S", "a", "e", "g", "n", "s", "f", "t", "i", "j", "0", "2"]
        }
    }

    /// The face's features, or nil when it draws fewer than half the samples
    /// (a symbol font, or a font of another script).
    static func features(of font: CTFont, language: FontLanguage) -> Features? {
        let samples = sampleCharacters(for: language)
        let size = CGFloat(canvas) / emSpan
        let font = CTFontCreateCopyWithAttributes(font, size, nil, nil)
        var pictures: [Sample?] = []
        for character in samples {
            let utf16 = Array(character.utf16)
            var glyphs = [CGGlyph](repeating: 0, count: utf16.count)
            guard CTFontGetGlyphsForCharacters(font, utf16, &glyphs, utf16.count), glyphs[0] != 0,
                  let path = CTFontCreatePathForGlyph(font, glyphs[0], nil), !path.isEmpty else {
                pictures.append(nil)
                continue
            }
            var advance = CGSize.zero
            CTFontGetAdvancesForGlyphs(font, .horizontal, [glyphs[0]], &advance, 1)
            pictures.append(picture(of: path, advance: advance.width, size: size))
        }
        guard pictures.compactMap({ $0 }).count * 2 >= samples.count else { return nil }
        let groups = language == .japanese ? [Array(0..<8), Array(8..<16), Array(16..<24)]
            : [Array(samples.indices)]
        return Features(samples: pictures, groups: groups)
    }

    /// The glyph outline filled white on black, positioned with its original
    /// bearings and standing on the shared baseline.
    private static func picture(of path: CGPath, advance: CGFloat, size: CGFloat) -> Sample? {
        let side = canvas
        var pixels = [UInt8](repeating: 0, count: side * side)
        let drawn = pixels.withUnsafeMutableBytes { buffer -> Bool in
            guard let context = CGContext(
                data: buffer.baseAddress, width: side, height: side, bitsPerComponent: 8, bytesPerRow: side,
                space: CGColorSpaceCreateDeviceGray(), bitmapInfo: CGImageAlphaInfo.none.rawValue
            ) else { return false }
            context.setShouldAntialias(true)
            context.setFillColor(gray: 1, alpha: 1)
            // Keep bearings: centering the outline itself erased the original
            // placement of small kana and proportional characters.
            context.translateBy(x: (CGFloat(side) - advance) / 2, y: baseline * size)
            context.addPath(path)
            context.fillPath()
            return true
        }
        guard drawn else { return nil }
        return Sample(fine: downsample(pixels, to: fine), coarse: downsample(pixels, to: coarse), advance: Float(advance / size))
    }

    private static func downsample(_ pixels: [UInt8], to cells: Int) -> [UInt8] {
        let side = canvas
        let step = side / cells
        var result = [UInt8](repeating: 0, count: cells * cells)
        for row in 0..<cells {
            for column in 0..<cells {
                var sum = 0
                for y in (row * step)..<((row + 1) * step) {
                    let base = y * side
                    for x in (column * step)..<((column + 1) * step) { sum += Int(pixels[base + x]) }
                }
                result[row * cells + column] = UInt8(sum / (step * step))
            }
        }
        return result
    }

    /// How far apart two faces look: 0 for identical shapes, growing as they
    /// differ. Nil when they share fewer than half their samples.
    static func distance(_ a: Features, _ b: Features) -> Float? {
        guard a.samples.count == b.samples.count, a.groups == b.groups else { return nil }
        var groupDistances: [Float] = []
        var shared = 0
        for indices in a.groups {
            var total: Float = 0
            var count = 0
            for index in indices {
                guard let lhs = a.samples[index], let rhs = b.samples[index] else { continue }
                let width = lhs.advance - rhs.advance
                total += meanSquare(lhs.fine, rhs.fine) + meanSquare(lhs.coarse, rhs.coarse)
                    + 0.025 * inkDifference(lhs.fine, rhs.fine) + width * width
                count += 1
            }
            // A few common kanji alone are insufficient evidence of kana style.
            guard count * 2 >= indices.count else { continue }
            shared += count
            groupDistances.append(total / Float(count))
        }
        guard shared * 2 >= a.samples.count, !groupDistances.isEmpty else { return nil }
        return groupDistances.reduce(0, +) / Float(groupDistances.count)
    }

    /// Normalize by foreground energy, so sparse letters and fine kana
    /// differences cannot disappear into the shared black background.
    private static func inkDifference(_ a: [UInt8], _ b: [UInt8]) -> Float {
        var error: Float = 0
        var energy: Float = 0
        for index in a.indices {
            let lhs = Float(a[index]), rhs = Float(b[index])
            let difference = lhs - rhs
            error += difference * difference
            let foreground = max(lhs, rhs)
            energy += foreground * foreground
        }
        return energy > 0 ? error / energy : 0
    }

    private static func meanSquare(_ a: [UInt8], _ b: [UInt8]) -> Float {
        var sum: Float = 0
        for index in a.indices {
            let difference = (Float(a[index]) - Float(b[index])) / 255
            sum += difference * difference
        }
        return sum / Float(a.count)
    }
}

/// Measures and caches face shapes, and ranks families by how alike they
/// look, away from the main actor. Each face is measured once until its file
/// changes; a first ranking of a large library measures its faces across all
/// cores.
actor FontSimilarity {
    private struct FaceKey: Hashable, Sendable {
        let postScriptName: String
        let fileURL: URL?
        let language: FontLanguage
    }

    private enum Measurement: Sendable {
        case measured(FontShape.Features)
        case unmeasurable
    }

    private var generation = 0
    private var measurements = BoundedCache<FaceKey, Measurement>(countLimit: 16_384, costLimit: 64 * 1024 * 1024)

    /// The distance of each candidate family from the anchor face, smallest
    /// first being most alike. Families that cannot be compared are absent;
    /// the anchor's own family is always present at 0.
    func distances(from anchor: SimilarityFaceQuery, to candidates: [SimilarityFaceQuery]) async -> [FontFamily.ID: Float] {
        let anchorKey = key(for: anchor)
        let keys = [anchorKey] + candidates.map(key(for:))
        var available: [FaceKey: Measurement] = [:]
        for key in keys { available[key] = measurements.value(forKey: key) }
        let missing = Array(Set(keys.filter { available[$0] == nil }))
        if !missing.isEmpty {
            let startedGeneration = generation
            let measured = await Self.measure(missing)
            if Task.isCancelled { return [:] }
            // Invalidation can run while measurement is suspended.
            guard generation == startedGeneration else {
                return await distances(from: anchor, to: candidates)
            }
            for (key, features) in measured {
                available[key] = features.map(Measurement.measured) ?? .unmeasurable
                if let features {
                    measurements.insert(.measured(features), forKey: key, cost: features.byteCost)
                } else {
                    measurements.insert(.unmeasurable, forKey: key, cost: 1)
                }
            }
        }
        var result: [FontFamily.ID: Float] = [anchor.familyID: 0]
        guard case .measured(let reference)? = available[anchorKey] else { return result }
        for (candidate, key) in zip(candidates, keys.dropFirst()) where candidate.familyID != anchor.familyID {
            guard case .measured(let features)? = available[key],
                  let distance = FontShape.distance(reference, features) else { continue }
            result[candidate.familyID] = distance
        }
        return result
    }

    /// Drops measurements of font files that were replaced or removed.
    func invalidate(urls: Set<URL>) {
        guard !urls.isEmpty else { return }
        generation &+= 1
        let normalized = Set(urls.map(\.standardizedFileURL))
        measurements.remove { key in key.fileURL.map { normalized.contains($0) } ?? false }
    }

    private func key(for query: SimilarityFaceQuery) -> FaceKey {
        FaceKey(postScriptName: query.postScriptName, fileURL: query.fileURL?.standardizedFileURL,
                language: query.language)
    }

    /// Measures faces in parallel, one font file per task so a collection's
    /// descriptors are read once.
    @concurrent
    private static func measure(_ keys: [FaceKey]) async -> [(FaceKey, FontShape.Features?)] {
        let groups = Dictionary(grouping: keys, by: \.fileURL).map { Array($0.value) }
        return await withTaskGroup(of: [(FaceKey, FontShape.Features?)].self) { group in
            let width = max(1, ProcessInfo.processInfo.activeProcessorCount)
            var next = 0
            var results: [(FaceKey, FontShape.Features?)] = []
            func addNext() {
                guard next < groups.count else { return }
                let keys = groups[next]
                next += 1
                group.addTask { measureFile(keys) }
            }
            for _ in 0..<width { addNext() }
            while let batch = await group.next() {
                if Task.isCancelled { group.cancelAll(); return [] }
                results += batch
                addNext()
            }
            return results
        }
    }

    private static func measureFile(_ keys: [FaceKey]) -> [(FaceKey, FontShape.Features?)] {
        var descriptors: [String: CTFontDescriptor]?
        return keys.map { key in
            if Task.isCancelled { return (key, nil) }
            // A registered font wins; comparing PostScript names separates a
            // real match from the fallback Core Text substitutes.
            let registered = CTFontCreateWithName(key.postScriptName as CFString, 64, nil)
            if (CTFontCopyPostScriptName(registered) as String) == key.postScriptName {
                return (key, FontShape.features(of: registered, language: key.language))
            }
            guard let url = key.fileURL else { return (key, nil) }
            if descriptors == nil {
                let list = CTFontManagerCreateFontDescriptorsFromURL(url as CFURL) as? [CTFontDescriptor] ?? []
                descriptors = Dictionary(list.compactMap { descriptor in
                    (CTFontDescriptorCopyAttribute(descriptor, kCTFontNameAttribute) as? String).map { ($0, descriptor) }
                }, uniquingKeysWith: { first, _ in first })
            }
            guard let descriptor = descriptors?[key.postScriptName] else { return (key, nil) }
            return (key, FontShape.features(of: CTFontCreateWithFontDescriptor(descriptor, 64, nil), language: key.language))
        }
    }
}

nonisolated extension FontFamily {
    /// The face to compare with a face of another family: the closest in
    /// weight, keeping to upright or italic styles as the reference does.
    func similarityFace(matching reference: FontFace) -> FontFace? {
        let italic = reference.isItalicStyle
        let pool = faces.filter { $0.isItalicStyle == italic }
        return (pool.isEmpty ? faces : pool).min {
            let lhs = abs($0.weight - reference.weight), rhs = abs($1.weight - reference.weight)
            return lhs != rhs ? lhs < rhs : ($0.id == previewFace?.id && $1.id != previewFace?.id)
        }
    }
}

nonisolated extension FontFace {
    var isItalicStyle: Bool {
        let name = styleName.lowercased()
        return name.contains("italic") || name.contains("oblique")
    }
}
