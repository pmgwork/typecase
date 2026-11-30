import Foundation

/// Width budgeting for the library's existing controls and comparison panel.
enum LibraryColumnLayout {
    static let minimumLibraryWidth: CGFloat = 380
    static let minimumComparisonWidth: CGFloat = 272
    static let maximumComparisonWidth: CGFloat = 720
    static let margin: CGFloat = 6

    static var minimumComparisonWindowWidth: CGFloat {
        minimumLibraryWidth + minimumComparisonWidth + 3 * margin
    }

    static func minimumWindowWidth(sidebarWidth: CGFloat) -> CGFloat {
        // An open sidebar stays open; both toolbars still need to fit once
        // comparison has shrunk to its minimum width.
        minimumComparisonWindowWidth + max(0, sidebarWidth - margin)
    }

    static func comparisonWidth(preferred: CGFloat, available: CGFloat,
                                sidebarWidth: CGFloat, sidebarProgress: CGFloat,
                                comparisonProgress: CGFloat) -> CGFloat {
        let desired = min(max(preferred, minimumComparisonWidth), maximumComparisonWidth)
        guard comparisonProgress > 0 else { return desired }
        let sidebar = sidebarWidth * sidebarProgress + margin * (1 - sidebarProgress)
        // Use the actual revealed widths so opening and closing columns still
        // leave room for the library on every animation frame.
        let budget = (available - sidebar - minimumLibraryWidth - margin) / comparisonProgress - margin
        return min(desired, max(0, budget))
    }

    static func libraryWidth(available: CGFloat, sidebarWidth: CGFloat, sidebarProgress: CGFloat,
                             comparisonWidth: CGFloat, comparisonProgress: CGFloat) -> CGFloat {
        let sidebar = sidebarWidth * sidebarProgress + margin * (1 - sidebarProgress)
        let comparison = (comparisonWidth + margin) * comparisonProgress
        return max(0, available - sidebar - comparison - margin)
    }
}
