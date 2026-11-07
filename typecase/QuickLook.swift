import AppKit
import SwiftUI

/// Quick Look for the font list, as in Finder: Space opens a floating panel
/// with the selected font's specimen page, and Space or Escape closes it. The
/// page follows the list's selection, so the arrow keys move through the fonts
/// while it stays open. The panel never takes the keyboard from the list.
@MainActor
final class QuickLookController {
    static let cornerRadius: CGFloat = 16
    private static let size = NSSize(width: 820, height: 640)

    private var panel: QuickLookPanel?
    /// Hides the bar's buttons while the card travels, then pops them in.
    private let chrome = QuickLookChrome()
    /// The library window whose selected row the panel grows from and
    /// returns to.
    private weak var library: NSWindow?
    /// The panel's frame before it filled the screen.
    private var restoredFrame: NSRect?
    /// The zoom on screen now. Opening and closing again before it lands
    /// replaces it, starting the new zoom from where the card is.
    private var activePeek: ActivePeek?

    private struct ActivePeek {
        let window: NSWindow
        let state: PeekState
        /// The panel's frame the card travels to or from, on screen.
        let frame: NSRect
        /// The zoom window's frame, on screen.
        let bounds: NSRect
    }

    var isVisible: Bool { panel != nil }

    func toggle(catalog: FontCatalog, viewState: LibraryViewState, settings: AppSettings) {
        if isVisible {
            close()
        } else {
            show(catalog: catalog, viewState: viewState, settings: settings)
        }
    }

    func show(catalog: FontCatalog, viewState: LibraryViewState, settings: AppSettings) {
        if let panel {
            panel.orderFront(nil)
            return
        }
        let library = NSApp.keyWindow
        self.library = library
        let panel = QuickLookPanel(
            contentRect: NSRect(origin: .zero, size: Self.size),
            styleMask: [.borderless, .resizable, .nonactivatingPanel],
            backing: .buffered,
            defer: false
        )
        // A borderless panel draws no frame, so the content clips itself to
        // the rounded shape and the shadow follows it.
        let hosting = NSHostingView(rootView: QuickLookView(catalog: catalog, viewState: viewState, controller: self,
                                                            previewSize: settings.previewSize)
            .environment(settings)
            .environment(chrome))
        hosting.wantsLayer = true
        hosting.layer?.cornerRadius = Self.cornerRadius
        hosting.layer?.cornerCurve = .continuous
        hosting.layer?.masksToBounds = true
        panel.contentView = hosting
        panel.minSize = NSSize(width: 420, height: 320)
        if let frame = library?.frame {
            panel.setFrameOrigin(NSPoint(x: frame.midX - Self.size.width / 2, y: frame.midY - Self.size.height / 2))
        } else {
            panel.center()
        }
        self.panel = panel
        restoredFrame = nil

        // Laid out on screen but transparent, so the zoom has a picture of
        // the page to grow from.
        panel.alphaValue = 0
        chrome.controlsShown = false
        panel.orderFront(nil)
        let target = panel.frame
        let source = Self.cardSource(in: library, for: target)
        if reverse(to: target, source: source, appearing: true, completion: { [chrome] in
            panel.alphaValue = 1
            chrome.controlsShown = true
        }) {
            return
        }
        guard let image = snapshot(of: panel) else {
            panel.alphaValue = 1
            chrome.controlsShown = true
            return
        }
        peek(image, frame: target, source: source, appearing: true) { [chrome] in
            panel.alphaValue = 1
            chrome.controlsShown = true
        }
    }

    func close() {
        guard let panel else { return }
        self.panel = nil
        let frame = panel.frame
        // The selection may have moved while the panel was open; it returns
        // to the row selected now.
        let source = Self.cardSource(in: library, for: frame)
        if reverse(to: frame, source: source, appearing: false, completion: {}) {
            panel.orderOut(nil)
            return
        }
        let image = snapshot(of: panel)
        panel.orderOut(nil)
        if let image {
            peek(image, frame: frame, source: source, appearing: false) {}
        }
    }

    // MARK: - Zoom

    private static func scaled(_ rect: NSRect, by scale: CGFloat) -> NSRect {
        rect.insetBy(dx: rect.width * (1 - scale) / 2, dy: rect.height * (1 - scale) / 2)
    }

    /// The panel's content as an image, so the zoom can scale it without the
    /// page's text reflowing at every intermediate size.
    private func snapshot(of panel: NSPanel) -> NSImage? {
        guard let view = panel.contentView else { return nil }
        view.layoutSubtreeIfNeeded()
        guard let bitmap = view.bitmapImageRepForCachingDisplay(in: view.bounds) else { return nil }
        view.cacheDisplay(in: view.bounds, to: bitmap)
        let image = NSImage(size: view.bounds.size)
        image.addRepresentation(bitmap)
        return image
    }

    /// Where the card starts and ends: the panel's shape, as tall as the
    /// selected row and centred on it. A card as wide as the row would only
    /// stretch vertically; this one grows both ways, as a peek from a link.
    private static func cardSource(in window: NSWindow?, for frame: NSRect) -> NSRect {
        guard let row = selectedRowFrame(in: window) else { return scaled(frame, by: 0.3) }
        let height = min(row.height * PeekTuning.current.sourceScale, frame.height)
        let width = min(height * frame.width / frame.height, frame.width)
        return NSRect(x: row.midX - width / 2, y: row.midY - height / 2, width: width, height: height)
    }

