import XCTest
import AppKit
@testable import ZonesCore

/// ZONES-275 (AC-2) on real windows: restoring a workspace moves two open
/// windows into their zones in under 300 ms.
///
/// Opt-in, because it opens TextEdit on the main display and moves its
/// windows: set ZONES_WORKSPACE_LIVE to run it. Layouts are kept in memory,
/// so the installed Zones' layouts are not touched, and TextEdit is quit
/// afterwards.
final class WorkspaceLiveTests: XCTestCase {
    private static let liveVariable = "ZONES_WORKSPACE_LIVE"
    private static let textEdit = "com.apple.TextEdit"
    private static let restoreTimeLimit: TimeInterval = 0.3
    private static let windowWaitLimit: TimeInterval = 10
    private static let pollInterval: TimeInterval = 0.1
    private static let settlePollCount = 3
    private static let settlePollInterval: TimeInterval = 0.15
    private static let settleTimeLimit: TimeInterval = 10
    private static let initialStablePollCount = 0
    private static let firstStablePollCount = 1
    private static let stablePollStep = 1
    private static let settleFailureMessage = "TextEdit windows did not settle before timeout"
    private static let documentNames = ["Zones workspace A.txt", "Zones workspace B.txt"]
    private static let tempDirectoryPrefix = "zones_workspace_live_"
    private static let assignmentsFileName = "workspace_live_assignments.json"
    private static let columns = 2

    /// The session key that says the screen is locked. While it is, every
    /// app answers Accessibility with a stand-in for itself instead of its
    /// windows, so no window can be found or moved.
    private static let screenLockedKey = "CGSSessionScreenIsLocked"

    private var ownedTemporaryDirectory: URL?

    /// The TextEdit this test opened, and so may quit. A TextEdit the user
    /// already had open is never touched.
    private var openedTextEdit: NSRunningApplication?

    override func tearDown() {
        openedTextEdit?.terminate()
        removeOwnedTemporaryDirectory()
        super.tearDown()
    }

    func testTemporaryDocumentsUseAUniqueOwnedDirectoryAndCleanupRemovesOnlyIt() throws {
        let sharedTemp = FileManager.default.temporaryDirectory.standardizedFileURL
        let siblingFile = sharedTemp.appendingPathComponent("zones_sibling_\(UUID().uuidString).txt")
        try Data().write(to: siblingFile)

        addTeardownBlock {
            try? FileManager.default.removeItem(at: siblingFile)
        }

        let firstURLs = try createTemporaryDocuments()
        let firstDirectory = try XCTUnwrap(firstURLs.first?.deletingLastPathComponent().standardizedFileURL)

        XCTAssertEqual(firstURLs.count, Self.documentNames.count)
        XCTAssertNotEqual(firstDirectory, sharedTemp, "documents must live inside a test-owned directory")
        XCTAssertEqual(firstDirectory.deletingLastPathComponent().standardizedFileURL, sharedTemp)

        for url in firstURLs {
            XCTAssertEqual(url.deletingLastPathComponent().standardizedFileURL, firstDirectory)
            XCTAssertTrue(FileManager.default.fileExists(atPath: url.path))
        }

        let secondSuite = WorkspaceLiveTests()
        let secondURLs = try secondSuite.createTemporaryDocuments()
        let secondDirectory = try XCTUnwrap(secondURLs.first?.deletingLastPathComponent().standardizedFileURL)

        XCTAssertNotEqual(firstDirectory, secondDirectory, "each test run must get its own directory")

        secondSuite.removeOwnedTemporaryDirectory()

        XCTAssertFalse(FileManager.default.fileExists(atPath: secondDirectory.path))
        XCTAssertTrue(FileManager.default.fileExists(atPath: firstDirectory.path))
        XCTAssertTrue(FileManager.default.fileExists(atPath: siblingFile.path))

        removeOwnedTemporaryDirectory()

        XCTAssertFalse(FileManager.default.fileExists(atPath: firstDirectory.path))
        XCTAssertTrue(FileManager.default.fileExists(atPath: siblingFile.path))
    }

