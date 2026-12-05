import AppKit
import ApplicationServices
import CoreGraphics
import Foundation

/// Coordinates remembering window zone assignments, restoring windows on display reconnect,
/// rescuing stranded off-screen windows, and snapping windows on application launch.
///
/// A class because it registers notification observers and `deinit` has to
/// remove them.
public final class WindowRestorer {
    /// Distances, in points, the restorer judges by.
    private enum Metrics {
        /// How far a window's origin may be from its zone's before the window
        /// is put back. Closer than this it is taken to be in its zone already.
        static let restoreDriftThreshold: CGFloat = 32

        /// How much of a window, on each axis, must lie on some display for
        /// it to count as reachable.
        static let minimumVisibleExtent: CGFloat = 40

        /// The margin a rescued window is given inside the display's visible frame.
        static let rescueInset: CGFloat = 40

        /// How many edges the inset is taken from along one axis.
        static let insetSides: CGFloat = 2
    }

    private static let logCategory = "Memory"

    public let assignmentStore: ZoneAssignmentStore
    public let settings: Settings
    public let layouts: LayoutStore
    public var snapper: WindowSnapper
    public var windowProvider: WindowProvider
    /// Seam: the connected displays, primary first.
    public var displaysProvider: () -> [ScreenGeometry] = ScreenGeometry.attached

    // Test callbacks
    public var onWindowRestored: ((WindowInfo, CGRect) -> Void)?
    public var onWindowRescued: ((WindowInfo, CGRect) -> Void)?

    private let workspaceNotificationCenter: NotificationCenter
    private let notificationCenter: NotificationCenter
    private var launchObserver: NSObjectProtocol?

    /// Apps whose next launch something else is placing (a workspace being
    /// restored), so their remembered zone must not be applied on top.
    private var launchesPlacedElsewhere: Set<String> = []
    private var displayObserver: NSObjectProtocol?

    /// Creates a restorer; it does nothing until `start()` is called.
    ///
    /// - Parameters:
    ///   - assignmentStore: where zone assignments are remembered.
    ///   - settings: the user's settings, read each time they matter.
    ///   - layouts: the layouts assigned to displays.
    ///   - snapper: moves the windows.
    ///   - windowProvider: lists the windows on screen.
    ///   - workspaceNotificationCenter: where application launches are announced.
    ///   - notificationCenter: where settled display changes are announced.
    ///     It has to be the centre the `DisplayObserver` in use posts to, or
    ///     the restorer never hears that the displays changed.
    public init(
        assignmentStore: ZoneAssignmentStore = .shared,
        settings: Settings = .shared,
        layouts: LayoutStore = .shared,
        snapper: WindowSnapper = WindowSnapper(),
        windowProvider: WindowProvider = WindowListProvider(),
        workspaceNotificationCenter: NotificationCenter = NSWorkspace.shared.notificationCenter,
        notificationCenter: NotificationCenter = DisplayObserver.shared.notificationCenter
    ) {
        self.assignmentStore = assignmentStore
        self.settings = settings
        self.layouts = layouts
        self.snapper = snapper
        self.windowProvider = windowProvider
        self.workspaceNotificationCenter = workspaceNotificationCenter
        self.notificationCenter = notificationCenter
    }

    /// Removes the observers, which would otherwise outlive this object.
    deinit {
        stop()
    }

    /// Begins watching for application launches and settled display changes.
    public func start() {
        stop()

        launchObserver = workspaceNotificationCenter.addObserver(
            forName: NSWorkspace.didLaunchApplicationNotification,
            object: nil,
            queue: .main
        ) { [weak self] note in
            self?.handleAppLaunch(notification: note)
        }

        displayObserver = notificationCenter.addObserver(
            forName: .displayConfigurationDidSettle,
            object: nil,
            queue: .main
        ) { [weak self] _ in
            self?.handleDisplayChange()
        }
    }

    /// Stops watching for launches and display changes.
    public func stop() {
        if let observer = launchObserver {
            workspaceNotificationCenter.removeObserver(observer)
            launchObserver = nil
        }

        if let observer = displayObserver {
            notificationCenter.removeObserver(observer)
            displayObserver = nil
        }
    }

