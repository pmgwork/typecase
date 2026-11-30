import AppKit
import SwiftUI
import os

// MARK: - Column

/// The sidebar column: rows on the window's own background, beside the
/// library's panel. The user widens or narrows it from the panel's edge,
/// and it slides away when hidden, leaving the panel's margin in its place.
struct SidebarColumn<Content: View>: View {
    static var minWidth: CGFloat { 190 }
    static var maxWidth: CGFloat { 260 }

    @Binding var width: Double
    let reveal: PanelReveal
    @ViewBuilder let content: Content
    @State private var dragStartWidth: Double?

    var body: some View {
        let width = CGFloat(width)
        let progress = reveal.value
        HStack(spacing: 0) {
            content
                .frame(width: width)
                .frame(maxHeight: .infinity)
                .background {
                    if !reveal.isMoving {
                        Rectangle()
                            .fill(.white)
                            .colorEffect(ShaderLibrary.sidebarGrain())
                            .opacity(0.045)
                            .allowsHitTesting(false)
                            .accessibilityHidden(true)
                    }
                }
                // Hiding narrows the column instead of removing it, so the
                // library widens in step and the rows slide out from under the edge.
                .frame(width: width * progress, alignment: .trailing)
                .clipped()
                .allowsHitTesting(reveal.isVisible)
                .accessibilityHidden(!reveal.isVisible)
            // A hidden sidebar leaves the panel's margin on this side too.
            Color.clear.frame(width: LibraryPanel.margin * (1 - progress))
        }
        .overlay(alignment: .trailing) { if reveal.isSettledVisible { resizeHandle } }
    }

    private var resizeHandle: some View {
        Color.clear
            .frame(width: 8)
            .contentShape(Rectangle())
            .offset(x: 4)
            .padding(.bottom, LibraryPanel.margin)
            .pointerStyle(.frameResize(position: .trailing))
            .gesture(
                DragGesture(minimumDistance: 1, coordinateSpace: .global)
                    .onChanged { drag in
                        let start = dragStartWidth ?? self.width
                        dragStartWidth = start
                        self.width = min(max(start + drag.translation.width, Self.minWidth), Self.maxWidth)
                    }
                    .onEnded { _ in dragStartWidth = nil }
            )
            .ignoresSafeArea()
    }
}

/// The library's panel: inset from the window's edges on the sidebar's
/// background, with rounded corners, like a sheet of paper on a desk.
enum LibraryPanel {
    static let margin: CGFloat = 6
    static let cornerRadius: CGFloat = 12
    /// The band at the panel's top that holds the library's controls.
    static let headerHeight: CGFloat = 52
}

extension View {
    /// Sets the view in the library's panel: inset from the window's edges
    /// on the sidebar's background, with rounded corners.
    func libraryPanel(edgeColor: Color) -> some View {
        let shape = RoundedRectangle(cornerRadius: LibraryPanel.cornerRadius, style: .continuous)
        return clipShape(shape)
            .overlay { shape.strokeBorder(edgeColor, lineWidth: 1).allowsHitTesting(false) }
            .padding([.top, .bottom, .trailing], LibraryPanel.margin)
    }
}

/// The specimen shade when a canvas color is chosen, otherwise the system
/// sidebar material.
struct SidebarBackground: View {
    let color: Color?

    var body: some View {
        if let color {
            color.mix(with: color.specimenColorScheme == .dark ? .white : .black, by: 0.05, in: .device)
        } else {
            SidebarMaterial()
        }
    }
}

private struct SidebarMaterial: NSViewRepresentable {
    func makeNSView(context: Context) -> NSVisualEffectView {
        let view = NSVisualEffectView()
        view.material = .sidebar
        view.blendingMode = .behindWindow
        view.state = .followsWindowActiveState
        return view
    }

    func updateNSView(_ view: NSVisualEffectView, context: Context) {}
}

// MARK: - Rows

/// What every sidebar row shares: the selection highlight, hover and drop
/// shading, and selecting on mouse down.
struct SidebarRowStyle {
    var ink: Color
    var highlighted: LibrarySelection?
    var isFocused: Bool

