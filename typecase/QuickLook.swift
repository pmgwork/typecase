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
        let hosting = NSHostingView(rootView: QuickLookView(catalog: catalog, viewState: viewState, controller: self)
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
        guard let image = snapshot(of: panel) else {
            panel.alphaValue = 1
            chrome.controlsShown = true
            return
        }
        let source = Self.cardSource(in: library, for: target)
        peek(image, frame: target, source: source, appearing: true) { [chrome] in
            panel.alphaValue = 1
            chrome.controlsShown = true
        }
    }

    func close() {
        guard let panel else { return }
        self.panel = nil
        let frame = panel.frame
        let image = snapshot(of: panel)
        panel.orderOut(nil)
        if let image {
            // The selection may have moved while the panel was open; it
            // returns to the row selected now.
            let source = Self.cardSource(in: library, for: frame)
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
        let view = PeekView(
            image: image, target: local(frame), source: local(source),
            appearing: appearing, reduceMotion: reduceMotion
        ) { [weak window] in
            completion()
            // The real panel draws on the next frame; leaving the picture up
            // until then keeps the handover from flashing.
            DispatchQueue.main.async { window?.orderOut(nil) }
        }
        window.contentView = NSHostingView(rootView: view)
        window.orderFront(nil)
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
    let target: CGRect
    let source: CGRect
    let appearing: Bool
    let reduceMotion: Bool
    let completion: () -> Void
    @State private var start: Date?
    @State private var finished = false
    private let tuning = PeekTuning.current

    /// Room past the panel's edges for its shadow.
    static let margin: CGFloat = 56

    /// Signed bend: how far the row sits from the panel's vertical middle,
    /// toward the bottom when positive. A row in the middle grows evenly.
    private var bend: Double {
        let offset = min(1, max(-1, (source.midY - target.midY) / (target.height / 2)))
        // m(1 - (1 - edgeBend)m): about linear near the middle, edgeBend at the edge.
        let magnitude = abs(offset) * (1 - (1 - tuning.edgeBend) * abs(offset))
        let eased = (offset < 0 ? -magnitude : magnitude) * tuning.genie
        return eased >= 0 ? eased : 0.75 * eased
    }

    private var response: Double { appearing ? tuning.openResponse : tuning.response }
    private var damping: Double { appearing ? tuning.openDamping : tuning.damping }
    private var spread: Double { appearing ? tuning.openSpread : tuning.spread }

    /// The response of the slowest row, the one beside the source.
    private var slowestResponse: Double { response * (1 + spread * abs(bend)) }

    /// When the slowest row is within 0.1% of rest.
    private var duration: Double {
        let w = 2 * Double.pi / slowestResponse
        // Critically damped: about 1.47 responses. Underdamped: the
        // envelope's decay, e^(-ζωt) = 0.001.
        return damping >= 1 ? slowestResponse * 1.47 : 6.9 / (damping * w)
    }

    var body: some View {
        TimelineView(.animation(paused: finished)) { context in
            let t = start.map { context.date.timeIntervalSince($0) } ?? 0
            let time = reduceMotion ? duration : min(t, duration)
            picture
                .distortionEffect(
                    ShaderLibrary.peekWarp(
                        .float(time),
                        .float4(paddedTarget.minX, paddedTarget.minY, paddedTarget.width, paddedTarget.height),
                        .float4(paddedSource.minX, paddedSource.minY, paddedSource.width, paddedSource.height),
                        .float(response),
                        .float(damping),
                        .float(appearing ? bend : -bend),
                        .float(spread),
                        .float(appearing ? 1 : 0)
                    ),
                    maxSampleOffset: CGSize(width: max(paddedTarget.maxX, source.maxX),
                                            height: max(paddedTarget.maxY, source.maxY))
                )
                .opacity(opacity(at: time))
                .onChange(of: t >= duration) { _, done in
                    guard done, !finished else { return }
                    finished = true
                    completion()
                }
        }
        .task {
            if reduceMotion {
                finished = true
                completion()
                return
            }
            // The first frame builds the window and compiles the shader;
            // starting the clock after it keeps that time from eating the
            // start of the motion.
            try? await Task.sleep(for: .milliseconds(34))
            start = .now
        }
    }

    private var picture: some View {
        ZStack(alignment: .topLeading) {
            Color.clear
            Image(nsImage: image)
                .resizable()
                .frame(width: target.width, height: target.height)
                .clipShape(.rect(cornerRadius: QuickLookController.cornerRadius, style: .continuous))
                // Dia's card shadow; drawn into the picture, it travels and
                // shrinks with the card.
                .shadow(color: .black.opacity(0.35), radius: 12, y: 6)
                .offset(x: target.minX, y: target.minY)
        }
    }

    /// Opening shows the card at once, as the row lifting out. Closing fades
    /// it over the last part of the way, once every row is 60% home.
    private func opacity(at time: Double) -> Double {
        guard !appearing else { return 1 }
        // The slowest row decides: the fade waits until it too is 60% home.
        let w = 2 * Double.pi / slowestResponse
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

/// A floating, borderless panel above the library. It never becomes key, so
/// Space and the arrow keys keep reaching the font list.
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
        // The controller zooms the panel in and out itself.
        animationBehavior = .none
    }

    override var canBecomeKey: Bool { false }
}

/// The panel's content: the first selected font's specimen page, in the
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

    /// The first selected row in list order: a family shows its preview
    /// style, and a style row shows its own face.
    private var selected: (family: FontFamily, face: FontFace?)? {
        viewState.selectedComparisonFaces(catalog: catalog).first
    }

    var body: some View {
        let selected = selected
        let family = selected?.family
        let face = selected?.face
            ?? family?.faces.first { $0.id == chosenFaceID }
            ?? family?.previewFace
        Group {
            if let family, let face {
                ScrollView {
                    SpecimenPage(
                        face: face,
                        text: settings.effectivePreviewText(for: family, entered: viewState.previewText),
                        variations: settings.variationValues(for: face),
                        textColor: textColor
                    )
                    // Clears the bar above.
                    .padding(.top, 44)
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
        .onChange(of: viewState.selection) { chosenFaceID = nil }
    }

    private var textColor: Color {
        settings.previewTextColor ?? Color(nsColor: .labelColor)
    }

    private var canvasColor: Color {
        settings.previewBackgroundColor ?? Color(nsColor: .windowBackgroundColor)
    }

    /// How far down the progressive blur reaches: through the bar's 44 pt,
    /// then fading out below it.
    static let blurHeight: CGFloat = 80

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

            if let url = face?.fileURL {
                barButton(String(localized: "Show in Finder"), systemImage: "folder", order: 2) {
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
                .font(.system(size: 11, weight: .semibold))
                .frame(width: 26, height: 26)
                .contentShape(.circle)
        }
        .buttonStyle(.plain)
        .glassEffect(.regular.interactive(), in: .circle)
        .help(title)
        .accessibilityLabel(title)
        // Pops in from 40%, as Dia's peek controls do, 50 ms apart.
        .scaleEffect(chrome.controlsShown ? 1 : 0.4)
        .opacity(chrome.controlsShown ? 1 : 0)
        .animation(
            chrome.controlsShown
                ? .spring(duration: 0.32, bounce: 0.3).delay(Double(order) * 0.05)
                : nil,
            value: chrome.controlsShown
        )
    }
}

/// The specimen page: the text set large, then the same text in one line at
/// each size of the waterfall.
private struct SpecimenPage: View {
    static let specimenSize: CGFloat = 72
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
