import XCTest
import AppKit
@testable import ZonesCore

/// The overlay highlights the zone under the cursor and forgets it again.
final class ZoneOverlayHighlightTests: XCTestCase {
    private func makeManager() throws -> (ZoneOverlayManager, NSScreen) {
        let screen = try XCTUnwrap(NSScreen.screens.first, "needs a display")
        let zones = [
            Zone(index: 0, rect: CGRect(x: 0, y: 0, width: 0.5, height: 1)),
            Zone(index: 1, rect: CGRect(x: 0.5, y: 0, width: 0.5, height: 1))
        ]
        let layout = ZoneLayout(name: "Halves", zones: zones, origin: .custom)
        let manager = ZoneOverlayManager()
        manager.screensProvider = { [screen] }
        manager.appWindowsProvider = { [] }
        manager.settingsProvider = { AppSettings() }
        manager.show(layouts: [DisplayIdentity.forScreen(screen): layout])

        return (manager, screen)
    }

    /// A point a quarter or three quarters of the way across the screen's
    /// visible frame, in CoreGraphics coordinates.
    private func cgPoint(atFraction fraction: CGFloat, of screen: NSScreen) -> CGPoint {
        let visible = screen.visibleFrame
        let appKitPoint = NSPoint(x: visible.minX + visible.width * fraction, y: visible.midY)

        return CoordinateConverter.appKitToCG(appKitPoint)
    }

    func testTheZoneUnderTheCursorIsHighlighted() throws {
        let (manager, screen) = try makeManager()
        defer { manager.hide() }

        let hit = manager.updateHighlight(at: cgPoint(atFraction: 0.25, of: screen), isSpanHeld: false)

        XCTAssertEqual(hit?.zoneIndices, [0])
        XCTAssertEqual(manager.lastHitResult, hit)
        let highlighted = manager.overlayWindows.first?.overlayView.zones.filter { $0.isHighlighted }.map { $0.index }
        XCTAssertEqual(highlighted, [0])
    }

    func testSpanningKeepsTheZonesPassedThroughAndLettingGoForgetsThem() throws {
        let (manager, screen) = try makeManager()
        defer { manager.hide() }

        manager.updateHighlight(at: cgPoint(atFraction: 0.25, of: screen), isSpanHeld: true)
        let spanned = manager.updateHighlight(at: cgPoint(atFraction: 0.75, of: screen), isSpanHeld: true)
        XCTAssertEqual(spanned?.zoneIndices, [0, 1])

        let single = manager.updateHighlight(at: cgPoint(atFraction: 0.75, of: screen), isSpanHeld: false)
        XCTAssertEqual(single?.zoneIndices, [1])

        // Holding span again without moving must start from nothing: had
        // letting go only hidden zone 0, it would come back here.
        let respanned = manager.updateHighlight(at: cgPoint(atFraction: 0.75, of: screen), isSpanHeld: true)
        XCTAssertEqual(respanned?.zoneIndices, [1])
        let highlighted = manager.overlayWindows.first?.overlayView.zones.filter { $0.isHighlighted }.map { $0.index }
        XCTAssertEqual(highlighted, [1])
    }

    func testACursorOffEveryDisplayClearsTheHighlight() throws {
        let (manager, screen) = try makeManager()
        defer { manager.hide() }

        manager.updateHighlight(at: cgPoint(atFraction: 0.25, of: screen), isSpanHeld: false)
        let hit = manager.updateHighlight(at: CGPoint(x: -100_000, y: -100_000), isSpanHeld: false)

        XCTAssertNil(hit)
        XCTAssertNil(manager.lastHitResult)
        let highlighted = manager.overlayWindows.first?.overlayView.zones.filter { $0.isHighlighted }
        XCTAssertEqual(highlighted?.isEmpty, true)
    }
}
