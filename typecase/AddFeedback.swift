import AppKit
import Observation
import SwiftUI

/// The sidebar rows that fonts can be added to, as the keys their rows
/// register under and the feedback flies to.
nonisolated enum SidebarAddTarget: Hashable, Sendable {
    case favorites
    case quickCollection
    case tag(String)
}

extension Notification.Name {
    /// Posted when an added font reaches its sidebar row; the object is the
    /// `SidebarAddTarget`. The row acknowledges it then, not when the data
    /// changed, so its pulse lands with the flight.
    static let sidebarAddArrived = Notification.Name("TypeCaseSidebarAddArrived")
}

/// How many times something has arrived in each sidebar row, so its label
/// can acknowledge each arrival. The labels read it themselves.
@MainActor
@Observable
final class SidebarArrivals {
    static let shared = SidebarArrivals()

    private var counts: [SidebarAddTarget: Int] = [:]
    @ObservationIgnored private var observer: (any NSObjectProtocol)?

    private init() {
        observer = NotificationCenter.default.addObserver(
            forName: .sidebarAddArrived,
            object: nil,
            queue: .main
        ) { [weak self] note in
            guard let target = note.object as? SidebarAddTarget else { return }
            MainActor.assumeIsolated { self?.counts[target, default: 0] += 1 }
        }
    }

    func count(for target: SidebarAddTarget) -> Int {
        counts[target] ?? 0
    }
}

/// Shows fonts being added to a sidebar row: a chip with the font's name
/// leaves the pointer, flies into the row, and a small panel opens from the
/// row listing what arrived. It is drawn in a transparent, click-through
/// window over the main window, so it can cross the sidebar and the list.
@MainActor
enum AddFeedback {
    struct Item: Identifiable, Hashable {
        let id: FontFamily.ID
        let name: String
        let postScriptName: String?
        let fileURL: URL?
    }

    private static var rows: [SidebarAddTarget: WeakRow] = [:]
    private static var sources: [FontFamily.ID: WeakRow] = [:]
    private static var sourceOfRow: [ObjectIdentifier: FontFamily.ID] = [:]
    private static var overlays: [ObjectIdentifier: Overlay] = [:]

    private struct WeakRow { weak var view: NSView? }

    /// Called by a sidebar row whenever it lays out, so the flight knows
    /// where the row is.
    static func register(_ row: NSView, for target: SidebarAddTarget) {
        rows[target] = WeakRow(view: row)
    }

    /// Registers a library selection ID for Quick Look and sidebar feedback.
    /// Rows are reused as the list scrolls, so each view names one ID at a time.
    static func registerSource(_ row: NSView, for familyID: FontFamily.ID) {
        let key = ObjectIdentifier(row)
        if let previous = sourceOfRow[key], previous != familyID, sources[previous]?.view === row {
            sources[previous] = nil
        }
        sourceOfRow[key] = familyID
        sources[familyID] = WeakRow(view: row)
    }

    /// The identified library row's visible content in the originating window.
    static func screenFrame(ofRowFor rowID: String, in window: NSWindow?) -> NSRect? {
        guard let window, let row = sources[rowID]?.view, row.window === window,
              sourceOfRow[ObjectIdentifier(row)] == rowID else { return nil }
        let visible = row.bounds.intersection(row.visibleRect)
        guard !visible.isEmpty else { return nil }
        return window.convertToScreen(row.convert(visible, to: nil))
    }

    /// Where the chip takes off: the middle of the first added font's row
    /// while it is on screen, otherwise the pointer.
    private static func takeoff(for families: [FontFamily]) -> NSPoint {
        for family in families {
            guard let row = sources[family.id]?.view, let window = row.window,
                  sourceOfRow[ObjectIdentifier(row)] == family.id else { continue }
            let visible = row.visibleRect
            guard visible.height > 0 else { continue }
            let frame = window.convertToScreen(row.convert(row.bounds, to: nil))
            // The middle of the row.
            return NSPoint(x: frame.midX, y: frame.midY)
        }
        return NSEvent.mouseLocation
    }

