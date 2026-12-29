import AppKit
import CoreText
import Foundation
import Observation

@MainActor private final class ObservationFlag { var value = false }

@main
struct PerformanceTests {
    @MainActor static func main() async throws {
        testCache()
        try await testIncrementalScan()
        try await testFolderEvents()
        try await testCoverage()
        testObservation()
        print("Performance regression tests passed")
    }

    static func testCache() {
        var cache = BoundedCache<String, Int>(countLimit: 2, costLimit: 5)
        cache.insert(1, forKey: "a", cost: 2)
        cache.insert(2, forKey: "b", cost: 2)
        precondition(cache.value(forKey: "a") == 1)
        cache.insert(3, forKey: "c", cost: 2)
        precondition(cache.value(forKey: "b") == nil, "Evict least recently used entry")
        precondition(cache.count == 2 && cache.totalCost == 4)
        cache.insert(4, forKey: "a", cost: 5)
        precondition(cache.count == 1 && cache.totalCost == 5, "Replacement updates cost")
        cache.insert(5, forKey: "oversized", cost: 6)
        precondition(cache.count == 1, "Oversized values must not evict useful entries")
        cache.remove { $0 == "a" }
        precondition(cache.count == 0 && cache.totalCost == 0)
        var optional = BoundedCache<String, Int?>(countLimit: 1)
        optional.insert(nil, forKey: "negative")
        precondition(optional.value(forKey: "negative") != nil, "Cache negative lookups")

        // Exercise links across hits, replacement, arbitrary removal and
        // multi-entry cost eviction against a simple reference LRU.
        var linked = BoundedCache<Int, Int>(countLimit: 7, costLimit: 15)
        var reference: [(key: Int, value: Int, cost: Int)] = []
        var random: UInt64 = 42
        for step in 0..<10_000 {
            random = random &* 6364136223846793005 &+ 1
            let key = Int((random >> 32) % 13)
            switch random % 5 {
            case 0, 1:
                let cost = Int((random >> 16) % 20) + 1
                linked.insert(step, forKey: key, cost: cost)
                reference.removeAll { $0.key == key }
                if cost <= 15 {
                    while reference.count >= 7 || reference.reduce(0, { $0 + $1.cost }) + cost > 15 {
                        reference.removeFirst()
                    }
                    reference.append((key, step, cost))
                }
            case 2:
                let index = reference.firstIndex { $0.key == key }
                let expected = index.map { reference.remove(at: $0) }
                precondition(linked.value(forKey: key) == expected?.value)
                if let expected { reference.append(expected) }
            case 3:
                linked.removeValue(forKey: key)
                reference.removeAll { $0.key == key }
            default:
                if step.isMultiple(of: 11) {
                    linked.remove { $0.isMultiple(of: 2) }
                    reference.removeAll { $0.key.isMultiple(of: 2) }
                }
            }
            precondition(linked.count == reference.count)
            precondition(linked.totalCost == reference.reduce(0, { $0 + $1.cost }))
        }
        var copied = linked
        copied.removeAll()
        copied.insert(-1, forKey: -1)
        precondition(linked.count == reference.count, "Copied caches must retain independent LRU links")
        for entry in reference { precondition(linked.value(forKey: entry.key) == entry.value) }

    }

