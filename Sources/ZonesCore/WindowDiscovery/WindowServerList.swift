import CoreGraphics
import Foundation

/// Reads the window server's own list of windows.
///
/// One place for the query and for picking a window's bounds out of an entry,
/// because the window list, the eligibility report and the Tack strip detector
/// all need both and had each grown their own copy.
enum WindowServerList {
    /// The layer ordinary application windows live on. Menus, panels and
    /// overlays sit on layers above it.
    static let normalLayer = 0

    /// Keys of the dictionary an entry stores under `kCGWindowBounds`.
    private enum BoundsKey {
        static let x = "X"
        static let y = "Y"
        static let width = "Width"
        static let height = "Height"
    }

    /// Every window currently on screen, front to back, without the desktop.
    ///
    /// - Returns: one dictionary per window, or nil when the window server
    ///   gave no list at all.
    static func onScreenEntries() -> [[String: Any]]? {
        CGWindowListCopyWindowInfo([.optionOnScreenOnly, .excludeDesktopElements], kCGNullWindowID)
            as? [[String: Any]]
    }

    /// The window server's entry for one window.
    ///
    /// - Parameter windowID: the window's window-server ID.
    /// - Returns: the window's dictionary, or nil when there is no such window.
    static func entry(forWindowID windowID: CGWindowID) -> [String: Any]? {
        let entries = CGWindowListCopyWindowInfo([.optionIncludingWindow], windowID) as? [[String: Any]]

        return entries?.first
    }

    /// The bounds an entry reports, in CG screen coordinates.
    ///
    /// - Parameter entry: one window's dictionary.
    /// - Returns: the bounds, with any missing edge read as zero, or nil when
    ///   the entry carries no bounds at all.
    static func bounds(of entry: [String: Any]) -> CGRect? {
        guard let edges = entry[kCGWindowBounds as String] as? [String: Any] else { return nil }

        return CGRect(x: (edges[BoundsKey.x] as? CGFloat) ?? 0,
                      y: (edges[BoundsKey.y] as? CGFloat) ?? 0,
                      width: (edges[BoundsKey.width] as? CGFloat) ?? 0,
                      height: (edges[BoundsKey.height] as? CGFloat) ?? 0)
    }
}
