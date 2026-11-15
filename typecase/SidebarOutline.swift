import Foundation

// MARK: - Outline

/// A row of the sidebar, in display order. The rows are built as one flat
/// list so drawing and keyboard navigation read the same order.
nonisolated enum SidebarEntry: Hashable, Identifiable, Sendable {
    case section(LibrarySection)
    case systemScope(SystemFontScope)
    case header(SidebarGroup)
    /// Shown in place of the folders while none has been added.
    case foldersPlaceholder
    case folder(URL, depth: Int, parent: URL?, hasChildren: Bool)
    case smartFilter(SmartFilter.ID)
    case tag(String)

    var id: Self { self }

    /// The destination the row selects; headers and the placeholder select nothing.
    var selection: LibrarySelection? {
        switch self {
        case .section(let section): .section(section)
        case .systemScope(let scope): .systemScope(scope)
        case .folder(let url, _, _, _): .folder(url)
        case .smartFilter(let id): .smartFilter(id)
        case .tag(let tag): .tag(tag)
        case .header, .foldersPlaceholder: nil
        }
    }

    /// The group the row opens and closes, if it has children.
    var disclosure: SidebarDisclosure? {
        switch self {
        case .section(.system): .system
        case .folder(let url, _, _, true): .folder(url)
        default: nil
        }
    }

    /// The row a nested row belongs to.
    var parentSelection: LibrarySelection? {
        switch self {
        case .systemScope: .section(.system)
        case .folder(_, _, let parent?, _): .folder(parent)
        default: nil
        }
    }
}

/// The titled groups below the library's own destinations.
nonisolated enum SidebarGroup: Hashable, Sendable {
    case providers, folders, smartFilters, tags
}

/// A row that shows or hides the rows nested under it.
nonisolated enum SidebarDisclosure: Hashable, Sendable {
    case system
    case folder(URL)
}

nonisolated struct SidebarOutline: Sendable {
    /// The library's own destinations, in sidebar order.
    var sections: [LibrarySection] = []
    var providers: [LibrarySection] = []
    var systemExpanded = true
    var folderTrees: [FontFolderNode] = []
    var foldersExpanded = true
    var expandedFolders: Set<URL> = []
    /// Nil hides the group.
    var smartFilters: [SmartFilter.ID]?
    var smartFiltersExpanded = true
    /// Nil hides the group.
    var tags: [String]?
    var tagsExpanded = true

    var entries: [SidebarEntry] {
        var entries: [SidebarEntry] = []
        for section in sections {
            entries.append(.section(section))
            if section == .system, systemExpanded {
                entries += SystemFontScope.allCases.map(SidebarEntry.systemScope)
            }
        }
        if !providers.isEmpty {
            entries.append(.header(.providers))
            entries += providers.map(SidebarEntry.section)
        }
        entries.append(.header(.folders))
        if foldersExpanded {
            if folderTrees.isEmpty {
                entries.append(.foldersPlaceholder)
            } else {
                appendFolders(folderTrees, depth: 0, parent: nil, to: &entries)
            }
        }
        if let smartFilters {
            entries.append(.header(.smartFilters))
            if smartFiltersExpanded { entries += smartFilters.map(SidebarEntry.smartFilter) }
        }
        if let tags {
            entries.append(.header(.tags))
            if tagsExpanded { entries += tags.map(SidebarEntry.tag) }
        }
        return entries
    }

    private func appendFolders(_ nodes: [FontFolderNode], depth: Int, parent: URL?, to entries: inout [SidebarEntry]) {
        for node in nodes {
            let children = node.children ?? []
            entries.append(.folder(node.url, depth: depth, parent: parent, hasChildren: !children.isEmpty))
            if expandedFolders.contains(node.url) {
                appendFolders(children, depth: depth + 1, parent: node.url, to: &entries)
            }
        }
    }
}

// MARK: - Keyboard

nonisolated enum SidebarKey: Sendable {
    case up, down, left, right
}

nonisolated enum SidebarKeyAction: Equatable, Sendable {
    case select(LibrarySelection)
    case setExpanded(SidebarDisclosure, Bool)
}

nonisolated enum SidebarNavigation {
    /// What an arrow key does from the selected row, as in a Finder sidebar:
    /// up and down move between rows, right opens a group and then enters
    /// it, left closes it and then returns to its parent.
    static func action(
        for key: SidebarKey,
        from selection: LibrarySelection,
        in entries: [SidebarEntry],
        isExpanded: (SidebarDisclosure) -> Bool
    ) -> SidebarKeyAction? {
        let selectable = entries.filter { $0.selection != nil }
        guard let index = selectable.firstIndex(where: { $0.selection == selection }) else {
            return selectable.first?.selection.map(SidebarKeyAction.select)
        }
        let entry = selectable[index]
        switch key {
        case .up:
            return index > 0 ? selectable[index - 1].selection.map(SidebarKeyAction.select) : nil
        case .down:
            return index + 1 < selectable.count ? selectable[index + 1].selection.map(SidebarKeyAction.select) : nil
        case .right:
            guard let disclosure = entry.disclosure else { return nil }
            guard isExpanded(disclosure) else { return .setExpanded(disclosure, true) }
            guard index + 1 < selectable.count, selectable[index + 1].parentSelection == selection else { return nil }
            return selectable[index + 1].selection.map(SidebarKeyAction.select)
        case .left:
            if let disclosure = entry.disclosure, isExpanded(disclosure) { return .setExpanded(disclosure, false) }
            return entry.parentSelection.map(SidebarKeyAction.select)
        }
    }
}
