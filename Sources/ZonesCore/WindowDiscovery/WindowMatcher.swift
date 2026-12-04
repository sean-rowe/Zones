import ApplicationServices
import CoreGraphics
import Darwin
import Foundation

/// Gets the CGWindowID out of an AXUIElement. Private API, used by Rectangle,
/// yabai, alt-tab-macos and every other window manager.
///
/// Resolved through `dlsym` rather than declared with `@_silgen_name` for the
/// same reason the SkyLight calls are: a `@_silgen_name` declaration is a link
/// requirement, so if a macOS update ever renames or drops the symbol the
/// process dies in dyld at launch — before the title-and-position fallback
/// below ever gets a chance to run. A nil function pointer just means falling
/// back.
private enum PrivateWindowIDLookup {
    /// The C signature of `_AXUIElementGetWindow`.
    typealias Function = @convention(c) (AXUIElement, UnsafeMutablePointer<CGWindowID>) -> AXError

    /// The private symbol's name. It is fixed here and never built from
    /// input, so `dlsym` cannot be steered to another function.
    static let symbolName = "_AXUIElementGetWindow"

    /// `RTLD_DEFAULT`, which the Darwin module does not import as a constant:
    /// search every image already loaded into the process.
    static let defaultSearchHandle = UnsafeMutableRawPointer(bitPattern: -2)

    /// The function, looked up once; nil when this macOS does not have it.
    static let function: Function? = resolve()

    /// Looks the private function up by name.
    ///
    /// - Returns: the function, or nil when the symbol is not there.
    private static func resolve() -> Function? {
        guard let symbol = dlsym(defaultSearchHandle, symbolName) else {
            ZonesLog.info("WindowMatcher", "_AXUIElementGetWindow unavailable — matching windows by title and position")

            return nil
        }

        return unsafeBitCast(symbol, to: Function.self)
    }

    /// The window ID behind an AX element, when the private API is there to say.
    ///
    /// - Parameter element: an Accessibility window.
    /// - Returns: its window-server ID, or nil when the lookup is missing or
    ///   the application does not answer.
    static func windowID(of element: AXUIElement) -> CGWindowID? {
        guard let function else { return nil }

        var windowID: CGWindowID = 0

        guard function(element, &windowID) == .success else { return nil }

        return windowID
    }
}

/// Bridges CGWindowID (from CGWindowListCopyWindowInfo) to AXUIElement (for manipulation)
///
/// A class because the snapper stores one and tests set its seam after it
/// has been handed over.
public final class WindowMatcher {
    /// How far apart, in points, a window-server frame and an Accessibility
    /// frame may be and still be taken for the same window.
    public static let frameMatchTolerance: CGFloat = 5

    /// How long the default pause between asks lasts, in microseconds.
    private static let resolvePauseMicroseconds: useconds_t = 30_000

    /// Creates a matcher that asks the real Accessibility API.
    public init() {}

    /// The window-server ID behind an AX window, when the private lookup is
    /// available and the application answers.
    ///
    /// - Parameter element: an Accessibility window.
    /// - Returns: its window-server ID, or nil when it cannot be had.
    public func cgWindowID(for element: AXUIElement) -> CGWindowID? {
        PrivateWindowIDLookup.windowID(of: element)
    }

    /// How many times an application is asked for its windows before the
    /// window is given up on.
    public static var resolveAttempts = 4

    /// The wait between asks. A seam, so tests need not spend it.
    public static var resolvePause: () -> Void = { usleep(WindowMatcher.resolvePauseMicroseconds) }

    /// Stand in for one attempt. The retry policy is the part worth testing and
    /// no real window appears late on demand.
    public var resolveOnceForTesting: ((WindowInfo) -> AXUIElement?)?

    /// Find the AXUIElement for a given WindowInfo.
    ///
    /// - Parameter windowInfo: the window as the window server lists it.
    /// - Returns: its Accessibility element, or nil when the application
    ///   never offered it within `resolveAttempts` asks.
    public func findAXElement(for windowInfo: WindowInfo) -> AXUIElement? {
        let attempts = max(1, Self.resolveAttempts)

        for attempt in 0..<attempts {
            if let element = resolveOnce(windowInfo) {
                return element
            }

            if attempt < attempts - 1 {
                Self.resolvePause()
            }
        }

        return nil
    }

    /// Asks an application for its windows over Accessibility.
    ///
    /// - Parameter pid: the application's process ID.
    /// - Returns: the status of the request, and the windows when it
    ///   succeeded and really returned Accessibility elements.
    static func axWindows(ofApplication pid: pid_t) -> (status: AXError, windows: [AXUIElement]?) {
        let appElement = AXUIElementCreateApplication(pid)
        var windowsRef: CFTypeRef?
        let status = AXUIElementCopyAttributeValue(appElement, kAXWindowsAttribute as CFString, &windowsRef)

        guard status == .success, let windows = windowsRef as? [AXUIElement] else { return (status, nil) }

        return (status, windows)
    }

    /// Asks the application once and looks for the window among its answer.
    ///
    /// - Parameter windowInfo: the window as the window server lists it.
    /// - Returns: its Accessibility element, or nil when this ask did not
    ///   turn it up.
    private func resolveOnce(_ windowInfo: WindowInfo) -> AXUIElement? {
        if let stub = resolveOnceForTesting {
            return stub(windowInfo)
        }

        guard let axWindows = Self.axWindows(ofApplication: windowInfo.ownerPID).windows else { return nil }

        return axWindows.first { isMatch($0, for: windowInfo) }
    }

    /// Whether an Accessibility window is the window-server window wanted.
    ///
    /// - Parameters:
    ///   - axWindow: one of the application's Accessibility windows.
    ///   - windowInfo: the window as the window server lists it.
    /// - Returns: true when the IDs agree. Only when the element's ID cannot
    ///   be read does the title and position decide.
    private func isMatch(_ axWindow: AXUIElement, for windowInfo: WindowInfo) -> Bool {
        // Method 1: the private API's own answer, when it is available. A
        // known ID settles it either way: two windows of one app can share a
        // title and sit at the same origin, and the fallback would then pick
        // whichever came first.
        if let windowID = PrivateWindowIDLookup.windowID(of: axWindow) {
            return windowID == windowInfo.windowID
        }

        // Method 2: Fallback — match by title and approximate position
        let window = AccessibilityElement(axWindow)

        return Self.isMatch(title: window.title, frame: window.frame, for: windowInfo)
    }

    /// Whether a title and frame read from an Accessibility window fit the
    /// window-server window wanted.
    ///
    /// - Parameters:
    ///   - title: the Accessibility window's title, if it could be read.
    ///   - frame: the Accessibility window's frame, if it could be read.
    ///   - windowInfo: the window as the window server lists it.
    /// - Returns: true when the titles are equal and the origins are within
    ///   the match tolerance of each other.
    static func isMatch(title: String?, frame: CGRect?, for windowInfo: WindowInfo) -> Bool {
        guard let title, title == windowInfo.windowTitle, let frame else {
            return false
        }

        return abs(frame.origin.x - windowInfo.bounds.origin.x) < Self.frameMatchTolerance
            && abs(frame.origin.y - windowInfo.bounds.origin.y) < Self.frameMatchTolerance
    }
}