    static func testIncrementalScan() async throws {
        let fm = FileManager.default
        let root = fm.temporaryDirectory.appendingPathComponent("typecase-performance-\(UUID())", isDirectory: true)
        try fm.createDirectory(at: root, withIntermediateDirectories: true)
        defer { try? fm.removeItem(at: root) }
        let source = URL(fileURLWithPath: "/System/Library/Fonts/Supplemental/Arial.ttf")
        let firstURL = root.appendingPathComponent("First.ttf")
        let nested = root.appendingPathComponent("Nested", isDirectory: true)
        try fm.createDirectory(at: nested, withIntermediateDirectories: true)
        let secondURL = nested.appendingPathComponent("Second.ttf")
        try fm.copyItem(at: source, to: firstURL)
        let engine = FontScanEngine()
        let seeds = [
            InstalledFaceSeed(family: "Helvetica", postScriptName: "Helvetica", styleName: "Regular", weight: 5),
            InstalledFaceSeed(family: "Arial", postScriptName: "ArialMT", styleName: "Regular", weight: 5),
        ]
        let initialInput = FontScanInput(
            roots: [root], installedSeeds: seeds, previousInstalledSeeds: [],
            previousInstalledRecords: [], previousFiles: [:], previousRoots: [],
            previousManifestNames: nil, localizedNameCache: [:]
        )
        let first = await engine.scan(initialInput)
        precondition(first.files.count == 1 && !first.folderRecords.isEmpty && first.installedRecords.count == 2)
        let batches = seeds.reversed().map { FontScanEngine.parseInstalled([$0][...], manifestNames: first.manifestNames) }
        let pipelined = await engine.scan(initialInput, initial: .init(manifestNames: first.manifestNames, batches: batches))
        precondition(pipelined.installedRecords == first.installedRecords,
                     "Finishing the first scan in a different order must not drop, reorder, or mislabel faces")
        precondition(FontLanguage.detected(in: ["en", "zh", "zh-HANT-HK", "jA-jp", "ko"]) ==
                     [.traditionalChinese, .japanese, .korean], "Bare zh must not misclassify traditional Chinese fonts")
        precondition(FontLanguage.detected(in: ["zh", "en"]) == [.simplifiedChinese])
        let preview = FontResolver.shared.nsFont(postScriptName: "ArialMT", fileURL: firstURL, size: 24)
        let previewFile = CTFontCopyAttribute(preview as CTFont, kCTFontURLAttribute) as? URL
        precondition(previewFile?.standardizedFileURL == firstURL.standardizedFileURL,
                     "The selected file must win over a system registration with the same PostScript name")
        let face = first.folderRecords.first { $0.face.postScriptName == "ArialMT" }!.face
        let viewport = CachedSpecimenLine.Viewport(width: 90, height: 36, red: 1, green: 0, blue: 0, alpha: 1, scale: 2)
        let text = "Specimen with a namesake"
        await CachedSpecimenLine.prefetch(text: text, face: face, size: 24, viewport: viewport)
        let line = CachedSpecimenLine.resolve(text: text, name: face.postScriptName,
                                             fileURL: face.fileURL, size: 24, variations: nil)
        let run = (CTLineGetGlyphRuns(line.line) as! [CTRun])[0]
        let attributes = CTRunGetAttributes(run) as NSDictionary
        let runFile = CTFontCopyAttribute(attributes[kCTFontAttributeName] as! CTFont, kCTFontURLAttribute) as? URL
        precondition(runFile?.standardizedFileURL == firstURL.standardizedFileURL,
                     "A prefetched specimen must still show the local copy")
        let narrow = line.image(fitting: 90, height: 36, red: 1, green: 0, blue: 0, alpha: 1, scale: 2)!
        let wide = line.image(fitting: 600, height: 36, red: 1, green: 0, blue: 0, alpha: 1, scale: 2)!
        precondition(wide.width > narrow.width && narrow !== line.image(
            fitting: 90, height: 36, red: 0, green: 0, blue: 1, alpha: 1, scale: 2
        ), "Resize and recolor must not reuse a stale prefetched bitmap")
        // Sentinels distinguish reuse from a reparse that returns equal data.
        // No system font is registered or changed.
        func marked(_ record: FaceRecord, _ marker: String) -> FaceRecord {
            FaceRecord(family: record.family, localizedNames: record.localizedNames, manufacturer: marker,
                       source: record.source, category: record.category, languages: record.languages, face: record.face)
        }
        let previousRecords = [marked(first.installedRecords[0], "reuse-sentinel"),
                               marked(first.installedRecords[1], "affected-sentinel")]
        func input(_ previous: FontScanOutput, paths: Set<URL>?) -> FontScanInput {
            FontScanInput(roots: [root], installedSeeds: seeds, previousInstalledSeeds: seeds,
                          previousInstalledRecords: previousRecords, previousFiles: previous.files,
                          previousRoots: [root], previousManifestNames: previous.manifestNames,
                          localizedNameCache: previous.localizedNameCache, changedPaths: paths,
                          previousFolderRecords: previous.folderRecords, previousFolderTrees: previous.folderTrees)
        }
        let unchanged = await engine.scan(input(first, paths: nil))
        precondition(!unchanged.hasChanges && unchanged.changedFiles.isEmpty
                     && unchanged.folderRecords == first.folderRecords && unchanged.folderTrees == first.folderTrees)
        // Same PostScript names, but a replacement outside the watched folder.
        let installedURL = first.installedRecords[1].face.fileURL!.standardizedFileURL
        let before = InstalledFontRegistry(names: ["ArialMT"], fileChanges: [installedURL.path: 1], languages: ["en"])
        let after = InstalledFontRegistry(names: ["ArialMT"], fileChanges: [installedURL.path: 2], languages: ["en"])
        var replacement = input(first, paths: nil)
        replacement.changedInstalledFiles = after.changedFiles(since: before)
        let replaced = await engine.scan(replacement)
        precondition(replaced.hasChanges && replaced.invalidatedFiles == [installedURL]
                     && replaced.installedRecords == [previousRecords[0], first.installedRecords[1]],
                     "Replacing a registered file must refresh just its faces even if the names still match")
        try fm.copyItem(at: source, to: secondURL)
        let added = await engine.scan(input(first, paths: [secondURL]))
        precondition(added.files.count == 2 && added.changedFiles == [secondURL])
        precondition(added.installedRecords.first?.manufacturer == "reuse-sentinel", "Unrelated installed metadata must be reused")
        precondition(added.installedRecords.last?.manufacturer != "affected-sentinel", "Affected installed faces must be reparsed")
        let full = await engine.scan(input(first, paths: nil))
        precondition(Set(added.folderRecords) == Set(full.folderRecords), "Incremental and full scans agree")
        try fm.removeItem(at: nested)
        let removed = await engine.scan(input(added, paths: [nested]))
        precondition(removed.files.count == 1 && removed.invalidatedFiles.contains(secondURL))
        let movedURL = root.appendingPathComponent("Moved.ttf")
        try fm.moveItem(at: firstURL, to: movedURL)
        let moved = await engine.scan(input(removed, paths: [firstURL, movedURL, root]))
        precondition(Set(moved.files.keys) == [movedURL], "Overlapping parent and rename events coalesce")
        try fm.setAttributes([.modificationDate: Date(timeIntervalSinceNow: 10)], ofItemAtPath: movedURL.path)
        let modified = await engine.scan(input(moved, paths: [movedURL]))
        precondition(modified.changedFiles == [movedURL], "In-place font updates invalidate metadata")
        let outside = root.deletingLastPathComponent().appendingPathComponent("outside.ttf")
        let ignored = await engine.scan(input(modified, paths: [outside]))
        precondition(!ignored.hasChanges && ignored.files.count == 1)
        let hidden = root.appendingPathComponent(".Hidden.ttf")
        try fm.copyItem(at: source, to: hidden)
        let hiddenResult = await engine.scan(input(modified, paths: [hidden]))
        precondition(!hiddenResult.hasChanges && hiddenResult.files.count == 1, "Hidden event paths follow full-scan exclusions")
        var flagged = movedURL
        var values = URLResourceValues()
        values.isHidden = true
        try flagged.setResourceValues(values)
        let madeHidden = await engine.scan(input(modified, paths: [movedURL]))
        precondition(madeHidden.files.isEmpty && madeHidden.invalidatedFiles.contains(movedURL),
                     "Hiding an existing file removes its previously cached faces")
        values.isHidden = false
        try flagged.setResourceValues(values)
        let collection = root.appendingPathComponent("Collection.otc")
        try fm.copyItem(at: URL(fileURLWithPath: "/System/Library/Fonts/Optima.ttc"), to: collection)
        let unhidden = await engine.scan(input(madeHidden, paths: [movedURL, collection]))
        precondition(unhidden.files[movedURL] != nil && (unhidden.files[collection]?.descriptorNames.count ?? 0) > 1)

        // Simulate a sync client preserving the original metadata. An
        // unchanged size and mtime must not keep the old usable font cached.
        let previousStamp = unhidden.files[movedURL]!.stamp
        let handle = try FileHandle(forWritingTo: movedURL)
        try handle.write(contentsOf: Data(repeating: 0, count: Int(previousStamp.size)))
        try handle.close()
        try fm.setAttributes([.modificationDate: Date(timeIntervalSince1970: previousStamp.modification)],
                             ofItemAtPath: movedURL.path)
        for paths: Set<URL>? in [[movedURL], nil] {
            let replacement = await engine.scan(input(unhidden, paths: paths))
            precondition(replacement.files[movedURL]?.descriptorNames.isEmpty == true
                         && replacement.invalidatedFiles.contains(movedURL))
        }
        let alias = root.deletingLastPathComponent().appendingPathComponent("typecase-alias-\(UUID())")
        try fm.createSymbolicLink(at: alias, withDestinationURL: root)
        defer { try? fm.removeItem(at: alias) }
        let linked = await engine.scan(FontScanInput(
            roots: [alias], installedSeeds: [], previousInstalledSeeds: [], previousInstalledRecords: [],
            previousFiles: [:], previousRoots: [], previousManifestNames: nil, localizedNameCache: [:]
        ))
        let addedThroughAlias = root.appendingPathComponent("ViaLink.ttf")
        try fm.copyItem(at: source, to: addedThroughAlias)
        let linkedUpdate = await engine.scan(FontScanInput(
            roots: [alias], installedSeeds: [], previousInstalledSeeds: [], previousInstalledRecords: [],
            previousFiles: linked.files, previousRoots: [alias], previousManifestNames: linked.manifestNames,
            localizedNameCache: linked.localizedNameCache, changedPaths: [addedThroughAlias.resolvingSymlinksInPath()]
        ))
        precondition(linkedUpdate.files.count == linked.files.count + 1, "Physical events must update a symlink root")
        print("Incremental scan: add, delete, rename, overlap, in-place update, full-scan parity and installed-face reuse passed")
    }

