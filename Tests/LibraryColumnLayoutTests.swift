import Foundation

@main struct LibraryColumnLayoutTests {
    static func main() {
        precondition(LibraryColumnLayout.shouldCollapseSidebar(available: 1300, sidebarWidth: 210, isComparing: true))
        precondition(!LibraryColumnLayout.shouldCollapseSidebar(available: 1400, sidebarWidth: 210, isComparing: true))
        precondition(LibraryColumnLayout.shouldCollapseSidebar(
            available: 1099, sidebarWidth: 210, isComparing: false),
            "Narrowing the ordinary library must close the sidebar before the window stops shrinking")
        precondition(!LibraryColumnLayout.shouldCollapseSidebar(
            available: 1280, sidebarWidth: 210, isComparing: false))
        precondition(LibraryColumnLayout.shouldCollapseSidebar(
            available: 1400, sidebarWidth: 210, isComparing: true, preferredComparisonWidth: 720),
            "Widening comparison must close the sidebar instead of blocking the drag")
        precondition(!LibraryColumnLayout.shouldCollapseSidebar(
            available: 1400, sidebarWidth: 210, isComparing: true,
            preferredComparisonWidth: 720, sidebarHasPriority: true),
            "Manually reopening the sidebar must shrink comparison instead of immediately closing it")
        let sidebarMinimum = LibraryColumnLayout.minimumWindowWidth(sidebarWidth: 210)
        let withSidebar = LibraryColumnLayout.comparisonWidth(
            preferred: 720, available: sidebarMinimum, sidebarWidth: 210,
            sidebarProgress: 1, comparisonProgress: 1)
        precondition(abs(withSidebar - 440) < 0.01,
                     "The manual sidebar layout must retain room for comparison's controls")
        let minimum = LibraryColumnLayout.minimumComparisonWindowWidth
        let atMinimum = LibraryColumnLayout.comparisonWidth(
            preferred: 720, available: minimum, sidebarWidth: 210,
            sidebarProgress: 0, comparisonProgress: 1
        )
        precondition(abs(atMinimum - 440) < 0.01,
                     "After the sidebar closes, the smallest window still fits both toolbars")
        let restored = LibraryColumnLayout.comparisonWidth(
            preferred: 620, available: 1800, sidebarWidth: 210,
            sidebarProgress: 1, comparisonProgress: 1
        )
        precondition(restored == 620, "Growing the window restores the preferred comparison width")

        // Exercise the actual sidebar footprint and comparison reveal, so a
        // valid final layout cannot overflow while the two columns animate.
        for available: CGFloat in [minimum, 1280, 1400, 1800] {
            for sidebarStep in 0...10 {
                let sidebarProgress = CGFloat(sidebarStep) / 10
                for comparisonStep in 0...10 {
                    let progress = CGFloat(comparisonStep) / 10
                    let width = LibraryColumnLayout.comparisonWidth(
                        preferred: 720, available: available, sidebarWidth: 260,
                        sidebarProgress: sidebarProgress, comparisonProgress: progress
                    )
                    let sidebar = 260 * sidebarProgress + 6 * (1 - sidebarProgress)
                    let used = sidebar + 660 + 6 + (width + 6) * progress
                    precondition(used <= available + 0.01,
                                 "Revealed columns must fit without clipping either window edge")
                    let library = LibraryColumnLayout.libraryWidth(
                        available: available, sidebarWidth: 260, sidebarProgress: sidebarProgress,
                        comparisonWidth: width, comparisonProgress: progress
                    )
                    let total = sidebar + library + 6 + (width + 6) * progress
                    precondition(abs(total - available) < 0.01,
                                 "The actual library frame must consume only the remaining window width")
                }
            }
        }
        print("PASS: sidebar collapse threshold, minimum panel widths, restored preference and animated width budgets")
    }
}
