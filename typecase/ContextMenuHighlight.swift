import AppKit
import ObjectiveC

/// Hides AppKit's context-menu outline (the ring around a right-clicked row)
/// in the app's lists. The rows a menu acts on are already shown by the
/// selection, so the extra ring only adds a frame around them.
///
/// SwiftUI's list table is a private subclass of `NSTableView`, so the
/// override is added to that subclass only; other tables keep AppKit's
/// drawing.
@MainActor
enum ContextMenuHighlight {
    private static var patchedClasses: Set<ObjectIdentifier> = []
    nonisolated(unsafe) private static var hiddenKey: UInt8 = 0
    private static let drawSelector = NSSelectorFromString("drawContextMenuHighlightForRow:")

    static func hide(in table: NSTableView) {
        patch(type(of: table))
        objc_setAssociatedObject(table, &hiddenKey, true, .OBJC_ASSOCIATION_RETAIN_NONATOMIC)
    }

    private static func patch(_ tableClass: AnyClass) {
        let id = ObjectIdentifier(tableClass)
        guard !patchedClasses.contains(id),
              let inherited = class_getInstanceMethod(tableClass, drawSelector) else { return }
        patchedClasses.insert(id)
        typealias Draw = @convention(c) (NSTableView, Selector, Int) -> Void
        let original = unsafeBitCast(method_getImplementation(inherited), to: Draw.self)
        let drawSelector = drawSelector
        let block: @convention(block) (NSTableView, Int) -> Void = { table, row in
            if objc_getAssociatedObject(table, &hiddenKey) as? Bool == true { return }
            original(table, drawSelector, row)
        }
        let implementation = imp_implementationWithBlock(block)
        // Adds an override to this subclass alone; if the subclass already
        // overrides it, that override is replaced.
        if !class_addMethod(tableClass, drawSelector, implementation, method_getTypeEncoding(inherited)) {
            method_setImplementation(inherited, implementation)
        }
    }
}
