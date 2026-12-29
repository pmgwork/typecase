import AppKit
import SwiftUI

/// Quick Look for the font list, as in Finder: Space opens a floating panel
/// with the selected font's specimen page, and Space or Escape closes it. The
/// page follows the list's selection, so the arrow keys move through the fonts
/// while it stays open. The panel never takes the keyboard from the list.
@MainActor
final class QuickLookController {
    static let cornerRadius: CGFloat = 16
    private static let size = NSSize(width: 980, height: 740)

    /// The panel's size, kept within 90% of the screen's visible area so a
    /// small display still shows all of it.
    private static func size(on screen: NSScreen?) -> NSSize {
        guard let visible = screen?.visibleFrame else { return size }
        return NSSize(width: min(size.width, visible.width * 0.9),
                      height: min(size.height, visible.height * 0.9))
    }

    private var panel: QuickLookPanel?
    /// Hides the bar's buttons while the card travels, then pops them in.
    private let chrome = QuickLookChrome()
    /// The library window whose selected row the panel grows from and
    /// returns to.
    private weak var library: NSWindow?
    /// The panel's frame before it filled the screen.
    private var restoredFrame: NSRect?
    /// The control the panel came out of, on screen, while the page still
    /// shows what it opened; `nil` to grow from the selected row.
    private var origin: NSRect?
    /// The zoom on screen now. Opening and closing again before it lands
    /// replaces it, starting the new zoom from where the card is.
    private var activePeek: ActivePeek?
    private var selection: Set<String> = []
    /// The row selected last, which the page shows and grows out of.
    private var focusedID: String?
    /// A list supplies its own source when several panes show the same font.
    var sourceRowFrame: (@MainActor () -> NSRect?)?

    private struct ActivePeek {
        let window: NSWindow
        let selection: Set<String>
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

    /// `glyphs` opens on the glyph page, as the inspector's Browse Glyphs
    /// does; an open panel switches to it. `origin`, in the library window's
    /// SwiftUI global space, is the control the panel grows out of and
    /// returns to instead of the selected row.
    func show(catalog: FontCatalog, viewState: LibraryViewState, settings: AppSettings,
              glyphs: Bool = false, from origin: CGRect? = nil) {
        selection = viewState.selection
        focusedID = viewState.focusedSelectionID
        if let panel {
            cancelPendingGlyphLoad()
            if glyphs && !chrome.showsGlyphs {
                withAnimation(.easeOut(duration: 0.15)) { chrome.showsGlyphs = true }
                settleKeyboard()
            }
            panel.orderFront(nil)
            return
        }
        let library = NSApp.keyWindow
        // The zoom grows out of a picture of the page; the glyph page is read
        // first, so the picture is the grid rather than an empty page.
        if glyphs, let focused = viewState.focusedFace(catalog: catalog),
           let face = focused.face ?? focused.family.previewFace {
            let key = catalog.glyphInventoryKey(for: face)
            if let inventory = chrome.glyphInventories[key] {
                cancelPendingGlyphLoad()
                chrome.tabInventory = inventory
                present(catalog: catalog, viewState: viewState, settings: settings,
                        glyphs: true, library: library, origin: origin)
                return
            }
            if glyphLoadTask != nil, pendingGlyphKey == key {
                return
            }
            cancelPendingGlyphLoad()
            pendingGlyphKey = key
            preparingViewState = viewState
            viewState.isPreparingQuickLook = true
            let expectedFocus = viewState.focusedSelectionID
            glyphLoadTask = Task { [weak self] in
                let inventory = await catalog.glyphInventory(for: face)
                guard let self, !Task.isCancelled else { return }
                viewState.isPreparingQuickLook = false
                self.glyphLoadTask = nil
                self.pendingGlyphKey = nil
                self.preparingViewState = nil
                guard self.panel == nil,
                      viewState.focusedSelectionID == expectedFocus else { return }
                guard let current = viewState.focusedFace(catalog: catalog),
                      let currentFace = current.face ?? current.family.previewFace else { return }
                guard catalog.glyphInventoryKey(for: currentFace) == key else {
                    self.show(catalog: catalog, viewState: viewState, settings: settings,
                              glyphs: true, from: origin)
                    return
                }
                self.chrome.store(inventory, for: key)
                self.chrome.tabInventory = inventory
                self.present(catalog: catalog, viewState: viewState, settings: settings,
                             glyphs: true, library: library, origin: origin)
            }
            return
        }
        cancelPendingGlyphLoad()
        present(catalog: catalog, viewState: viewState, settings: settings,
                glyphs: glyphs, library: library, origin: origin)
    }