    func testRestoringMovesRealWindowsIntoTheirZonesInUnder300ms() throws {
        guard ProcessInfo.processInfo.environment[Self.liveVariable] != nil else {
            throw XCTSkip("set \(Self.liveVariable) to move real windows")
        }

        try XCTSkipUnless(AXIsProcessTrusted(), "this process is not trusted for Accessibility")
        try XCTSkipIf(Self.isScreenLocked, "the screen is locked, so no app shows its windows to Accessibility")
        try XCTSkipIf(!NSRunningApplication.runningApplications(withBundleIdentifier: Self.textEdit).isEmpty,
                      "TextEdit is already open; not touching the user's documents")

        let display = try XCTUnwrap(ScreenGeometry.attached().first)
        let layouts = LayoutStore(storage: InMemorySettingsStorage())
        let layout = LayoutTemplate.columns(Self.columns)
        layouts.save(layout)

        let profile = WorkspaceProfile(
            name: "Live",
            displayLayouts: [ProfileDisplayLayout(display: display.identity, layoutID: layout.id)],
            placements: (0..<Self.columns).map {
                ProfilePlacement(matcher: AppMatcher(bundleIdentifier: Self.textEdit), display: display.identity,
                                 zoneIndices: [$0])
            }
        )

        try openTwoDocuments()

        let assignmentsURL = try makeOwnedTemporaryDirectory()
            .appendingPathComponent(Self.assignmentsFileName)
        let activator = WorkspaceActivator(
            layouts: layouts,
            settings: Settings(storage: InMemorySettingsStorage(), notificationCenter: NotificationCenter()),
            assignmentStore: ZoneAssignmentStore(fileURL: assignmentsURL)
        )

        let start = Date()
        let activation = activator.activate(profile)
        let duration = Date().timeIntervalSince(start)

        print("Restored \(activation.placed.count) real windows in \(Int(duration * 1000)) ms")

        XCTAssertEqual(activation.placed.count, Self.columns)
        XCTAssertLessThan(duration, Self.restoreTimeLimit)
        try assertWindowsFill(layout, on: display)
    }

    // MARK: - Helpers

    /// Creates the two empty TextEdit documents inside this test's unique
    /// temporary directory.
    ///
    /// - Returns: The created document URLs.
    /// - Throws: When the directory or either document cannot be created.
    func createTemporaryDocuments() throws -> [URL] {
        let folder = try makeOwnedTemporaryDirectory()
        let urls = Self.documentNames.map { folder.appendingPathComponent($0) }

        for url in urls {
            try Data().write(to: url)
        }

        return urls
    }

