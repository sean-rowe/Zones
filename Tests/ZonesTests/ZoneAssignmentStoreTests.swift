import XCTest
import AppKit
import CoreGraphics
@testable import ZonesCore

final class ZoneAssignmentStoreTests: XCTestCase {
    private var tempURL: URL!
    private var store: ZoneAssignmentStore!

    private let testWindow = WindowInfo(
        windowID: 101,
        ownerPID: 500,
        ownerName: "Safari",
        windowTitle: "Piny Ridge Labs",
        bounds: CGRect(x: 100, y: 100, width: 800, height: 600),
        bundleIdentifier: "com.apple.Safari",
        layer: 0,
        isOnScreen: true
    )

    override func setUp() {
        super.setUp()
        tempURL = FileManager.default.temporaryDirectory
            .appendingPathComponent("zone_assignments_test_\(UUID().uuidString).json")
        store = ZoneAssignmentStore(fileURL: tempURL)
    }

    override func tearDown() {
        // A write still queued would put the file back after it is removed.
        store.waitForPendingWrites()

        if FileManager.default.fileExists(atPath: tempURL.path) {
            try? FileManager.default.removeItem(at: tempURL)
        }
        super.tearDown()
    }

    func testAssignmentRecordedAndSurvivesRelaunch() throws {
        let display = DisplayIdentity(key: "test-display-1", source: .uuid)
        let layoutID = UUID()
        let snappedRect = CGRect(x: 0, y: 0, width: 960, height: 1080)

        // 1. Assign window to zone 2
        store.assign(
            window: testWindow,
            display: display,
            layoutID: layoutID,
            zoneIndex: 2,
            snappedRect: snappedRect
        )

        let initialAssignment = store.assignment(for: testWindow)
        XCTAssertNotNil(initialAssignment)
        XCTAssertEqual(initialAssignment?.zoneIndex, 2)
        XCTAssertEqual(initialAssignment?.displayIdentity, display)

        // Force synchronous flush to disk
        try store.saveSynchronously()

        // 2. Relaunch simulation: create a new store reading from the same file
        let reloadedStore = ZoneAssignmentStore(fileURL: tempURL)
        let restoredAssignment = reloadedStore.assignment(for: testWindow)

        XCTAssertNotNil(restoredAssignment, "Assignment must survive relaunch")
        XCTAssertEqual(restoredAssignment?.zoneIndex, 2)
        XCTAssertEqual(restoredAssignment?.displayIdentity, display)
        XCTAssertEqual(restoredAssignment?.windowIdentity.bundleIdentifier, "com.apple.Safari")
        XCTAssertEqual(restoredAssignment?.windowIdentity.windowTitle, "Piny Ridge Labs")
    }

    func testAnAssignmentIsOnDiskOnceThePendingWritesAreDone() {
        store.assign(window: testWindow, display: DisplayIdentity(key: "test-display-1", source: .uuid),
                     layoutID: UUID(), zoneIndex: 1, snappedRect: CGRect(x: 0, y: 0, width: 960, height: 1080))

        store.waitForPendingWrites()

        XCTAssertEqual(ZoneAssignmentStore(fileURL: tempURL).assignment(for: testWindow)?.zoneIndex, 1)
    }

    func testTheControllerFinishesTheStoresPendingWrites() {
        let center = NotificationCenter()
        let controller = ZonesController(
            permission: AccessibilityPermission(notificationCenter: center, trustProvider: { true }),
            settings: Settings(storage: InMemorySettingsStorage(), notificationCenter: center),
            layouts: LayoutStore(storage: InMemorySettingsStorage()),
            displays: DisplayObserver(sourceCenter: center, notificationCenter: center),
            assignmentStore: store
        )
        store.assign(window: testWindow, display: DisplayIdentity(key: "test-display-1", source: .uuid),
                     layoutID: UUID(), zoneIndex: 1, snappedRect: CGRect(x: 0, y: 0, width: 960, height: 1080))

        controller.finishPendingWrites()

        XCTAssertEqual(ZoneAssignmentStore(fileURL: tempURL).assignment(for: testWindow)?.zoneIndex, 1)
    }

