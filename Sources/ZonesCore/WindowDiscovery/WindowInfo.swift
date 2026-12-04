import CoreGraphics
import Foundation

/// Value type representing a discovered window from CGWindowListCopyWindowInfo
public struct WindowInfo: Identifiable, Hashable {
    public let windowID: CGWindowID
    public let ownerPID: pid_t
    public let ownerName: String
    public let windowTitle: String?
    public let bounds: CGRect
    public let bundleIdentifier: String?
    public let layer: Int
    public let isOnScreen: Bool

    /// The window-server ID, which is unique while the window exists.
    public var id: CGWindowID { windowID }

    /// What the window is called in the log: the owning application's name
    /// and nothing else.
    ///
    /// The log is written as public, and a window's title is the name of the
    /// document, web page or conversation in it, so the title never goes there.
    public var logName: String {
        ownerName
    }

    /// Describes one window.
    ///
    /// - Parameters:
    ///   - windowID: the window-server ID; valid only while the window exists.
    ///   - ownerPID: the process that owns the window.
    ///   - ownerName: the owning application's name.
    ///   - windowTitle: the title, which the window server withholds without
    ///     Screen Recording permission.
    ///   - bounds: the window's frame in CG screen coordinates.
    ///   - bundleIdentifier: the owning application's bundle identifier.
    ///   - layer: the window-server layer the window is on.
    ///   - isOnScreen: whether the window is currently shown.
    public init(
        windowID: CGWindowID,
        ownerPID: pid_t,
        ownerName: String,
        windowTitle: String?,
        bounds: CGRect,
        bundleIdentifier: String?,
        layer: Int,
        isOnScreen: Bool
    ) {
        self.windowID = windowID
        self.ownerPID = ownerPID
        self.ownerName = ownerName
        self.windowTitle = windowTitle
        self.bounds = bounds
        self.bundleIdentifier = bundleIdentifier
        self.layer = layer
        self.isOnScreen = isOnScreen
    }

    /// The same window under another title.
    ///
    /// - Parameter title: the title to carry instead.
    /// - Returns: a copy that differs in its title only.
    func retitled(_ title: String) -> WindowInfo {
        WindowInfo(
            windowID: windowID,
            ownerPID: ownerPID,
            ownerName: ownerName,
            windowTitle: title,
            bounds: bounds,
            bundleIdentifier: bundleIdentifier,
            layer: layer,
            isOnScreen: isOnScreen
        )
    }
}