    /// Draws the dragged card into `target`'s row the moment it is dropped
    /// there: the card glides from its drop location into the row's icon,
    /// and the row acknowledges it as it lands.
    static func absorbDrop(into target: SidebarAddTarget, from screenCardRect: NSRect? = nil) {
        guard let drag = FontRowDragImage.lastDrag,
              let row = rows[target]?.view, let window = row.window, row.visibleRect.height > 0 else {
            NotificationCenter.default.post(name: .sidebarAddArrived, object: target)
            return
        }
        let pointer = NSEvent.mouseLocation
        var card: NSRect
        if let screenCardRect {
            card = screenCardRect
        } else {
            // Where AppKit drew the card: its top-left corner offset from the pointer.
            card = NSRect(
                x: pointer.x + drag.offset.x,
                y: pointer.y - drag.offset.y - drag.image.size.height,
                width: drag.image.size.width,
                height: drag.image.size.height
            )
        }
        // Over a drop target the system draws the drag image smaller and
        // fainter, about the pointer, than the frame it reports; the card
        // takes over at that size so it does not grow at the handoff.
        card = NSRect(
            x: pointer.x + (card.minX - pointer.x) * dropTargetScale,
            y: pointer.y + (card.minY - pointer.y) * dropTargetScale,
            width: card.width * dropTargetScale,
            height: card.height * dropTargetScale
        )
        let rowOnScreen = window.convertToScreen(row.convert(row.bounds, to: nil))
        overlay(for: window).absorb(image: drag.image, from: card, into: rowOnScreen, target: target)
    }

    /// How large the system draws a drag image over a drop target, measured
    /// from screen recordings.
    private static let dropTargetScale: CGFloat = 0.83
    /// How opaque it draws it there.
    static let dropTargetOpacity: Double = 0.85

    /// Puts the overlay window up while a font drag hovers over `window`'s
    /// sidebar, so a drop's card can appear in the very next frame.
    static func prepareForDrop(in window: NSWindow) {
        overlay(for: window).prepare()
    }

    /// Takes the overlay down again when the drag leaves without dropping.
    static func cancelDrop(in window: NSWindow) {
        overlays[ObjectIdentifier(window)]?.hideIfIdle()
    }

    /// Plays the feedback for families just added to `target`. Without a
    /// visible row for the target only the row's acknowledgement is sent.
    static func show(_ families: [FontFamily], addedTo target: SidebarAddTarget, title: String) {
        guard !families.isEmpty else { return }
        guard let row = rows[target]?.view, let window = row.window, row.visibleRect.height > 0 else {
            NotificationCenter.default.post(name: .sidebarAddArrived, object: target)
            return
        }
        let items = families.map {
            Item(id: $0.id, name: $0.name, postScriptName: $0.previewFace?.postScriptName, fileURL: $0.previewFace?.fileURL)
        }
        let rowOnScreen = window.convertToScreen(row.convert(row.bounds, to: nil))
        overlay(for: window).play(
            items: items,
            title: title,
            from: takeoff(for: families),
            to: rowOnScreen,
            target: target
        )
    }

    private static func overlay(for window: NSWindow) -> Overlay {
        let key = ObjectIdentifier(window)
        if let overlay = overlays[key], overlay.parent === window { return overlay }
        let overlay = Overlay(parent: window)
        overlays[key] = overlay
        overlay.closeObserver = NotificationCenter.default.addObserver(
            forName: NSWindow.willCloseNotification,
            object: window,
            queue: .main
        ) { [weak overlay] _ in
            MainActor.assumeIsolated {
                if let observer = overlay?.closeObserver {
                    NotificationCenter.default.removeObserver(observer)
                    overlay?.closeObserver = nil
                }
                if overlays[key] === overlay {
                    overlays.removeValue(forKey: key)
                }
            }
        }
        return overlay
    }

    // MARK: - Overlay window

    @MainActor
    private final class Overlay {
        weak var parent: NSWindow?
        var closeObserver: (any NSObjectProtocol)?
        let panel: NSPanel
        let model = AddFeedbackModel()

