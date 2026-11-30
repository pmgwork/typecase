import SwiftUI

/// Assigns the live width before asking either child's contents to lay out.
/// Intrinsic text/table widths cannot push the adjacent column offscreen.
struct LiveColumnSplit<Main: View, Trailing: View>: View {
    let trailingWidth: () -> CGFloat
    @ViewBuilder let main: Main
    @ViewBuilder let trailing: Trailing

    var body: some View {
        GeometryReader { geometry in
            let width = min(max(0, trailingWidth()), geometry.size.width)
            let liveMainWidth = max(0, geometry.size.width - width)
            HStack(spacing: 0) {
                main
                    .frame(width: liveMainWidth, height: geometry.size.height, alignment: .topLeading)
                    .clipped()
                trailing
                    .frame(width: width, height: geometry.size.height, alignment: .topLeading)
                    .clipped()
            }
            .frame(width: geometry.size.width, height: geometry.size.height, alignment: .leading)
        }
    }
}
