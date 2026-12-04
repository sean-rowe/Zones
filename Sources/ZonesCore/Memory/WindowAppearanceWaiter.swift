import AppKit
import ApplicationServices
import Foundation

/// Polls for an application's window to appear and have valid geometry,
/// avoiding race conditions where an app launches before its window has completed AX layout.
public enum WindowAppearanceWaiter {
    /// How many times the application is asked before the wait is given up.
    public static var maxAttempts = 10

    /// Seconds between asks.
    public static var pauseInterval: TimeInterval = 0.05

    /// Test seam to bypass asynchronous polling in unit tests.
    public static var waiterOverride: ((pid_t, @escaping (AXUIElement?) -> Void) -> Void)?

    /// Waits for an application's first window to have a usable size.
    ///
    /// - Parameters:
    ///   - pid: the application's process ID.
    ///   - attempts: how many times to ask before giving up.
    ///   - completion: called on the main queue with the window, or with nil
    ///     when none appeared in time.
    public static func waitForWindow(
        pid: pid_t,
        attempts: Int = maxAttempts,
        completion: @escaping (AXUIElement?) -> Void
    ) {
        if let override = waiterOverride {
            override(pid, completion)

            return
        }

        poll(pid: pid, remaining: attempts, completion: completion)
    }

    /// Asks once, and schedules the next ask if the window is not ready.
    ///
    /// - Parameters:
    ///   - pid: the application's process ID.
    ///   - remaining: asks left, counting this one.
    ///   - completion: called with the window, or with nil once asks run out.
    private static func poll(pid: pid_t, remaining: Int, completion: @escaping (AXUIElement?) -> Void) {
        if let window = laidOutWindow(of: pid) {
            completion(window)

            return
        }

        guard remaining > 1 else {
            completion(nil)

            return
        }

        DispatchQueue.main.asyncAfter(deadline: .now() + pauseInterval) {
            poll(pid: pid, remaining: remaining - 1, completion: completion)
        }
    }

    /// The application's first window, once it is big enough to be real.
    ///
    /// A freshly launched app can offer a window before laying it out, and a
    /// window snapped at that moment is resized again by the app straight after.
    ///
    /// - Parameter pid: the application's process ID.
    /// - Returns: the window, or nil when there is none yet or it still has
    ///   no usable size.
    private static func laidOutWindow(of pid: pid_t) -> AXUIElement? {
        guard let firstWindow = WindowMatcher.axWindows(ofApplication: pid).windows?.first,
              let size = AccessibilityElement(firstWindow).size else { return nil }

        let minimum = WindowListProvider.minimumSideLength

        guard size.width > minimum && size.height > minimum else { return nil }

        return firstWindow
    }
}
