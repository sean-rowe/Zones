import XCTest
import AppKit
@testable import ZonesCore

/// A workspace that opens an app places that app's window itself, so the
/// restorer's snap-on-launch leaves that launch alone.
final class WorkspaceLaunchHandoffTests: XCTestCase {
    /// An app that is always running on a logged-in Mac, to stand in for the
    /// one being opened.
    private static let finder = "com.apple.finder"

    private var assignmentsURL: URL!
    private var assignments: ZoneAssignmentStore!
    private var settings: Settings!
    private var layouts: LayoutStore!
    private var restorer: WindowRestorer!
    private var waits = 0

    override func setUp() {
        super.setUp()

        assignmentsURL = FileManager.default.temporaryDirectory
            .appendingPathComponent("workspace_launch_handoff_\(UUID().uuidString).json")
        assignments = ZoneAssignmentStore(fileURL: assignmentsURL)
        settings = Settings(storage: InMemorySettingsStorage(), notificationCenter: NotificationCenter())
        settings.update { $0.snapOnAppLaunch = true }
        layouts = LayoutStore(storage: InMemorySettingsStorage())
        restorer = WindowRestorer(assignmentStore: assignments, settings: settings, layouts: layouts)
        waits = 0

        // Counts the restorer starting to wait for the window, which is where
        // it would go on to move it.
        WindowAppearanceWaiter.waiterOverride = { [unowned self] _, _ in self.waits += 1 }
    }

    override func tearDown() {
        WindowAppearanceWaiter.waiterOverride = nil
        try? FileManager.default.removeItem(at: assignmentsURL)
        super.tearDown()
    }

    func testALaunchLeftToAWorkspaceIsNotSnappedAgainButTheNextOneIs() throws {
        let launch = try launchNotification()

        restorer.leaveNextLaunchAlone(of: Self.finder)
        restorer.handleAppLaunch(notification: launch)

        XCTAssertEqual(waits, 0)

        restorer.handleAppLaunch(notification: launch)

        XCTAssertEqual(waits, 1, "only one launch is left alone")
    }

    func testTheControllerHandsAWorkspacesLaunchToTheRestorer() throws {
        let launch = try launchNotification()
        let center = NotificationCenter()
        let activator = WorkspaceActivator(layouts: layouts, settings: settings, assignmentStore: assignments)
        let controller = ZonesController(
            permission: AccessibilityPermission(notificationCenter: center, trustProvider: { true }),
            settings: settings,
            layouts: layouts,
            displays: DisplayObserver(sourceCenter: center, notificationCenter: center),
            assignmentStore: assignments,
            workspaceActivator: activator,
            windowRestorer: restorer
        )

        activator.willPlaceLaunchedApp(Self.finder)
        restorer.handleAppLaunch(notification: launch)

        XCTAssertEqual(waits, 0)
        withExtendedLifetime(controller) {}
    }

    // MARK: - Helpers

    /// A launch notification for an app with a remembered zone.
    ///
    /// - Returns: The notification.
    /// - Throws: `XCTSkip` when the stand-in app is not running.
    private func launchNotification() throws -> Notification {
        guard let app = NSRunningApplication.runningApplications(withBundleIdentifier: Self.finder).first else {
            throw XCTSkip("\(Self.finder) is not running")
        }

        let window = WindowInfo(windowID: 1, ownerPID: app.processIdentifier, ownerName: "Finder", windowTitle: nil,
                                bounds: .zero, bundleIdentifier: Self.finder, layer: 0, isOnScreen: true)
        assignments.assign(window: window, display: DisplayIdentity(key: "main", source: .uuid), layoutID: UUID(),
                           zoneIndex: 0, snappedRect: .zero)

        return Notification(name: NSWorkspace.didLaunchApplicationNotification, object: nil,
                            userInfo: [NSWorkspace.applicationUserInfoKey: app])
    }
}
