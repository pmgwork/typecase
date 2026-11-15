import Foundation

/// Width budgeting for the library's existing controls and comparison panel.
enum LibraryColumnLayout {
    static let minimumLibraryWidth: CGFloat = 660
    static let minimumComparisonWidth: CGFloat = 440
    static let maximumComparisonWidth: CGFloat = 720
    private static let margin: CGFloat = 6

    static var minimumComparisonWindowWidth: CGFloat {
        minimumLibraryWidth + minimumComparisonWidth + 3 * margin
    }

    static func minimumWindowWidth(sidebarWidth: CGFloat) -> CGFloat {
        // A manually opened sidebar is retained; both toolbars still need to
        // fit once comparison has shrunk to its minimum width.
        minimumComparisonWindowWidth + max(0, sidebarWidth - margin)
    }

    static func shouldCollapseSidebar(available: CGFloat, sidebarWidth: CGFloat,
                                      isComparing: Bool, preferredComparisonWidth: CGFloat = 440,
                                      sidebarHasPriority: Bool = false) -> Bool {
        let comparison = isComparing && !sidebarHasPriority
            ? min(max(preferredComparisonWidth, minimumComparisonWidth), maximumComparisonWidth) + margin
            : 0
        // Collapse before the window reaches its minimum width, even without
        // comparison. When comparing, preserve the requested panel width first.
        let threshold = max(1100, sidebarWidth + minimumLibraryWidth + comparison + margin)
        return available < threshold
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

    /// The library's width once the sidebar and comparison panel have
    /// finished showing or hiding.
    static func settledLibraryWidth(available: CGFloat, sidebarWidth: CGFloat, sidebarVisible: Bool,
                                    preferredComparisonWidth: CGFloat, comparisonVisible: Bool) -> CGFloat {
        let sidebar: CGFloat = sidebarVisible ? 1 : 0
        let comparison: CGFloat = comparisonVisible ? 1 : 0
        return libraryWidth(
            available: available, sidebarWidth: sidebarWidth, sidebarProgress: sidebar,
            comparisonWidth: comparisonWidth(
                preferred: preferredComparisonWidth, available: available, sidebarWidth: sidebarWidth,
                sidebarProgress: sidebar, comparisonProgress: comparison),
            comparisonProgress: comparison)
    }

    static func libraryWidth(available: CGFloat, sidebarWidth: CGFloat, sidebarProgress: CGFloat,
                             comparisonWidth: CGFloat, comparisonProgress: CGFloat) -> CGFloat {
        let sidebar = sidebarWidth * sidebarProgress + margin * (1 - sidebarProgress)
        let comparison = (comparisonWidth + margin) * comparisonProgress
        return max(0, available - sidebar - comparison - margin)
    }
}