    /// Rows and their shading sit this far in from the column's edges.
    static let inset: CGFloat = 10
    static let height: CGFloat = 32
    static let cornerRadius: CGFloat = 8
    /// Room before the icon for a disclosure chevron.
    static let gutter: CGFloat = 16
    /// How far each folder level is indented.
    static let indent: CGFloat = 14
}

extension EnvironmentValues {
    @Entry var sidebarRowStyle: SidebarRowStyle?
}

struct SidebarRow<Label: View, Accessory: View>: View {
    @Environment(\.sidebarRowStyle) private var style
    let selection: LibrarySelection
    var depth = 0
    var disclosure: Binding<Bool>?
    /// The row's name, for the disclosure button's label.
    var title = ""
    var badge: Int = 0
    let select: () -> Void
    @ViewBuilder let label: Label
    @ViewBuilder var accessory: Accessory
    @State private var isHovered = false
    @State private var isPressing = false

    private var isSelected: Bool { style?.highlighted == selection }

    var body: some View {
        HStack(spacing: 0) {
            Color.clear.frame(width: CGFloat(depth) * SidebarRowStyle.indent, height: 1)
            disclosureControl
                .frame(width: SidebarRowStyle.gutter)
            HStack(spacing: 6) {
                // Only SwiftUI-drawn parts blur under the window buttons; the
                // accessory may hold AppKit controls the shader cannot draw.
                label
                    .fontWeight(isSelected ? .semibold : .regular)
                    .lineLimit(1)
                    .progressiveTopBlur(from: .window, height: ProgressiveBlur.sidebarBand)
                Spacer(minLength: 4)
                accessory
                if badge > 0 {
                    Text(verbatim: "\(badge)")
                        .font(.system(size: 11))
                        .monospacedDigit()
                        .foregroundStyle((style?.ink ?? .primary).opacity(0.55))
                        .progressiveTopBlur(from: .window, height: ProgressiveBlur.sidebarBand)
                }
            }
            .frame(maxHeight: .infinity)
            .contentShape(Rectangle())
            .accessibilityElement(children: .combine)
            .accessibilityAddTraits(isSelected ? [.isButton, .isSelected] : .isButton)
            .accessibilityAction { select() }
            // Selects on mouse down, as a source list does.
            .simultaneousGesture(DragGesture(minimumDistance: 0).onChanged { _ in
                guard !isPressing else { return }
                isPressing = true
                select()
            }.onEnded { _ in isPressing = false })
        }
        .padding(.trailing, 8)
        .frame(height: SidebarRowStyle.height)
        .background {
            shading.progressiveTopBlur(from: .window, height: ProgressiveBlur.sidebarBand)
        }
        .padding(.horizontal, SidebarRowStyle.inset)
        .onHover { isHovered = $0 }
    }

    @ViewBuilder private var disclosureControl: some View {
        if let disclosure {
            Button {
                withAnimation(SidebarMotion.disclosure) { disclosure.wrappedValue.toggle() }
            } label: {
                Image(systemName: "chevron.right")
                    .font(.system(size: 10, weight: .semibold))
                    .rotationEffect(.degrees(disclosure.wrappedValue ? 90 : 0))
                    .frame(width: SidebarRowStyle.gutter, height: SidebarRowStyle.height)
                    .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .foregroundStyle((style?.ink ?? .primary).opacity(0.5))
            .accessibilityLabel(disclosure.wrappedValue ? String(localized: "Collapse \(title)") : String(localized: "Expand \(title)"))
        } else {
            Color.clear
        }
    }

    @ViewBuilder private var shading: some View {
        let ink = style?.ink ?? .primary
        let shape = RoundedRectangle(cornerRadius: SidebarRowStyle.cornerRadius, style: .continuous)
        ZStack {
            shape.fill(ink.opacity(isHovered && !isSelected ? 0.05 : 0))
            if isSelected, let style {
                shape.fill(ink.opacity(style.isFocused ? 0.16 : 0.1))
            }
        }
    }
}

extension SidebarRow where Accessory == EmptyView {
    init(
        selection: LibrarySelection,
        depth: Int = 0,
        disclosure: Binding<Bool>? = nil,
        title: String = "",
        badge: Int = 0,
        select: @escaping () -> Void,
        @ViewBuilder label: () -> Label
    ) {
        self.init(selection: selection, depth: depth, disclosure: disclosure, title: title,
                  badge: badge, select: select, label: label, accessory: { EmptyView() })
    }
}

/// Marks a row as where fonts added to `target` fly to.
struct SidebarAddAnchor: NSViewRepresentable {
    let target: SidebarAddTarget

