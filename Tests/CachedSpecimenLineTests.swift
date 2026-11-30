import AppKit
import CoreText
import SwiftUI

@MainActor private final class WidthProbe {
    var widths: [CGFloat] = []
    var height: CGFloat = 0
}

private struct WrappingSpecimenProbe: View {
    let probe: WidthProbe
    var body: some View {
        FontPreviewText(text: "A sample that wraps", postScriptName: "Helvetica", fileURL: nil,
                        size: 32, lines: 2, fixedHeight: false, fillsWidth: true, cachesSingleLine: true)
            .onGeometryChange(for: CGFloat.self) { $0.size.height } action: { probe.height = $0 }
            .frame(maxHeight: .infinity, alignment: .top)
    }
}

private struct SpecimenProbe: View {
    let probe: WidthProbe
    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            ForEach(["Hamburgefonts office ffi 123", "永国東字 あいうえお アイウエオ", "مرحبا بالعالم 👩🏽‍💻"], id: \.self) { text in
                FontPreviewText(text: text, postScriptName: "Helvetica", fileURL: nil,
                                size: 32, textColor: .black, cachesSingleLine: true)
            }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
        .background(.white)
        .onGeometryChange(for: CGFloat.self) { $0.size.width } action: { probe.widths.append($0) }
    }
}

@main struct CachedSpecimenLineTests {
    @MainActor static func main() throws {
        _ = NSApplication.shared
        let text = "Hamburgefonts office ffi 日本語 👩🏽‍💻"
        func resolve(_ size: CGFloat = 32) -> CachedSpecimenLine {
            CachedSpecimenLine.resolve(text: text, name: "Helvetica", fileURL: nil, size: size, variations: nil)
        }
        let original = resolve()
        var truncatedLines: [ObjectIdentifier] = []
        for width in stride(from: CGFloat(500), through: 100, by: -1) {
            precondition(resolve() === original, "Width changes must reuse the shaped text")
            if let line = original.fitting(width) {
                precondition(CTLineGetTypographicBounds(line, nil, nil, nil) <= Double(width) + 0.1,
                             "A narrow viewport must not draw the untruncated wide line")
                if line !== original.line, truncatedLines.last != ObjectIdentifier(line) {
                    truncatedLines.append(ObjectIdentifier(line))
                }
            }
        }
        precondition(truncatedLines.count <= text.count,
                     "A live resize must reshape a truncated specimen per cut, not per pixel")
        precondition(original.fitting(original.width + 1) === original.line,
                     "Widening must restore the full specimen")
        precondition(original.fitting(0) == nil)
        precondition(resolve(48) !== original && resolve(48).width > original.width)
        FontResolver.shared.invalidate()
        precondition(resolve() !== original, "Font activation/file changes must invalidate shaped text")

        let probe = WidthProbe()
        let host = NSHostingView(rootView: SpecimenProbe(probe: probe))
        host.sizingOptions = []
        for width in stride(from: 600, through: 200, by: -20) {
            host.frame = NSRect(x: 0, y: 0, width: width, height: 180)
            host.layoutSubtreeIfNeeded()
            RunLoop.main.run(until: Date(timeIntervalSinceNow: 0.01))
        }
        precondition(Set(probe.widths).count >= 20 && probe.widths.last == 200,
                     "Live resizing must reach the specimen at intermediate widths")
        host.frame = NSRect(x: 0, y: 0, width: 500, height: 180)
        host.layoutSubtreeIfNeeded()
        RunLoop.main.run(until: Date(timeIntervalSinceNow: 0.05))
        let wrapping = WidthProbe()
        let wrappingHost = NSHostingView(rootView: WrappingSpecimenProbe(probe: wrapping))
        wrappingHost.sizingOptions = []
        func resizeWrapping(_ width: CGFloat) {
            wrappingHost.frame = NSRect(x: 0, y: 0, width: width, height: 180)
            wrappingHost.layoutSubtreeIfNeeded()
            RunLoop.main.run(until: Date(timeIntervalSinceNow: 0.03))
        }
        resizeWrapping(600)
        let singleLineHeight = wrapping.height
        resizeWrapping(160)
        precondition(wrapping.height > singleLineHeight,
                     "Comparison specimens must continue wrapping while their viewport narrows")
        resizeWrapping(600)
        precondition(wrapping.height == singleLineHeight, "Widening must remove the extra wrapped line")
        print("PASS: shaped text reuse, narrow/wide specimens, font revision invalidation and live intermediate-width layout")
        print("PASS: comparison specimens wrap and unwrap during live resizing")
    }
}