    /// A glyph page being read before the panel opens on it.
    private var glyphLoadTask: Task<Void, Never>?
    private var pendingGlyphKey: GlyphInventoryKey?
    private weak var preparingViewState: LibraryViewState?

    private func cancelPendingGlyphLoad() {
        glyphLoadTask?.cancel()
        glyphLoadTask = nil
        pendingGlyphKey = nil
        preparingViewState?.isPreparingQuickLook = false
        preparingViewState = nil
    }

    private func present(catalog: FontCatalog, viewState: LibraryViewState, settings: AppSettings,
                         glyphs: Bool, library: NSWindow?, origin: CGRect?) {
        guard panel == nil else { return }
        chrome.showsGlyphs = glyphs
        self.library = library
        self.origin = origin.flatMap { Self.screenRect(of: $0, in: library) }
        let size = Self.size(on: library?.screen ?? NSScreen.main)
        let panel = QuickLookPanel(
            contentRect: NSRect(origin: .zero, size: size),
            styleMask: [.borderless, .resizable, .nonactivatingPanel],
            backing: .buffered,
            defer: false
        )
        // A borderless panel draws no frame, so the content clips itself to
        // the rounded shape and the shadow follows it.
        let hosting = NSHostingView(rootView: QuickLookView(catalog: catalog, viewState: viewState, controller: self)
            .environment(settings)
            .environment(chrome)
            // The panel rarely holds the keyboard (it is left with the list),
            // but it sits in front and is what the user is looking at: its
            // controls are drawn as a key window's, not dimmed.
            .environment(\.controlActiveState, .key))
        hosting.wantsLayer = true
        hosting.layer?.cornerRadius = Self.cornerRadius
        hosting.layer?.cornerCurve = .continuous
        hosting.layer?.masksToBounds = true
        panel.contentView = hosting
        panel.minSize = NSSize(width: 420, height: 320)
        if let frame = library?.frame {
            panel.setFrameOrigin(NSPoint(x: frame.midX - size.width / 2, y: frame.midY - size.height / 2))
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
        let source = cardSource(for: target)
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
        cancelPendingGlyphLoad()
        guard let panel else { return }
        self.panel = nil
        let frame = panel.frame
        // The selection may have moved while the panel was open; it returns
        // to the row selected now, or to the control it came out of.
        let source = cardSource(for: frame)
        origin = nil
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
    private func cardSource(for frame: NSRect) -> NSRect {
        guard let row = origin ?? focusedRowFrame else { return Self.scaled(frame, by: 0.3) }
        let height = min(row.height * PeekTuning.current.sourceScale, frame.height)
        let width = min(height * frame.width / frame.height, frame.width)
        return NSRect(x: row.midX - width / 2, y: row.midY - height / 2, width: width, height: height)
    }

    /// A rect in a window's SwiftUI global space, on screen.
    private static func screenRect(of rect: CGRect, in window: NSWindow?) -> NSRect? {
        guard let window, let content = window.contentView, !rect.isEmpty else { return nil }
        // A hosting view is flipped, as SwiftUI's space is; a plain one is not.
        let local = content.isFlipped
            ? rect
            : NSRect(x: rect.minX, y: content.bounds.height - rect.maxY, width: rect.width, height: rect.height)
        return window.convertToScreen(content.convert(local, to: nil))
    }

    /// The selection moved: the panel now returns to the selected row.
    func selectionChanged(to selection: Set<String>, focused: String?) {
        self.selection = selection
        focusedID = focused
        origin = nil
    }

    /// Resolve the exact selection ID, including style and mixed-font rows,
    /// in the window that opened this panel. Other selected rows and sidebar
    /// tables cannot substitute for a row that has scrolled out of view.
    private var focusedRowFrame: NSRect? {
        if let sourceRowFrame { return sourceRowFrame() }
        guard let focusedID else { return nil }
        return AddFeedback.screenFrame(ofRowFor: focusedID, in: library)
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
        let peek = ActivePeek(window: window, selection: selection, state: state, frame: frame, bounds: bounds)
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
        guard let active = activePeek, active.selection == selection, !active.state.finished,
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

    /// The page switched under a field being typed in: the field leaves, so
    /// the keyboard goes back to the list rather than staying with nothing in
    /// the panel. (A field never takes the keyboard by itself; see
    /// `QuickLookPanel.makeFirstResponder`.)
    func settleKeyboard() {
        guard let panel, panel.isKeyWindow else { return }
        _ = panel.makeFirstResponder(nil)
        returnKeyboard()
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
    /// The single page shows the face's glyphs instead of its specimen. It
    /// stays while the selection moves, so the arrow keys page through the
    /// glyphs of each font; each opening starts from the page asked for.
    var showsGlyphs = false
    /// Characters of the faces the glyph page has shown, by face, so going
    /// back to a face or to its glyphs does not read the font again. Reading
    /// a font's character map walks every code point, long enough that the
    /// page would blank and spin each time. Kept across openings.
    private(set) var glyphInventories: [GlyphInventoryKey: GlyphInventory] = [:]
    /// The last face's characters, which keep the group filter's choices in
    /// place while the next face's load.
    var tabInventory: GlyphInventory?

    func store(_ inventory: GlyphInventory, for key: GlyphInventoryKey) {
        // A few dozen faces at most; the oldest are not tracked, so the whole
        // set is dropped once it grows past that.
        if glyphInventories.count >= 24 { glyphInventories = [:] }
        glyphInventories[key] = inventory
    }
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

    /// A text field put on screen asks for the keyboard by itself (AppKit and
    /// SwiftUI both give a window's first field focus), which would make the
    /// panel key and keep Space and the arrow keys from the list. A field
    /// gets it only for a click in the panel, or a key such as Tab while the
    /// panel already has the keyboard.
    override func makeFirstResponder(_ responder: NSResponder?) -> Bool {
        if responder is NSText || responder is NSTextField, !isUserAction {
            return false
        }
        return super.makeFirstResponder(responder)
    }

    private var isUserAction: Bool {
        guard let event = NSApp.currentEvent else { return false }
        switch event.type {
        case .leftMouseDown, .leftMouseDragged, .leftMouseUp, .rightMouseDown, .otherMouseDown:
            return event.window === self
        case .keyDown:
            return isKeyWindow
        default:
            return false
        }
    }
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
    /// The panel's own sample text: it starts from the library's but never
    /// writes back.
    @State private var sampleText: String
    @FocusState private var sampleTextFocused: Bool
    /// The glyph page's group tab, kept across fonts like `showsGlyphs`.
    @State private var glyphBlock: GlyphBlock = .all
    /// The glyph page's search, kept across fonts like the group.
    @State private var glyphQuery = ""
    @FocusState private var glyphQueryFocused: Bool
    /// The glyph shown in the detail column beside the grid.
    @State private var glyphSelection: UInt32?

    init(catalog: FontCatalog, viewState: LibraryViewState, controller: QuickLookController) {
        self.catalog = catalog
        self.viewState = viewState
        self.controller = controller
        _sampleText = State(initialValue: viewState.previewText)
    }

    var body: some View {
        // A family shows its preview style, and a style row its own face.
        // The row selected last: with several selected, Quick Look shows the
        // one the user went to, and the comparison panel shows them together.
        let focused = viewState.focusedSelection
        let mixes = catalog.mixedPair(for: focused).map { [$0] } ?? []
        let selected = mixes.isEmpty ? viewState.focusedFace(catalog: catalog) : nil
        let family = selected?.family
        let face = selected?.face
            ?? family?.faces.first { $0.id == chosenFaceID }
            ?? family?.previewFace
        Group {
            if !mixes.isEmpty {
                mixedPage(mixes)
            } else if let family, let face {
                let key = catalog.glyphInventoryKey(for: face)
                Group {
                    if chrome.showsGlyphs {
                        // Each cell blurs itself under the bar.
                        glyphPage(face: face, key: key)
                            .transition(.opacity)
                    } else {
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
                        .transition(.opacity)
                    }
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
                .onChange(of: key) { glyphSelection = nil }
                .task(id: chrome.showsGlyphs ? key : nil) {
                    guard chrome.showsGlyphs else { return }
                    let loaded: GlyphInventory
                    if let known = chrome.glyphInventories[key] {
                        loaded = known
                    } else {
                        loaded = await catalog.glyphInventory(for: face)
                        guard !Task.isCancelled, catalog.glyphInventoryKey(for: face) == key else { return }
                        chrome.store(loaded, for: key)
                    }
                    chrome.tabInventory = loaded
                    // A face without this group's characters has no tab for it.
                    if loaded.codePoints(in: glyphBlock).isEmpty { glyphBlock = .all }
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
        // library window, instead of white and the system accent.
        .specimenInk(for: settings.previewTextColor)
        .onChange(of: viewState.selection) {
            controller.selectionChanged(to: viewState.selection, focused: viewState.focusedSelectionID)
            glyphSelection = nil
            chosenFaceID = nil
        }
        .onChange(of: viewState.focusedSelectionID) {
            controller.selectionChanged(to: viewState.selection, focused: viewState.focusedSelectionID)
            glyphSelection = nil
            chosenFaceID = nil
        }
    }

    // MARK: - Mixed fonts

    private func mixedPage(_ pairs: [FontPair]) -> some View {
        ScrollView {
            LazyVStack(alignment: .leading, spacing: 32) {
                ForEach(pairs) { pair in
                    VStack(alignment: .leading, spacing: 18) {
                        Text(mixedPairName(pair))
                            .font(.title3.weight(.semibold))
                            .foregroundStyle(textColor)
                        ForEach(pair.references, id: \.script) { entry in
                            HStack(alignment: .firstTextBaseline, spacing: 10) {
                                Text(entry.script.title).foregroundStyle(textColor.opacity(0.5))
                                Text(mixedFaceName(entry.reference)).foregroundStyle(textColor.opacity(0.7))
                            }
                            .font(.callout)
                        }
                        if pair.references.contains(where: { !catalog.canResolve($0.reference) }) {
                            Label(String(localized: "One of the fonts is no longer in the library."), systemImage: "exclamationmark.triangle")
                                .font(.callout)
                                .foregroundStyle(textColor.opacity(0.6))
                        }
                        mixedSpecimen(pair)
                    }
                }
            }
            .padding(.horizontal, 56)
            .padding(.top, Self.barHeight + 32)
            .padding(.bottom, 56)
            .frame(maxWidth: .infinity, alignment: .leading)
            .progressiveTopBlur(from: .scrollView, height: Self.blurHeight)
        }
        .scrollEdgeEffectHidden(true, for: .top)
        .overlay(alignment: .top) {
            LinearGradient(colors: [canvasColor.opacity(0.55), canvasColor.opacity(0)],
                           startPoint: .top, endPoint: .bottom)
                .frame(height: Self.blurHeight)
                .allowsHitTesting(false)
        }
        .overlay(alignment: .top) {
            HStack(spacing: 10) {
                barButton(String(localized: "Close"), systemImage: "xmark", order: 0) { controller.close() }
                barButton(fillsScreen ? String(localized: "Restore Size") : String(localized: "Fill Screen"),
                          systemImage: fillsScreen ? "arrow.down.right.and.arrow.up.left" : "arrow.up.left.and.arrow.down.right",
                          order: 1) {
                    controller.toggleFillScreen()
                    fillsScreen = controller.fillsScreen
                }
                Text(pairs.count == 1 ? mixedPairName(pairs[0]) : String(localized: "Mixed Fonts"))
                    .font(.callout.weight(.medium))
                    .foregroundStyle(textColor.opacity(0.6))
                    .lineLimit(1)
                    .padding(.leading, 6)
                Spacer(minLength: 8)
                fieldCapsule { sampleTextContent }.popInField(chrome.controlsShown, order: 2)
            }
            .padding(.horizontal, 14)
            .padding(.top, 12)
        }
    }

    private func mixedSpecimen(_ pair: FontPair) -> some View {
        let fonts = pair.references.reduce(into: [MixedScript: PreviewFaceSpec]()) { result, entry in
            let face = catalog.face(for: entry.reference)
            let name = face?.postScriptName ?? entry.reference.postScriptName
            result[entry.script] = PreviewFaceSpec(
                postScriptName: name,
                fileURL: face?.fileURL,
                variations: settings.variationValues(for: name),
                features: pair.options.features(for: entry.script)
            )
        }
        let text = settings.effectiveMixedText(entered: sampleText)
        return VStack(alignment: .leading, spacing: 32) {
            MixedFontPreview(text: text, size: SpecimenPage.specimenSize, fonts: fonts,
                             typesetting: pair.options, textColor: textColor)
                .fixedSize(horizontal: false, vertical: true)
            Rectangle().fill(textColor.opacity(0.15)).frame(height: 1)
            VStack(alignment: .leading, spacing: 14) {
                ForEach(SpecimenPage.waterfallSizes, id: \.self) { size in
                    HStack(alignment: .firstTextBaseline, spacing: 16) {
                        Text(verbatim: "\(Int(size))")
                            .font(.system(size: 11).monospacedDigit())
                            .foregroundStyle(textColor.opacity(0.5))
                            .frame(width: 24, alignment: .trailing)
                        MixedFontPreview(text: text, size: size, lines: 1, fonts: fonts,
                                         typesetting: pair.options, textColor: textColor)
                    }
                }
            }
        }
    }

    private func mixedPairName(_ pair: FontPair) -> String {
        FontPair.defaultName(japanese: mixedFaceName(pair.japanese), latin: mixedFaceName(pair.latin))
    }

    private func mixedFaceName(_ reference: FontFaceReference) -> String {
        guard let family = catalog.familyByID[reference.familyID] else { return reference.postScriptName }
        guard let face = catalog.face(for: reference) else { return family.name }
        return "\(family.name) \(face.styleName)"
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

    /// The single page's field: the sample text over the specimen, the
    /// search over the glyphs. One capsule in one place for both, so the
    /// bar keeps its layout and only the contents cross-fade.
    private var pageField: some View {
        fieldCapsule {
            ZStack {
                if chrome.showsGlyphs {
                    glyphSearchContent
                        .transition(.opacity)
                } else {
                    sampleTextContent
                        .transition(.opacity)
                }
            }
        }
        .popInField(chrome.controlsShown, order: 2)
    }

    private func fieldCapsule(@ViewBuilder content: () -> some View) -> some View {
        content()
            .padding(.horizontal, 14)
            .frame(minWidth: 160, idealWidth: 300, maxWidth: 360)
            .frame(height: Self.controlSize)
            .glassEffect(.regular.interactive(), in: .capsule)
    }

    private var sampleTextContent: some View {
        TextField(String(localized: "Sample text"), text: $sampleText,
                  prompt: Text(String(localized: "Sample text")).foregroundStyle(.tertiary))
            .textFieldStyle(.plain)
            .font(.system(size: 13))
            .focused($sampleTextFocused)
            .onSubmit { finishEditing() }
            .onExitCommand { finishEditing() }
    }

    /// The bar's buttons and fields: 36 pt, the height of the library
    /// toolbar's controls.
    static let controlSize: CGFloat = 36

    /// The glyph page: the grid and, beside it at half its width, the
    /// selected glyph's detail. The bar floats over
    /// both, so the detail starts below it.
    private func glyphPage(face: FontFace, key: GlyphInventoryKey) -> some View {
        GeometryReader { proxy in
            HStack(spacing: 0) {
                // Each cell blurs itself under the bar.
                GlyphGrid(catalog: catalog, face: face, inventory: chrome.glyphInventories[key],
                          block: glyphBlock, query: glyphQuery, selection: $glyphSelection,
                          topInset: Self.barHeight)
                    .id(key)
                    .frame(width: (proxy.size.width * 2 / 3).rounded())
                Rectangle()
                    .fill(textColor.opacity(0.12))
                    .frame(width: 1)
                GlyphDetail(catalog: catalog, face: face, selection: glyphSelection)
                    .padding(.top, Self.barHeight - 16)
                    .frame(maxWidth: .infinity, maxHeight: .infinity)
                    .background(settings.previewBackgroundColor == nil ? Color(nsColor: .controlBackgroundColor) : .clear)
                    .specimenChrome(for: settings.previewBackgroundColor)
            }
        }
    }

    /// The glyph page's search: a character, U+ and
    /// a code point, or part of a Unicode name, with the group filter at its
    /// end. Escape clears it first, then hands the keyboard back to the list.
    private var glyphSearchContent: some View {
        HStack(spacing: 6) {
            Image(systemName: "magnifyingglass")
                .font(.system(size: 12, weight: .medium))
                .foregroundStyle(textColor.opacity(0.5))
            TextField(String(localized: "Search"), text: $glyphQuery,
                      prompt: Text(String(localized: "Character, U+, or name")).foregroundStyle(.tertiary))
                .textFieldStyle(.plain)
                .font(.system(size: 13))
                .focused($glyphQueryFocused)
                .onSubmit { finishEditing() }
                .onExitCommand {
                    if glyphQuery.isEmpty { finishEditing() } else { glyphQuery = "" }
                }
            if !glyphQuery.isEmpty {
                Button {
                    glyphQuery = ""
                } label: {
                    Image(systemName: "xmark.circle.fill")
                        .font(.system(size: 12))
                        .foregroundStyle(textColor.opacity(0.45))
                }
                .buttonStyle(.plain)
                .accessibilityLabel(String(localized: "Clear Search"))
                .help(String(localized: "Clear Search"))
            }
            glyphFilterMenu
        }
        // The filter sits closer to the capsule's end than the text does.
        .padding(.trailing, -6)
    }

    /// The glyph page's character group, as the library toolbar's filter
    /// symbol at the search's end: tabs would take more room than the bar
    /// has. The symbol fills while a group narrows the page.
    /// Groups the face has nothing in are left out.
    private var glyphFilterMenu: some View {
        let blocks = chrome.tabInventory.map { inventory in
            GlyphBlock.allCases.filter { $0 == .all || !inventory.codePoints(in: $0).isEmpty }
        } ?? GlyphBlock.allCases
        let filtered = glyphBlock != .all
        return Menu {
            Picker(String(localized: "Unicode Group"), selection: $glyphBlock) {
                ForEach(blocks) { block in
                    Text(block.title).tag(block)
                }
            }
            .pickerStyle(.inline)
            .labelsHidden()
        } label: {
            Image(systemName: filtered
                  ? "line.3.horizontal.decrease.circle.fill"
                  : "line.3.horizontal.decrease.circle")
                .font(.system(size: 15))
                .foregroundStyle(textColor.opacity(filtered ? 0.9 : 0.6))
                .frame(width: 24, height: 24)
                .contentShape(.circle)
        }
        .menuStyle(.button)
        .buttonStyle(.plain)
        .menuIndicator(.hidden)
        .fixedSize()
        .help(filtered ? glyphBlock.title : String(localized: "Unicode Group"))
        .accessibilityLabel(String(localized: "Unicode Group"))
    }

    private func finishEditing() {
        glyphQueryFocused = false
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
                pageField
                barButton(
                    chrome.showsGlyphs ? String(localized: "Show Specimen") : String(localized: "Browse Glyphs"),
                    systemImage: chrome.showsGlyphs ? "textformat" : "square.grid.3x3",
                    order: 3
                ) {
                    withAnimation(.easeOut(duration: 0.15)) { chrome.showsGlyphs.toggle() }
                    controller.settleKeyboard()
                }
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
                // A button whose symbol changes (fill screen, glyphs) swaps
                // it with the system's replace effect.
                .contentTransition(.symbolEffect(.replace))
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

    /// The same entrance for a control holding an AppKit text field. The
    /// zoom's picture is drawn with `cacheDisplay`, which paints the field's
    /// text even while SwiftUI fades it out, so the text would travel alone
    /// without its capsule. The control is left out until the panel lands
    /// and then springs in from 90%, as a wide capsule shrunk further reads
    /// as a different shape.
    func popInField(_ shown: Bool, order: Int) -> some View {
        ZStack {
            if shown {
                transition(.scale(scale: 0.9).combined(with: .opacity))
            }
        }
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

