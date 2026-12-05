import XCTest
import AppKit
import ApplicationServices
@testable import ZonesCore

final class HotKeyManagerTests: XCTestCase {
    private var manager: HotKeyManager!
    private var snappedFrames: [CGRect] = []
    private var layout: ZoneLayout!
    private var screen: NSScreen!

    override func setUp() {
        super.setUp()
        manager = HotKeyManager()
        manager.shortcutsProvider = { .defaults }
        snappedFrames = []
        manager.snapper.onSnapFrame = { [weak self] frame in
            self?.snappedFrames.append(frame)
        }

        // Mock screen: 1920x1080
        screen = NSScreen.main ?? NSScreen.screens.first!
        let identity = DisplayIdentity.forScreen(screen)

        // 2-column layout: Zone 0 (left 50%), Zone 1 (right 50%)
        layout = LayoutTemplate.columns(2)
        manager.displaysProvider = { [ScreenGeometry(screen: self.screen)] }
        manager.layoutProvider = { id in
            return id == identity ? self.layout : nil
        }

        let dummyAX = AXUIElementCreateSystemWide()
        manager.focusedWindowProvider = { dummyAX }
        let screenCG = CoordinateConverter.appKitToCG(self.screen.frame)
        manager.windowFrameProvider = { _ in
            CGRect(x: screenCG.midX - 200, y: screenCG.midY - 150, width: 400, height: 300)
        }
    }

    private func makeKeyEvent(keyCode: UInt16, modifiers: NSEvent.ModifierFlags) -> NSEvent {
        NSEvent.keyEvent(
            with: .keyDown,
            location: .zero,
            modifierFlags: modifiers,
            timestamp: 0,
            windowNumber: 0,
            context: nil,
            characters: "",
            charactersIgnoringModifiers: "",
            isARepeat: false,
            keyCode: keyCode
        )!
    }

    func testNumberedShortcutSnapsToZone() {
        // ⌃⌥⌘1 (keyCode 18)
        let event = makeKeyEvent(keyCode: 18, modifiers: [.control, .option, .command])
        let handled = manager.handleKeyEvent(event)

        XCTAssertTrue(handled)
        XCTAssertEqual(snappedFrames.count, 1)

        // Verify snapped rect is approximately left half of screen
        let snapped = snappedFrames[0]
        XCTAssertEqual(snapped.width, (screen.visibleFrame.width - 24) / 2, accuracy: 20)
    }

    func testNumberedShortcutForNonExistentZoneDoesNothing() {
        // Layout has 2 zones (indices 0 and 1).
        // ⌃⌥⌘5 (keyCode 23, index 4) should do nothing.
        let event = makeKeyEvent(keyCode: 23, modifiers: [.control, .option, .command])
        let handled = manager.handleKeyEvent(event)

        XCTAssertFalse(handled, "Shortcut for a zone that does not exist must do nothing")
        XCTAssertTrue(snappedFrames.isEmpty)
    }

    func testShortcutWithoutRequiredModifiersIsPassedThrough() {
        // ⌘1 without Control and Option
        let event = makeKeyEvent(keyCode: 18, modifiers: [.command])
        let handled = manager.handleKeyEvent(event)

        XCTAssertFalse(handled, "Non-matching shortcut must not be handled")
        XCTAssertTrue(snappedFrames.isEmpty)
    }

    func testCycleZoneMovesToNextZone() {
        // ⌃⌥⌘→ (keyCode 124)
        let event = makeKeyEvent(keyCode: 124, modifiers: [.control, .option, .command])
        let handled = manager.handleKeyEvent(event)

        XCTAssertTrue(handled)
        XCTAssertEqual(snappedFrames.count, 1)
    }
}

extension HotKeyManagerTests {
    func testControlOptionCommandGraveOpensTheEditor() {
        var opened = 0
        manager.onOpenEditor = { opened += 1 }
        let handled = manager.handleKeyEvent(makeKeyEvent(keyCode: 50, modifiers: [.control, .option, .command]))
        XCTAssertTrue(handled)
        XCTAssertEqual(opened, 1)
        XCTAssertTrue(snappedFrames.isEmpty, "opening the editor must not move a window")
    }

    func testGraveWithoutTheZonesModifiersIsLeftToTheApp() {
        var opened = 0
        manager.onOpenEditor = { opened += 1 }
        // ⌘` is the system's own "next window of this app".
        XCTAssertFalse(manager.handleKeyEvent(makeKeyEvent(keyCode: 50, modifiers: [.command])))
        XCTAssertEqual(opened, 0)
    }