    /// Creates a unique temporary directory owned by this test once and keeps
    /// it for removal in `tearDown()`.
    ///
    /// - Returns: The owned directory URL.
    /// - Throws: When the directory cannot be created.
    private func makeOwnedTemporaryDirectory() throws -> URL {
        if let existing = ownedTemporaryDirectory {
            return existing
        }

        let directory = FileManager.default.temporaryDirectory
            .appendingPathComponent("\(Self.tempDirectoryPrefix)\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        ownedTemporaryDirectory = directory

        return directory
    }

    /// Removes only the unique temporary directory created for this test.
    func removeOwnedTemporaryDirectory() {
        guard let directory = ownedTemporaryDirectory else {
            return
        }

        try? FileManager.default.removeItem(at: directory)
        ownedTemporaryDirectory = nil
    }

    /// Writes two text files and opens them in TextEdit, waiting until both
    /// windows are listed and their frames have settled.
    ///
    /// - Throws: When the files cannot be written or the windows do not appear.
    private func openTwoDocuments() throws {
        let documentURLs = try createTemporaryDocuments()

        let appURL = try XCTUnwrap(NSWorkspace.shared.urlForApplication(withBundleIdentifier: Self.textEdit))
        let opened = expectation(description: "TextEdit opened the documents")

        NSWorkspace.shared.open(documentURLs, withApplicationAt: appURL,
                                configuration: NSWorkspace.OpenConfiguration()) { [weak self] app, error in
            XCTAssertNil(error)
            self?.openedTextEdit = app
            opened.fulfill()
        }

        wait(for: [opened], timeout: Self.windowWaitLimit)

        let deadline = Date().addingTimeInterval(Self.windowWaitLimit)

        while textEditWindows().count < Self.columns, Date() < deadline {
            RunLoop.current.run(until: Date().addingTimeInterval(Self.pollInterval))
        }

        XCTAssertGreaterThanOrEqual(textEditWindows().count, Self.columns)
        XCTAssertTrue(waitUntilWindowsSettle(), Self.settleFailureMessage)
    }

    /// Waits until both TextEdit windows are listed with unchanged frames
    /// across `settlePollCount` consecutive polls.
    ///
    /// - Returns: True when the windows settled before `settleTimeLimit`.
    private func waitUntilWindowsSettle() -> Bool {
        let deadline = Date().addingTimeInterval(Self.settleTimeLimit)
        var previousFrames: [CGWindowID: CGRect]?
        var stablePolls = Self.initialStablePollCount

        while Date() < deadline {
            let currentFrames = settledFrameSnapshot()

            if let currentFrames, currentFrames == previousFrames {
                stablePolls += Self.stablePollStep

                if stablePolls >= Self.settlePollCount {
                    return true
                }
            } else {
                previousFrames = currentFrames
                stablePolls = currentFrames == nil ? Self.initialStablePollCount : Self.firstStablePollCount
            }

            RunLoop.current.run(until: Date().addingTimeInterval(Self.settlePollInterval))
        }

        return false
    }

    /// Snapshots TextEdit's listed window frames once at least `columns`
    /// windows are present.
    ///
    /// - Returns: Each window's bounds keyed by window ID, or nil when fewer
    ///   than `columns` windows are listed.
    private func settledFrameSnapshot() -> [CGWindowID: CGRect]? {
        let windows = textEditWindows()

        guard windows.count >= Self.columns else {
            return nil
        }

        return Dictionary(windows.map { ($0.windowID, $0.bounds) }) { first, _ in first }
    }

    /// Whether the login session's screen is locked.
    private static var isScreenLocked: Bool {
        let session = CGSessionCopyCurrentDictionary() as? [String: Any]

        return session?[screenLockedKey] as? Bool ?? false
    }

    /// TextEdit's windows, as the window server lists them.
    ///
    /// - Returns: The windows, front to back.
    private func textEditWindows() -> [WindowInfo] {
        WindowListProvider().listWindows().filter { $0.bundleIdentifier == Self.textEdit }
    }

    /// Checks that each zone of the layout holds one TextEdit window after the
    /// window server finishes publishing the committed Accessibility frames.
    ///
    /// - Parameters:
    ///   - layout: The layout restored.
    ///   - display: The display it is on.
    /// - Throws: When the window list cannot be read.
    private func assertWindowsFill(_ layout: ZoneLayout, on display: ScreenGeometry) throws {
        XCTAssertTrue(waitUntilWindowsSettle(), Self.settleFailureMessage)

        let zones = ZoneResolver.resolveAll(layout, in: display.visibleFrame,
                                            spacing: ZoneSpacing(settings: AppSettings()))
            .map { CoordinateConverter.appKitToCG($0) }
        let frames = textEditWindows().map(\.bounds)

        for zone in zones {
            XCTAssertTrue(frames.contains { SnapReconciler.reconcile(actual: $0, target: zone) == .accepted },
                          "no window fills \(zone); windows are at \(frames)")
        }
    }
}
