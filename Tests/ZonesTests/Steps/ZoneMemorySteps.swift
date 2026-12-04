import XCTest
import AppKit
import CoreGraphics
@testable import ZonesCore

/// Steps for `zone_memory.feature`.
///
/// Two displays are described as `ScreenGeometry` values side by side, so a
/// reconnect means the same thing on a one-display Mac as on a desk with two.
/// The settings and layouts live in memory: a scenario must not change the
/// user's defaults, nor see what an earlier scenario left there.
final class ZoneMemorySteps {
    /// The desktop: two 1920×1080 displays, each with a menu bar.
    private enum Desktop {
        static let width: CGFloat = 1920
        static let height: CGFloat = 1080
        static let menuBarHeight: CGFloat = 25
    }

    /// How many zones the layout on both displays has.
    private static let zoneCount = 4

    /// How far an asserted frame may differ from the zone it should fill.
    private static let accuracy: CGFloat = 0.5

    private let displayA = ScreenGeometry(
        identity: DisplayIdentity(key: "built-in-uuid", source: .uuid),
        frame: CGRect(x: 0, y: 0, width: Desktop.width, height: Desktop.height),
        visibleFrame: CGRect(x: 0, y: 0, width: Desktop.width, height: Desktop.height - Desktop.menuBarHeight)
    )

    private let displayB = ScreenGeometry(
        identity: DisplayIdentity(key: "ext-monitor-uuid", source: .uuid),
        frame: CGRect(x: Desktop.width, y: 0, width: Desktop.width, height: Desktop.height),
        visibleFrame: CGRect(x: Desktop.width, y: 0, width: Desktop.width,
                             height: Desktop.height - Desktop.menuBarHeight)
    )

    private var tempURL: URL!
    private var store: ZoneAssignmentStore!
    private var settings: Settings!
    private var restorer: WindowRestorer!
    private var snappedWindow: WindowInfo!
    private var layout: ZoneLayout!

    private var restoredFrame: CGRect?
    private var rescuedFrame: CGRect?
    private var snappedOnLaunchFrame: CGRect?

    /// Registers the steps and builds the restorer they drive.
    ///
    /// - Parameter registry: The feature's step registry.
    func register(in registry: StepRegistry) {
        CoordinateConverter.primaryScreenHeightProvider = { Desktop.height }

        tempURL = FileManager.default.temporaryDirectory
            .appendingPathComponent("zone_memory_steps_\(UUID().uuidString).json")
        store = ZoneAssignmentStore(fileURL: tempURL)
        settings = Settings(storage: InMemorySettingsStorage(), notificationCenter: NotificationCenter())

        snappedWindow = WindowInfo(
            windowID: 501,
            ownerPID: 1001,
            ownerName: "CodeApp",
            windowTitle: "Workspace",
            bounds: CGRect(x: 100, y: 100, width: 800, height: 600),
            bundleIdentifier: "com.test.code",
            layer: 0,
            isOnScreen: true
        )

        layout = LayoutTemplate.columns(Self.zoneCount)
        restorer = WindowRestorer(
            assignmentStore: store,
            settings: settings,
            layouts: LayoutStore(storage: InMemorySettingsStorage())
        )
        restorer.layouts.save(layout)
        restorer.layouts.assign(layoutID: layout.id, to: displayA.identity)
        restorer.layouts.assign(layoutID: layout.id, to: displayB.identity)
        connect([displayA])

        restorer.onWindowRestored = { [weak self] _, frame in
            self?.restoredFrame = frame
        }
        restorer.onWindowRescued = { [weak self] _, frame in
            self?.rescuedFrame = frame
        }

        registerAssignmentSteps(in: registry)
        registerReconnectSteps(in: registry)
        registerRescueSteps(in: registry)
        registerLaunchSteps(in: registry)
    }

