import SwiftUI

/// Where a progressive blur measures its distance from.
nonisolated enum ProgressiveBlurEdge: Sendable {
    /// The window's top edge: content passing under the toolbar blurs.
    case window
    /// The library panel's top edge: rows passing behind its controls blur.
    case libraryList
    /// The top edge of the enclosing scroll view.
    case scrollView
}

extension View {
    /// Blurs this view more strongly the closer it is to the top edge, with
    /// no step between strengths (see `ProgressiveBlur.metal`). Only a view
    /// inside the blurred band is drawn through the shader.
    ///
    /// The shader rasterizes the view, so apply it to SwiftUI-drawn content
    /// only, never around AppKit-backed controls.
    func progressiveTopBlur(
        from edge: ProgressiveBlurEdge = .window,
        height: CGFloat,
        radius: CGFloat = 14,
        isEnabled: Bool = true
    ) -> some View {
        modifier(ProgressiveTopBlurModifier(edge: edge, height: height, radius: radius, isEnabled: isEnabled))
    }
}

private struct ProgressiveTopBlurModifier: ViewModifier {
    let edge: ProgressiveBlurEdge
    let height: CGFloat
    let radius: CGFloat
    let isEnabled: Bool
    @Environment(\.isColumnRevealing) private var isColumnRevealing

    func body(content: Content) -> some View {
        let listTop = ProgressiveBlur.listTop
        let enabled = isEnabled && !isColumnRevealing
        return content.visualEffect { content, proxy in
            let top = switch edge {
            case .window: proxy.frame(in: .global).minY
            case .libraryList: proxy.frame(in: .global).minY - listTop
            case .scrollView: proxy.frame(in: .scrollView).minY
            }
            return content.layerEffect(
                ShaderLibrary.progressiveBlur(.float(top), .float(height), .float(radius)),
                maxSampleOffset: CGSize(width: radius, height: radius),
                isEnabled: enabled && top < height && top + proxy.size.height + radius > 0
            )
        }
    }
}

enum ProgressiveBlur {
    /// The band under a window toolbar: strongest behind the toolbar, then
    /// fading out over about as much again below it.
    static let toolbarHeight: CGFloat = 96

    /// Blur only behind the control band: strongest at the panel's top,
    /// fading to zero at the controls' lower edge.
    static var listBand: CGFloat { LibraryPanel.headerHeight }

    /// The sidebar's band under the window buttons: its rows scroll up to
    /// the window's top and blur behind the buttons.
    static var sidebarBand: CGFloat { LibraryPanel.margin + LibraryPanel.headerHeight }

    /// The list viewport reaches the panel's top, measured from the window.
    static var listTop: CGFloat { LibraryPanel.margin }
}