    func makeNSView(context: Context) -> Anchor { Anchor() }

    func updateNSView(_ view: Anchor, context: Context) {
        view.target = target
        view.register()
    }

    final class Anchor: NSView {
        var target: SidebarAddTarget?

        override func viewDidMoveToWindow() {
            super.viewDidMoveToWindow()
            register()
        }

        func register() {
            if let target, window != nil { AddFeedback.register(self, for: target) }
        }

        override func hitTest(_ point: NSPoint) -> NSView? { nil }
    }
}

// MARK: - Window chrome

/// The sidebar toggle, first among the library's controls, in the same
/// glass circle as the filter and inspector buttons.
struct SidebarToggle: View {
    @Binding var isVisible: Bool
    let ink: Color

    var body: some View {
        Button {
            isVisible.toggle()
        } label: {
            Image(systemName: "sidebar.left")
                .font(.system(size: 15))
                .frame(width: 36, height: 36)
                .contentShape(Circle())
        }
        .buttonStyle(.plain)
        .foregroundStyle(ink)
        .glassEffect(.regular.interactive(), in: .circle)
        .help(isVisible ? String(localized: "Hide Sidebar") : String(localized: "Show Sidebar"))
        .accessibilityLabel(isVisible ? String(localized: "Hide Sidebar") : String(localized: "Show Sidebar"))
    }
}

/// The window's close, minimize, and zoom buttons, carried in the sidebar
/// rather than the title bar, so they slide away with the sidebar and come
/// back with it, cut off at its edge like its rows. They stay AppKit's own
/// buttons; this view only holds them, and tells them when the pointer is
/// over the group so they show their symbols, as the title bar does.
///
/// In full screen the system shows the buttons in its own title bar, so
/// they are handed back for it and taken again afterwards.
struct WindowButtons: NSViewRepresentable {
    func makeNSView(context: Context) -> Host { Host() }
    func updateNSView(_ host: Host, context: Context) {}

    /// The three buttons side by side, as AppKit spaces them.
    static let size = CGSize(width: 60, height: 16)

    func sizeThatFits(_ proposal: ProposedViewSize, nsView: Host, context: Context) -> CGSize? {
        Self.size
    }

    final class Host: NSView {
        private static let kinds: [NSWindow.ButtonType] = [.closeButton, .miniaturizeButton, .zoomButton]
        private var observers: [NSObjectProtocol] = []
        /// Where each button lived, to hand it back.
        private var homes: [(button: NSButton, superview: NSView, frame: NSRect)] = []
        /// One slot per button, holding it at its place.
        private var slots: [Slot] = []
        fileprivate var isPointerInside = false

        override var isFlipped: Bool { true }

