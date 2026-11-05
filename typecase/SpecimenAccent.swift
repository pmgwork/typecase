import AppKit
import ObjectiveC
import SwiftUI

/// Gives AppKit's own focus rings and text carets the specimen text color
/// while a custom palette is on, so no system-blue ring or caret is left on
/// the canvas: the toolbar search fields, the preview-text field, and every
/// other text field or view.
///
/// AppKit reads these colors from `NSColor`'s class accessors when it draws,
/// so those accessors are replaced once with versions that return the ink.
/// With the system palette (`ink == nil`) they return the system's colors.
/// Menu highlights keep the accent color: menus draw their selected item's
/// text in white, which a light ink would hide.
@MainActor
enum SpecimenAccent {
    /// The specimen text color, or `nil` for the system palette.
    nonisolated(unsafe) static var ink: NSColor?
    /// The specimen background, when one is chosen.
    nonisolated(unsafe) static var canvas: NSColor?

    private static var installed = false

    static func install() {
        guard !installed else { return }
        installed = true
        // The system's ring is translucent; keep it about as strong.
        replace(#selector(getter: NSColor.keyboardFocusIndicatorColor)) { $0.withAlphaComponent(0.6) }
        replace(#selector(getter: NSColor.textInsertionPointColor)) { $0 }
        // Selected text: a translucent wash of the ink under the glyphs.
        replace(#selector(getter: NSColor.selectedTextBackgroundColor)) { $0.withAlphaComponent(0.3) }
    }

    /// Replaces a class color accessor with one that returns `ink`, adjusted,
    /// and falls back to the system's implementation without it.
    private static func replace(_ selector: Selector, adjust: @escaping (NSColor) -> NSColor) {
        guard let method = class_getClassMethod(NSColor.self, selector) else { return }
        typealias Getter = @convention(c) (AnyClass, Selector) -> NSColor
        let system = unsafeBitCast(method_getImplementation(method), to: Getter.self)
        let block: @convention(block) (AnyClass) -> NSColor = { cls in
            if let ink = SpecimenAccent.ink { return adjust(ink) }
            return system(cls, selector)
        }
        method_setImplementation(method, imp_implementationWithBlock(block))
    }
}

extension Color {
    /// The fill of a highlighted row in TypeCase's own pop-up lists: the
    /// specimen text color on a custom palette, the accent color otherwise.
    /// Pop-ups are hosted apart from the window, so they read the palette
    /// from `SpecimenAccent` rather than the environment.
    static var specimenHighlight: Color {
        SpecimenAccent.ink.map(Color.init(nsColor:)) ?? .accentColor
    }

    /// The label on `specimenHighlight`: the canvas color reads on the ink,
    /// as the specimens read the other way round.
    static var specimenHighlightLabel: Color {
        guard let ink = SpecimenAccent.ink else { return .white }
        if let canvas = SpecimenAccent.canvas { return Color(nsColor: canvas) }
        return Color(nsColor: ink).specimenColorScheme == .light ? .black : .white
    }
}