        init(parent: NSWindow) {
            self.parent = parent
            panel = NSPanel(
                contentRect: parent.frame,
                styleMask: [.borderless, .nonactivatingPanel],
                backing: .buffered,
                defer: true
            )
            panel.isOpaque = false
            panel.backgroundColor = .clear
            panel.hasShadow = false
            panel.ignoresMouseEvents = true
            panel.isReleasedWhenClosed = false
            panel.collectionBehavior = [.fullScreenAuxiliary, .transient]
            let host = NSHostingView(rootView: AddFeedbackView(model: model))
            host.sizingOptions = []
            panel.contentView = host
            model.onFinish = { [weak self] in self?.hide() }
        }

        func play(items: [Item], title: String, from start: NSPoint, to row: NSRect, target: SidebarAddTarget) {
            guard let parent else { return }
            show(over: parent)

            // SwiftUI in the panel measures from its top-left corner.
            let frame = panel.frame
            func local(_ point: NSPoint) -> CGPoint {
                CGPoint(x: point.x - frame.minX, y: frame.maxY - point.y)
            }
            let rowTopLeft = local(NSPoint(x: row.minX, y: row.maxY))
            let rowRect = CGRect(origin: rowTopLeft, size: row.size)
            model.event = AddFeedbackModel.Event(
                items: items,
                title: title,
                start: local(start),
                row: rowRect,
                target: target
            )
        }

        func absorb(image: NSImage, from card: NSRect, into row: NSRect, target: SidebarAddTarget) {
            guard let parent else { return }
            show(over: parent)
            model.absorb = AddFeedbackModel.Absorb(
                image: image,
                card: local(card),
                landing: local(NSRect(x: row.minX + 25, y: row.midY, width: 0, height: 0)).origin,
                target: target
            )
        }

        func prepare() {
            guard let parent else { return }
            show(over: parent)
        }

        func hideIfIdle() {
            if model.event == nil, model.absorb == nil { hide() }
        }

        private func show(over parent: NSWindow) {
            panel.setFrame(parent.frame, display: false)
            panel.appearance = parent.effectiveAppearance
            if panel.parent == nil {
                parent.addChildWindow(panel, ordered: .above)
            }
            panel.orderFront(nil)
        }

        /// A screen rectangle in the panel's SwiftUI space, measured from its
        /// top-left corner.
        private func local(_ rect: NSRect) -> CGRect {
            let frame = panel.frame
            return CGRect(x: rect.minX - frame.minX, y: frame.maxY - rect.maxY, width: rect.width, height: rect.height)
        }

        private func hide() {
            parent?.removeChildWindow(panel)
            panel.orderOut(nil)
        }
    }
}

@MainActor
@Observable
final class AddFeedbackModel {
    struct Event: Identifiable {
        let id = UUID()
        let items: [AddFeedback.Item]
        let title: String
        let start: CGPoint
        let row: CGRect
        let target: SidebarAddTarget
    }

    /// A dropped card being drawn into its row.
    struct Absorb: Identifiable {
        let id = UUID()
        let image: NSImage
        /// The card's frame where the drag left it.
        let card: CGRect
        /// The row's icon.
        let landing: CGPoint
        let target: SidebarAddTarget
    }

    var event: Event?
    var absorb: Absorb?
    @ObservationIgnored var onFinish: () -> Void = {}

    func finish(_ id: UUID) {
        guard event?.id == id else { return }
        event = nil
        if absorb == nil { onFinish() }
    }

    func finishAbsorb(_ id: UUID) {
        guard absorb?.id == id else { return }
        absorb = nil
        if event == nil { onFinish() }
    }
}

private struct AddFeedbackView: View {
    let model: AddFeedbackModel

    var body: some View {
        ZStack(alignment: .topLeading) {
            if let event = model.event {
                AddFeedbackEventView(event: event, finish: { model.finish(event.id) })
                    .id(event.id)
            }
            if let absorb = model.absorb {
                AbsorbView(absorb: absorb, finish: { model.finishAbsorb(absorb.id) })
                    .id(absorb.id)
            }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
    }
}

private struct AddFeedbackEventView: View {
    let event: AddFeedbackModel.Event
    let finish: () -> Void
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    @State private var chipShown = false
    @State private var chipArrived = false
    @State private var chipWidth: CGFloat = 0
    @State private var panelOpen = false

    private static let panelWidth: CGFloat = 250