        override func viewDidMoveToWindow() {
            super.viewDidMoveToWindow()
            observers.forEach(NotificationCenter.default.removeObserver)
            observers = []
            guard let window else { return }
            take(from: window)
            observers = [
                NotificationCenter.default.addObserver(
                    forName: NSWindow.willEnterFullScreenNotification, object: window, queue: .main
                ) { [weak self] _ in MainActor.assumeIsolated { self?.handBack() } },
                NotificationCenter.default.addObserver(
                    forName: NSWindow.didExitFullScreenNotification, object: window, queue: .main
                ) { [weak self, weak window] _ in
                    MainActor.assumeIsolated { if let window { self?.take(from: window) } }
                },
            ]
            // AppKit puts the buttons back at the system's place when it
            // rebuilds the title bar: after SwiftUI applies the window's
            // style, and when the window becomes or stops being key or main.
            // Checked on each of those and on every window update, which is
            // cheap, and once more after AppKit has finished its own pass.
            let rebuilds: [Notification.Name] = [
                NSWindow.didUpdateNotification,
                NSWindow.didBecomeKeyNotification, NSWindow.didResignKeyNotification,
                NSWindow.didBecomeMainNotification, NSWindow.didResignMainNotification,
                NSWindow.didChangeOcclusionStateNotification,
            ]
            observers += rebuilds.map { name in
                NotificationCenter.default.addObserver(forName: name, object: window, queue: .main) { [weak self, weak window] _ in
                    MainActor.assumeIsolated {
                        guard let window else { return }
                        self?.retakeIfReplaced(in: window)
                        // Not after updates: they come every pass of the run
                        // loop, which the follow-up would keep busy.
                        guard name != NSWindow.didUpdateNotification else { return }
                        DispatchQueue.main.async { [weak self, weak window] in
                            if let window { self?.retakeIfReplaced(in: window) }
                        }
                    }
                }
            }
        }

        fileprivate func retakeIfReplaced(in window: NSWindow) {
            guard !homes.isEmpty, !window.styleMask.contains(.fullScreen) else { return }
            let current = Self.kinds.compactMap(window.standardWindowButton)
            // Only buttons back in the title bar count: a button in another
            // host's slot belongs to that host, and taking it back would
            // have the two trade it on every update.
            guard current.contains(where: { !($0.superview is Slot) }) else { return }
            // The window's buttons are fresh ones, or were put back into the
            // title bar; take them again.
            slots.forEach { $0.removeFromSuperview() }
            slots = []
            homes = []
            take(from: window)
        }

        private func take(from window: NSWindow) {
            guard homes.isEmpty, !window.styleMask.contains(.fullScreen) else { return }
            let buttons = Self.kinds.compactMap(window.standardWindowButton)
            let left = buttons.map(\.frame.minX).min() ?? 0
            for button in buttons {
                guard let superview = button.superview else { continue }
                homes.append((button, superview, button.frame))
                let slot = Slot(button: button, x: button.frame.minX - left)
                button.removeFromSuperview()
                slot.addSubview(button)
                addSubview(slot)
                slots.append(slot)
            }
            needsLayout = true
        }

        private func handBack() {
            for home in homes {
                home.button.removeFromSuperview()
                home.superview.addSubview(home.button)
                home.button.frame = home.frame
            }
            slots.forEach { $0.removeFromSuperview() }
            slots = []
            homes = []
        }

        override func layout() {
            super.layout()
            for slot in slots {
                slot.place(centeredIn: bounds.height)
            }
        }

        // MARK: Pointer

        override func updateTrackingAreas() {
            super.updateTrackingAreas()
            trackingAreas.forEach(removeTrackingArea)
            addTrackingArea(NSTrackingArea(
                rect: bounds, options: [.mouseEnteredAndExited, .activeAlways, .inVisibleRect],
                owner: self, userInfo: nil
            ))
        }

        override func mouseEntered(with event: NSEvent) { setPointerInside(true) }
        override func mouseExited(with event: NSEvent) { setPointerInside(false) }

        private func setPointerInside(_ inside: Bool) {
            isPointerInside = inside
            slots.forEach { $0.button.needsDisplay = true }
        }
    }

    /// Holds one button at its place. AppKit keeps moving the zoom button
    /// within whatever holds it, and no frame given to it sticks; instead of
    /// fighting that, the slot follows the button inside itself, so the
    /// button always shows at the slot's corner.
    final class Slot: NSView {
        let button: NSButton
        private let x: CGFloat
        private var observer: NSObjectProtocol?

