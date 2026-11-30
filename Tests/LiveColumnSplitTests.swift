import AppKit
import Observation
import SwiftUI

@MainActor @Observable private final class SplitProbe {
    var trailingWidth: CGFloat = 0
    var mainOrigin: CGFloat = -1
    var mainWidth: CGFloat = -1
    var trailingOrigin: CGFloat = -1
}

private struct SplitProbeView: View {
    let probe: SplitProbe
    var body: some View {
        LiveColumnSplit(trailingWidth: { probe.trailingWidth }) {
            // Takes the width the column is laid out at.
            Color.clear
                .onGeometryChange(for: CGFloat.self) { $0.size.width } action: { probe.mainWidth = $0 }
                .overlay(alignment: .topLeading) {
                    // Model a table or heading whose intrinsic width exceeds its slot.
                    Color.red.frame(minWidth: 1200)
                        .onGeometryChange(for: CGFloat.self) { $0.frame(in: .global).minX } action: {
                            probe.mainOrigin = $0
                        }
                }
        } trailing: {
            Color.blue.frame(minWidth: 320)
                .onGeometryChange(for: CGFloat.self) { $0.frame(in: .global).minX } action: {
                    probe.trailingOrigin = $0
                }
        }
    }
}

@main struct LiveColumnSplitTests {
    @MainActor static func main() {
        _ = NSApplication.shared
        let probe = SplitProbe()
        let host = NSHostingView(rootView: SplitProbeView(probe: probe))
        host.sizingOptions = []
        for windowWidth: CGFloat in [700, 1000] {
            host.frame = NSRect(x: 0, y: 0, width: windowWidth, height: 400)
            for width in Array(stride(from: CGFloat(0), through: 320, by: 16))
                + Array(stride(from: CGFloat(304), through: 0, by: -16)) {
                probe.trailingWidth = width
                host.layoutSubtreeIfNeeded()
                RunLoop.main.run(until: Date(timeIntervalSinceNow: 0.01))
                precondition(abs(probe.mainOrigin) < 0.01,
                             "Oversized contents must not shift the library left during a reveal")
                precondition(abs(probe.mainWidth - (windowWidth - width)) < 0.01,
                             "The library must track its live width on every reveal frame")
                precondition(abs(probe.trailingOrigin - (windowWidth - width)) < 0.01,
                             "The inspector must stay inside its assigned live column")
            }
        }
        print("PASS: oversized content stays left-aligned and both columns track their live bounds while opening and closing")
    }
}