    /// Where the chip's leading edge lands: the row's icon.
    private var landing: CGPoint {
        CGPoint(x: event.row.minX + 20, y: event.row.midY)
    }

    /// How far the swing round dips below the lower of the font's row and
    /// the sidebar row, the same wherever the two are.
    private static let dip: CGFloat = 100

    /// The chip hangs from its leading edge; it starts centred on the
    /// takeoff point.
    private var start: CGPoint {
        CGPoint(x: event.start.x - chipWidth / 2, y: event.start.y)
    }

    private var control1: CGPoint {
        CGPoint(x: start.x - 30, y: start.y + 70)
    }

    /// Below the sidebar row, as deep as it takes for the curve's lowest
    /// point to sit `dip` below the lower row. A fixed offset here would dip
    /// more or less depending on where the rows are.
    private var control2: CGPoint {
        let start = start, control1 = control1, landing = landing
        let bottom = max(start.y, landing.y) + Self.dip
        func lowest(_ y2: CGFloat) -> CGFloat {
            (0...64).reduce(-CGFloat.infinity) { deepest, step in
                let t = CGFloat(step) / 64, u = 1 - t
                let y = u * u * u * start.y + 3 * u * u * t * control1.y + 3 * u * t * t * y2 + t * t * t * landing.y
                return max(deepest, y)
            }
        }
        // The curve's lowest point moves down as the control point does.
        var low = landing.y, high = landing.y + 2000
        for _ in 0..<30 {
            let mid = (low + high) / 2
            if lowest(mid) < bottom { low = mid } else { high = mid }
        }
        return CGPoint(x: landing.x - 30, y: (low + high) / 2)
    }

    var body: some View {
        ZStack(alignment: .topLeading) {
            panel
                .frame(width: Self.panelWidth, alignment: .leading)
                .scaleEffect(panelOpen ? 1 : 0.4, anchor: .topLeading)
                .blur(radius: panelOpen ? 0 : 4)
                .opacity(panelOpen ? 1 : 0)
                .offset(x: event.row.minX + 10, y: event.row.maxY + 4)

            chip
                .opacity(chipShown ? 1 : 0)
                .onGeometryChange(for: CGFloat.self, of: \.size.width) { chipWidth = $0 }
                .modifier(ArcFlight(
                    time: chipArrived ? 1 : 0,
                    start: start,
                    // Drop a little below the row and toward the sidebar,
                    // swing round, then rise into the row from below.
                    control1: control1,
                    control2: control2,
                    end: landing
                ))
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
        .task { await run() }
    }

    private func run() async {
        if reduceMotion {
            NotificationCenter.default.post(name: .sidebarAddArrived, object: event.target)
            withAnimation(.easeOut(duration: 0.15)) { panelOpen = true }
        } else {
            // Wait for the chip's width so it can start centred.
            for _ in 0..<10 where chipWidth == 0 {
                try? await Task.sleep(for: .milliseconds(5))
            }
            chipShown = true
            // Time runs linearly; the flight eases it itself, because the
            // appearance and the tilt follow the clock, not the position.
            withAnimation(.linear(duration: ArcFlight.duration)) { chipArrived = true }
            // The panel begins to open just as the chip touches down, so the
            // two read as one movement.
            try? await Task.sleep(for: .milliseconds(368))
            NotificationCenter.default.post(name: .sidebarAddArrived, object: event.target)
            withAnimation(.spring(duration: 0.45, bounce: 0.2)) { panelOpen = true }
        }
        try? await Task.sleep(for: .seconds(2.2))
        withAnimation(.easeIn(duration: 0.2)) { panelOpen = false }
        try? await Task.sleep(for: .seconds(0.25))
        finish()
    }

    private var targetSymbol: String {
        switch event.target {
        case .favorites: "star.fill"
        case .quickCollection: "tray.and.arrow.down.fill"
        case .tag: "tag.fill"
        }
    }

    /// An opaque pill, so it stays legible over the rows it crosses.
    private var chip: some View {
        HStack(spacing: 7) {
            Image(systemName: targetSymbol)
                .font(.system(size: 11, weight: .semibold))
                .foregroundStyle(.secondary)
                .frame(width: 20, height: 20)
                .background(.quaternary, in: Circle())
            Text(event.items[0].name)
                .font(FontResolver.shared.previewFont(
                    postScriptName: event.items[0].postScriptName,
                    fileURL: event.items[0].fileURL,
                    size: 14
                ))
                .lineLimit(1)
            if event.items.count > 1 {
                Text(verbatim: "+\(event.items.count - 1)")
                    .font(.system(size: 11, weight: .semibold))
                    .monospacedDigit()
                    .foregroundStyle(.secondary)
            }
        }
        .padding(.leading, 6)
        .padding(.trailing, 12)
        .padding(.vertical, 5)
        .frame(maxWidth: 240)
        .fixedSize()
        .background(Color(nsColor: .windowBackgroundColor), in: Capsule())
        .overlay { Capsule().strokeBorder(.separator) }
        .shadow(color: .black.opacity(0.3), radius: 10, y: 4)
    }

    private var panel: some View {
        VStack(alignment: .leading, spacing: 6) {
            Text(event.title)
                .font(.system(size: 11, weight: .semibold))
                .foregroundStyle(.secondary)
            ForEach(event.items.prefix(3)) { item in
                Text(item.name)
                    .font(FontResolver.shared.previewFont(
                        postScriptName: item.postScriptName,
                        fileURL: item.fileURL,
                        size: 14
                    ))
                    .lineLimit(1)
                    .truncationMode(.tail)
            }
            if event.items.count > 3 {
                Text(String(localized: "and \(event.items.count - 3) more"))
                    .font(.system(size: 11))
                    .foregroundStyle(.secondary)
            }
        }
        .padding(12)
        .frame(width: Self.panelWidth, alignment: .leading)
        .glassEffect(.regular, in: RoundedRectangle(cornerRadius: 14, style: .continuous))
    }
}

/// The dropped card, taking over from the drag image exactly where it was
/// released and shrinking into the row's icon. It stays solid while it
/// travels and only fades in the last stretch, so the eye can follow it in.
private struct AbsorbView: View {
    let absorb: AddFeedbackModel.Absorb
    let finish: () -> Void
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @State private var drawnIn = false
    @State private var fadedOut = false