    func testGraveIsNotSwallowedWhenNothingOpensTheEditor() {
        manager.onOpenEditor = nil
        XCTAssertFalse(manager.handleKeyEvent(makeKeyEvent(keyCode: 50, modifiers: [.control, .option, .command])))
    }
}

extension HotKeyManagerTests {
    /// Named geometry and sample-window constants for keyboard zone-memory tests.
    private enum ZoneMemoryFixture {
        static let displayWidth: CGFloat = 1920
        static let displayHeight: CGFloat = 1080
        static let menuBarHeight: CGFloat = 25
        static let leftDisplayKey = "hotkey-memory-left"
        static let rightDisplayKey = "hotkey-memory-right"
        static let leftDisplaySlot = 0
        static let rightDisplaySlot = 1
        static let directoryPrefix = "hotkey_memory_"
        static let assignmentsFileName = "assignments.json"
        static let defaultWindowID: CGWindowID = 42
        static let defaultPID: pid_t = 100
        static let ownerName = "Terminal"
        static let bundleIdentifier = "com.apple.Terminal"
        static let defaultTitle = "Build"
        static let docsWindowID: CGWindowID = 77
        static let docsTitle = "Docs"
        static let logsWindowID: CGWindowID = 88
        static let logsTitle = "Logs"
        static let forwardDirection = 1
        static let firstZoneIndex = 0
        static let secondZoneIndex = 1
        static let thirdZoneIndex = 2
        static let missingZoneIndex = 4
        static let twoColumns = 2
        static let threeColumns = 3
    }

    /// Creates a synthetic display in a horizontal slot and wires primary
    /// screen height conversion for the duration of the test.
    ///
    /// - Parameters:
    ///   - key: The display's UUID key.
    ///   - slot: Zero-based horizontal position along the virtual desktop.
    /// - Returns: The synthetic display geometry.
    private func makeDisplay(key: String, slot: Int) -> ScreenGeometry {
        CoordinateConverter.primaryScreenHeightProvider = { ZoneMemoryFixture.displayHeight }

        addTeardownBlock {
            CoordinateConverter.primaryScreenHeightProvider = nil
        }

        let originX = ZoneMemoryFixture.displayWidth * CGFloat(slot)
        let visibleHeight = ZoneMemoryFixture.displayHeight - ZoneMemoryFixture.menuBarHeight

        return ScreenGeometry(
            identity: DisplayIdentity(key: key, source: .uuid),
            frame: CGRect(x: originX, y: 0, width: ZoneMemoryFixture.displayWidth, height: ZoneMemoryFixture.displayHeight),
            visibleFrame: CGRect(x: originX, y: 0, width: ZoneMemoryFixture.displayWidth, height: visibleHeight)
        )
    }

    /// Creates an isolated zone assignment store removed when the test ends.
    ///
    /// - Returns: The temporary assignment store.
    private func makeAssignmentStore() -> ZoneAssignmentStore {
        let directory = FileManager.default.temporaryDirectory
            .appendingPathComponent("\(ZoneMemoryFixture.directoryPrefix)\(UUID().uuidString)", isDirectory: true)
        let fileURL = directory.appendingPathComponent(ZoneMemoryFixture.assignmentsFileName)
        let store = ZoneAssignmentStore(fileURL: fileURL)

        addTeardownBlock {
            store.waitForPendingWrites()
            try? FileManager.default.removeItem(at: directory)
        }

        return store
    }

    /// Makes a sample title-resolved window for keyboard snap memory tests.
    ///
    /// - Parameters:
    ///   - id: The Core Graphics window ID.
    ///   - title: The resolved window title.
    /// - Returns: The sample window info.
    private func sampleWindow(
        id: CGWindowID = ZoneMemoryFixture.defaultWindowID,
        title: String? = ZoneMemoryFixture.defaultTitle
    ) -> WindowInfo {
        WindowInfo(windowID: id, ownerPID: ZoneMemoryFixture.defaultPID, ownerName: ZoneMemoryFixture.ownerName,
                   windowTitle: title, bounds: .zero, bundleIdentifier: ZoneMemoryFixture.bundleIdentifier,
                   layer: 0, isOnScreen: true)
    }

    /// Resolves every zone frame of a layout on a synthetic display in CG coordinates.
    ///
    /// - Parameters:
    ///   - layout: The layout to resolve.
    ///   - display: The display holding the layout.
    /// - Returns: The resolved zone frames in CG screen coordinates.
    private func resolvedZoneFrames(for layout: ZoneLayout, on display: ScreenGeometry) -> [CGRect] {
        ZoneResolver.resolveAll(layout, in: display.visibleFrame, spacing: manager.spacingProvider())
            .map { CoordinateConverter.appKitToCG($0) }
    }