    /// The first selected row of the library's font list, on screen, or
    /// `nil` when it is scrolled out of view.
    private static func selectedRowFrame(in window: NSWindow?) -> NSRect? {
        guard let window, let content = window.contentView else { return nil }
        var tables: [NSTableView] = []
        var pending: [NSView] = [content]
        while let view = pending.popLast() {
            if let table = view as? NSTableView, table.selectedRow >= 0 { tables.append(table) }
            pending.append(contentsOf: view.subviews)
        }
        // The list has the keyboard while Quick Look is open; the sidebar's
        // table is narrower if neither does.
        let table = tables.first { window.firstResponder === $0 }
            ?? tables.max { $0.visibleRect.width < $1.visibleRect.width }
        guard let table, let row = table.selectedRowIndexes.first else { return nil }
        let rect = table.rect(ofRow: row).intersection(table.visibleRect)
        guard !rect.isEmpty else { return nil }
        return window.convertToScreen(table.convert(rect, to: nil))
    }

    /// Pops a picture of the panel out of the selected row, or back into
    /// it, in a window of its own, then hands over to the real panel.
    private func peek(_ image: NSImage, frame: NSRect, source: NSRect, appearing: Bool,
                      completion: @escaping () -> Void) {
        let reduceMotion = NSWorkspace.shared.accessibilityDisplayShouldReduceMotion
        // Room around the panel for its drawn shadow and the spring's overshoot.
        let margin = PeekView.margin
        let bounds = frame.insetBy(dx: -margin, dy: -margin).union(source).insetBy(dx: -4, dy: -4)
        let window = NSPanel(contentRect: bounds, styleMask: [.borderless, .nonactivatingPanel],
                             backing: .buffered, defer: false)
        window.isOpaque = false
        window.backgroundColor = .clear
        window.hasShadow = false
        window.level = .floating
        window.ignoresMouseEvents = true
        window.animationBehavior = .none
        // SwiftUI measures from the top-left; AppKit from the bottom-left.
        func local(_ rect: NSRect) -> CGRect {
            CGRect(x: rect.minX - bounds.minX, y: bounds.maxY - rect.maxY, width: rect.width, height: rect.height)
        }
        let motion = PeekMotion(target: local(frame), source: local(source), appearing: appearing)
        let card = PeekView.card(image, scale: NSScreen.main?.backingScaleFactor ?? 2)

        let previous = activePeek
        let state = PeekState(motion: motion)
        let peek = ActivePeek(window: window, state: state, frame: frame, bounds: bounds)
        state.completion = handOver(peek, then: completion)
        activePeek = peek
        window.contentView = NSHostingView(rootView: PeekView(image: card, state: state, reduceMotion: reduceMotion))
        window.orderFront(nil)
        // Taken down only once the new card is up, so no frame shows neither.
        previous?.window.orderOut(nil)
        previous?.window.contentView = nil
    }

    /// Turns the zoom in flight around, in its own window with its own
    /// picture, so nothing has to be drawn or built while the card moves.
    /// Each row starts back from where it is now. Returns whether there was
    /// a zoom to turn around.
    private func reverse(to frame: NSRect, source: NSRect, appearing: Bool,
                         completion: @escaping () -> Void) -> Bool {
        guard let active = activePeek, !active.state.finished,
              active.state.motion.appearing != appearing,
              active.frame == frame, active.bounds.contains(source),
              let start = active.state.start else { return false }
        let elapsed = Date.now.timeIntervalSince(start)
        guard elapsed < active.state.motion.duration else { return false }
        let bounds = active.bounds
        func local(_ rect: NSRect) -> CGRect {
            CGRect(x: rect.minX - bounds.minX, y: bounds.maxY - rect.maxY, width: rect.width, height: rect.height)
        }
        active.state.restart(
            motion: PeekMotion(target: local(frame), source: local(source), appearing: appearing),
            from: PeekInterruption(motion: active.state.motion, from: active.state.from, time: elapsed),
            completion: handOver(active, then: completion)
        )
        return true
    }

    /// What a zoom does when it lands: hands over to the real panel (or to
    /// nothing, when closing) and takes its picture down.
    private func handOver(_ peek: ActivePeek, then completion: @escaping () -> Void) -> () -> Void {
        { [weak self, weak window = peek.window] in
            if self?.activePeek?.state === peek.state { self?.activePeek = nil }
            completion()
            // The real panel draws on the next frame; leaving the picture up
            // until then keeps the handover from flashing. The window is
            // emptied too, so its pictures do not stay in memory.
            DispatchQueue.main.async {
                window?.orderOut(nil)
                window?.contentView = nil
            }
        }
    }

    /// Fills the screen's visible area, or returns to the earlier frame.
    func toggleFillScreen() {
        guard let panel, let screen = panel.screen?.visibleFrame else { return }
        let target: NSRect
        if let restoredFrame {
            target = restoredFrame
            self.restoredFrame = nil
        } else {
            restoredFrame = panel.frame
            target = screen
        }
        NSAnimationContext.runAnimationGroup { context in
            context.duration = 0.25
            panel.animator().setFrame(target, display: true)
        }
    }

