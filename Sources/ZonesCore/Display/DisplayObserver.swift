import AppKit
import Foundation

public extension Notification.Name {
    /// Posted after the display configuration has settled.
    static let displayConfigurationDidSettle =
        Notification.Name("com.pinyridgelabs.Zones.displayConfigurationDidSettle")
}

/// Watches for display changes and reports them once they have settled.
///
/// `didChangeScreenParametersNotification` fires repeatedly through a single
/// reconfiguration — plugging in one monitor can produce a burst of them as
/// macOS works out arrangement, resolution and scaling. Acting on each would
/// mean resolving zones against geometry that is still moving, so the burst is
/// coalesced and reported once at the end.
public final class DisplayObserver {
    public static let shared = DisplayObserver()

    /// How long the configuration must be quiet before it counts as settled.
    public static let settleInterval: TimeInterval = 0.5

    private static let logCategory = "Zones"

    /// Exposed so observers register on the center this instance posts to.
    public let notificationCenter: NotificationCenter
    private let sourceCenter: NotificationCenter
    private let settleInterval: TimeInterval
    private var observer: NSObjectProtocol?
    private var settleWorkItem: DispatchWorkItem?

    /// Creates an observer; it reports nothing until `start()` is called.
    ///
    /// - Parameters:
    ///   - sourceCenter: where screen-parameter notifications arrive.
    ///   - notificationCenter: where the settled notification is posted.
    ///     Separate so tests can drive one and observe the other.
    ///   - settleInterval: seconds of quiet that count as settled.
    public init(sourceCenter: NotificationCenter = .default,
                notificationCenter: NotificationCenter = .default,
                settleInterval: TimeInterval = DisplayObserver.settleInterval) {
        self.sourceCenter = sourceCenter
        self.notificationCenter = notificationCenter
        self.settleInterval = settleInterval
    }

    /// Removes the observer and drops any report still waiting, neither of
    /// which may outlive this object.
    deinit {
        stop()
    }

    /// Begins listening for display changes. Calling it again does nothing.
    public func start() {
        guard observer == nil else { return }

        observer = sourceCenter.addObserver(
            forName: NSApplication.didChangeScreenParametersNotification,
            object: nil,
            queue: .main
        ) { [weak self] _ in
            self?.screenParametersChanged()
        }
    }

    /// Stops listening and cancels a report that has not gone out yet.
    public func stop() {
        if let observer {
            sourceCenter.removeObserver(observer)
        }

        observer = nil
        settleWorkItem?.cancel()
        settleWorkItem = nil
    }

    /// Exposed for tests; the observer calls it in normal use.
    ///
    /// Starts, or restarts, the wait for the configuration to go quiet.
    public func screenParametersChanged() {
        // Each change restarts the clock, so a burst produces one report.
        settleWorkItem?.cancel()

        let work = DispatchWorkItem { [weak self] in
            self?.reportSettled()
        }

        settleWorkItem = work
        DispatchQueue.main.asyncAfter(deadline: .now() + settleInterval, execute: work)
    }

    /// Current screens paired with their durable identities.
    ///
    /// - Returns: one pair per connected screen, in `NSScreen.screens` order.
    public static func currentDisplays() -> [(identity: DisplayIdentity, screen: NSScreen)] {
        NSScreen.screens.map { (DisplayIdentity.forScreen($0), $0) }
    }

    /// Posts the settled notification once the burst of changes is over.
    private func reportSettled() {
        settleWorkItem = nil
        ZonesLog.info(Self.logCategory, "display configuration settled: \(NSScreen.screens.count) screen(s)")
        notificationCenter.post(name: .displayConfigurationDidSettle, object: nil)
    }
}
