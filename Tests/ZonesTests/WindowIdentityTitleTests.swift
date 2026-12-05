import XCTest
import AppKit
import CoreGraphics
import PinyridgeLicensing
@testable import ZonesCore

/// ZONES-295: zone memory names windows by their Accessibility titles when the
/// window server withholds them without Screen Recording permission.
final class WindowIdentityTitleTests: XCTestCase {
    /// Stand-in for an Accessibility window when testing `counterpart`.
    private struct Candidate: Equatable {
        let id: CGWindowID?
        let frame: CGRect?
        let title: String
    }

    /// Named geometry and sample-window constants for display-change tests.
    private enum DisplayFixture {
        static let width: CGFloat = 1920
        static let height: CGFloat = 1080
        static let menuBarHeight: CGFloat = 25
        static let identityKey = "window-identity-display"
        static let buildWindowID: CGWindowID = 101
        static let logsWindowID: CGWindowID = 102
        static let buildTitle = "Build"
        static let logsTitle = "Logs"
        static let firstZoneIndex = 0
        static let thirdZoneIndex = 2
        static let expectedRestoredCount = 2
    }

    private static let safari = "com.apple.Safari"
    private static let safariName = "Safari"
    private static let safariPID: pid_t = 500
    private static let defaultBounds = CGRect(x: 100, y: 100, width: 600, height: 400)
    private static let columnCount = 3
    private static let farDriftOffset: CGFloat = 5000

    private var storeURL: URL!
    private var store: ZoneAssignmentStore!
    private var overlay: ZoneOverlayManager?
    private var licensing: LicensingFixture?
    private var savedPause: (() -> Void)?

    override func setUp() {
        super.setUp()

        storeURL = FileManager.default.temporaryDirectory
            .appendingPathComponent("window_identity_title_tests_\(UUID().uuidString).json")
        store = ZoneAssignmentStore(fileURL: storeURL)
        savedPause = WindowMatcher.resolvePause

        WindowMatcher.resolvePause = {}
    }

    override func tearDown() {
        CoordinateConverter.primaryScreenHeightProvider = nil
        overlay?.hide()
        overlay = nil
        licensing?.tearDown()
        licensing = nil

        if let savedPause {
            WindowMatcher.resolvePause = savedPause
            self.savedPause = nil
        }

        store?.waitForPendingWrites()

        if let storeURL {
            try? FileManager.default.removeItem(at: storeURL)
        }

        super.tearDown()
    }

    // MARK: - Counterpart matching

    func testCounterpartPicksByWindowIDEvenWhenAnotherCandidateMatchesFrame() {
        let window = untitledWindow(id: 10, bounds: Self.defaultBounds)
        let sameFrame = Candidate(id: 20, frame: Self.defaultBounds, title: "Wrong")
        let sameID = Candidate(id: 10, frame: CGRect(x: 900, y: 500, width: 600, height: 400), title: "Right")

        let match = WindowListProvider.counterpart(of: window, among: [sameFrame, sameID],
                                                   windowID: \.id, frame: \.frame)

        XCTAssertEqual(match, sameID)
    }

    func testCounterpartFallsBackToTheOnlyCandidate() {
        let window = untitledWindow(id: 10, bounds: Self.defaultBounds)
        let only = Candidate(id: nil, frame: CGRect(x: 900, y: 500, width: 300, height: 200), title: "Only")

        let match = WindowListProvider.counterpart(of: window, among: [only],
                                                   windowID: \.id, frame: \.frame)

        XCTAssertEqual(match, only)
    }

    func testCounterpartFallsBackToMatchingFrame() {
        let window = untitledWindow(id: 10, bounds: Self.defaultBounds)
        let withinTolerance = WindowMatcher.frameMatchTolerance / 2
        let shiftedBounds = Self.defaultBounds.offsetBy(dx: withinTolerance, dy: withinTolerance)
        let elsewhere = Candidate(id: nil, frame: CGRect(x: 900, y: 500, width: 600, height: 400), title: "Elsewhere")
        let sameSpot = Candidate(id: nil, frame: shiftedBounds, title: "SameSpot")

        let match = WindowListProvider.counterpart(of: window, among: [elsewhere, sameSpot],
                                                   windowID: \.id, frame: \.frame)

        XCTAssertEqual(match, sameSpot)
    }