        init(button: NSButton, x: CGFloat) {
            self.button = button
            self.x = x
            super.init(frame: NSRect(origin: .zero, size: button.frame.size))
            button.postsFrameChangedNotifications = true
            observer = NotificationCenter.default.addObserver(
                forName: NSView.frameDidChangeNotification, object: button, queue: .main
            ) { [weak self] _ in MainActor.assumeIsolated { self?.follow() } }
        }

        required init?(coder: NSCoder) { fatalError() }

        override var isFlipped: Bool { true }

        func place(centeredIn height: CGFloat) {
            let size = button.frame.size
            frame = NSRect(x: x, y: ((height - size.height) / 2).rounded(), width: size.width, height: size.height)
            follow()
        }

        private func follow() {
            if bounds.origin != button.frame.origin { setBoundsOrigin(button.frame.origin) }
        }

        override func viewWillDraw() {
            follow()
            super.viewWillDraw()
        }

        /// AppKit takes the button back into the title bar now and then,
        /// even with the window idle; the host takes it again right after.
        override func willRemoveSubview(_ subview: NSView) {
            super.willRemoveSubview(subview)
            guard subview === button else { return }
            DispatchQueue.main.async { [weak self] in
                guard let host = self?.superview as? Host, let window = host.window else { return }
                host.retakeIfReplaced(in: window)
            }
        }

        /// Asked by the button, as of its title bar, whether to show its symbol.
        @objc func _mouseInGroup(_ button: NSButton) -> Bool {
            (superview as? Host)?.isPointerInside ?? false
        }
    }
}

/// Empty chrome that moves the window when dragged, as a title bar does.
struct WindowDragArea: View {
    var body: some View {
        Color.clear
            .contentShape(Rectangle())
            .gesture(WindowDragGesture())
            .allowsWindowActivationEvents(true)
    }
}

// MARK: - Visibility command

extension FocusedValues {
    @Entry var sidebarVisible: Binding<Bool>?
}

/// View ▸ Show Sidebar / Hide Sidebar, for the frontmost library window.
struct SidebarCommand: View {
    @FocusedValue(\.sidebarVisible) private var visible

    var body: some View {
        Button(visible?.wrappedValue == false ? String(localized: "Show Sidebar") : String(localized: "Hide Sidebar")) {
            visible?.wrappedValue.toggle()
        }
        .keyboardShortcut("b", modifiers: .command)
        .disabled(visible == nil)
    }
}

enum SidebarMotion {
    static let selection = Animation.smooth(duration: 0.22)
    static let disclosure = Animation.smooth(duration: 0.22)
}

// MARK: - Showing and hiding

/// How much of a column shows, from 0 (hidden) to 1, moved one display
/// frame at a time: the sidebar, the inspector, and the comparison panel.
/// A SwiftUI animation would only animate the SwiftUI column: AppKit views
/// beside it, such as the font list's table, jump to their final size at
/// once and leave a gap. The layout alone observes these ticks, keeping
/// column widths in step without rebuilding their page contents.
@MainActor
private final class PanelRevealClock: NSObject {
    static let shared = PanelRevealClock()
    private var link: CADisplayLink?
    private weak var hostView: NSView?
    private var entries: [ObjectIdentifier: WeakReveal] = [:]

    private struct WeakReveal {
        weak var reveal: PanelReveal?
    }

    func register(_ reveal: PanelReveal, in view: NSView) {
        entries[ObjectIdentifier(reveal)] = WeakReveal(reveal: reveal)
        ensureLink(in: view)
    }

    func unregister(_ reveal: PanelReveal) {
        entries.removeValue(forKey: ObjectIdentifier(reveal))
        compact()
    }

    private func compact() {
        entries = entries.filter { $0.value.reveal != nil }
        if entries.isEmpty {
            link?.invalidate()
            link = nil
            hostView = nil
        }
    }

