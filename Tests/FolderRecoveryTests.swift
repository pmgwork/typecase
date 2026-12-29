import Foundation

@main struct FolderRecoveryTests {
    @MainActor static func main() async throws {
        let manager = FileManager.default
        let root = manager.temporaryDirectory.appendingPathComponent(UUID().uuidString, isDirectory: true)
        let before = root.appendingPathComponent("Before", isDirectory: true)
        let after = root.appendingPathComponent("After", isDirectory: true)
        let offline = root.appendingPathComponent("Offline", isDirectory: true)
        let nested = before.appendingPathComponent("Subfolder", isDirectory: true)
        let suite = "TypeCase.FolderRecoveryTests.\(UUID())"
        let defaults = UserDefaults(suiteName: suite)!
        defer {
            defaults.removePersistentDomain(forName: suite)
            try? manager.removeItem(at: root)
        }
        for folder in [nested, after, offline] {
            try manager.createDirectory(at: folder, withIntermediateDirectories: true)
        }
        let bookmarks = try [before, after, offline].map {
            try $0.bookmarkData(options: .withSecurityScope, includingResourceValuesForKeys: nil, relativeTo: nil)
        }
        defaults.set(bookmarks, forKey: "fontFolderBookmarks")
        let filter = SmartFilter(name: "Nested", scope: .folder(nested), query: "Regular",
                                 category: nil, activation: .all)
        FontCatalog(defaults: defaults).addSmartFilter(filter)
        try manager.removeItem(at: offline)
        try manager.removeItem(at: after)
        try manager.moveItem(at: before, to: after)
        let catalog = FontCatalog(defaults: defaults)
        catalog.restoreFolders()
        precondition(catalog.folders.map { $0.resolvingSymlinksInPath() } == [after.resolvingSymlinksInPath()])
        let scan = await FontScanEngine().scan(FontScanInput(
            roots: catalog.folders + catalog.folders, installedSeeds: [], previousInstalledSeeds: [],
            previousInstalledRecords: [], previousFiles: [:], previousRoots: [],
            previousManifestNames: nil, localizedNameCache: [:]
        ))
        precondition(scan.folderTrees.count == 1)

        let restored = FontCatalog(defaults: defaults)
        restored.restoreFolders()
        guard case .folder(let destination) = restored.smartFilter(withID: filter.id)?.scopeSelection else {
            preconditionFailure("The saved folder filter was lost")
        }
        let expected = after.appendingPathComponent("Subfolder", isDirectory: true)
        precondition(destination.resolvingSymlinksInPath() == expected.resolvingSymlinksInPath())
        try manager.createDirectory(at: offline, withIntermediateDirectories: false)
        restored.restoreFolders()
        precondition(Set(restored.folders.map { $0.resolvingSymlinksInPath() }) ==
                     [after.resolvingSymlinksInPath(), offline.resolvingSymlinksInPath()],
                     "Refreshing a stale bookmark must preserve grants for offline folders")
        try manager.moveItem(at: after, to: before)
        restored.restoreFolders()
        guard case .folder(let movedBack) = restored.smartFilter(withID: filter.id)?.scopeSelection else {
            preconditionFailure("The filter lost its destination while the app was open")
        }
        precondition(movedBack.resolvingSymlinksInPath() == nested.resolvingSymlinksInPath())
        print("PASS: duplicate roots, persisted descendant filter after rename and retrying an offline folder")
    }
}