    /// Undoes what `register(in:)` changed outside this object.
    func tearDown() {
        CoordinateConverter.primaryScreenHeightProvider = nil
        WindowAppearanceWaiter.waiterOverride = nil

        // A write still queued would put the file back after it is removed.
        store.waitForPendingWrites()
        try? FileManager.default.removeItem(at: tempURL)
    }

    // MARK: - Steps

    /// Recording and dropping an assignment.
    ///
    /// - Parameter registry: The feature's step registry.
    private func registerAssignmentSteps(in registry: StepRegistry) {
        registry.given("I snap a window into zone 2") { _ in
            self.assign(self.snappedWindow, toZone: 2, of: self.displayA)
        }

        registry.then("the assignment is recorded") { _ in
            XCTAssertEqual(self.store.assignment(for: self.snappedWindow)?.zoneIndex, 2)
        }

        registry.then("it is still recorded after Zones relaunches") { _ in
            XCTAssertNoThrow(try self.store.saveSynchronously())

            let reloadedStore = ZoneAssignmentStore(fileURL: self.tempURL)

            XCTAssertEqual(reloadedStore.assignment(for: self.snappedWindow)?.zoneIndex, 2)
        }

        registry.given("a window assigned to zone 2") { _ in
            self.assign(self.snappedWindow, toZone: 2, of: self.displayA)
            XCTAssertNotNil(self.store.assignment(for: self.snappedWindow))
        }

        // The drag path that calls this is DragSnapCoordinator.dragEnded,
        // covered by DragSnapCoordinatorTests; this scenario covers the store.
        registry.when("I drag it well outside that zone without snapping") { _ in
            self.store.removeAssignment(for: self.snappedWindow)
        }

        registry.then("the assignment is dropped rather than silently wrong") { _ in
            XCTAssertNil(self.store.assignment(for: self.snappedWindow))
        }
    }

    /// A display going away and coming back.
    ///
    /// - Parameter registry: The feature's step registry.
    private func registerReconnectSteps(in registry: StepRegistry) {
        registry.given("a window was in zone 2 of a now-disconnected display") { _ in
            self.assign(self.snappedWindow, toZone: 2, of: self.displayB)
            self.connect([self.displayA])
            self.restorer.windowProvider = MockStepsWindowProvider([self.snappedWindow])
            self.restorer.handleDisplayChange()

            XCTAssertNil(self.restoredFrame, "nothing to return to while the display is away")
        }

        registry.when("that display reconnects") { _ in
            self.connect([self.displayA, self.displayB])
            self.restorer.handleDisplayChange()
        }

        registry.then("the window returns to zone (\\d+)") { args in
            self.assertFrame(self.restoredFrame, isZone: Int(args[0])!, of: self.displayB)
        }
    }

    /// A window stranded on a display that never comes back.
    ///
    /// - Parameter registry: The feature's step registry.
    private func registerRescueSteps(in registry: StepRegistry) {
        registry.given("a window was on a display that does not return") { _ in
            let stranded = WindowInfo(
                windowID: 999,
                ownerPID: 1002,
                ownerName: "StrandedApp",
                windowTitle: "Lost",
                bounds: CGRect(x: 10000, y: 10000, width: 600, height: 500),
                bundleIdentifier: "com.test.stranded",
                layer: 0,
                isOnScreen: false
            )
            self.connect([self.displayA])
            self.restorer.windowProvider = MockStepsWindowProvider([stranded])
        }

        registry.when("Zones notices it is off-screen") { _ in
            self.restorer.handleDisplayChange()
        }

        registry.then("the window is moved onto a connected display") { _ in
            XCTAssertNotNil(self.rescuedFrame)
        }

        registry.then("not left off-screen") { _ in
            guard let rescued = self.rescuedFrame else {
                return XCTFail("the window was not rescued")
            }

            let appKit = CoordinateConverter.cgToAppKit(rescued)

            XCTAssertTrue(self.displayA.visibleFrame.contains(appKit),
                          "rescued to \(appKit), outside \(self.displayA.visibleFrame)")
        }
    }

