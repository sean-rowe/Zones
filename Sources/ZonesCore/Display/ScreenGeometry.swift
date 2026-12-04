import AppKit

/// One display as the snapping code needs it: who it is and where it is.
///
/// Snapping only ever reads a display's identity, its frame and its visible
/// frame. Working on this value rather than on `NSScreen` lets a test describe
/// two displays side by side on a machine that has one, which `NSScreen`
/// cannot do: its instances come only from the system.
public struct ScreenGeometry: Equatable {
    /// The display's stable identity, which layouts are keyed by.
    public let identity: DisplayIdentity

    /// The whole display, in AppKit coordinates.
    public let frame: CGRect

    /// The part of the display windows may use (no menu bar or Dock), in
    /// AppKit coordinates.
    public let visibleFrame: CGRect

    /// A display described directly.
    ///
    /// - Parameters:
    ///   - identity: The display's stable identity.
    ///   - frame: The whole display, in AppKit coordinates.
    ///   - visibleFrame: Its usable part, in AppKit coordinates.
    public init(identity: DisplayIdentity, frame: CGRect, visibleFrame: CGRect) {
        self.identity = identity
        self.frame = frame
        self.visibleFrame = visibleFrame
    }

    /// The geometry of a display the system reports.
    ///
    /// - Parameter screen: The display.
    public init(screen: NSScreen) {
        self.init(identity: DisplayIdentity.forScreen(screen), frame: screen.frame,
                  visibleFrame: screen.visibleFrame)
    }

    /// Every attached display, in the system's order (the primary first).
    ///
    /// - Returns: One geometry per `NSScreen`.
    public static func attached() -> [ScreenGeometry] {
        NSScreen.screens.map(ScreenGeometry.init(screen:))
    }
}
