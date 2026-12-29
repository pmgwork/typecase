import CoreText
import Foundation

/// Keep actual registration and removal out of the user's Core Text session.
nonisolated private final class Registrations: @unchecked Sendable {
    private let lock = NSLock()
    private var scopes: [URL: CTFontManagerScope] = [:]
    private var rejected: Set<CTFontManagerScope> = []
    private var rejectRemoval = false
    private var requested: Set<URL> = []

    func scope(_ url: URL) -> CTFontManagerScope { lock.withLock { scopes[url] ?? .none } }
    func wasRequested(_ url: URL) -> Bool { lock.withLock { requested.contains(url) } }

    func fail(registrations: Set<CTFontManagerScope> = [], removal: Bool = false) {
        lock.withLock {
            rejected = registrations
            rejectRemoval = removal
        }
    }

    var backend: FontRegistrationBackend {
        FontRegistrationBackend(scope: { self.scope($0) }, update: { urls, enabled, scope in
            self.lock.withLock {
                self.requested.formUnion(urls)
                if enabled ? self.rejected.contains(scope) : self.rejectRemoval {
                    return [FontRegistrationFailure(urls: Set(urls), message: "Refused")]
                }
                for url in urls { self.scopes[url] = enabled ? scope : nil }
                return []
            }
        }, unregisterSessionAtQuit: { url in
            self.lock.withLock {
                guard !self.rejectRemoval else { return false }
                self.scopes[url] = nil
                return true
            }
        })
    }
}