    // MARK: - App Launch Restoration

    /// Leaves an app's next launch alone: whoever opened it places its window.
    ///
    /// - Parameter bundleIdentifier: The app being opened.
    public func leaveNextLaunchAlone(of bundleIdentifier: String) {
        launchesPlacedElsewhere.insert(bundleIdentifier)
    }

    /// Snaps a newly launched application's window back into its remembered
    /// zone, if the user has asked for that.
    ///
    /// - Parameter notification: an `NSWorkspace` application-launch notification.
    public func handleAppLaunch(notification: Notification) {
        guard let app = notification.userInfo?[NSWorkspace.applicationUserInfoKey] as? NSRunningApplication,
              let bundleID = app.bundleIdentifier else { return }

        restoreLaunchedApplication(bundleIdentifier: bundleID, pid: app.processIdentifier)
    }

    /// Snaps a launched application's first window into the zone its bundle
    /// was last snapped to, when snap-on-launch is on and the launch was not
    /// claimed by `leaveNextLaunchAlone(of:)`.
    ///
    /// Separate from `handleAppLaunch` because an `NSRunningApplication`
    /// cannot be made for a test, and the skip-consume and setting check belong
    /// here, where a test reaches them.
    ///
    /// - Parameters:
    ///   - bundleIdentifier: the launched application's bundle identifier.
    ///   - pid: its process ID, used to wait for its first window.
    public func restoreLaunchedApplication(bundleIdentifier: String, pid: pid_t) {
        guard launchesPlacedElsewhere.remove(bundleIdentifier) == nil else { return }

        guard settings.current.snapOnAppLaunch else { return }

        guard let assignment = assignmentStore.latestAssignment(forBundleIdentifier: bundleIdentifier) else { return }

        WindowAppearanceWaiter.waitForWindow(pid: pid) { [weak self] axWindow in
            guard let self, let axWindow else { return }

            self.restore(axWindow: axWindow, to: assignment)
        }
    }

    /// Snaps a window into the zone an assignment remembers.
    ///
    /// - Parameters:
    ///   - axWindow: the window's Accessibility element.
    ///   - assignment: where the window was last snapped. If its display is
    ///     gone the first display stands in.
    public func restore(axWindow: AXUIElement, to assignment: ZoneAssignment) {
        let displays = displaysProvider()

        guard let display = display(for: assignment, among: displays) ?? displays.first else { return }

        guard let zoneFrame = zoneFrame(for: assignment, on: display) else { return }

        snapper.snap(element: axWindow, to: zoneFrame)
    }

    // MARK: - Display Change Restoration & Rescue

    /// Puts windows back after the displays have changed: assigned windows
    /// return to their zones, and windows left off every display are brought
    /// back into view.
    public func handleDisplayChange() {
        guard settings.current.restoreOnDisplayChange else { return }

        let displays = displaysProvider()

        guard !displays.isEmpty else { return }

        // Titles through Accessibility: without Screen Recording the window
        // server lists every window of an app under the same, empty name.
        for window in windowProvider.listWindowsResolvingTitles() {
            restoreOrRescue(window, displays: displays)
        }
    }

    /// Whether a window has too little on any display to be grabbed.
    ///
    /// - Parameters:
    ///   - window: the window as the window server lists it.
    ///   - displays: the displays currently connected.
    /// - Returns: true when no display shows enough of the window.
    public func isWindowOffScreen(window: WindowInfo, displays: [ScreenGeometry]) -> Bool {
        let appKitOrigin = CoordinateConverter.cgToAppKit(window.bounds.origin)

        let appKitRect = NSRect(
            x: appKitOrigin.x,
            y: appKitOrigin.y - window.bounds.height,
            width: window.bounds.width,
            height: window.bounds.height
        )

        let isReachable = displays.contains { display in
            let visiblePart = display.frame.intersection(appKitRect)

            return visiblePart.width >= Metrics.minimumVisibleExtent
                && visiblePart.height >= Metrics.minimumVisibleExtent
        }

        return !isReachable
    }

