import AppKit
import CoreText
import SwiftUI

struct FontPreviewText: View {
    let text: String
    let postScriptName: String?
    let fileURL: URL?
    let size: CGFloat
    var lines = 1
    /// Variable-font axis values to render this face with.
    var variations: [UInt32: Double]? = nil
    /// The specimen colors chosen from the toolbar. `nil` keeps the system
    /// colors, so selection emphasis and appearance changes stay native.
    var backgroundColor: Color? = nil
    var textColor: Color? = nil
    /// Lists keep every row the height of `lines` lines; Quick Look's comparison
    /// lets a short specimen take one line and a long one wrap up to `lines`.
    var fixedHeight = true
    /// Stretches the specimen (and its color block) across the available width.
    var fillsWidth = false
    var cachesSingleLine = false

    var body: some View {
        if let backgroundColor {
            specimen
                .padding(.horizontal, fillsWidth ? 16 : 12)
                .padding(.vertical, fillsWidth ? 10 : 6)
                .background(backgroundColor, in: RoundedRectangle(cornerRadius: 8, style: .continuous))
        } else {
            specimen
        }
    }

    @ViewBuilder
    private var specimen: some View {
        if cachesSingleLine, fixedHeight, lines == 1,
           !text.contains(where: { $0.isNewline }) {
            CachedLineSpecimen(
                layout: CachedSpecimenLine.resolve(text: text, name: postScriptName, fileURL: fileURL,
                                                  size: size, variations: variations),
                text: text, color: textColor
            )
            .frame(height: size * 1.5)
        } else {
            standardSpecimen
        }
    }

    @ViewBuilder
    private var standardSpecimen: some View {
        let text = Text(text)
            .font(previewFont)
            .lineLimit(lines)
            .truncationMode(.tail)
            .multilineTextAlignment(.leading)
            .modifier(SpecimenTextColor(color: textColor))
        if fixedHeight {
            text
                .frame(height: size * 1.5 * CGFloat(lines), alignment: .leading)
                .frame(maxWidth: fillsWidth ? .infinity : nil, alignment: .leading)
        } else {
            text
                .lineSpacing(size * 0.3)
                .fixedSize(horizontal: false, vertical: true)
                .frame(minHeight: size * 1.5, alignment: .leading)
                .frame(maxWidth: fillsWidth ? .infinity : nil, alignment: .leading)
        }
    }

    private var previewFont: Font {
        FontResolver.shared.previewFont(
            postScriptName: postScriptName,
            fileURL: fileURL,
            size: size,
            variations: variations
        )
    }
}

extension EnvironmentValues {
    @Entry var isColumnRevealing = false
    @Entry var specimenViewport: SpecimenViewport? = nil
}

/// A table-local measurement, like the frame used for inspector transitions.
/// Recording a draw must not invalidate the table or the other visible rows.
@MainActor final class SpecimenViewport {
    var last: CachedSpecimenLine.Viewport?
}

/// Cached image keeps Core Text from re-rasterizing on every live-resize
/// frame, while staying a SwiftUI surface so the header blur still applies.
private struct CachedLineSpecimen: View {
    let layout: CachedSpecimenLine
    let text: String
    let color: Color?
    @Environment(\.self) private var environment

    var body: some View {
        let ink = (color ?? Color(nsColor: .labelColor)).resolve(in: environment)
        if environment.layoutDirection == .rightToLeft {
            Canvas { context, size in
                guard let line = layout.fitting(size.width) else { return }
                context.withCGContext { cg in
                    cg.setFillColor(CGColor(red: CGFloat(ink.red), green: CGFloat(ink.green),
                                            blue: CGFloat(ink.blue), alpha: CGFloat(ink.opacity)))
                    let drawing = layout.placement(of: line, height: size.height)
                    let x = max(-drawing.left, size.width - drawing.right)
                    cg.translateBy(x: x, y: size.height - drawing.baseline)
                    cg.scaleBy(x: drawing.factor, y: -drawing.factor)
                    cg.textMatrix = .identity
                    CTLineDraw(line, cg)
                }
            }
            .clipped()
            .accessibilityElement(children: .ignore)
            .accessibilityLabel(Text(text))
        } else {
            let scale = max(1, environment.displayScale)
            GeometryReader { proxy in
                let available = proxy.size.width
                let height = proxy.size.height
                let _ = environment.specimenViewport?.last = CachedSpecimenLine.Viewport(
                    width: available, height: height, red: ink.red, green: ink.green,
                    blue: ink.blue, alpha: ink.opacity, scale: scale
                )
                if let cgImage = layout.image(
                    fitting: available, height: height,
                    red: ink.red, green: ink.green, blue: ink.blue, alpha: ink.opacity, scale: scale
                ) {
                    Image(decorative: cgImage, scale: scale)
                        .frame(width: available, height: height, alignment: .leading)
                        .clipped()
                }
            }
            .accessibilityElement(children: .ignore)
            .accessibilityLabel(Text(text))
        }
    }
}

/// Applies a fixed text color only when one was chosen; without one the text
/// keeps following the system, including the list's selection emphasis.
struct SpecimenTextColor: ViewModifier {
    let color: Color?

    func body(content: Content) -> some View {
        if let color {
            content.foregroundStyle(color)
        } else {
            content
        }
    }
}