    static let duration = 0.3
    private static let fadeDelay = 0.18

    var body: some View {
        Image(nsImage: absorb.image)
            .resizable()
            .frame(width: absorb.card.width, height: absorb.card.height)
            .scaleEffect(drawnIn ? 0.08 : 1)
            .opacity(fadedOut ? 0 : AddFeedback.dropTargetOpacity)
            .position(drawnIn ? absorb.landing : CGPoint(x: absorb.card.midX, y: absorb.card.midY))
            .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
            .task {
                if reduceMotion {
                    NotificationCenter.default.post(name: .sidebarAddArrived, object: absorb.target)
                    finish()
                    return
                }
                // Starts gently from the release, then accelerates into the icon.
                withAnimation(.timingCurve(0.45, 0, 0.75, 0.6, duration: Self.duration)) { drawnIn = true }
                withAnimation(.easeIn(duration: Self.duration - Self.fadeDelay).delay(Self.fadeDelay)) { fadedOut = true }
                try? await Task.sleep(for: .seconds(Self.duration * 0.85))
                NotificationCenter.default.post(name: .sidebarAddArrived, object: absorb.target)
                try? await Task.sleep(for: .seconds(Self.duration * 0.15 + 0.02))
                finish()
            }
    }
}

extension SidebarAddTarget {
    /// The heading of the panel that opens from the row.
    @MainActor
    var addedTitle: String {
        switch self {
        case .favorites: String(localized: "Added to \(LibrarySection.favorites.title)")
        case .quickCollection: String(localized: "Added to \(LibrarySection.quickCollection.title)")
        case .tag(let tag): String(localized: "Added to \(tag)")
        }
    }
}

/// Flies the chip from the font's row into the sidebar row. Driven by
/// elapsed time from 0 to 1; the position follows an eased progress along a
/// cubic curve, while the chip's appearance and tilt follow the clock.
private struct ArcFlight: ViewModifier, Animatable {
    static let duration: Double = 0.4
    /// Leaves the row at once, slows through the turn, and speeds up again
    /// as it is pulled into the sidebar row.
    private static let easing = (x1: 0.12, y1: 0.5, x2: 0.78, y2: 0.32)
    private static let appearDuration: Double = 0.2