    /// Deals with one window after a display change.
    ///
    /// - Parameters:
    ///   - window: the window as the window server lists it.
    ///   - displays: the displays currently connected.
    private func restoreOrRescue(_ window: WindowInfo, displays: [ScreenGeometry]) {
        guard let assignment = assignmentStore.assignment(for: window),
              let display = display(for: assignment, among: displays) else {
            // An unassigned window, or one whose display is not connected,
            // has no zone to return to; it is only rescued if stranded.
            if isWindowOffScreen(window: window, displays: displays) {
                rescueOffScreenWindow(window: window, displays: displays)
            }

            return
        }

        // Display is connected: check if window needs to return to its assigned zone
        guard let zoneFrame = zoneFrame(for: assignment, on: display) else { return }

        let xDrift = abs(window.bounds.origin.x - zoneFrame.origin.x)
        let yDrift = abs(window.bounds.origin.y - zoneFrame.origin.y)

        guard xDrift > Metrics.restoreDriftThreshold || yDrift > Metrics.restoreDriftThreshold else { return }

        snapper.snap(window: window, to: zoneFrame)
        onWindowRestored?(window, zoneFrame)
    }

    /// The connected display an assignment was made on.
    ///
    /// - Parameters:
    ///   - assignment: the remembered assignment.
    ///   - displays: the displays currently connected.
    /// - Returns: the display, or nil when it is not connected.
    private func display(for assignment: ZoneAssignment, among displays: [ScreenGeometry]) -> ScreenGeometry? {
        displays.first { $0.identity == assignment.displayIdentity }
    }

    /// The frame of an assignment's zone on a display, in CG screen coordinates.
    ///
    /// - Parameters:
    ///   - assignment: the remembered assignment.
    ///   - display: the display to resolve the zone on.
    /// - Returns: the zone's frame, with the index clamped to the last zone
    ///   when the layout now has fewer; nil when the display has no layout
    ///   or the layout has no zones.
    private func zoneFrame(for assignment: ZoneAssignment, on display: ScreenGeometry) -> CGRect? {
        guard let layout = layouts.assignedLayout(for: display.identity) ?? layouts.layouts.first else { return nil }

        let spacing = ZoneSpacing(settings: settings.current)
        let zoneFrames = ZoneResolver.resolveAll(layout, in: display.visibleFrame, spacing: spacing)
        let clampedIndex = min(assignment.zoneIndex, zoneFrames.count - 1)

        guard zoneFrames.indices.contains(clampedIndex) else { return nil }

        return CoordinateConverter.appKitToCG(zoneFrames[clampedIndex])
    }

    /// Where a stranded window goes: the top-left of the visible area, inset
    /// from its edges and shrunk to fit inside them.
    ///
    /// The top edge is placed from the shrunk height. Placing it from the
    /// window's own height pushed a window taller than the display below the
    /// visible area by the inset.
    ///
    /// - Parameters:
    ///   - size: the stranded window's size.
    ///   - visible: the display's visible frame, in AppKit coordinates.
    /// - Returns: the frame to move the window to, in AppKit coordinates.
    static func rescueFrame(for size: CGSize, in visible: NSRect) -> NSRect {
        let inset = Metrics.rescueInset
        let width = min(size.width, visible.width - Metrics.insetSides * inset)
        let height = min(size.height, visible.height - Metrics.insetSides * inset)

        return NSRect(x: visible.minX + inset, y: visible.maxY - height - inset, width: width, height: height)
    }

    /// Moves a stranded window onto the first display.
    ///
    /// - Parameters:
    ///   - window: the window as the window server lists it.
    ///   - displays: the displays currently connected.
    private func rescueOffScreenWindow(window: WindowInfo, displays: [ScreenGeometry]) {
        guard let display = displays.first else { return }

        ZonesLog.info(Self.logCategory,
                      "Rescuing off-screen window '\(window.logName)' onto display \(display.identity.key)")

        let targetAppKit = Self.rescueFrame(for: window.bounds.size, in: display.visibleFrame)
        let targetCG = CoordinateConverter.appKitToCG(targetAppKit)
        snapper.snap(window: window, to: targetCG)
        onWindowRescued?(window, targetCG)
    }
}
