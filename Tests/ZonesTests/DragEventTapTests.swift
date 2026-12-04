import XCTest
import CoreGraphics
@testable import ZonesCore

/// The tap's routing and its handling of a tap that was never installed.
/// Installing a real tap needs Accessibility access, so `start()` is left to
/// the running app.
final class DragEventTapTests: XCTestCase {
    private func makeEvent() throws -> CGEvent {
        try XCTUnwrap(CGEvent(source: nil), "needs an event to route")
    }

    func testAnOrdinaryEventReachesTheListener() throws {
        let tap = DragEventTap(eventTypes: [.leftMouseDown])
        var received: [CGEventType] = []
        var lostCount = 0
        tap.onEvent = { type, _ in received.append(type) }
        tap.onEventsLost = { lostCount += 1 }

        tap.receive(type: .leftMouseDown, event: try makeEvent())

        XCTAssertEqual(received, [.leftMouseDown])
        XCTAssertEqual(lostCount, 0)
    }

    func testATapSwitchedOffByTheSystemReportsLostEventsInstead() throws {
        let tap = DragEventTap(eventTypes: [.leftMouseDown])
        var received: [CGEventType] = []
        var lostCount = 0
        tap.onEvent = { type, _ in received.append(type) }
        tap.onEventsLost = { lostCount += 1 }

        tap.receive(type: .tapDisabledByTimeout, event: try makeEvent())
        tap.receive(type: .tapDisabledByUserInput, event: try makeEvent())

        XCTAssertTrue(received.isEmpty, "a notice about the tap is not an event to judge a drag by")
        XCTAssertEqual(lostCount, 2)
    }

    func testStoppingATapThatWasNeverStartedIsHarmless() {
        let tap = DragEventTap(eventTypes: [.leftMouseDown])

        tap.stop()
        tap.stop()

        XCTAssertFalse(tap.isRunning)
    }

    func testAMonitorHearsLostEventsThroughItsTap() throws {
        let monitor = DragMonitor()
        let window = WindowInfo(
            windowID: 7,
            ownerPID: 70,
            ownerName: "App",
            windowTitle: "Window",
            bounds: CGRect(x: 0, y: 0, width: 400, height: 300),
            bundleIdentifier: "com.example.app",
            layer: 0,
            isOnScreen: true
        )
        monitor.windowProvider = FixedWindowProvider(windows: [window])
        monitor.isFullScreenSpace = { _ in false }
        monitor.settingsProvider = { AppSettings() }
        var cancelCount = 0
        monitor.onDragCancelled = { cancelCount += 1 }

        monitor.handleMouseDown(at: CGPoint(x: 50, y: 10))
        monitor.handleMouseDragged(at: CGPoint(x: 90, y: 60), flags: [])
        let notice = try XCTUnwrap(CGEvent(source: nil))
        monitor.eventTap.receive(type: .tapDisabledByTimeout, event: notice)

        XCTAssertEqual(cancelCount, 1)
    }

    func testASecondaryClickReadsTheModifiersFromItsSeam() {
        let monitor = DragMonitor()
        let window = WindowInfo(
            windowID: 8,
            ownerPID: 80,
            ownerName: "App",
            windowTitle: "Window",
            bounds: CGRect(x: 0, y: 0, width: 400, height: 300),
            bundleIdentifier: "com.example.app",
            layer: 0,
            isOnScreen: true
        )
        var settings = AppSettings()
        settings.enableSecondaryClickToggle = true
        settings.spanModifier = .control
        monitor.windowProvider = FixedWindowProvider(windows: [window])
        monitor.isFullScreenSpace = { _ in false }
        monitor.settingsProvider = { settings }
        monitor.modifierFlagsProvider = { .maskControl }
        monitor.cursorProvider = FixedCursorProvider(location: CGPoint(x: 90, y: 60))
        var moves: [(isActivated: Bool, isSpanHeld: Bool)] = []
        monitor.onDragMoved = { _, _, isActivated, isSpanHeld in moves.append((isActivated, isSpanHeld)) }

        monitor.handleMouseDown(at: CGPoint(x: 50, y: 10))
        monitor.handleMouseDragged(at: CGPoint(x: 90, y: 60), flags: [])
        monitor.handleRightMouseDown()

        let last = moves.last
        XCTAssertEqual(last?.isActivated, true, "a secondary click turns the zones on")
        XCTAssertEqual(last?.isSpanHeld, true, "the span key comes from the modifier seam")
    }
}

private struct FixedWindowProvider: WindowProvider {
    let windows: [WindowInfo]

    func listWindows() -> [WindowInfo] { windows }
    func appIcon(for pid: pid_t) -> NSImage? { nil }
    func listWindowsResolvingTitles() -> [WindowInfo] { windows }
}

private struct FixedCursorProvider: DragMonitorCursorProvider {
    let location: CGPoint

    func currentMouseLocation() -> CGPoint { location }
}