    func testCounterpartReturnsNilWhenMultipleCandidatesHaveNoMatch() {
        let window = untitledWindow(id: 10, bounds: Self.defaultBounds)
        let outsideTolerance = Self.defaultBounds.offsetBy(dx: WindowMatcher.frameMatchTolerance, dy: 0)
        let drifted = Candidate(id: 20, frame: outsideTolerance, title: "Drifted")
        let withoutFrame = Candidate(id: nil, frame: nil, title: "NoFrame")

        let match = WindowListProvider.counterpart(of: window, among: [drifted, withoutFrame],
                                                   windowID: \.id, frame: \.frame)

        XCTAssertNil(match)
    }

    func testCounterpartSkipsSingleCandidateWithDifferentKnownWindowID() {
        let window = untitledWindow(id: 10, bounds: Self.defaultBounds)
        let otherWindow = Candidate(id: 20, frame: Self.defaultBounds, title: "Other")

        let match = WindowListProvider.counterpart(of: window, among: [otherWindow],
                                                   windowID: \.id, frame: \.frame)

        XCTAssertNil(match)
    }

    func testCounterpartSkipsFrameMatchWithDifferentKnownWindowID() {
        let window = untitledWindow(id: 10, bounds: Self.defaultBounds)
        let sameFrameDifferentID = Candidate(id: 20, frame: Self.defaultBounds, title: "Wrong")
        let elsewhere = Candidate(id: 30, frame: CGRect(x: 900, y: 500, width: 600, height: 400), title: "Other")

        let match = WindowListProvider.counterpart(of: window, among: [sameFrameDifferentID, elsewhere],
                                                   windowID: \.id, frame: \.frame)

        XCTAssertNil(match)
    }

    func testCounterpartAllowsUnknownIDFrameMatchAlongsideDifferentKnownID() {
        let window = untitledWindow(id: 10, bounds: Self.defaultBounds)
        let sameFrameDifferentID = Candidate(id: 20, frame: Self.defaultBounds, title: "Wrong")
        let sameFrameUnknownID = Candidate(id: nil, frame: Self.defaultBounds, title: "Right")

        let match = WindowListProvider.counterpart(of: window, among: [sameFrameDifferentID, sameFrameUnknownID],
                                                   windowID: \.id, frame: \.frame)

        XCTAssertEqual(match, sameFrameUnknownID)
    }

    // MARK: - AC 1: Display reconnect

    /// Restores two untitled windows of one app to their distinct remembered
    /// zones after a display change by resolving their Accessibility titles.
    func testDisplayChangeRestoresTwoUntitledWindowsOfOneAppToTheirOwnZones() {
        CoordinateConverter.primaryScreenHeightProvider = { DisplayFixture.height }

        let display = ScreenGeometry(
            identity: DisplayIdentity(key: DisplayFixture.identityKey, source: .uuid),
            frame: CGRect(x: 0, y: 0, width: DisplayFixture.width, height: DisplayFixture.height),
            visibleFrame: CGRect(
                x: 0,
                y: 0,
                width: DisplayFixture.width,
                height: DisplayFixture.height - DisplayFixture.menuBarHeight
            )
        )
        let settings = Settings(storage: InMemorySettingsStorage(), notificationCenter: NotificationCenter())

        settings.update { $0.restoreOnDisplayChange = true }

        let layouts = LayoutStore(storage: InMemorySettingsStorage())
        let layout = LayoutTemplate.columns(Self.columnCount)
        layouts.save(layout)
        layouts.assign(layoutID: layout.id, to: display.identity)

        let zoneFrames = ZoneResolver.resolveAll(layout, in: display.visibleFrame,
                                                 spacing: ZoneSpacing(settings: settings.current))
        let zone0CG = CoordinateConverter.appKitToCG(zoneFrames[DisplayFixture.firstZoneIndex])
        let zone2CG = CoordinateConverter.appKitToCG(zoneFrames[DisplayFixture.thirdZoneIndex])
        let driftedBounds = CGRect(x: zone0CG.origin.x + Self.farDriftOffset,
                                   y: zone0CG.origin.y + Self.farDriftOffset,
                                   width: Self.defaultBounds.width,
                                   height: Self.defaultBounds.height)

        let buildListed = untitledWindow(id: DisplayFixture.buildWindowID, bounds: driftedBounds)
        let logsListed = untitledWindow(id: DisplayFixture.logsWindowID, bounds: driftedBounds)
        store.assign(window: buildListed.retitled(DisplayFixture.buildTitle), display: display.identity,
                     layoutID: layout.id, zoneIndex: DisplayFixture.firstZoneIndex, snappedRect: zone0CG)
        store.assign(window: logsListed.retitled(DisplayFixture.logsTitle), display: display.identity,
                     layoutID: layout.id, zoneIndex: DisplayFixture.thirdZoneIndex, snappedRect: zone2CG)

        let provider = TitleResolvingWindowProvider(
            windows: [buildListed, logsListed],
            resolvedTitles: [
                buildListed.windowID: DisplayFixture.buildTitle,
                logsListed.windowID: DisplayFixture.logsTitle,
            ]
        )
        let restorer = WindowRestorer(
            assignmentStore: store,
            settings: settings,
            layouts: layouts,
            snapper: makeNoOpSnapper(),
            windowProvider: provider
        )

        restorer.displaysProvider = { [display] }

        var restored: [CGWindowID: CGRect] = [:]

        restorer.onWindowRestored = { window, frame in
            restored[window.windowID] = frame
        }

        restorer.handleDisplayChange()

        XCTAssertNotEqual(zone0CG, zone2CG)
        XCTAssertEqual(restored.count, DisplayFixture.expectedRestoredCount)
        XCTAssertEqual(restored[buildListed.windowID], zone0CG)
        XCTAssertEqual(restored[logsListed.windowID], zone2CG)
    }

