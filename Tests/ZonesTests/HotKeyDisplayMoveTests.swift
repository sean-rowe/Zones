import XCTest
import AppKit
import ApplicationServices
@testable import ZonesCore

/// Z-26: ⌃⌥⌘↑ and ⌃⌥⌘↓ move the focused window to the zone with the same
/// index on the next or previous display.
///
/// Two displays are described with `ScreenGeometry`, side by side, so these
/// tests mean the same thing on a machine with one display as on one with
/// three.
final class HotKeyDisplayMoveTests: XCTestCase {
    /// The desktop both fake displays share: 1920×1080 each, with a menu bar
    /// across the top of each.
    private enum Desktop {
        static let width: CGFloat = 1920
        static let height: CGFloat = 1080
        static let menuBarHeight: CGFloat = 25
    }

    /// Key codes of the move-display shortcuts.
    private enum Key {
        /// ⌃⌥⌘↑: the next display.
        static let next: UInt16 = 126
        /// ⌃⌥⌘↓: the previous display.
        static let previous: UInt16 = 125
    }

    /// A window's size while it waits to be moved; small enough to sit wholly
    /// inside any zone used here.
    private static let windowSize = CGSize(width: 200, height: 150)

    /// How far a snapped frame may differ from the zone's frame.
    private static let accuracy: CGFloat = 0.5

    /// How much a shown Dock takes off the bottom of a display.
    private static let dockHeight: CGFloat = 70

    private static let shortcutModifiers: NSEvent.ModifierFlags = [.control, .option, .command]

    private let left = ScreenGeometry(
        identity: DisplayIdentity(key: "left", source: .uuid),
        frame: CGRect(x: 0, y: 0, width: Desktop.width, height: Desktop.height),
        visibleFrame: CGRect(x: 0, y: 0, width: Desktop.width, height: Desktop.height - Desktop.menuBarHeight)
    )

    private let right = ScreenGeometry(
        identity: DisplayIdentity(key: "right", source: .uuid),
        frame: CGRect(x: Desktop.width, y: 0, width: Desktop.width, height: Desktop.height),
        visibleFrame: CGRect(x: Desktop.width, y: 0, width: Desktop.width,
                             height: Desktop.height - Desktop.menuBarHeight)
    )

    /// A third display, right of `right`, for the wrap test: with only two
    /// displays the previous and the next display are the same one.
    private let farRight = ScreenGeometry(
        identity: DisplayIdentity(key: "far-right", source: .uuid),
        frame: CGRect(x: Desktop.width * 2, y: 0, width: Desktop.width, height: Desktop.height),
        visibleFrame: CGRect(x: Desktop.width * 2, y: 0, width: Desktop.width,
                             height: Desktop.height - Desktop.menuBarHeight)
    )

    private let spacing = ZoneSpacing()
    private var manager: HotKeyManager!
    private var snappedFrames: [CGRect] = []
    private var windowFrame = CGRect.zero
    private var layouts: [DisplayIdentity: ZoneLayout] = [:]

    override func setUp() {
        super.setUp()

        CoordinateConverter.primaryScreenHeightProvider = { Desktop.height }

        manager = HotKeyManager()
        snappedFrames = []
        manager.snapper.onSnapFrame = { [weak self] frame in
            self?.snappedFrames.append(frame)
        }

        let focused = AXUIElementCreateSystemWide()
        manager.focusedWindowProvider = { focused }
        manager.isFullScreenProvider = { _ in false }
        manager.windowFrameProvider = { [weak self] _ in self?.windowFrame }
        manager.displaysProvider = { [left, right] in [left, right] }
        manager.layoutProvider = { [weak self] identity in self?.layouts[identity] }
        manager.spacingProvider = { [spacing] in spacing }
    }

    override func tearDown() {
        CoordinateConverter.primaryScreenHeightProvider = nil
        manager = nil
        super.tearDown()
    }

    func testTheNextDisplayKeepsTheZoneIndex() {
        layouts = [left.identity: LayoutTemplate.columns(3), right.identity: LayoutTemplate.columns(3)]
        placeWindow(inZone: 1, of: left)

        XCTAssertTrue(press(Key.next))

        assertSnapped(toZone: 1, of: right)
    }

    func testAShorterLayoutOnTheNextDisplayTakesTheWindowIntoItsLastZone() {
        layouts = [left.identity: LayoutTemplate.columns(3), right.identity: LayoutTemplate.columns(2)]
        placeWindow(inZone: 2, of: left)

        XCTAssertTrue(press(Key.next))

        assertSnapped(toZone: 1, of: right)
    }

    func testThePreviousDisplayWrapsRoundFromTheFirstToTheLast() {
        manager.displaysProvider = { [left, right, farRight] in [left, right, farRight] }
        layouts = [left.identity: LayoutTemplate.columns(2), right.identity: LayoutTemplate.columns(2),
                   farRight.identity: LayoutTemplate.columns(2)]
        placeWindow(inZone: 0, of: left)

        XCTAssertTrue(press(Key.previous))

        assertSnapped(toZone: 0, of: farRight)
    }

