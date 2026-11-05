import AppKit
import ObjectiveC

/// Recolors AppKit's context-menu outline (the ring around a right-clicked
/// row) for tables that ask for it. On a custom specimen canvas the system's
/// accent-colored ring clashes with the palette, so it takes the specimen
/// text color instead, as the search field's focus ring does.
///
/// SwiftUI's list table is a private subclass of `NSTableView`, so the
/// override is added to that subclass only; other tables keep AppKit's
/// drawing, and so does a table with no color set (the system palette).
@MainActor
enum ContextMenuHighlight {
    private static var patchedClasses: Set<ObjectIdentifier> = []
    nonisolated(unsafe) private static var colorKey: UInt8 = 0
    private static let drawSelector = NSSelectorFromString("drawContextMenuHighlightForRow:")
    private static let pathSelector = NSSelectorFromString("_regularContextMenuHighlightPathForRow:")

    /// `nil` restores the system's ring.
    static func setColor(_ color: NSColor?, in table: NSTableView) {
        patch(type(of: table))
        objc_setAssociatedObject(table, &colorKey, color, .OBJC_ASSOCIATION_RETAIN_NONATOMIC)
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
            guard let color = objc_getAssociatedObject(table, &colorKey) as? NSColor else {
                return original(table, drawSelector, row)
            }
            MainActor.assumeIsolated { drawRing(in: table, row: row, color: color) }
        }
        let implementation = imp_implementationWithBlock(block)
        // Adds an override to this subclass alone; if the subclass already
        // overrides it, that override is replaced.
        if !class_addMethod(tableClass, drawSelector, implementation, method_getTypeEncoding(inherited)) {
            method_setImplementation(inherited, implementation)
        }
    }

    /// The system's ring shape when AppKit offers it, else a rounded rect
    /// just inside the row.
    private static func drawRing(in table: NSTableView, row: Int, color: NSColor) {
        guard row >= 0, row < table.numberOfRows else { return }
        let path: NSBezierPath
        if let method = class_getInstanceMethod(type(of: table), pathSelector) {
            typealias Path = @convention(c) (NSTableView, Selector, Int) -> NSBezierPath?
            let systemPath = unsafeBitCast(method_getImplementation(method), to: Path.self)
            path = systemPath(table, pathSelector, row)
                ?? NSBezierPath(roundedRect: table.rect(ofRow: row).insetBy(dx: 2, dy: 1), xRadius: 8, yRadius: 8)
        } else {
            path = NSBezierPath(roundedRect: table.rect(ofRow: row).insetBy(dx: 2, dy: 1), xRadius: 8, yRadius: 8)
        }
        path.lineWidth = 2
        color.setStroke()
        path.stroke()
    }
}