    // MARK: - AC 2: Drag snapping

    func testSnappingASecondUntitledWindowKeepsTheFirstWindowsRememberedZone() throws {
        let screen = try XCTUnwrap(NSScreen.screens.first, "needs a display")
        let first = untitledWindow(id: 201, bounds: Self.defaultBounds)
        let second = untitledWindow(id: 202, bounds: Self.defaultBounds)
        let provider = TitleResolvingWindowProvider(
            windows: [first, second],
            resolvedTitles: [first.windowID: "Docs", second.windowID: "Mail"]
        )
        let (coordinator, overlayManager, _) = try makeDragCoordinator(screen: screen, windowProvider: provider)

        let leftPoint = cgPoint(on: screen, horizontalFraction: 0.25)
        coordinator.dragMoved(to: leftPoint, isActivated: true, isSpanHeld: false)
        XCTAssertEqual(overlayManager.lastHitResult?.primaryIndex, 0)
        coordinator.dragEnded(window: first, at: leftPoint, shouldSnap: true)

        let rightPoint = cgPoint(on: screen, horizontalFraction: 0.75)
        coordinator.dragMoved(to: rightPoint, isActivated: true, isSpanHeld: false)
        XCTAssertEqual(overlayManager.lastHitResult?.primaryIndex, 1)
        coordinator.dragEnded(window: second, at: rightPoint, shouldSnap: true)

        XCTAssertEqual(store.assignment(for: first.retitled("Docs"))?.zoneIndex, 0)
        XCTAssertEqual(store.assignment(for: second.retitled("Mail"))?.zoneIndex, 1)
        XCTAssertEqual(store.allAssignments().count, 2)
    }

    func testForgettingASecondUntitledWindowKeepsTheFirstWindowsRememberedZone() throws {
        let screen = try XCTUnwrap(NSScreen.screens.first, "needs a display")
        let identity = DisplayIdentity.forScreen(screen)
        let first = untitledWindow(id: 201, bounds: Self.defaultBounds)
        let second = untitledWindow(id: 202, bounds: Self.defaultBounds)
        let provider = TitleResolvingWindowProvider(
            windows: [first, second],
            resolvedTitles: [first.windowID: "Docs", second.windowID: "Mail"]
        )
        let (coordinator, _, layout) = try makeDragCoordinator(screen: screen, windowProvider: provider)

        store.assign(window: first.retitled("Docs"), display: identity, layoutID: layout.id,
                     zoneIndex: 0, snappedRect: .zero)
        store.assign(window: second.retitled("Mail"), display: identity, layoutID: layout.id,
                     zoneIndex: 1, snappedRect: .zero)

        coordinator.dragEnded(window: second, at: cgPoint(on: screen, horizontalFraction: 0.75), shouldSnap: false)

        XCTAssertEqual(store.assignment(for: first.retitled("Docs"))?.zoneIndex, 0)
        XCTAssertNil(store.assignment(for: second.retitled("Mail")))
    }

    // MARK: - Helpers

    /// Builds a listed Safari window with a withheld (`nil`) title.
    ///
    /// - Parameters:
    ///   - id: The window-server ID.
    ///   - bounds: The window's frame in CG screen coordinates.
    /// - Returns: The untitled window.
    private func untitledWindow(id: CGWindowID, bounds: CGRect) -> WindowInfo {
        WindowInfo(
            windowID: id,
            ownerPID: Self.safariPID,
            ownerName: Self.safariName,
            windowTitle: nil,
            bounds: bounds,
            bundleIdentifier: Self.safari,
            layer: 0,
            isOnScreen: true
        )
    }