    var fillsScreen: Bool { restoredFrame != nil }

    /// Gives the keyboard back to the library once the bar's field is done,
    /// so Space and the arrow keys reach the list again.
    func returnKeyboard() {
        library?.makeKey()
    }
}

/// The peek's spring.
nonisolated struct PeekTuning: Sendable {
    /// Seconds the spring takes to cover most of the way, closing and
    /// opening. Slower than iOS's app open (0.24): quicker, the bend is over
    /// before it can be seen. Opening takes a little longer, so the card is
    /// seen growing out of the row rather than popping up.
    var response = 0.3
    var openResponse = 0.36
    /// Below 1, the card overshoots and settles, like Arc's peek; 0.74
    /// overshoots by about 3%, a light bounce. Opening barely overshoots
    /// (0.86, about 0.5%), so the card stops cleanly instead of drifting
    /// into place.
    var damping = 0.74
    var openDamping = 0.86
    /// How much slower the row beside the source is than the base response,
    /// and the far row faster (`spread` in Peek.metal): 0.6 spreads them
    /// from 0.4× to 1.6×. Opening spreads them less, so the far edge does
    /// not arrive at once while the near one trails behind.
    var spread = 0.6
    var openSpread = 0.3
    /// 0 grows the card evenly; 1 bends it like a genie toward the row.
    var genie = 1.0
    /// The bend left for a row at the panel's far edge, relative to a linear
    /// one. Rows near the middle bend about as before; the bend eases off
    /// toward the edges, where a full bend stretches the card too far.
    var edgeBend = 0.4
    /// The card's height at the row, relative to the row's height. The
    /// card keeps the panel's proportions at the row.
    var sourceScale = 1.0

    static let current = PeekTuning()
}

/// A zoom cut short by the one that turned it around: where its rows were
/// when it stopped. It may itself have turned an earlier one around.
final class PeekInterruption {
    let motion: PeekMotion
    let from: PeekInterruption?
    let time: Double

    init(motion: PeekMotion, from: PeekInterruption?, time: Double) {
        self.motion = motion
        self.from = from
        self.time = time
    }
}

/// One zoom window's motion, which the controller can turn around in place.
@MainActor
@Observable
final class PeekState {
    private(set) var motion: PeekMotion
    private(set) var from: PeekInterruption?
    /// When the motion began; `nil` until the first frame is up.
    var start: Date?
    var finished = false
    @ObservationIgnored var completion: () -> Void = {}

    init(motion: PeekMotion) {
        self.motion = motion
    }

    /// Starts a new motion now, from where the rows of the old one are.
    func restart(motion: PeekMotion, from: PeekInterruption, completion: @escaping () -> Void) {
        self.motion = motion
        self.from = from
        self.completion = completion
        start = .now
        finished = false
    }

    /// Runs the landing once; a motion that was turned around never lands.
    func complete() {
        let completion = self.completion
        self.completion = {}
        completion()
    }
}

/// One zoom's springs, in its window's coordinates.
struct PeekMotion {
    let target: CGRect
    let source: CGRect
    let appearing: Bool
    let response: Double
    let damping: Double
    let spread: Double
    /// The bend as the shader takes it: mirrored when closing.
    let signedBend: Double
    /// The response of the slowest row, the one beside the source.
    let slowestResponse: Double
    /// When the slowest row is within 0.1% of rest.
    let duration: Double

    init(target: CGRect, source: CGRect, appearing: Bool, tuning: PeekTuning = .current) {
        self.target = target
        self.source = source
        self.appearing = appearing
        response = appearing ? tuning.openResponse : tuning.response
        damping = appearing ? tuning.openDamping : tuning.damping
        spread = appearing ? tuning.openSpread : tuning.spread
        // How far the row sits from the panel's vertical middle, toward the
        // bottom when positive. A row in the middle grows evenly.
        let offset = min(1, max(-1, (source.midY - target.midY) / (target.height / 2)))
        // m(1 - (1 - edgeBend)m): about linear near the middle, edgeBend at the edge.
        let magnitude = abs(offset) * (1 - (1 - tuning.edgeBend) * abs(offset))
        let eased = (offset < 0 ? -magnitude : magnitude) * tuning.genie
        let bend = eased >= 0 ? eased : 0.75 * eased
        signedBend = appearing ? bend : -bend
        slowestResponse = response * (1 + spread * abs(bend))
        let w = 2 * Double.pi / slowestResponse
        // Critically damped: about 1.47 responses. Underdamped: the
        // envelope's decay, e^(-ζωt) = 0.001.
        duration = damping >= 1 ? slowestResponse * 1.47 : 6.9 / (damping * w)
    }
}

/// Whether the bar's buttons are showing: hidden in the picture that
/// travels, then popped in one after another once the panel has landed.
@MainActor
@Observable
final class QuickLookChrome {
    var controlsShown = true
}

/// A picture of the panel travelling between the selected row and the
/// panel's frame (`peekWarp`, Peek.metal), as DiaTweaks' Peek does: the card
/// starts as the row itself, each row of it rides a critically damped
/// spring, and the rows nearest the source arrive last.
private struct PeekView: View {
    let image: NSImage
    let state: PeekState
    let reduceMotion: Bool