    /// An app launching while the snap-on-launch setting is on or off.
    ///
    /// The launch goes through `restoreLaunchedApplication`, so the setting
    /// is the restorer's to check, not the step's.
    ///
    /// - Parameter registry: The feature's step registry.
    private func registerLaunchSteps(in registry: StepRegistry) {
        registry.given("the snap-on-launch setting is (on|off)") { args in
            let isOn = args[0] == "on"

            self.settings.update { $0.snapOnAppLaunch = isOn }
        }

        registry.given("an app's window was last in zone (\\d+)") { args in
            self.assign(self.snappedWindow, toZone: Int(args[0])!, of: self.displayA)
        }

        registry.when("(?:that|an) app launches") { _ in
            self.snappedOnLaunchFrame = nil
            self.restorer.snapper.onSnapFrame = { [weak self] frame in
                self?.snappedOnLaunchFrame = frame
            }
            WindowAppearanceWaiter.waiterOverride = { _, completion in
                completion(AXUIElementCreateSystemWide())
            }

            self.restorer.restoreLaunchedApplication(bundleIdentifier: self.snappedWindow.bundleIdentifier!,
                                                     pid: self.snappedWindow.ownerPID)
        }

        registry.then("its window snaps to zone (\\d+)") { args in
            self.assertFrame(self.snappedOnLaunchFrame, isZone: Int(args[0])!, of: self.displayA)
        }

        registry.then("Zones does not move its window") { _ in
            XCTAssertNil(self.snappedOnLaunchFrame, "Launching window must not be moved when setting is off")
        }
    }

    // MARK: - Helpers

    /// Sets which displays the restorer sees as connected.
    ///
    /// - Parameter displays: The connected displays, primary first.
    private func connect(_ displays: [ScreenGeometry]) {
        restorer.displaysProvider = { displays }
    }

    /// Records a window as snapped into a zone.
    ///
    /// - Parameters:
    ///   - window: The window.
    ///   - index: The zone.
    ///   - display: The display the zone is on.
    private func assign(_ window: WindowInfo, toZone index: Int, of display: ScreenGeometry) {
        store.assign(window: window, display: display.identity, layoutID: layout.id, zoneIndex: index,
                     snappedRect: zoneFrame(index, of: display))
    }

    /// One zone's frame on a display, in CG coordinates, resolved as the
    /// restorer resolves it.
    ///
    /// - Parameters:
    ///   - index: The zone.
    ///   - display: The display.
    /// - Returns: The frame.
    private func zoneFrame(_ index: Int, of display: ScreenGeometry) -> CGRect {
        let frames = ZoneResolver.resolveAll(layout, in: display.visibleFrame,
                                             spacing: ZoneSpacing(settings: settings.current))

        return CoordinateConverter.appKitToCG(frames[index])
    }

    /// Asserts a frame fills one zone of a display.
    ///
    /// - Parameters:
    ///   - frame: The frame a window was given, or nil when it was not moved.
    ///   - index: The zone it should fill.
    ///   - display: The display holding the zone.
    private func assertFrame(_ frame: CGRect?, isZone index: Int, of display: ScreenGeometry) {
        guard let frame else {
            return XCTFail("the window was not moved")
        }

        let expected = zoneFrame(index, of: display)

        XCTAssertEqual(frame.minX, expected.minX, accuracy: Self.accuracy)
        XCTAssertEqual(frame.minY, expected.minY, accuracy: Self.accuracy)
        XCTAssertEqual(frame.width, expected.width, accuracy: Self.accuracy)
        XCTAssertEqual(frame.height, expected.height, accuracy: Self.accuracy)
    }
}

private class MockStepsWindowProvider: WindowProvider {
    var windows: [WindowInfo]
    init(_ windows: [WindowInfo]) { self.windows = windows }
    func listWindows() -> [WindowInfo] { windows }
    func appIcon(for pid: pid_t) -> NSImage? { nil }
    func listWindowsResolvingTitles() -> [WindowInfo] { windows }
}