    /// A snapper whose matcher never touches real Accessibility elements.
    ///
    /// - Returns: The no-op snapper.
    private func makeNoOpSnapper() -> WindowSnapper {
        let matcher = WindowMatcher()

        matcher.resolveOnceForTesting = { _ in nil }

        return WindowSnapper(windowMatcher: matcher)
    }

    /// Builds a drag snap coordinator over a two-zone layout on one display,
    /// using in-memory settings and layout stores.
    ///
    /// - Parameters:
    ///   - screen: The display to assign the layout to.
    ///   - windowProvider: Supplies resolved window titles during drag release.
    /// - Returns: The coordinator, its overlay manager and the assigned layout.
    /// - Throws: When `LicensingFixture` cannot initialize.
    private func makeDragCoordinator(
        screen: NSScreen,
        windowProvider: WindowProvider
    ) throws -> (DragSnapCoordinator, ZoneOverlayManager, ZoneLayout) {
        let zones = [
            Zone(index: 0, rect: CGRect(x: 0, y: 0, width: 0.5, height: 1)),
            Zone(index: 1, rect: CGRect(x: 0.5, y: 0, width: 0.5, height: 1)),
        ]
        let layout = ZoneLayout(name: "Halves", zones: zones, origin: .custom)
        let identity = DisplayIdentity.forScreen(screen)
        let settings = Settings(storage: InMemorySettingsStorage(), notificationCenter: NotificationCenter())
        let layouts = LayoutStore(storage: InMemorySettingsStorage())
        layouts.save(layout)
        layouts.assign(layoutID: layout.id, to: identity)

        let monitor = DragMonitor()
        monitor.windowProvider = windowProvider

        let overlayManager = ZoneOverlayManager()

        overlayManager.screensProvider = { [screen] }

        overlayManager.appWindowsProvider = { [] }

        overlayManager.settingsProvider = { settings.current }

        overlay = overlayManager

        let fixture = try LicensingFixture()
        licensing = fixture

        let parts = DragSnapCoordinator.Dependencies(
            dragMonitor: monitor,
            overlayManager: overlayManager,
            snapper: makeNoOpSnapper(),
            assignmentStore: store,
            layouts: layouts,
            trialManager: fixture.licensing.trialManager,
            trialExpiredNotice: TrialExpiredNotice()
        )

        let coordinator = DragSnapCoordinator(dependencies: parts) { [identity: layout] }

        coordinator.screensProvider = { [screen] }

        coordinator.attach()

        return (coordinator, overlayManager, layout)
    }

    /// A point inside a display's visible frame, in CG screen coordinates.
    ///
    /// - Parameters:
    ///   - screen: The display.
    ///   - horizontalFraction: Position across `visibleFrame.width` from `0` to `1`.
    /// - Returns: The point in CG coordinates.
    private func cgPoint(on screen: NSScreen, horizontalFraction: CGFloat) -> CGPoint {
        let appKitPoint = CGPoint(
            x: screen.visibleFrame.minX + screen.visibleFrame.width * horizontalFraction,
            y: screen.visibleFrame.midY
        )

        return CoordinateConverter.appKitToCG(appKitPoint)
    }
}

/// A window provider that withholds titles from `listWindows()` and resolves
/// them from a dictionary, as Accessibility does without Screen Recording.
private struct TitleResolvingWindowProvider: WindowProvider {
    let windows: [WindowInfo]
    let resolvedTitles: [CGWindowID: String]

    /// - Returns: The windows, as the window server lists them.
    func listWindows() -> [WindowInfo] {
        windows
    }

    /// - Returns: The windows with their resolved Accessibility titles.
    func listWindowsResolvingTitles() -> [WindowInfo] {
        windows.map(resolvingTitle(of:))
    }

    /// Fills in a window's title from `resolvedTitles` when present.
    ///
    /// - Parameter window: The window as listed.
    /// - Returns: The window with its resolved title, or unchanged.
    func resolvingTitle(of window: WindowInfo) -> WindowInfo {
        guard let title = resolvedTitles[window.windowID] else {
            return window
        }

        return window.retitled(title)
    }

    /// - Parameter pid: Unused.
    /// - Returns: nil.
    func appIcon(for pid: pid_t) -> NSImage? {
        nil
    }
}
