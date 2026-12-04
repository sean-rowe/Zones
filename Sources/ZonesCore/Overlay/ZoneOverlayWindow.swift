import AppKit

/// Borderless, non-activating transparent NSPanel that displays zone outlines on a display.
///
/// CRITICAL: `ignoresMouseEvents = true` is strictly enforced so this window
/// never swallows or interferes with the window drag in flight.
public final class ZoneOverlayWindow: NSPanel {
    public let overlayView: ZoneOverlayView

    /// Makes an overlay covering one display. It is not shown until ordered front.
    ///
    /// - Parameter screen: The display to cover, menu bar and Dock included,
    ///   so zone rects can be placed relative to the whole screen.
    public init(screen: NSScreen) {
        let contentRect = screen.frame
        self.overlayView = ZoneOverlayView(frame: NSRect(origin: .zero, size: contentRect.size))

        super.init(
            contentRect: contentRect,
            styleMask: [.borderless, .nonactivatingPanel],
            backing: .buffered,
            defer: false
        )

        self.level = .floating
        self.isOpaque = false
        self.backgroundColor = .clear
        self.hasShadow = false
        self.ignoresMouseEvents = true
        self.collectionBehavior = [.canJoinAllSpaces, .stationary, .ignoresCycle]

        // Under ARC a window that releases itself on close is released twice.
        self.isReleasedWhenClosed = false

        // No fade: an overlay that is ordered out must be gone at once, not
        // when an animation gets round to it.
        self.animationBehavior = .none

        self.contentView = overlayView
    }

    /// The overlay must never take keyboard focus from the app whose window
    /// is being dragged.
    public override var canBecomeKey: Bool { false }

    /// Nor may it become the main window, for the same reason.
    public override var canBecomeMain: Bool { false }
}
