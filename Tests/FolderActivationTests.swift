import Foundation

@main
struct FolderActivationTests {
    static func main() {
        func url(_ path: String) -> URL { URL(fileURLWithPath: path) }
        let root = URL(fileURLWithPath: "/Library/TestFonts", isDirectory: true)
        let child = URL(fileURLWithPath: "/Library/TestFonts/Collection", isDirectory: true)
        let files = [
            FontActivationState(url: child.appendingPathComponent("Regular.ttc"), names: ["Regular", "Bold"], enabled: true),
            FontActivationState(url: child.appendingPathComponent("Nested/Italic.otf"), names: ["Italic"], enabled: false),
            FontActivationState(url: root.appendingPathComponent("Sibling/Bold.otf"), names: ["Bold"], enabled: false),
            FontActivationState(url: url("/Library/TestFontsOther/Outside.otf"), names: ["Outside"], enabled: true)
        ]
        let index = FontCatalog.folderActivationIndex(files + [files[0]], roots: [root, child])
        precondition(index[root]?.count == 3, "Nested roots and collection faces must not double count files")
        precondition(index[child]?.count == 2, "Sibling styles and prefix-sharing folders must stay outside the target")
        precondition(index[child]?.filter(\.enabled).count == 1, "Mixed activation must retain per-file state")
        precondition(index[URL(fileURLWithPath: "/Library/TestFonts/Collection/Nested", isDirectory: true)] == [files[1]])
        precondition(index[url("/Library")] == nil, "Never expose a parent outside the added roots")
        precondition(FontCatalog.folderActivationIndex(files, roots: []).isEmpty)

        // A temporary activation only reaches inactive files; a lasting one
        // also takes over temporary files, and deactivation reaches both.
        let inactive = FontActivationState(url: url("/f/Off.otf"), names: ["Off"], enabled: false)
        let lasting = FontActivationState(url: url("/f/On.otf"), names: ["On"], enabled: true)
        let temporary = FontActivationState(url: url("/f/Temp.otf"), names: ["Temp"], enabled: true, temporary: true)
        let states = [inactive, lasting, temporary]
        let untilQuit = FontCatalog.changes(states, enabled: true, temporarily: true)
        precondition(untilQuit.map(\.url) == [inactive.url] && untilQuit.allSatisfy { $0.enabled && $0.temporary })
        let forGood = FontCatalog.changes(states, enabled: true, temporarily: false)
        precondition(forGood.map(\.url) == [inactive.url, temporary.url] && forGood.allSatisfy { $0.enabled && !$0.temporary })
        let off = FontCatalog.changes(states, enabled: false, temporarily: false)
        precondition(off.map(\.url) == [lasting.url, temporary.url] && off.allSatisfy { !$0.enabled && !$0.temporary })
        print("PASS: folder activation scope, descendants, mixed states, overlapping roots, collections, deduplication and temporary activation")
    }
}
