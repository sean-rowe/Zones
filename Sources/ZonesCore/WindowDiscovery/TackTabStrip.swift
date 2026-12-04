import AppKit
import CoreGraphics

/// Tack — the sibling app that groups windows into tabs — draws a group's tab
/// strip as a separate borderless window of its own, sitting directly on the
/// active window's top edge and exactly as wide as it.
///
/// Zones has to leave room for that strip. Snapped to the full zone, the window
/// left the strip nowhere to go: Tack's settle pushed the window down by the
/// strip's height to keep the strip below the menu bar, so the window hung out
/// past the bottom of its zone. Zones then saw the window off its target origin
/// and pulled it back up, Tack pushed it down again, and the strip bounced
/// between the two.
///
/// The fix is to give the window the zone *minus* the strip: the strip then
/// fills the top of the zone and the window the rest, which is exactly where
/// Tack wants them, so neither app has anything to correct.
///
/// Detection reads the window server instead of talking to Tack. The strip is a
/// normal-level window owned by Tack, so it is enough to look for one lying
/// along the window's top edge.
public enum TackTabStrip {
    public static let bundleIdentifier = "com.pinyridgelabs.Tack"
    /// The process name a `swift run` build of Tack shows, which has no bundle.
    public static let processName = "Tack"

    /// How far the strip may sit from where it ought to be and still count.
    ///
    /// Tack welds the strip to a dragged window by sampling, and measures its
    /// own worst lag at about seventeen points, so a drop that lands mid-drag
    /// can find the strip that far behind.
    public static let alignmentTolerance: CGFloat = 24

    /// A strip is a short band; anything taller is some other Tack window
    /// (the picker, settings) that merely happens to be nearby.
    public static let heightRange: ClosedRange<CGFloat> = 12...80

    /// The smallest window height left after making room for a strip. A zone
    /// too short to hold both is snapped whole rather than crushed.
    public static let minimumRemainingHeight: CGFloat = 50

    /// The height of the Tack strip on top of a window, if there is one.
    ///
    /// - Parameters:
    ///   - window: the window's bounds, in CG coordinates.
    ///   - strips: bounds of windows owned by Tack, in CG coordinates.
    ///   - tolerance: how far, in points, a strip may be from the window's
    ///     top edge, left edge and width and still count.
    /// - Returns: the height of the best-fitting strip, or nil when none fits.
    public static func stripHeight(above window: CGRect,
                                   among strips: [CGRect],
                                   tolerance: CGFloat = alignmentTolerance) -> CGFloat? {
        let matches = strips.filter { strip in
            heightRange.contains(strip.height)
                && abs(strip.maxY - window.minY) <= tolerance
                && abs(strip.minX - window.minX) <= tolerance
                && abs(strip.width - window.width) <= tolerance
        }

        // The closest fit wins if two groups' strips are stacked near each other.
        let closest = matches.min { misalignment(of: $0, from: window) < misalignment(of: $1, from: window) }

        return closest?.height
    }

    /// The zone with the strip's band taken off its top.
    ///
    /// - Parameters:
    ///   - target: the whole zone, in CG coordinates.
    ///   - stripHeight: the height of the strip to leave room for.
    /// - Returns: the frame for the window, or the whole zone when the strip
    ///   would leave the window too short.
    public static func frame(_ target: CGRect, leavingRoomFor stripHeight: CGFloat) -> CGRect {
        guard stripHeight > 0, target.height - stripHeight >= minimumRemainingHeight else { return target }

        return CGRect(x: target.minX,
                      y: target.minY + stripHeight,
                      width: target.width,
                      height: target.height - stripHeight)
    }

    /// Whether a window-list entry belongs to Tack.
    ///
    /// - Parameters:
    ///   - ownerPID: the process that owns the window.
    ///   - ownerName: the owner's name as the window server reports it.
    /// - Returns: true for Tack's process name or its bundle identifier.
    static func isTack(ownerPID: pid_t, ownerName: String?) -> Bool {
        if ownerName == processName {
            return true
        }

        return NSRunningApplication(processIdentifier: ownerPID)?.bundleIdentifier == bundleIdentifier
    }

    /// How far a strip sits from the top-left corner of a window.
    ///
    /// - Parameters:
    ///   - strip: the strip's bounds.
    ///   - window: the window's bounds.
    /// - Returns: the vertical and horizontal offsets added together, in points.
    private static func misalignment(of strip: CGRect, from window: CGRect) -> CGFloat {
        abs(strip.maxY - window.minY) + abs(strip.minX - window.minX)
    }
}

/// Reads the window server to find a Tack strip on top of a given window.
///
/// A class because the snapper keeps hold of it in a closure and tests swap
/// its seams after it has been created.
public final class TackTabStripDetector {
    /// Seam: the current bounds of a window, in CG coordinates.
    public var windowBounds: (CGWindowID) -> CGRect? = TackTabStripDetector.windowServerBounds

    /// Seam: bounds of every on-screen window owned by Tack, in CG coordinates.
    public var tackWindowBounds: () -> [CGRect] = TackTabStripDetector.onScreenTackWindowBounds

    /// Creates a detector that reads the real window server.
    public init() {}

    /// The height of the Tack strip on top of this window, or nil when the
    /// window is not the active tab of a Tack group.
    ///
    /// - Parameter id: the window's window-server ID.
    /// - Returns: the strip's height in points, or nil when there is none.
    public func stripHeight(forWindowID id: CGWindowID) -> CGFloat? {
        let strips = tackWindowBounds()

        guard !strips.isEmpty, let window = windowBounds(id) else { return nil }

        return TackTabStrip.stripHeight(above: window, among: strips)
    }

    /// Asks the window server where a window is.
    ///
    /// - Parameter id: the window's window-server ID.
    /// - Returns: its bounds in CG coordinates, or nil when it is gone.
    private static func windowServerBounds(of id: CGWindowID) -> CGRect? {
        guard let entry = WindowServerList.entry(forWindowID: id) else { return nil }

        return WindowServerList.bounds(of: entry)
    }

    /// Asks the window server for every normal-layer window Tack owns.
    ///
    /// - Returns: their bounds in CG coordinates; empty when Tack is not
    ///   running or the window server gave no list.
    private static func onScreenTackWindowBounds() -> [CGRect] {
        guard let entries = WindowServerList.onScreenEntries() else { return [] }

        return entries.filter(isTackWindow).compactMap(WindowServerList.bounds(of:))
    }

    /// Whether a window-server entry is a normal-layer window owned by Tack.
    ///
    /// - Parameter entry: one window's dictionary.
    /// - Returns: true when Tack owns it and it is on the normal layer.
    private static func isTackWindow(_ entry: [String: Any]) -> Bool {
        guard (entry[kCGWindowLayer as String] as? Int) == WindowServerList.normalLayer,
              let ownerPID = entry[kCGWindowOwnerPID as String] as? pid_t else { return false }

        return TackTabStrip.isTack(ownerPID: ownerPID, ownerName: entry[kCGWindowOwnerName as String] as? String)
    }
}