    func testDraggedOutsideWithoutSnappingDropsAssignment() {
        let display = DisplayIdentity(key: "test-display-1", source: .uuid)
        store.assign(
            window: testWindow,
            display: display,
            layoutID: UUID(),
            zoneIndex: 2,
            snappedRect: CGRect(x: 0, y: 0, width: 960, height: 1080)
        )

        XCTAssertNotNil(store.assignment(for: testWindow))

        // When dragged outside without snapping, assignment is dropped
        store.removeAssignment(for: testWindow)

        XCTAssertNil(store.assignment(for: testWindow), "Assignment must be dropped when window is moved without snapping")
    }

    func testWindowRestorerRescueOffScreenWindow() {
        let screen = NSScreen.main ?? NSScreen.screens.first!
        let restorer = WindowRestorer(
            assignmentStore: store,
            settings: Settings(storage: InMemorySettingsStorage(), notificationCenter: NotificationCenter()),
            layouts: LayoutStore(storage: InMemorySettingsStorage())
        )
        restorer.displaysProvider = { [ScreenGeometry(screen: screen)] }

        // Window far off-screen at x: 10000, y: 10000
        let offScreenWindow = WindowInfo(
            windowID: 202,
            ownerPID: 600,
            ownerName: "Notes",
            windowTitle: "Offscreen",
            bounds: CGRect(x: 10000, y: 10000, width: 600, height: 400),
            bundleIdentifier: "com.apple.Notes",
            layer: 0,
            isOnScreen: false
        )

        XCTAssertTrue(restorer.isWindowOffScreen(window: offScreenWindow, displays: [ScreenGeometry(screen: screen)]))

        var rescuedCG: CGRect?
        restorer.onWindowRescued = { _, target in
            rescuedCG = target
        }

        class MockWindowProvider: WindowProvider {
            var windows: [WindowInfo]
            init(_ windows: [WindowInfo]) { self.windows = windows }
            func listWindows() -> [WindowInfo] { windows }
            func appIcon(for pid: pid_t) -> NSImage? { nil }
            func listWindowsResolvingTitles() -> [WindowInfo] { windows }
        }

        restorer.windowProvider = MockWindowProvider([offScreenWindow])
        restorer.handleDisplayChange()

        XCTAssertNotNil(rescuedCG, "Off-screen window must be rescued")
        let appKitRescued = CoordinateConverter.cgToAppKit(rescuedCG!)
        XCTAssertTrue(screen.visibleFrame.intersects(appKitRescued), "Rescued window must land within visibleFrame")
    }

    // MARK: - What is read back from disk

    /// One stored assignment as the JSON the store writes.
    private func storedAssignment(bundle: String = "com.apple.Safari",
                                  zoneIndex: Int = 1,
                                  zoneIndices: [Int] = [1],
                                  timestamp: Double = 0) -> [String: Any] {
        [
            "windowIdentity": ["bundleIdentifier": bundle, "windowTitle": "Piny Ridge Labs", "axIndex": 0],
            "displayIdentity": ["key": "test-display-1", "source": "uuid"],
            "layoutID": "00000000-0000-0000-0000-000000000001",
            "zoneIndex": zoneIndex,
            "zoneIndices": zoneIndices,
            "snappedRect": [[0, 0], [960, 1080]],
            "timestamp": timestamp
        ]
    }

    private func writeStored(_ assignments: [[String: Any]]) throws {
        try JSONSerialization.data(withJSONObject: assignments).write(to: tempURL)
    }

    func testStoredAssignmentInTheWrittenFormatIsReadBack() throws {
        try writeStored([storedAssignment(zoneIndex: 1)])

        let reloaded = ZoneAssignmentStore(fileURL: tempURL)

        XCTAssertEqual(reloaded.assignment(for: testWindow)?.zoneIndex, 1)
    }

    func testANegativeZoneIndexOnDiskIsIgnored() throws {
        try writeStored([storedAssignment(zoneIndex: -1, zoneIndices: [-1])])

        let reloaded = ZoneAssignmentStore(fileURL: tempURL)

        XCTAssertNil(reloaded.assignment(for: testWindow),
                     "a negative index would be used as an array index on restore")
    }