    /// Room past the panel's edges for its shadow.
    static let margin: CGFloat = 56

    private var motion: PeekMotion { state.motion }
    private var from: PeekInterruption? { state.from }
    private var target: CGRect { motion.target }
    private var source: CGRect { motion.source }
    private var appearing: Bool { motion.appearing }
    private var duration: Double { motion.duration }

    var body: some View {
        TimelineView(.animation(paused: state.finished)) { context in
            let t = state.start.map { context.date.timeIntervalSince($0) } ?? 0
            let time = reduceMotion ? duration : min(t, duration)
            let table = rowTable(at: time)
            picture
                .distortionEffect(
                    ShaderLibrary.peekWarp(
                        .float4(paddedTarget.minX, paddedTarget.minY, paddedTarget.width, paddedTarget.height),
                        .float4(paddedSource.minX, paddedSource.minY, paddedSource.width, paddedSource.height),
                        .float(table.top),
                        .floatArray(table.values)
                    ),
                    maxSampleOffset: CGSize(width: max(paddedTarget.maxX, source.maxX),
                                            height: max(paddedTarget.maxY, source.maxY))
                )
                .opacity(opacity(at: time))
                .onChange(of: t >= duration) { _, done in
                    guard done, !state.finished else { return }
                    state.finished = true
                    state.complete()
                }
        }
        .task {
            if reduceMotion {
                state.finished = true
                state.complete()
                return
            }
            // The first frame builds the window and compiles the shader;
            // starting the clock after it keeps that time from eating the
            // start of the motion.
            try? await Task.sleep(for: .milliseconds(34))
            if state.start == nil { state.start = .now }
        }
    }

    /// `image` is the card already rounded and shadowed (`PeekView.card`),
    /// as large as the padded target, so no frame has to blur a shadow.
    private var picture: some View {
        ZStack(alignment: .topLeading) {
            Color.clear
            Image(nsImage: image)
                .resizable()
                .frame(width: paddedTarget.width, height: paddedTarget.height)
                .offset(x: paddedTarget.minX, y: paddedTarget.minY)
        }
    }

    /// The panel's picture with its rounded corners and a shadow, drawn once
    /// before the zoom. Drawn into the picture, the shadow travels and
    /// shrinks with the card. The margin around it is the shadow's room. The
    /// shadow and rim match the ones macOS gives the panel itself (measured
    /// on screen), so they do not change when the panel takes over.
    static func card(_ image: NSImage, scale: CGFloat) -> NSImage {
        let size = image.size
        let content = Image(nsImage: image)
            .resizable()
            .frame(width: size.width, height: size.height)
            .clipShape(.rect(cornerRadius: QuickLookController.cornerRadius, style: .continuous))
            // The rim macOS draws on the panel's edge, measured on screen: a
            // faint light line just inside it and a thin dark one just outside.
            .overlay {
                RoundedRectangle(cornerRadius: QuickLookController.cornerRadius, style: .continuous)
                    .inset(by: 0.5)
                    .strokeBorder(.white.opacity(0.35), lineWidth: 0.5)
            }
            .overlay {
                RoundedRectangle(cornerRadius: QuickLookController.cornerRadius + 0.75, style: .continuous)
                    .inset(by: -0.75)
                    .strokeBorder(.black.opacity(0.25), lineWidth: 1)
            }
            .shadow(color: .black.opacity(0.23), radius: 8, y: 3)
            .frame(width: size.width + 2 * margin, height: size.height + 2 * margin)
        let renderer = ImageRenderer(content: content)
        renderer.scale = scale
        return renderer.nsImage ?? image
    }

    // MARK: - Springs

    /// How far a spring with this response and damping ratio has left to go,
    /// starting at rest. Below 1 it overshoots a little before settling.
    private static func remaining(_ t: Double, response: Double, damping: Double) -> Double {
        if t <= 0 { return 1 }
        let w = 2 * Double.pi / response
        if damping >= 1 { return (1 + w * t) * exp(-w * t) }
        let wd = w * (1 - damping * damping).squareRoot()
        return exp(-damping * w * t) * (cos(wd * t) + damping * w / wd * sin(wd * t))
    }

    /// A row's spring response. `bend` is signed: positive when the source
    /// sits toward the bottom of the card, negative toward the top. `spread`
    /// is how much slower the row beside the source is than the base
    /// response, and the far row faster: 0.6 spreads them from 0.4× to 1.6×.
    private static func rowResponse(_ v: Double, of motion: PeekMotion) -> Double {
        let bend = motion.signedBend
        let n = bend < 0 ? 1 - (1 - v).squareRoot() : v.squareRoot()
        return motion.response * (1 - motion.spread * bend + 2 * motion.spread * bend * n)
    }

    /// 1 while a row is at the source, 0 once it reaches the card's frame. A
    /// zoom that interrupted another starts each row where the other had it,
    /// however many times it was turned around before.
    private func away(_ v: Double, at time: Double) -> Double {
        Self.away(v, at: time, motion: motion, from: from)
    }