@main struct ManagedRegistrationTests {
    @MainActor static func main() async throws {
        let manager = FileManager.default
        let directory = manager.temporaryDirectory.appendingPathComponent(UUID().uuidString, isDirectory: true)
        let suite = "TypeCase.RegistrationTests.\(UUID())"
        let defaults = UserDefaults(suiteName: suite)!
        defer {
            defaults.removePersistentDomain(forName: suite)
            try? manager.removeItem(at: directory)
        }
        try manager.createDirectory(at: directory, withIntermediateDirectories: true)
        let bookmark = try directory.bookmarkData(options: .withSecurityScope, includingResourceValuesForKeys: nil,
                                                  relativeTo: nil)
        defaults.set([bookmark], forKey: "fontFolderBookmarks")
        let registry = Registrations()
        let initial = FontCatalog(defaults: defaults, registrationBackend: registry.backend)
        initial.restoreFolders()
        // Scan the root exactly as the bookmark resolved it, including /private aliases.
        let root = initial.folders[0]
        let source = URL(fileURLWithPath: "/System/Library/Fonts/Supplemental/Arial.ttf")
        func copy(to path: String) throws -> URL {
            let file = root.appendingPathComponent(path)
            try manager.createDirectory(at: file.deletingLastPathComponent(), withIntermediateDirectories: true)
            try manager.copyItem(at: source, to: file)
            return file.standardizedFileURL
        }
        let first = try copy(to: "A/First.ttf")
        let second = try copy(to: "B/Second.ttf")
        let provider = try copy(to: "Library/Fonts/MorisawaFonts/Managed.ttf")
        let scan = await FontScanEngine().scan(FontScanInput(
            roots: [root], installedSeeds: [], previousInstalledSeeds: [], previousInstalledRecords: [],
            previousFiles: [:], previousRoots: [], previousManifestNames: nil, localizedNameCache: [:]
        ))
        func catalog() async -> FontCatalog {
            let result = FontCatalog(defaults: defaults, registrationBackend: registry.backend)
            result.restoreFolders()
            await result.adopt(FontScanSnapshot(
                roots: [root], manifestNames: scan.manifestNames, installedSeeds: [], installedRecords: [],
                folderRecords: scan.folderRecords, files: scan.files, localizedNameCache: [:],
                folderTrees: scan.folderTrees
            ))
            return result
        }
        func wait(_ catalog: FontCatalog) async throws {
            let deadline = ContinuousClock.now + .seconds(5)
            while catalog.isUpdatingActivation {
                precondition(ContinuousClock.now < deadline, "Registration did not finish")
                try await Task.sleep(for: .milliseconds(1))
            }
        }

        let library = await catalog()
        let a = first.deletingLastPathComponent(), b = second.deletingLastPathComponent()
        precondition(library.families.count == 1)
        precondition(library.fontCount(for: .folder(a)) == 1 && library.fontCount(for: .folder(b)) == 1)
        precondition(Set(library.activationStates(in: root).map(\.url)) == [first, second])
        precondition(library.activationStates(in: provider.deletingLastPathComponent()).isEmpty)
        precondition(scan.files[provider]?.records.first?.face.isManaged == false)

        let undo = UndoManager()
        undo.groupsByEvent = false
        undo.beginUndoGrouping()
        library.setEnabled(true, in: a, temporarily: true, undoManager: undo)
        undo.endUndoGrouping()
        undo.undo()
        try await wait(library)
        precondition(registry.scope(first) == .none && !library.families[0].isEnabled)
        undo.redo()
        try await wait(library)
        precondition(registry.scope(first) == .session && library.isTemporarilyActive(library.families[0]))
        await library.synchronizeFolderRegistration([second, provider], files: scan.files)
        precondition(!registry.wasRequested(second) && !registry.wasRequested(provider),
                     "A copy must not inherit another file's registration")
        precondition(library.activationStates(in: b).first?.enabled == false)
        precondition(library.activationStates(for: library.families).map(\.url) == [first])
        let firstInventory = library.glyphInventoryKey(for: library.families[0].faces[0])

        registry.fail(registrations: [.user])
        library.setEnabled(true, families: library.families)
        try await wait(library)
        precondition(registry.scope(first) == .session && library.isTemporarilyActive(library.families[0]),
                     "A failed promotion must first try to restore the original duration")
        precondition(library.errorMessage?.contains(first.lastPathComponent) == true)
        registry.fail(registrations: [.user, .session])
        library.errorMessage = nil
        await library.synchronizeFolderRegistration([first], files: scan.files)
        precondition(registry.scope(first) == .none && !library.families[0].isEnabled)
        precondition(library.errorMessage?.contains("Refused") == true && library.temporaryFiles.isEmpty)

        registry.fail()
        library.setEnabled(true, in: b)
        try await wait(library)
        precondition(firstInventory != library.glyphInventoryKey(for: library.families[0].faces[0]),
                     "Switching active copies with the same name must invalidate the Quick Look inventory")
        let restored = await catalog()
        precondition(restored.activationStates(for: restored.families).map(\.url) == [second])
        restored.setEnabled(false, families: restored.families)
        try await wait(restored)
        precondition(registry.scope(second) == .none && !restored.families[0].isEnabled)

        restored.setEnabled(true, in: a, temporarily: true)
        try await wait(restored)
        registry.fail(removal: true)
        restored.endTemporaryActivations()
        let retry = await catalog()
        await retry.removeLeftoverTemporaryActivations()
        precondition(retry.errorMessage?.contains(first.lastPathComponent) == true)
        precondition(defaults.stringArray(forKey: "temporaryActivatedFiles") == [first.path])
        registry.fail()
        await retry.removeLeftoverTemporaryActivations()
        precondition(registry.scope(first) == .none && defaults.object(forKey: "temporaryActivatedFiles") == nil)
        let names = scan.files[first]!.descriptorNames
        defaults.set(Array(names), forKey: "activeManagedFonts")
        var legacy = FontActivations(defaults: defaults)
        _ = legacy.reconcile(files: scan.files, previous: [:], scope: { $0 == first ? .user : .none })
        legacy.save(to: defaults)
        let destination = root.appendingPathComponent("Moved.ttf")
        try manager.moveItem(at: first, to: destination)
        let moved = await FontScanEngine().scan(FontScanInput(
            roots: [root], installedSeeds: [], previousInstalledSeeds: [], previousInstalledRecords: [],
            previousFiles: [:], previousRoots: [], previousManifestNames: nil, localizedNameCache: [:]
        ))
        var reloaded = FontActivations(defaults: defaults)
        _ = reloaded.reconcile(files: moved.files, previous: [:], scope: { _ in .none })
        precondition(Set(reloaded.lasting.keys) == [destination.standardizedFileURL],
                     "After migrating name-only settings, follow the registered file across a move without a snapshot")
        print("PASS: per-file activation, provider exclusion, immediate undo/redo, rollback and retry after quit")
    }
}
