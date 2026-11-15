import Foundation

/// Run with `Tests/run-performance-tests.sh Tests/SidebarOutlineTests.swift`.
@main
struct SidebarOutlineTests {
    static func main() {
        let root = URL(fileURLWithPath: "/Fonts")
        let child = root.appendingPathComponent("Display")
        let tree = [FontFolderNode(url: root, children: [FontFolderNode(url: child, children: nil)])]
        var outline = SidebarOutline(
            sections: [.all, .system],
            systemExpanded: false,
            folderTrees: tree,
            tags: ["Serif"]
        )

        // Collapsed groups hide their rows; headers are never selectable.
        precondition(outline.entries.compactMap(\.selection) == [
            .section(.all), .section(.system), .folder(root), .tag("Serif"),
        ])

        func action(_ key: SidebarKey, from selection: LibrarySelection) -> SidebarKeyAction? {
            SidebarNavigation.action(for: key, from: selection, in: outline.entries) { disclosure in
                switch disclosure {
                case .system: outline.systemExpanded
                case .folder(let url): outline.expandedFolders.contains(url)
                }
            }
        }

        // Down skips the Folders header; right first opens a group, then enters it.
        precondition(action(.down, from: .section(.system)) == .select(.folder(root)))
        precondition(action(.right, from: .folder(root)) == .setExpanded(.folder(root), true))
        outline.expandedFolders = [root]
        precondition(action(.right, from: .folder(root)) == .select(.folder(child)))

        // Left from a nested row returns to its parent, then closes the parent.
        precondition(action(.left, from: .folder(child)) == .select(.folder(root)))
        precondition(action(.left, from: .folder(root)) == .setExpanded(.folder(root), false))

        outline.systemExpanded = true
        precondition(action(.left, from: .systemScope(.user)) == .select(.section(.system)))

        // A selection without a row, such as a hidden one, starts from the top.
        precondition(action(.down, from: .tag("Gone")) == .select(.section(.all)))
        print("SidebarOutlineTests passed")
    }
}