    private static func away(_ v: Double, at time: Double, motion: PeekMotion, from: PeekInterruption?) -> Double {
        let r = remaining(time, response: rowResponse(v, of: motion), damping: motion.damping)
        let end: Double = motion.appearing ? 0 : 1
        let begin = from.map { away(v, at: $0.time, motion: $0.motion, from: $0.from) } ?? 1 - end
        return end + (begin - end) * r
    }

    /// Which card row each screen row shows, and how far along it is: the
    /// springs solved once per frame for the shader to look up.
    private func rowTable(at time: Double) -> (top: Float, values: [Float]) {
        let samples = 256
        let target = paddedTarget, source = paddedSource
        var ys = [Double](repeating: 0, count: samples + 1)
        var aways = [Double](repeating: 0, count: samples + 1)
        for i in 0...samples {
            let v = Double(i) / Double(samples)
            let a = away(v, at: time)
            aways[i] = a
            ys[i] = (target.minY + v * target.height) * (1 - a) + (source.minY + v * source.height) * a
        }
        let top = ys[0].rounded(.down)
        let bottom = ys[samples].rounded(.up)
        guard bottom > top else { return (Float(top), []) }
        var values: [Float] = []
        values.reserveCapacity(2 * Int(bottom - top + 1))
        var j = 0
        var y = top
        while y <= bottom {
            if y < ys[0] || y > ys[samples] {
                values.append(-1); values.append(0)
            } else {
                while j < samples - 1 && ys[j + 1] < y { j += 1 }
                let span = ys[j + 1] - ys[j]
                let k = span > 0 ? min(max((y - ys[j]) / span, 0), 1) : 0
                values.append(Float((Double(j) + k) / Double(samples)))
                values.append(Float(aways[j] + (aways[j + 1] - aways[j]) * k))
            }
            y += 1
        }
        return (Float(top), values)
    }

    /// Opening shows the card at once, as the row lifting out. Closing fades
    /// it over the last part of the way, once every row is 60% home.
    private func opacity(at time: Double) -> Double {
        guard !appearing else { return 1 }
        // The slowest row decides: the fade waits until it too is 60% home.
        let w = 2 * Double.pi / motion.slowestResponse
        let slowest = 1 - (1 + w * time) * exp(-w * time)
        let left = min(1, max(0, (1 - slowest) / 0.4))
        return left * left * (3 - 2 * left)
    }

    /// The panel and the row, each with room for the shadow, scaled so the
    /// shadow shrinks into the row with the card.
    private var paddedTarget: CGRect {
        target.insetBy(dx: -Self.margin, dy: -Self.margin)
    }

    private var paddedSource: CGRect {
        source.insetBy(dx: -Self.margin * source.width / target.width,
                       dy: -Self.margin * source.height / target.height)
    }
}

/// A floating, borderless panel above the library. It becomes key only for
/// typing in its bar, so Space and the arrow keys keep reaching the font list.
private final class QuickLookPanel: NSPanel {
    override init(
        contentRect: NSRect,
        styleMask style: NSWindow.StyleMask,
        backing backingStoreType: NSWindow.BackingStoreType,
        defer flag: Bool
    ) {
        super.init(contentRect: contentRect, styleMask: style, backing: backingStoreType, defer: flag)
        isFloatingPanel = true
        hidesOnDeactivate = true
        isReleasedWhenClosed = false
        isOpaque = false
        backgroundColor = .clear
        hasShadow = true
        isMovableByWindowBackground = true
        becomesKeyOnlyIfNeeded = true
        // The controller zooms the panel in and out itself.
        animationBehavior = .none
    }

    /// Only the bar's text fields take the keyboard (`becomesKeyOnlyIfNeeded`);
    /// committing or cancelling them hands it back to the list.
    override var canBecomeKey: Bool { true }
}

/// The panel's content: the selected font's specimen page (or, with several
/// selected, their text one under another to compare), in the
/// list's preview text, variable-axis values, and specimen colors, under a
/// bar laid out like Finder's Quick Look: close and fill-screen buttons on
/// the left, the font's name, and Show in Finder on the right.
private struct QuickLookView: View {
    @Bindable var catalog: FontCatalog
    @Bindable var viewState: LibraryViewState
    let controller: QuickLookController
    @Environment(AppSettings.self) private var settings
    @Environment(QuickLookChrome.self) private var chrome
    @State private var fillsScreen = false
    /// The style chosen in the bar for a selected family row. It belongs to
    /// the panel, not the library, and resets when the selection moves.
    @State private var chosenFaceID: FontFace.ID?
    /// The same choice for each family row of a comparison, by row.
    @State private var chosenComparisonFaceIDs: [String: FontFace.ID] = [:]
    /// The panel's own sample text and comparison size: they start from the
    /// library's but never write back, as in the comparison sheet. The single
    /// page keeps its fixed sizes.
    @State private var sampleText: String
    @State private var comparisonSize: Double
    @FocusState private var sampleTextFocused: Bool

    init(catalog: FontCatalog, viewState: LibraryViewState, controller: QuickLookController, previewSize: Double) {
        self.catalog = catalog
        self.viewState = viewState
        self.controller = controller
        _sampleText = State(initialValue: viewState.previewText)
        _comparisonSize = State(initialValue: previewSize)
    }

