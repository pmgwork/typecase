import AppKit
import CoreTransferable
import ObjectiveC
import SwiftUI
import UniformTypeIdentifiers

/// What follows the pointer while font rows are dragged: a small copy of the
/// row the drag started on, its name over its specimen in the list's colors.
/// More than one font stacks a second card behind it and shows the count.
struct FontDragPreview: View {
    let name: String
    let text: String
    let face: FontFace?
    let count: Int
    let backgroundColor: Color?
    let textColor: Color?

    private static let width: CGFloat = 220

    private var ink: Color { textColor ?? Color(nsColor: .labelColor) }
    private var paper: Color { backgroundColor ?? Color(nsColor: .controlBackgroundColor) }

    var body: some View {
        // AppKit draws the count badge next to the pointer itself.
        ZStack {
            if count > 1 {
                RoundedRectangle(cornerRadius: 8, style: .continuous)
                    .fill(paper)
                    .overlay {
                        RoundedRectangle(cornerRadius: 8, style: .continuous)
                            .strokeBorder(ink.opacity(0.12))
                    }
                    .rotationEffect(.degrees(3))
                    .offset(x: 5, y: 5)
            }
            card
        }
        .padding(10)
        .fixedSize()
    }

    private var card: some View {
        VStack(alignment: .leading, spacing: 2) {
            Text(name)
                .font(.system(size: 10))
                .foregroundStyle(ink.opacity(0.6))
                .lineLimit(1)
            FontPreviewText(
                text: text,
                postScriptName: face?.postScriptName,
                fileURL: face?.fileURL,
                size: 20,
                textColor: ink,
                fillsWidth: true
            )
        }
        .padding(.horizontal, 10)
        .padding(.vertical, 7)
        .frame(width: Self.width, alignment: .leading)
        .clipped()
        .background(paper, in: RoundedRectangle(cornerRadius: 8, style: .continuous))
        .overlay {
            RoundedRectangle(cornerRadius: 8, style: .continuous)
                .strokeBorder(ink.opacity(0.12))
        }
    }
}

/// Replaces the images AppKit gives a drag of library rows. Left alone, the
/// list shrinks every dragged row into a strip and flocks them away from the
/// pointer; instead the drag shows one card under the pointer.
///
/// The list keeps handling the drag itself: rows only report what they carry
/// as their items are made, and the images are swapped once the session has
/// begun.
@MainActor
enum FontRowDragImage {
    private struct Pending {
        let makeCard: (Int) -> FontDragPreview
        let time: CFTimeInterval
    }

    private static var pending: [Pending] = []
    private static var isInstalled = false
    private static var activeSessionID: ObjectIdentifier?

    /// Whether a font drag initiated from the library list is currently in flight.
    private(set) static var isDragging = false

    /// The card of the latest font drag, and where its top-left corner sits
    /// from the pointer (x right, y down), so a drop can carry it on.
    private(set) static var lastDrag: (image: NSImage, offset: CGPoint)?

    static func endSession(_ session: NSDraggingSession) {
        guard activeSessionID == ObjectIdentifier(session) else { return }
        activeSessionID = nil
        isDragging = false
    }

    /// Called as each dragged row's item is made, in row order.
    static func record(_ makeCard: @escaping (Int) -> FontDragPreview) {
        installIfNeeded()
        let now = CACurrentMediaTime()
        pending.removeAll { now - $0.time > 1 }
        pending.append(Pending(makeCard: makeCard, time: now))
    }

    private static func installIfNeeded() {
        guard !isInstalled else { return }
        isInstalled = true
        let selector = NSSelectorFromString("draggingSession:willBeginAtPoint:")
        guard let method = class_getInstanceMethod(NSTableView.self, selector) else { return }
        typealias Original = @convention(c) (NSTableView, Selector, NSDraggingSession, NSPoint) -> Void
        let original = unsafeBitCast(method_getImplementation(method), to: Original.self)
        let replacement: @convention(block) (NSTableView, NSDraggingSession, NSPoint) -> Void = { table, session, point in
            original(table, selector, session, point)
            MainActor.assumeIsolated { restyle(session, in: table, at: point) }
        }
        method_setImplementation(method, imp_implementationWithBlock(replacement))

        // A list the drag passes over redraws the dragged images as its own
        // rows, shrinking and shifting the card under the sidebar. Font drags
        // keep the card; every other drag is left to the list.
        let update = NSSelectorFromString("updateDraggingItemsForDrag:")
        for tableClass in [NSTableView.self, NSOutlineView.self] as [AnyClass] {
            guard let method = class_getInstanceMethod(tableClass, update) else { continue }
            typealias Update = @convention(c) (NSView, Selector, NSDraggingInfo?) -> Void
            let original = unsafeBitCast(method_getImplementation(method), to: Update.self)
            let replacement: @convention(block) (NSView, NSDraggingInfo?) -> Void = { view, info in
                if let types = info?.draggingPasteboard.types,
                   types.contains(NSPasteboard.PasteboardType(UTType.typeCaseFontFamily.identifier)) {
                    return
                }
                original(view, update, info)
            }
            let implementation = imp_implementationWithBlock(replacement)
            // NSOutlineView may inherit NSTableView's method; give it its own
            // entry so the two replacements do not wrap each other.
            if !class_addMethod(tableClass, update, implementation, method_getTypeEncoding(method)) {
                method_setImplementation(method, implementation)
            }
        }
    }

    private static func restyle(_ session: NSDraggingSession, in table: NSTableView, at screenPoint: NSPoint) {
        let now = CACurrentMediaTime()
        let rows = pending.filter { now - $0.time < 1 }
        pending = []
        guard !rows.isEmpty, let window = table.window else { return }

        let leader = rows[min(max(session.draggingLeaderIndex, 0), rows.count - 1)]
        let renderer = ImageRenderer(content: leader.makeCard(rows.count))
        renderer.scale = window.backingScaleFactor
        guard let image = renderer.nsImage else { return }

        // The card's top-left corner sits just above and left of the pointer,
        // so the pointer rests on the card's name.
        // The session's start point lags behind the pointer by the distance it
        // travelled before the drag began, so place the card from where the
        // pointer is now.
        _ = screenPoint
        let pointer = table.convert(window.convertPoint(fromScreen: NSEvent.mouseLocation), from: nil)
        let origin = NSPoint(x: pointer.x - 22, y: table.isFlipped ? pointer.y - 16 : pointer.y + 16 - image.size.height)
        lastDrag = (image, CGPoint(x: -22, y: -16))
        activeSessionID = ObjectIdentifier(session)
        isDragging = true
        session.draggingFormation = .none

        var index = 0
        session.enumerateDraggingItems(
            options: [],
            for: table,
            classes: [NSPasteboardItem.self],
            searchOptions: [:]
        ) { item, _, _ in
            if index == session.draggingLeaderIndex || (index == 0 && session.draggingLeaderIndex < 0) {
                item.setDraggingFrame(NSRect(origin: origin, size: image.size), contents: image)
            } else {
                item.imageComponentsProvider = { [] }
                item.draggingFrame = NSRect(origin: origin, size: NSSize(width: 1, height: 1))
            }
            index += 1
        }
    }
}