    /// Snapping directly to a zone index records that zone in zone memory.
    ///
    /// - Throws: When no zone assignment is recorded.
    func testSnapFocusedWindowRecordsZoneMemory() throws {
        let store = makeAssignmentStore()
        let window = sampleWindow()
        let display = makeDisplay(key: ZoneMemoryFixture.leftDisplayKey, slot: ZoneMemoryFixture.leftDisplaySlot)
        let zoneLayout = LayoutTemplate.columns(ZoneMemoryFixture.twoColumns)
        manager.spacingProvider = { ZoneSpacing() }
        manager.displaysProvider = { [display] }
        manager.layoutProvider = { $0 == display.identity ? zoneLayout : nil }
        let zoneFrames = resolvedZoneFrames(for: zoneLayout, on: display)
        manager.windowFrameProvider = { _ in zoneFrames[ZoneMemoryFixture.firstZoneIndex] }
        manager.assignmentStore = store
        manager.windowInfoProvider = { _ in window }

        XCTAssertTrue(manager.snapFocusedWindow(toZoneIndex: ZoneMemoryFixture.secondZoneIndex))

        let remembered = try XCTUnwrap(store.assignment(for: window))
        XCTAssertEqual(remembered.displayIdentity, display.identity)
        XCTAssertEqual(remembered.layoutID, zoneLayout.id)
        XCTAssertEqual(remembered.zoneIndex, ZoneMemoryFixture.secondZoneIndex)
        XCTAssertEqual(remembered.zoneIndices, [ZoneMemoryFixture.secondZoneIndex])
        XCTAssertEqual(remembered.snappedRect, snappedFrames[0])
    }

    /// Requesting an out-of-range zone leaves zone memory unchanged.
    func testFailedSnapDoesNotRecordZoneMemory() {
        let store = makeAssignmentStore()
        let window = sampleWindow()
        let display = makeDisplay(key: ZoneMemoryFixture.leftDisplayKey, slot: ZoneMemoryFixture.leftDisplaySlot)
        let zoneLayout = LayoutTemplate.columns(ZoneMemoryFixture.twoColumns)
        manager.spacingProvider = { ZoneSpacing() }
        manager.displaysProvider = { [display] }
        manager.layoutProvider = { $0 == display.identity ? zoneLayout : nil }
        let zoneFrames = resolvedZoneFrames(for: zoneLayout, on: display)
        manager.windowFrameProvider = { _ in zoneFrames[ZoneMemoryFixture.firstZoneIndex] }
        manager.assignmentStore = store
        manager.windowInfoProvider = { _ in window }

        XCTAssertFalse(manager.snapFocusedWindow(toZoneIndex: ZoneMemoryFixture.missingZoneIndex))
        XCTAssertNil(store.assignment(for: window))
    }

    /// Cycling to the next zone records the new zone in zone memory.
    ///
    /// - Throws: When no zone assignment is recorded.
    func testCycleFocusedWindowRecordsZoneMemory() throws {
        let store = makeAssignmentStore()
        let window = sampleWindow()
        let display = makeDisplay(key: ZoneMemoryFixture.leftDisplayKey, slot: ZoneMemoryFixture.leftDisplaySlot)
        let zoneLayout = LayoutTemplate.columns(ZoneMemoryFixture.twoColumns)
        manager.spacingProvider = { ZoneSpacing() }
        manager.displaysProvider = { [display] }
        manager.layoutProvider = { $0 == display.identity ? zoneLayout : nil }
        let zoneFrames = resolvedZoneFrames(for: zoneLayout, on: display)
        manager.windowFrameProvider = { _ in zoneFrames[ZoneMemoryFixture.firstZoneIndex] }
        manager.assignmentStore = store
        manager.windowInfoProvider = { _ in window }

        XCTAssertTrue(manager.cycleFocusedWindow(direction: ZoneMemoryFixture.forwardDirection))

        let remembered = try XCTUnwrap(store.assignment(for: window))
        XCTAssertEqual(remembered.displayIdentity, display.identity)
        XCTAssertEqual(remembered.layoutID, zoneLayout.id)
        XCTAssertEqual(remembered.zoneIndex, ZoneMemoryFixture.secondZoneIndex)
        XCTAssertEqual(remembered.zoneIndices, [ZoneMemoryFixture.secondZoneIndex])
        XCTAssertEqual(remembered.snappedRect, snappedFrames[0])
    }