    var body: some View {
        // In list order: a family shows its preview style, and a style row
        // shows its own face. One row gets the specimen page; several are
        // set one under another to compare.
        let entries = viewState.selectedComparisonFaces(catalog: catalog)
        let selected = entries.first
        let family = selected?.family
        let face = selected?.face
            ?? family?.faces.first { $0.id == chosenFaceID }
            ?? family?.previewFace
        Group {
            if entries.count > 1 {
                comparison(entries)
            } else if let family, let face {
                ScrollView {
                    SpecimenPage(
                        face: face,
                        text: settings.effectivePreviewText(for: family, entered: sampleText),
                        variations: settings.variationValues(for: face),
                        textColor: textColor
                    )
                    // Clears the bar above.
                    .padding(.top, Self.barHeight)
                    // The specimen scrolls under the bar and blurs more the
                    // nearer it gets to the top edge, so the bar stays legible.
                    .progressiveTopBlur(from: .scrollView, height: Self.blurHeight)
                }
                // The system's edge effect draws a visible step; the blur
                // above replaces it.
                .scrollEdgeEffectHidden(true, for: .top)
                // The bar overlays the scroll view, not a safe-area bar: the
                // scroll view then starts at the window's top edge, so the
                // blur is measured from there and drawn behind the bar.
                .overlay(alignment: .top) {
                    // A light veil of the canvas color under the blur keeps
                    // the bar's label readable over busy glyphs.
                    LinearGradient(
                        colors: [canvasColor.opacity(0.55), canvasColor.opacity(0)],
                        startPoint: .top, endPoint: .bottom
                    )
                    .frame(height: Self.blurHeight)
                    .allowsHitTesting(false)
                }
                .overlay(alignment: .top) {
                    bar(family: family, face: face, choosesStyle: selected?.face == nil)
                }
            } else {
                ContentUnavailableView(String(localized: "No Font Selected"), systemImage: "textformat")
                    .frame(maxWidth: .infinity, maxHeight: .infinity)
                    .overlay(alignment: .top) {
                        bar(family: family, face: face, choosesStyle: selected?.face == nil)
                    }
            }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .background(canvasColor)
        .specimenColorScheme(for: settings.previewBackgroundColor)
        // The field's text and the slider take the specimen's ink, as in the
        // comparison sheet, instead of white and the system accent.
        .specimenInk(for: settings.previewTextColor)
        .onChange(of: viewState.selection) {
            chosenFaceID = nil
            chosenComparisonFaceIDs = [:]
        }
    }

    // MARK: - Comparison

    /// Several selected rows: each one's text set large, one under another,
    /// so they can be compared at a glance, as the comparison sheet does.
    private func comparison(_ entries: [(family: FontFamily, face: FontFace?)]) -> some View {
        let rows = entries.map { entry in
            let key = Self.comparisonKey(family: entry.family, face: entry.face)
            let face = entry.face
                ?? entry.family.faces.first { $0.id == chosenComparisonFaceIDs[key] }
                ?? entry.family.previewFace
            return (key: key, family: entry.family, face: face, choosesStyle: entry.face == nil)
        }
        let urls = rows.compactMap { $0.face?.fileURL }
        return ScrollView {
            LazyVStack(alignment: .leading, spacing: 0) {
                ForEach(Array(rows.enumerated()), id: \.element.key) { index, row in
                    if index > 0 {
                        Rectangle()
                            .fill(textColor.opacity(0.12))
                            .frame(height: 1)
                    }
                    if let face = row.face {
                        comparisonRow(key: row.key, family: row.family, face: face, choosesStyle: row.choosesStyle)
                    }
                }
            }
            // The comparison sheet's insets, below the bar.
            .padding(.horizontal, 28)
            .padding(.top, Self.barHeight)
            .padding(.bottom, 12)
            .progressiveTopBlur(from: .scrollView, height: Self.blurHeight)
        }
        .scrollEdgeEffectHidden(true, for: .top)
        .overlay(alignment: .top) {
            LinearGradient(
                colors: [canvasColor.opacity(0.55), canvasColor.opacity(0)],
                startPoint: .top, endPoint: .bottom
            )
            .frame(height: Self.blurHeight)
            .allowsHitTesting(false)
        }
        .overlay(alignment: .top) {
            comparisonBar(count: rows.count, urls: urls)
        }
    }

    private static func comparisonKey(family: FontFamily, face: FontFace?) -> String {
        face.map { StyleSelectionID.make(familyID: family.id, face: $0) } ?? family.id
    }

    /// Laid out as a row of the comparison sheet: the name and style small
    /// above the specimen, in the list's preview size.
    private func comparisonRow(key: String, family: FontFamily, face: FontFace, choosesStyle: Bool) -> some View {
        VStack(alignment: .leading, spacing: 6) {
            // Centered: a Menu reports no text baseline.
            HStack(alignment: .center, spacing: 2) {
                Text(family.name)
                    .font(.system(size: 12, weight: .semibold))
                    .foregroundStyle(textColor.opacity(0.75))
                    .lineLimit(1)
                if choosesStyle && family.faces.count > 1 {
                    comparisonStyleMenu(family: family, face: face) { chosenComparisonFaceIDs[key] = $0 }
                } else {
                    ComparisonStyleLabel(style: face.styleName, inkColor: textColor, showsChevron: false)
                }
            }
            FontPreviewText(
                text: settings.effectivePreviewText(for: family, entered: sampleText),
                postScriptName: face.postScriptName,
                fileURL: face.fileURL,
                size: comparisonSize,
                lines: 2,
                variations: settings.variationValues(for: face),
                textColor: textColor,
                fixedHeight: false,
                fillsWidth: true
            )
        }
        .padding(.vertical, 18)
    }

    private func comparisonStyleMenu(family: FontFamily, face: FontFace,
                                     choose: @escaping (FontFace.ID) -> Void) -> some View {
        let faces = family.faces.sorted {
            $0.weight != $1.weight
                ? $0.weight < $1.weight
                : $0.styleName.localizedStandardCompare($1.styleName) == .orderedAscending
        }
        return Menu {
            ForEach(faces) { option in
                Toggle(isOn: Binding(
                    get: { option.id == face.id },
                    set: { if $0 { choose(option.id) } }
                )) {
                    Text(option.styleName)
                }
            }
        } label: {
            ComparisonStyleLabel(style: face.styleName, inkColor: textColor, showsChevron: true)
        }
        .menuStyle(.button)
        .buttonStyle(.plain)
        .menuIndicator(.hidden)
        .fixedSize()
        .help(String(localized: "Style"))
        .accessibilityLabel(String(localized: "Style"))
    }

    /// The comparison's bar, with the number of fonts for a title and Show
    /// in Finder selecting every file at once.
    private func comparisonBar(count: Int, urls: [URL]) -> some View {
        HStack(spacing: 10) {
            barButton(String(localized: "Close"), systemImage: "xmark", order: 0) {
                controller.close()
            }
            barButton(
                fillsScreen ? String(localized: "Restore Size") : String(localized: "Fill Screen"),
                systemImage: fillsScreen
                    ? "arrow.down.right.and.arrow.up.left"
                    : "arrow.up.left.and.arrow.down.right",
                order: 1
            ) {
                controller.toggleFillScreen()
                fillsScreen = controller.fillsScreen
            }

            Text(String(localized: "\(count) fonts"))
                .lineLimit(1)
                .font(.callout.weight(.medium))
                .foregroundStyle(textColor.opacity(0.6))
                .padding(.leading, 6)

            Spacer(minLength: 8)

            specimenControls(size: $comparisonSize)

            if !urls.isEmpty {
                barButton(String(localized: "Show in Finder"), systemImage: "folder", order: 4) {
                    NSWorkspace.shared.activateFileViewerSelecting(urls)
                }
            }
        }
        .padding(.horizontal, 14)
        .padding(.top, 12)
    }

    private var textColor: Color {
        settings.previewTextColor ?? Color(nsColor: .labelColor)
    }

    private var canvasColor: Color {
        settings.previewBackgroundColor ?? Color(nsColor: .windowBackgroundColor)
    }

    /// What the page leaves clear for the bar: its 12 pt inset, the 36 pt
    /// controls, and a little room below.
    static let barHeight: CGFloat = 56

    /// How far down the progressive blur reaches: through the bar, then
    /// fading out below it.
    static let blurHeight: CGFloat = 92

    /// The sample text, and for a comparison the size, as in the comparison
    /// sheet's header. Return or Escape in the field hands the keyboard back
    /// to the list.
    private func specimenControls(size: Binding<Double>? = nil) -> some View {
        HStack(spacing: 10) {
            TextField(String(localized: "Sample text"), text: $sampleText,
                      prompt: Text(String(localized: "Sample text")).foregroundStyle(.tertiary))
                .textFieldStyle(.plain)
                .font(.system(size: 13))
                .focused($sampleTextFocused)
                .onSubmit { finishEditing() }
                .onExitCommand { finishEditing() }
                .padding(.horizontal, 14)
                .frame(minWidth: 100, idealWidth: 260, maxWidth: 320)
                .frame(height: Self.controlSize)
                .glassEffect(.regular.interactive(), in: .capsule)
                .popIn(chrome.controlsShown, order: 2, from: 0.9)

            if let size {
                PreviewSizeControl(size: size)
                    .popIn(chrome.controlsShown, order: 3, from: 0.9)
            }
        }
    }

    /// The bar's buttons and fields, as tall as the comparison sheet's.
    static let controlSize: CGFloat = 36

    private func finishEditing() {
        sampleTextFocused = false
        controller.returnKeyboard()
    }

    private func bar(family: FontFamily?, face: FontFace?, choosesStyle: Bool) -> some View {
        HStack(spacing: 10) {
            barButton(String(localized: "Close"), systemImage: "xmark", order: 0) {
                controller.close()
            }
            barButton(
                fillsScreen ? String(localized: "Restore Size") : String(localized: "Fill Screen"),
                systemImage: fillsScreen
                    ? "arrow.down.right.and.arrow.up.left"
                    : "arrow.up.left.and.arrow.down.right",
                order: 1
            ) {
                controller.toggleFillScreen()
                fillsScreen = controller.fillsScreen
            }

            if let family, let face {
                HStack(spacing: 2) {
                    Text(family.name)
                        .lineLimit(1)
                    if choosesStyle && family.faces.count > 1 {
                        styleMenu(family: family, face: face)
                    } else {
                        Text(face.styleName)
                            .lineLimit(1)
                            .padding(.horizontal, 6)
                    }
                }
                .font(.callout.weight(.medium))
                .foregroundStyle(textColor.opacity(0.6))
                .padding(.leading, 6)
            }

            Spacer(minLength: 8)

            if face != nil {
                specimenControls()
            }

            if let url = face?.fileURL {
                barButton(String(localized: "Show in Finder"), systemImage: "folder", order: 4) {
                    NSWorkspace.shared.activateFileViewerSelecting([url])
                }
            }
        }
        .padding(.horizontal, 14)
        .padding(.top, 12)
    }

    /// A family row's style, as a menu of the family's styles light to heavy.
    /// A selected style row names its face plainly instead.
    private func styleMenu(family: FontFamily, face: FontFace) -> some View {
        let faces = family.faces.sorted {
            $0.weight != $1.weight
                ? $0.weight < $1.weight
                : $0.styleName.localizedStandardCompare($1.styleName) == .orderedAscending
        }
        return Menu {
            ForEach(faces) { option in
                Toggle(isOn: Binding(
                    get: { option.id == face.id },
                    set: { if $0 { chosenFaceID = option.id } }
                )) {
                    Text(option.styleName)
                }
            }
        } label: {
            QuickLookStyleLabel(style: face.styleName, textColor: textColor)
        }
        .menuStyle(.button)
        .buttonStyle(.plain)
        .menuIndicator(.hidden)
        .fixedSize()
        .help(String(localized: "Style"))
        .accessibilityLabel(String(localized: "Style"))
    }

    /// `order` staggers the button's entrance after the panel lands.
    private func barButton(_ title: String, systemImage: String, order: Int,
                           action: @escaping () -> Void) -> some View {
        Button(action: action) {
            Image(systemName: systemImage)
                .font(.system(size: 13, weight: .medium))
                .frame(width: Self.controlSize, height: Self.controlSize)
                .contentShape(.circle)
        }
        .buttonStyle(.plain)
        .glassEffect(.regular.interactive(), in: .circle)
        .help(title)
        .accessibilityLabel(title)
        // Pops in from 40%, as Dia's peek controls do.
        .popIn(chrome.controlsShown, order: order, from: 0.4)
    }
}

private extension View {
    /// The bar's entrance once the panel lands: each control springs up from
    /// `scale`, 50 ms after the one before. Wide controls start nearer full
    /// size, since a capsule shrunk to 40% reads as a different shape.
    func popIn(_ shown: Bool, order: Int, from scale: CGFloat) -> some View {
        scaleEffect(shown ? 1 : scale)
            .opacity(shown ? 1 : 0)
            .animation(
                shown ? .spring(duration: 0.32, bounce: 0.3).delay(Double(order) * 0.05) : nil,
                value: shown
            )
    }
}

/// The specimen page: the text set large, then the same text in one line at
/// each size of the waterfall.
private struct SpecimenPage: View {
    static let specimenSize: CGFloat = 64
    static let waterfallSizes: [CGFloat] = [12, 18, 24, 36, 48, 72]

