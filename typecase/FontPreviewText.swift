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

/// Canvas stays a SwiftUI drawing surface, so the existing header blur works.
private struct CachedLineSpecimen: View {
    let layout: CachedSpecimenLine
    let text: String
    let color: Color?
    @Environment(\.self) private var environment

    var body: some View {
        let ink = (color ?? Color(nsColor: .labelColor)).resolve(in: environment)
        Canvas { context, size in
            guard let line = layout.fitting(size.width) else { return }
            context.withCGContext { cg in
                cg.setFillColor(CGColor(red: CGFloat(ink.red), green: CGFloat(ink.green),
                                        blue: CGFloat(ink.blue), alpha: CGFloat(ink.opacity)))
                let width = CGFloat(CTLineGetTypographicBounds(line, nil, nil, nil))
                let x = environment.layoutDirection == .rightToLeft ? max(0, size.width - width) : 0
                let baseline = (size.height - layout.ascent - layout.descent) / 2 + layout.ascent
                cg.translateBy(x: x, y: baseline)
                cg.scaleBy(x: 1, y: -1)
                cg.textMatrix = .identity
                CTLineDraw(line, cg)
            }
        }
        .clipped()
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(Text(text))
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