    func testThePreviousDisplayIsTheOneBefore() {
        manager.displaysProvider = { [left, right, farRight] in [left, right, farRight] }
        layouts = [left.identity: LayoutTemplate.columns(2), right.identity: LayoutTemplate.columns(2),
                   farRight.identity: LayoutTemplate.columns(2)]
        placeWindow(inZone: 1, of: farRight)

        XCTAssertTrue(press(Key.previous))

        assertSnapped(toZone: 1, of: right)
    }

    func testAWindowInNoZoneGoesToTheFirstZoneOfTheNextDisplay() {
        layouts = [left.identity: LayoutTemplate.columns(2), right.identity: LayoutTemplate.columns(3)]

        // Centred in the left display's menu-bar strip, which no zone covers,
        // and well clear of the divider between its two zones (a point near a
        // divider counts as touching both).
        let leftZone = zoneFrames(of: left)[0]
        let centre = CGPoint(x: leftZone.midX, y: Desktop.menuBarHeight / 2)
        windowFrame = CGRect(x: centre.x - Self.windowSize.width / 2, y: centre.y - Self.windowSize.height / 2,
                             width: Self.windowSize.width, height: Self.windowSize.height)

        XCTAssertTrue(press(Key.next))

        assertSnapped(toZone: 0, of: right)
    }

    func testTheMoveWorksWhenTheDockChangesTheDisplayMidway() {
        layouts = [left.identity: LayoutTemplate.columns(2), right.identity: LayoutTemplate.columns(2)]
        placeWindow(inZone: 1, of: left)

        // Every read after the first sees the Dock shown on the left display.
        let visibleAboveDock = CGRect(x: left.visibleFrame.minX, y: left.visibleFrame.minY + Self.dockHeight,
                                      width: left.visibleFrame.width,
                                      height: left.visibleFrame.height - Self.dockHeight)
        let leftWithDock = ScreenGeometry(identity: left.identity, frame: left.frame, visibleFrame: visibleAboveDock)
        var reads = 0
        manager.displaysProvider = { [left, right] in
            reads += 1

            return reads == 1 ? [left, right] : [leftWithDock, right]
        }

        XCTAssertTrue(press(Key.next))

        assertSnapped(toZone: 1, of: right)
    }

    func testOneDisplayLeavesTheShortcutToTheApp() {
        layouts = [left.identity: LayoutTemplate.columns(2)]
        manager.displaysProvider = { [left] in [left] }
        placeWindow(inZone: 0, of: left)

        XCTAssertFalse(press(Key.next))
        XCTAssertTrue(snappedFrames.isEmpty)
    }

    func testANextDisplayWithNoLayoutLeavesTheWindowAlone() {
        layouts = [left.identity: LayoutTemplate.columns(2)]
        placeWindow(inZone: 0, of: left)

        XCTAssertFalse(press(Key.next))
        XCTAssertTrue(snappedFrames.isEmpty)
    }

    // MARK: - Helpers

    /// The frames of a display's zones, in CG coordinates, as the manager
    /// resolves them.
    ///
    /// - Parameter display: The display whose layout is resolved.
    /// - Returns: One frame per zone.
    private func zoneFrames(of display: ScreenGeometry) -> [CGRect] {
        guard let layout = layouts[display.identity] else {
            return []
        }

        return ZoneResolver.resolveAll(layout, in: display.visibleFrame, spacing: spacing)
            .map { CoordinateConverter.appKitToCG($0) }
    }

    /// Puts the focused window wholly inside one zone of a display.
    ///
    /// - Parameters:
    ///   - index: The zone.
    ///   - display: The display holding it.
    private func placeWindow(inZone index: Int, of display: ScreenGeometry) {
        let zone = zoneFrames(of: display)[index]

        windowFrame = CGRect(x: zone.midX - Self.windowSize.width / 2, y: zone.midY - Self.windowSize.height / 2,
                             width: Self.windowSize.width, height: Self.windowSize.height)
    }

    /// Presses a move-display shortcut.
    ///
    /// - Parameter keyCode: `Key.next` or `Key.previous`.
    /// - Returns: Whether the manager acted on it.
    private func press(_ keyCode: UInt16) -> Bool {
        let event = NSEvent.keyEvent(with: .keyDown, location: .zero, modifierFlags: Self.shortcutModifiers,
                                     timestamp: 0, windowNumber: 0, context: nil, characters: "",
                                     charactersIgnoringModifiers: "", isARepeat: false, keyCode: keyCode)!

        return manager.handleKeyEvent(event)
    }

    /// Asserts exactly one snap happened, into the given zone.
    ///
    /// - Parameters:
    ///   - index: The zone expected.
    ///   - display: The display holding it.
    private func assertSnapped(toZone index: Int, of display: ScreenGeometry,
                               file: StaticString = #filePath, line: UInt = #line) {
        guard snappedFrames.count == 1, let snapped = snappedFrames.first else {
            return XCTFail("expected one snap, got \(snappedFrames.count)", file: file, line: line)
        }

        let expected = zoneFrames(of: display)[index]

        XCTAssertEqual(snapped.minX, expected.minX, accuracy: Self.accuracy, file: file, line: line)
        XCTAssertEqual(snapped.minY, expected.minY, accuracy: Self.accuracy, file: file, line: line)
        XCTAssertEqual(snapped.width, expected.width, accuracy: Self.accuracy, file: file, line: line)
        XCTAssertEqual(snapped.height, expected.height, accuracy: Self.accuracy, file: file, line: line)
    }
}
