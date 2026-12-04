import XCTest
import AppKit
import PinyridgeLicensing
@testable import ZonesCore

/// A drag's journey from the monitor to the overlay, gated by the trial.
final class DragSnapCoordinatorTests: XCTestCase {
    private var monitor: DragMonitor!
    private var overlay: ZoneOverlayManager!
    private var licensing: LicensingFixture!
    private var notice: TrialExpiredNotice!
    private var assignments: ZoneAssignmentStore!
    private var coordinator: DragSnapCoordinator!
    private var bannerCount = 0
    private var storageURL: URL!

    private let window = WindowInfo(
        windowID: 4242,
        ownerPID: 999,
        ownerName: "Dragged",
        windowTitle: "Dragged Window",
        bounds: CGRect(x: 100, y: 100, width: 800, height: 600),
        bundleIdentifier: "com.example.dragged",
        layer: 0,
        isOnScreen: true
    )

    override func setUpWithError() throws {
        try super.setUpWithError()
        let screen = try XCTUnwrap(NSScreen.screens.first, "needs a display")
        let zones = [
            Zone(index: 0, rect: CGRect(x: 0, y: 0, width: 0.5, height: 1)),
            Zone(index: 1, rect: CGRect(x: 0.5, y: 0, width: 0.5, height: 1)),
        ]
        let layout = ZoneLayout(name: "Halves", zones: zones, origin: .custom)
        let identity = DisplayIdentity.forScreen(screen)

        storageURL = FileManager.default.temporaryDirectory
            .appendingPathComponent("DragSnapCoordinatorTests-\(UUID().uuidString).json")

        monitor = DragMonitor()
        overlay = ZoneOverlayManager()
        overlay.screensProvider = { [screen] }
        overlay.appWindowsProvider = { [] }
        licensing = try LicensingFixture()
        notice = TrialExpiredNotice()
        notice.present = { [unowned self] _ in self.bannerCount += 1 }
        assignments = ZoneAssignmentStore(fileURL: storageURL)
        bannerCount = 0

        let parts = DragSnapCoordinator.Dependencies(
            dragMonitor: monitor,
            overlayManager: overlay,
            snapper: WindowSnapper(),
            assignmentStore: assignments,
            layouts: LayoutStore(storage: InMemorySettingsStorage()),
            trialManager: licensing.licensing.trialManager,
            trialExpiredNotice: notice
        )

        coordinator = DragSnapCoordinator(dependencies: parts) { [identity: layout] }
        coordinator.attach()
    }

    override func tearDown() {
        overlay?.hide()
        licensing?.tearDown()

        // A write still queued would put the file back after it is removed.
        assignments?.waitForPendingWrites()

        if let storageURL {
            try? FileManager.default.removeItem(at: storageURL)
        }

        super.tearDown()
    }

    /// A point inside the first display, in CG coordinates.
    private func pointOnFirstScreen() throws -> CGPoint {
        let screen = try XCTUnwrap(NSScreen.screens.first)
        let appKitPoint = CGPoint(x: screen.frame.minX + 50, y: screen.frame.midY)

        return CoordinateConverter.appKitToCG(appKitPoint)
    }

    func testAttachingTakesOverEveryDragCallback() {
        XCTAssertNotNil(monitor.onDragStarted)
        XCTAssertNotNil(monitor.onDragMoved)
        XCTAssertNotNil(monitor.onDragEnded)
        XCTAssertNotNil(monitor.onDragCancelled)
        XCTAssertNotNil(monitor.onPress)
    }

    func testStartingADragDoesNotShowTheOverlay() throws {
        monitor.onDragStarted?(window, try pointOnFirstScreen())

        XCTAssertTrue(overlay.overlayWindows.isEmpty,
                      "the overlay belongs to the first activated move, not the start")
    }

    func testAnActivatedMoveShowsAndHighlightsTheOverlay() throws {
        coordinator.dragMoved(to: try pointOnFirstScreen(), isActivated: true, isSpanHeld: false)

        XCTAssertEqual(overlay.overlayWindows.count, 1)
        XCTAssertEqual(overlay.lastHitResult?.primaryIndex, 0)
    }

    func testAMoveWithoutActivationHidesTheOverlay() throws {
        let point = try pointOnFirstScreen()
        coordinator.dragMoved(to: point, isActivated: true, isSpanHeld: false)
        coordinator.dragMoved(to: point, isActivated: false, isSpanHeld: false)

        XCTAssertTrue(overlay.overlayWindows.isEmpty)
    }

    func testAnExpiredTrialShowsNoZonesAndSaysWhyOncePerDrag() throws {
        licensing.keychainAnchor = Date.distantPast
        let point = try pointOnFirstScreen()

        monitor.onDragStarted?(window, point)
        coordinator.dragMoved(to: point, isActivated: true, isSpanHeld: false)
        coordinator.dragMoved(to: point, isActivated: true, isSpanHeld: false)

        XCTAssertTrue(overlay.overlayWindows.isEmpty)
        XCTAssertEqual(bannerCount, 1)
    }

    func testEndingADragWithoutZonesForgetsTheWindowsZone() throws {
        assignments.assign(window: window, display: DisplayIdentity.forScreen(try XCTUnwrap(NSScreen.screens.first)),
                           layoutID: UUID(), zoneIndex: 0, zoneIndices: [0],
                           snappedRect: CGRect(x: 0, y: 0, width: 10, height: 10))
        XCTAssertNotNil(assignments.assignment(for: window))

        coordinator.dragEnded(window: window, at: try pointOnFirstScreen(), shouldSnap: false)

        XCTAssertNil(assignments.assignment(for: window))
        XCTAssertTrue(overlay.overlayWindows.isEmpty)
    }

    func testAPressClearsALeftOverOverlayButNotAFlash() throws {
        coordinator.dragMoved(to: try pointOnFirstScreen(), isActivated: true, isSpanHeld: false)
        coordinator.pressed()
        XCTAssertTrue(overlay.overlayWindows.isEmpty, "a press must clear a stuck overlay")

        let screen = try XCTUnwrap(NSScreen.screens.first)
        let layout = ZoneLayout(name: "One", zones: [Zone(index: 0, rect: CGRect(x: 0, y: 0, width: 1, height: 1))],
                                origin: .custom)
        overlay.flashZones(layouts: [DisplayIdentity.forScreen(screen): layout], duration: 5)
        coordinator.pressed()

        XCTAssertEqual(overlay.overlayWindows.count, 1, "a press must not cut a flash short")
    }
}