    func testAnAssignmentNamingNoApplicationIsIgnored() throws {
        try writeStored([storedAssignment(bundle: "")])

        XCTAssertTrue(ZoneAssignmentStore(fileURL: tempURL).allAssignments().isEmpty)
    }

    func testOfTwoEntriesForOneWindowTheNewerWins() throws {
        try writeStored([
            storedAssignment(zoneIndex: 0, zoneIndices: [0], timestamp: 100),
            storedAssignment(zoneIndex: 2, zoneIndices: [2], timestamp: 200),
            storedAssignment(zoneIndex: 1, zoneIndices: [1], timestamp: 50)
        ])

        let reloaded = ZoneAssignmentStore(fileURL: tempURL)

        XCTAssertEqual(reloaded.allAssignments().count, 1)
        XCTAssertEqual(reloaded.assignment(for: testWindow)?.zoneIndex, 2)
    }

    func testAStoredEntryWithNoZoneListGetsItsPrimaryZone() throws {
        try writeStored([storedAssignment(zoneIndex: 3, zoneIndices: [])])

        let reloaded = ZoneAssignmentStore(fileURL: tempURL)

        XCTAssertEqual(reloaded.assignment(for: testWindow)?.zoneIndices, [3])
    }

    func testAFileThatIsNotAssignmentsReportsFailureAndKeepsMemory() throws {
        // Written straight to disk: assigning through the store queues a save
        // that could land after the corrupt bytes and replace them.
        try writeStored([storedAssignment(zoneIndex: 2, zoneIndices: [2])])
        let loaded = ZoneAssignmentStore(fileURL: tempURL)
        try Data("not json".utf8).write(to: tempURL)

        XCTAssertFalse(loaded.load())
        XCTAssertEqual(loaded.assignment(for: testWindow)?.zoneIndex, 2)
    }

    func testAMissingFileIsNotAFailure() {
        XCTAssertTrue(store.load())
    }

    func testSavingWhereNoFolderCanBeMadeNamesTheStep() throws {
        // A regular file stands where the folder would have to be.
        let blocker = FileManager.default.temporaryDirectory
            .appendingPathComponent("zone_assignments_blocker_\(UUID().uuidString)")
        try Data().write(to: blocker)
        defer { try? FileManager.default.removeItem(at: blocker) }

        let blocked = ZoneAssignmentStore(fileURL: blocker.appendingPathComponent("zone_assignments.json"))

        XCTAssertThrowsError(try blocked.saveSynchronously()) { error in
            guard case ZoneAssignmentStoreError.directoryNotCreated = error else {
                return XCTFail("expected directoryNotCreated, got \(error)")
            }
        }
    }

    func testTheNewestAssignmentOfAnApplicationIsTheOneChosen() throws {
        var older = storedAssignment(zoneIndex: 0, zoneIndices: [0], timestamp: 100)
        older["windowIdentity"] = ["bundleIdentifier": "com.apple.Safari", "windowTitle": "Older", "axIndex": 0]
        var newest = storedAssignment(zoneIndex: 2, zoneIndices: [2], timestamp: 300)
        newest["windowIdentity"] = ["bundleIdentifier": "com.apple.Safari", "windowTitle": "Newest", "axIndex": 0]
        var middle = storedAssignment(zoneIndex: 1, zoneIndices: [1], timestamp: 200)
        middle["windowIdentity"] = ["bundleIdentifier": "com.apple.Safari", "windowTitle": "Middle", "axIndex": 0]
        let other = storedAssignment(bundle: "com.apple.Notes", zoneIndex: 3, zoneIndices: [3], timestamp: 900)
        try writeStored([older, newest, middle, other])

        let reloaded = ZoneAssignmentStore(fileURL: tempURL)

        XCTAssertEqual(reloaded.allAssignments().count, 4)
        XCTAssertEqual(reloaded.latestAssignment(forBundleIdentifier: "com.apple.Safari")?.zoneIndex, 2)
        XCTAssertNil(reloaded.latestAssignment(forBundleIdentifier: "com.example.Unknown"))
    }
}