    private func ensureLink(in view: NSView) {
        if link != nil, hostView === view { return }
        link?.invalidate()
        hostView = view
        let newLink = view.displayLink(target: self, selector: #selector(tick(_:)))
        let refreshRate = Float(view.window?.screen?.maximumFramesPerSecond ?? 60)
        newLink.preferredFrameRateRange = CAFrameRateRange(
            minimum: min(60, refreshRate), maximum: refreshRate, preferred: refreshRate
        )
        newLink.add(to: .main, forMode: .common)
        link = newLink
    }

    @objc private func tick(_ link: CADisplayLink) {
        var finished: [ObjectIdentifier] = []
        for (id, entry) in entries {
            guard let reveal = entry.reveal else {
                finished.append(id)
                continue
            }
            if reveal.step(link) {
                finished.append(id)
            }
        }
        for id in finished {
            entries.removeValue(forKey: id)
        }
        compact()
    }
}

@MainActor
@Observable
final class PanelReveal {
    static let duration: CFTimeInterval = 0.5

    private(set) var value: Double
    @ObservationIgnored private var target: Double
    /// Stored separately from `value` so child columns can react to open/close
    /// transitions without re-evaluating on every display frame.
    private(set) var isVisible: Bool
    private(set) var isSettledVisible: Bool
    private(set) var isMoving = false

    @ObservationIgnored private var start: CFTimeInterval?
    @ObservationIgnored private var from = 0.0
    @ObservationIgnored private var to = 0.0
    #if DEBUG
    @ObservationIgnored private let debugName: String
    @ObservationIgnored private var previousFrame: CFTimeInterval?
    @ObservationIgnored private var frameIntervals: [CFTimeInterval] = []
    private static let logger = Logger(subsystem: "TypeCase", category: "PanelReveal")
    #endif

    init(visible: Bool, name: String = "") {
        value = visible ? 1 : 0
        target = visible ? 1 : 0
        isVisible = visible
        isSettledVisible = visible
        #if DEBUG
        debugName = name
        #endif
    }

    func show(_ visible: Bool, in view: NSView?) {
        PanelRevealClock.shared.unregister(self)
        let target: Double = visible ? 1 : 0
        if self.target != target { self.target = target }
        guard let view, value != target else {
            value = target
            if isVisible != visible { isVisible = visible }
            if isSettledVisible != visible { isSettledVisible = visible }
            if isMoving { isMoving = false }
            return
        }
        from = value
        to = target
        start = nil
        if !isMoving { isMoving = true }
        if isSettledVisible { isSettledVisible = false }
        let nextVisible = visible || value > 0
        if isVisible != nextVisible { isVisible = nextVisible }
        #if DEBUG
        previousFrame = nil
        frameIntervals.removeAll(keepingCapacity: true)
        #endif
        PanelRevealClock.shared.register(self, in: view)
    }

    fileprivate func step(_ link: CADisplayLink) -> Bool {
        #if DEBUG
        if let previousFrame { frameIntervals.append(link.timestamp - previousFrame) }
        previousFrame = link.timestamp
        #endif
        let start = start ?? link.timestamp
        self.start = start
        let progress = min(1, (link.targetTimestamp - start) / Self.duration)
        value = from + (to - from) * Self.ease(progress)
        if progress >= 1 {
            value = to
            let finalVisible = to > 0
            if isVisible != finalVisible { isVisible = finalVisible }
            let finalSettled = to == 1
            if isSettledVisible != finalSettled { isSettledVisible = finalSettled }
            if isMoving { isMoving = false }
            #if DEBUG
            if let worst = frameIntervals.max(), !frameIntervals.isEmpty {
                let mean = frameIntervals.reduce(0, +) / Double(frameIntervals.count)
                Self.logger.notice("Panel[\(self.debugName, privacy: .public)] callbacks: \(1 / mean, privacy: .public) fps; longest interval: \(worst * 1000, privacy: .public) ms")
            }
            #endif
            return true
        }
        return false
    }

    /// Starts quickly and settles gently, like the system's split views:
    /// cubic-bezier(0.1, 0.8, 0.2, 1).
    private static let curve = UnitCurve.bezier(
        startControlPoint: UnitPoint(x: 0.1, y: 0.8),
        endControlPoint: UnitPoint(x: 0.2, y: 1)
    )

    private static func ease(_ t: Double) -> Double {
        curve.value(at: t)
    }
}