    /// Moving to another display records the target display, layout, and clamped zone index.
    ///
    /// - Throws: When no zone assignment is recorded.
    func testMoveFocusedWindowToDisplayRecordsZoneMemory() throws {
        let store = makeAssignmentStore()
        let window = sampleWindow()
        let left = makeDisplay(key: ZoneMemoryFixture.leftDisplayKey, slot: ZoneMemoryFixture.leftDisplaySlot)
        let right = makeDisplay(key: ZoneMemoryFixture.rightDisplayKey, slot: ZoneMemoryFixture.rightDisplaySlot)
        let layoutA = LayoutTemplate.columns(ZoneMemoryFixture.threeColumns)
        let layoutB = LayoutTemplate.columns(ZoneMemoryFixture.twoColumns)
        let layoutsByDisplay = [left.identity: layoutA, right.identity: layoutB]
        manager.spacingProvider = { ZoneSpacing() }
        let framesA = resolvedZoneFrames(for: layoutA, on: left)

        manager.displaysProvider = { [left, right] }
        manager.windowFrameProvider = { _ in framesA[ZoneMemoryFixture.thirdZoneIndex] }
        manager.layoutProvider = { layoutsByDisplay[$0] }
        manager.assignmentStore = store
        manager.windowInfoProvider = { _ in window }

        XCTAssertTrue(manager.moveFocusedWindowToDisplay(direction: ZoneMemoryFixture.forwardDirection))

        let remembered = try XCTUnwrap(store.assignment(for: window))
        XCTAssertEqual(remembered.displayIdentity, right.identity)
        XCTAssertEqual(remembered.layoutID, layoutB.id)
        XCTAssertEqual(remembered.zoneIndex, ZoneMemoryFixture.secondZoneIndex)
        XCTAssertEqual(remembered.zoneIndices, [ZoneMemoryFixture.secondZoneIndex])
        XCTAssertEqual(remembered.snappedRect, snappedFrames[0])
    }

    /// Resolving window info reads the title-resolved listing matched by CGWindowID.
    func testResolveWindowInfoMatchesResolvedTitleListingByWindowID() {
        let untitled = sampleWindow(id: ZoneMemoryFixture.docsWindowID, title: nil)
        let titled = sampleWindow(id: ZoneMemoryFixture.docsWindowID, title: ZoneMemoryFixture.docsTitle)
        let other = sampleWindow(id: ZoneMemoryFixture.logsWindowID, title: ZoneMemoryFixture.logsTitle)
        let provider = StubTitleResolvingProvider(listed: [untitled, other], resolved: [other, titled])
        let element = AXUIElementCreateSystemWide()

        let matched = HotKeyManager.resolveWindowInfo(
            for: element,
            using: provider,
            windowID: { _ in ZoneMemoryFixture.docsWindowID }
        )

        XCTAssertEqual(matched, titled)
        XCTAssertNil(HotKeyManager.resolveWindowInfo(for: element, using: provider, windowID: { _ in nil }))
    }

    /// Initializing `ZonesController` wires the hot-key manager's zone-memory seams.
    func testZonesControllerWiresHotKeyZoneMemorySeams() {
        let store = makeAssignmentStore()
        let hotKeys = HotKeyManager()
        let center = NotificationCenter()
        let controller = ZonesController(
            permission: AccessibilityPermission(notificationCenter: center, trustProvider: { true }),
            settings: Settings(storage: InMemorySettingsStorage(), notificationCenter: center),
            layouts: LayoutStore(storage: InMemorySettingsStorage()),
            displays: DisplayObserver(sourceCenter: center, notificationCenter: center),
            hotKeyManager: hotKeys,
            assignmentStore: store,
            workspaces: WorkspaceProfileStore(storage: InMemorySettingsStorage(), notificationCenter: center)
        )

        XCTAssertTrue(hotKeys.assignmentStore === store)
        XCTAssertNotNil(hotKeys.windowInfoProvider)
        withExtendedLifetime(controller) {}
    }
}

/// Minimal `WindowProvider` returning distinct raw and title-resolved lists.
private struct StubTitleResolvingProvider: WindowProvider {
    let listed: [WindowInfo]
    let resolved: [WindowInfo]

    /// - Returns: The plain window list.
    func listWindows() -> [WindowInfo] {
        listed
    }

    /// - Returns: The title-resolved window list.
    func listWindowsResolvingTitles() -> [WindowInfo] {
        resolved
    }

    /// - Parameter pid: Unused process ID.
    /// - Returns: Always nil.
    func appIcon(for pid: pid_t) -> NSImage? {
        nil
    }
}