    var time: CGFloat
    let start: CGPoint
    let control1: CGPoint
    let control2: CGPoint
    let end: CGPoint

    var animatableData: CGFloat {
        get { time }
        set { time = newValue }
    }

    private static func smoothstep(_ edge0: CGFloat, _ edge1: CGFloat, _ x: CGFloat) -> CGFloat {
        let t = min(max((x - edge0) / (edge1 - edge0), 0), 1)
        return t * t * (3 - 2 * t)
    }

    /// The progress a CSS-style cubic Bézier timing curve gives at time `x`.
    private static func eased(_ x: CGFloat) -> CGFloat {
        let (x1, y1, x2, y2) = easing
        var low: CGFloat = 0, high: CGFloat = 1
        for _ in 0..<40 {
            let m = (low + high) / 2
            let xm = 3 * (1 - m) * (1 - m) * m * x1 + 3 * (1 - m) * m * m * x2 + m * m * m
            if xm < x { low = m } else { high = m }
        }
        let s = (low + high) / 2
        return 3 * (1 - s) * (1 - s) * s * y1 + 3 * (1 - s) * s * s * y2 + s * s * s
    }

    /// An ease-out that passes 1 by `amount` before settling; with no
    /// overshoot it is a cubic ease-out.
    private static func backOut(_ x: CGFloat, amount: CGFloat) -> CGFloat {
        let s = amount * 10, u = x - 1
        return 1 + u * u * ((s + 1) * u + s)
    }

    func body(content: Content) -> some View {
        let x = min(max(time, 0), 1)
        let t = Self.eased(x)
        let u = 1 - t
        let a = u * u * u, b = 3 * u * u * t, c = 3 * u * t * t, d = t * t * t
        let point = CGPoint(
            x: a * start.x + b * control1.x + c * control2.x + d * end.x,
            y: a * start.y + b * control1.y + c * control2.y + d * end.y
        )
        // Appears from nothing over the first 200 ms: grows, easing out
        // without overshoot, and fades in.
        let appear = min(x * Self.duration / Self.appearDuration, 1)
        let grow = Self.backOut(appear, amount: 0)
        // Full size for the first third of the way, then shrinking into the row.
        let flight = 1 - 0.55 * Self.smoothstep(0.33, 1, t)
        // Level at takeoff, a slight lean left, then over to lean right as it
        // comes in, like taking a turn.
        let tilt = -1 * Self.smoothstep(0, 0.3, x) + 7 * Self.smoothstep(0.55, 1, x)
        // Shrinking keeps the leading edge fixed; growing and tilting turn
        // about the middle of what is left.
        let centre = UnitPoint(x: flight / 2, y: 0.5)
        content
            .scaleEffect(flight, anchor: .leading)
            .scaleEffect(grow, anchor: centre)
            .rotationEffect(.degrees(tilt), anchor: centre)
            .opacity(min(appear * 1.6, 1) * (1 - Self.smoothstep(0.82, 1, t)))
            .frame(width: 0, height: 0, alignment: .leading)
            .position(point)
    }
}

/// Registers family, style, and mixed-font rows for Quick Look's zoom.
/// Family rows also supply the departure point for sidebar feedback.
struct AddFeedbackSource: NSViewRepresentable {
    let rowID: FontFamily.ID

    func makeNSView(context: Context) -> Probe {
        let probe = Probe()
        probe.rowID = rowID
        return probe
    }

    func updateNSView(_ probe: Probe, context: Context) {
        probe.rowID = rowID
        probe.register()
    }

    final class Probe: NSView {
        var rowID: FontFamily.ID?

        override func viewDidMoveToWindow() {
            super.viewDidMoveToWindow()
            register()
        }

        // The probe itself fills the row's content. The table row view is
        // not used: it reaches under the sidebar, so its edge is hidden.
        func register() {
            guard let rowID, window != nil else { return }
            AddFeedback.registerSource(self, for: rowID)
        }
    }
}