    let face: FontFace
    let text: String
    let variations: [UInt32: Double]?
    let textColor: Color

    var body: some View {
        VStack(alignment: .leading, spacing: 32) {
            Text(text)
                .font(font(size: Self.specimenSize))
                .lineSpacing(Self.specimenSize * 0.15)
                .fixedSize(horizontal: false, vertical: true)

            Rectangle()
                .fill(textColor.opacity(0.15))
                .frame(height: 1)

            VStack(alignment: .leading, spacing: 14) {
                ForEach(Self.waterfallSizes, id: \.self) { size in
                    HStack(alignment: .firstTextBaseline, spacing: 16) {
                        Text(verbatim: "\(Int(size))")
                            .font(.system(size: 11).monospacedDigit())
                            .foregroundStyle(textColor.opacity(0.5))
                            .frame(width: 24, alignment: .trailing)
                        Text(text)
                            .font(font(size: size))
                            .lineLimit(1)
                            .truncationMode(.tail)
                    }
                }
            }
        }
        .foregroundStyle(textColor)
        .padding(.horizontal, 56)
        .padding(.top, 32)
        .padding(.bottom, 56)
        .frame(maxWidth: .infinity, alignment: .leading)
    }

    private func font(size: CGFloat) -> Font {
        FontResolver.shared.previewFont(
            postScriptName: face.postScriptName,
            fileURL: face.fileURL,
            size: size,
            variations: variations
        )
    }
}

/// The bar's style name with a chevron; a faint capsule shows on hover.
private struct QuickLookStyleLabel: View {
    let style: String
    let textColor: Color
    @State private var hovering = false

    var body: some View {
        HStack(spacing: 3) {
            Text(style)
                .lineLimit(1)
            Image(systemName: "chevron.down")
                .font(.system(size: 8, weight: .bold))
                .opacity(hovering ? 1 : 0.7)
        }
        .foregroundStyle(textColor.opacity(hovering ? 0.85 : 0.6))
        .padding(.horizontal, 6)
        .padding(.vertical, 2)
        .background(Capsule().fill(textColor.opacity(hovering ? 0.1 : 0)))
        .contentShape(.capsule)
        .onHover { hovering = $0 }
        .animation(.easeOut(duration: 0.12), value: hovering)
    }
}
