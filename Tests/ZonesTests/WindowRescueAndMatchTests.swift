import AppKit
import XCTest
@testable import ZonesCore

/// Where a stranded window is put, and how an Accessibility window is told
/// apart from its neighbours when its ID cannot be read.
final class WindowRescueAndMatchTests: XCTestCase {
    private let visible = NSRect(x: 0, y: 30, width: 1440, height: 870)

    private let wanted = WindowInfo(
        windowID: 11,
        ownerPID: 22,
        ownerName: "App",
        windowTitle: "Notes",
        bounds: CGRect(x: 200, y: 100, width: 800, height: 600),
        bundleIdentifier: "com.example.app",
        layer: 0,
        isOnScreen: true
    )

    func testAWindowThatFitsKeepsItsSizeAtTheTopLeft() {
        let frame = WindowRestorer.rescueFrame(for: CGSize(width: 800, height: 600), in: visible)

        XCTAssertEqual(frame.size, CGSize(width: 800, height: 600))
        XCTAssertEqual(frame.maxY, visible.maxY - 40)
        XCTAssertEqual(frame.minX, visible.minX + 40)
    }

    func testAWindowTallerAndWiderThanTheDisplayStaysInsideIt() {
        let frame = WindowRestorer.rescueFrame(for: CGSize(width: 5000, height: 5000), in: visible)

        XCTAssertTrue(visible.contains(frame), "\(frame) must lie inside \(visible)")
        XCTAssertEqual(frame.minY, visible.minY + 40)
        XCTAssertEqual(frame.maxX, visible.maxX - 40)
    }

    func testTheSameTitleAtTheSameOriginMatches() {
        let frame = CGRect(x: 202, y: 99, width: 800, height: 600)

        XCTAssertTrue(WindowMatcher.isMatch(title: "Notes", frame: frame, for: wanted))
    }

    func testADifferentTitleOrAFarOriginDoesNotMatch() {
        let near = CGRect(x: 200, y: 100, width: 800, height: 600)
        let far = CGRect(x: 260, y: 100, width: 800, height: 600)

        XCTAssertFalse(WindowMatcher.isMatch(title: "Other", frame: near, for: wanted))
        XCTAssertFalse(WindowMatcher.isMatch(title: "Notes", frame: far, for: wanted))
    }

    func testAnUnreadableTitleOrFrameDoesNotMatch() {
        XCTAssertFalse(WindowMatcher.isMatch(title: nil, frame: wanted.bounds, for: wanted))
        XCTAssertFalse(WindowMatcher.isMatch(title: "Notes", frame: nil, for: wanted))
    }
}
