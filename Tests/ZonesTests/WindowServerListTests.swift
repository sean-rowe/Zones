import XCTest
import CoreGraphics
@testable import ZonesCore

/// The small pieces the window list, the eligibility report and the Tack
/// strip detector share.
final class WindowServerListTests: XCTestCase {

    func testBoundsAreReadFromAnEntry() {
        let entry: [String: Any] = [
            kCGWindowBounds as String: ["X": CGFloat(10), "Y": CGFloat(20),
                                        "Width": CGFloat(300), "Height": CGFloat(200)]
        ]

        XCTAssertEqual(WindowServerList.bounds(of: entry), CGRect(x: 10, y: 20, width: 300, height: 200))
    }

    func testAMissingEdgeIsReadAsZero() {
        let entry: [String: Any] = [
            kCGWindowBounds as String: ["Width": CGFloat(300), "Height": CGFloat(200)]
        ]

        XCTAssertEqual(WindowServerList.bounds(of: entry), CGRect(x: 0, y: 0, width: 300, height: 200))
    }

    func testAnEntryWithoutBoundsHasNone() {
        XCTAssertNil(WindowServerList.bounds(of: [kCGWindowLayer as String: 0]))
        XCTAssertNil(WindowServerList.bounds(of: [kCGWindowBounds as String: "not a dictionary"]))
    }

    func testThereIsNoEntryForAWindowThatDoesNotExist() {
        XCTAssertNil(WindowServerList.entry(forWindowID: CGWindowID.max))
    }

    func testOnScreenEntriesAllCarryAWindowNumber() throws {
        // Nil only when there is no window server to ask, as on a headless runner.
        let entries = try XCTUnwrap(WindowServerList.onScreenEntries(),
                                    "no window server in this session")

        for entry in entries {
            XCTAssertNotNil(entry[kCGWindowNumber as String] as? CGWindowID)
        }
    }

    func testRetitlingAWindowChangesNothingElse() {
        let window = WindowInfo(
            windowID: 7,
            ownerPID: 500,
            ownerName: "Notes",
            windowTitle: nil,
            bounds: CGRect(x: 1, y: 2, width: 300, height: 400),
            bundleIdentifier: "com.apple.Notes",
            layer: 0,
            isOnScreen: true
        )

        let retitled = window.retitled("Shopping")

        XCTAssertEqual(retitled.windowTitle, "Shopping")
        XCTAssertEqual(retitled.windowID, window.windowID)
        XCTAssertEqual(retitled.ownerPID, window.ownerPID)
        XCTAssertEqual(retitled.ownerName, window.ownerName)
        XCTAssertEqual(retitled.bounds, window.bounds)
        XCTAssertEqual(retitled.bundleIdentifier, window.bundleIdentifier)
        XCTAssertEqual(retitled.layer, window.layer)
        XCTAssertEqual(retitled.isOnScreen, window.isOnScreen)
    }

    func testAProcessThatDoesNotExistOffersNoWindows() {
        let answer = WindowMatcher.axWindows(ofApplication: -1)

        XCTAssertNil(answer.windows)
        XCTAssertNotEqual(answer.status, .success)
    }

    func testTheLogNameNeverContainsTheWindowTitle() {
        let title = "Payslip March.pdf"

        let window = WindowInfo(
            windowID: 9,
            ownerPID: 500,
            ownerName: "Preview",
            windowTitle: title,
            bounds: CGRect(x: 0, y: 0, width: 300, height: 400),
            bundleIdentifier: "com.apple.Preview",
            layer: 0,
            isOnScreen: true
        )

        XCTAssertEqual(window.logName, "Preview")
        XCTAssertFalse(window.logName.contains(title))
        XCTAssertFalse(window.retitled("Bank statement").logName.contains("Bank statement"))
    }
}
