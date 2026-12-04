import XCTest
import AppKit
@testable import ZonesCore

/// An overlay window the manager no longer holds must still come down.
final class ZoneOverlayStrayTests: XCTestCase {
    private var windows: [NSWindow] = []

    override func tearDown() {
        for window in windows { window.orderOut(nil) }
        windows = []
        super.tearDown()
    }

    private func overlayOnScreen() throws -> ZoneOverlayWindow {
        let screen = try XCTUnwrap(NSScreen.screens.first, "needs a display")
        let window = ZoneOverlayWindow(screen: screen)
        window.orderFrontRegardless()
        windows.append(window)
        return window
    }

    func testHideClosesAnOverlayWindowItNoLongerHolds() throws {
        let stray = try overlayOnScreen()
        XCTAssertTrue(stray.isVisible)

        let manager = ZoneOverlayManager()
        manager.appWindowsProvider = { [unowned self] in self.windows }
        manager.hide()

        XCTAssertFalse(stray.isVisible, "a stray overlay must not outlive a hide")
    }

    func testTheSweepLeavesOtherWindowsAlone() throws {
        let screen = try XCTUnwrap(NSScreen.screens.first, "needs a display")
        let other = NSPanel(contentRect: NSRect(x: screen.frame.minX + 40, y: screen.frame.minY + 40,
                                                width: 80, height: 40),
                            styleMask: [.borderless], backing: .buffered, defer: false)
        other.isReleasedWhenClosed = false
        other.orderFrontRegardless()
        windows.append(other)

        let manager = ZoneOverlayManager()
        manager.appWindowsProvider = { [unowned self] in self.windows }

        XCTAssertEqual(manager.dismissStrays(), 0)
        XCTAssertTrue(other.isVisible, "only overlay windows are swept")
    }

    /// A two-zone layout on the first display.
    private func layoutsForFirstScreen() throws -> (NSScreen, [DisplayIdentity: ZoneLayout]) {
        let screen = try XCTUnwrap(NSScreen.screens.first, "needs a display")
        let zones = [
            Zone(index: 0, rect: CGRect(x: 0, y: 0, width: 0.5, height: 1)),
            Zone(index: 1, rect: CGRect(x: 0.5, y: 0, width: 0.5, height: 1))
        ]
        let layout = ZoneLayout(name: "Halves", zones: zones, origin: .custom)
        return (screen, [DisplayIdentity.forScreen(screen): layout])
    }

    func testShowingAgainReusesTheSameWindow() throws {
        let (screen, layouts) = try layoutsForFirstScreen()
        let manager = ZoneOverlayManager()
        manager.screensProvider = { [screen] }
        manager.appWindowsProvider = { [] }

        manager.show(layouts: layouts)
        let first = try XCTUnwrap(manager.overlayWindows.first)
        manager.hide()

        XCTAssertFalse(first.isVisible)
        XCTAssertTrue(manager.overlayWindows.isEmpty)

        manager.show(layouts: layouts)
        let second = try XCTUnwrap(manager.overlayWindows.first)

        XCTAssertTrue(first === second, "a window made per show can be lost on screen; one is kept and reused")
        XCTAssertTrue(second.isVisible)
        XCTAssertEqual(second.alphaValue, 1)
        XCTAssertEqual(second.overlayView.zones.count, 2)
        manager.hide()
    }

    func testAHiddenOverlayHasNothingLeftToDraw() throws {
        let (screen, layouts) = try layoutsForFirstScreen()
        let manager = ZoneOverlayManager()
        manager.screensProvider = { [screen] }
        manager.appWindowsProvider = { [] }

        manager.show(layouts: layouts)
        let window = try XCTUnwrap(manager.overlayWindows.first)
        manager.hide()

        XCTAssertEqual(window.alphaValue, 0, "even a window stuck on screen must show nothing")
        XCTAssertTrue(window.overlayView.zones.isEmpty)
    }

    func testAnOverlayTheWindowServerStillShowsAfterAHideIsTakenDown() throws {
        let (screen, layouts) = try layoutsForFirstScreen()
        let manager = ZoneOverlayManager()
        manager.screensProvider = { [screen] }
        manager.appWindowsProvider = { [] }

        manager.show(layouts: layouts)
        let window = try XCTUnwrap(manager.overlayWindows.first)
        let number = window.windowNumber
        manager.hide()

        manager.onScreenWindowNumbersProvider = { [number] }
        XCTAssertEqual(manager.concealOverlaysStillOnScreen(), 1)
        XCTAssertFalse(window.isVisible)
        XCTAssertEqual(window.alphaValue, 0)

        manager.onScreenWindowNumbersProvider = { [] }
        XCTAssertEqual(manager.concealOverlaysStillOnScreen(), 0)
    }

    func testTheWindowServerCheckLeavesAShownOverlayAlone() throws {
        let (screen, layouts) = try layoutsForFirstScreen()
        let manager = ZoneOverlayManager()
        manager.screensProvider = { [screen] }
        manager.appWindowsProvider = { [] }

        manager.show(layouts: layouts)
        let window = try XCTUnwrap(manager.overlayWindows.first)
        manager.onScreenWindowNumbersProvider = { [window.windowNumber] }

        XCTAssertEqual(manager.concealOverlaysStillOnScreen(), 0)
        XCTAssertTrue(window.isVisible)
        manager.hide()
    }

    func testAPressReachesTheControllerHook() {
        let monitor = DragMonitor()
        var presses = 0
        monitor.onPress = { presses += 1 }

        monitor.handleMouseDown(at: CGPoint(x: -10_000, y: -10_000))

        XCTAssertEqual(presses, 1)
    }
}