    @MainActor static func testFolderEvents() async throws {
        let root = FileManager.default.temporaryDirectory.resolvingSymlinksInPath()
            .appendingPathComponent("typecase-events-\(UUID())", isDirectory: true)
        try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: root) }
        let monitor = FolderMonitor()
        let received = ObservationFlag()
        let target = root.appendingPathComponent("Added.otc")
        monitor.onChanges = { paths in
            MainActor.assumeIsolated {
                if paths == nil || paths!.contains(target) || paths!.contains(root) { received.value = true }
            }
        }
        monitor.update(roots: [root])
        try await Task.sleep(for: .milliseconds(250))
        // IgnoreSelf deliberately excludes writes by this process. A child
        // models a font added by Finder or another application.
        let child = Process()
        child.executableURL = URL(fileURLWithPath: "/usr/bin/touch")
        child.arguments = [target.path]
        try child.run()
        for _ in 0..<40 {
            if received.value { break }
            try await Task.sleep(for: .milliseconds(100))
        }
        await monitor.stop()
        precondition(received.value, "Live FSEvents must deliver changed paths")
        print("Live FSEvents path delivery passed")
    }

    @MainActor static func testCoverage() async throws {
        let required = CoverageText.requiredScalars(in: "©\u{FE0F}葛\u{E0100}e\u{0301}")
        precondition(required == Array("©葛e\u{0301}".unicodeScalars),
                     "Ignore variation selectors while keeping ordinary combining marks")
        let catalog = FontCatalog()
        let state = LibraryViewState()
        state.previewText = "abc"
        state.updateCoverage(catalog: catalog)
        state.previewText = "xyz"
        state.updateCoverage(catalog: catalog)
        precondition(state.coverageRevision == 0, "Typing must defer coverage work")
        try await Task.sleep(for: .milliseconds(350))
        precondition(state.coverageRevision == 1, "Only the latest request is applied")
        let request = state.coverageRequest(catalog: catalog)
        state.previewText = "zxyyz"
        precondition(state.coverageRequest(catalog: catalog) == request, "Order and repetition do not change coverage")
        state.updateCoverage(catalog: catalog)
        precondition(state.coverageRevision == 1)
        state.previewText = ""
        state.updateCoverage(catalog: catalog)
        precondition(state.coverageRevision == 2)
        state.previewText = "xyz"
        state.updateCoverage(catalog: catalog)
        precondition(state.coverageRevision == 3, "Returning to a cached character set applies immediately")
        state.previewText = "cancel me"
        state.updateCoverage(catalog: catalog)
        state.previewText = "xyz"
        state.updateCoverage(catalog: catalog)
        try await Task.sleep(for: .milliseconds(250))
        precondition(state.coverageRevision == 3, "Returning to the applied request cancels stale work")
    }

    @MainActor static func testObservation() {
        let domain = "typecase-performance-tests-\(UUID())"
        let defaults = UserDefaults(suiteName: domain)!
        defer { defaults.removePersistentDomain(forName: domain) }
        let settings = AppSettings(defaults: defaults)
        let invalidated = ObservationFlag()
        withObservationTracking { _ = settings.previewSize } onChange: { MainActor.assumeIsolated { invalidated.value = true } }
        settings.favoritesFirst.toggle()
        precondition(!invalidated.value, "Unrelated preferences must not invalidate size readers")
        let state = LibraryViewState()
        withObservationTracking { _ = state.searchText } onChange: { MainActor.assumeIsolated { invalidated.value = true } }
        state.selection = ["test"]
        precondition(!invalidated.value, "Row selection must not invalidate search readers")
        state.searchText = "font"
        precondition(invalidated.value, "Relevant changes must still notify")
        let catalog = FontCatalog()
        let catalogInvalidated = ObservationFlag()
        withObservationTracking { _ = catalog.familyByID } onChange: {
            MainActor.assumeIsolated { catalogInvalidated.value = true }
        }
        catalog.errorMessage = "temporary test error"
        precondition(!catalogInvalidated.value, "Catalog status must not invalidate family readers")
    }
}
