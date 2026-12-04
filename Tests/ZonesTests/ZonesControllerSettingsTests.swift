import XCTest
import AppKit
import Carbon.HIToolbox
@testable import ZonesCore

/// ZONES-286 AC2 and ZONES-205: what the Settings window saves is what the
/// running parts use, with no relaunch, because every part reads the
/// controller's settings store each time it needs a value.
final class ZonesControllerSettingsTests: XCTestCase {
    private static let editorShortcut = KeyCombo(keyCode: UInt16(kVK_ANSI_E),
                                                 modifierFlags: NSEvent.ModifierFlags([.control, .option]).rawValue)

    /// An app to exclude, and an overlay opacity and zone gap other than the
    /// defaults.
    private static let excludedApp = "com.example.excluded"
    private static let changedOpacity = 0.8
    private static let changedGap = 24.0

    private var settings: Settings!
    private var dragMonitor: DragMonitor!
    private var overlayManager: ZoneOverlayManager!
    private var hotKeyManager: HotKeyManager!
    private var controller: ZonesController?

    override func setUp() {
        super.setUp()

        let center = NotificationCenter()
        settings = Settings(storage: InMemorySettingsStorage(), notificationCenter: center)
        dragMonitor = DragMonitor()
        overlayManager = ZoneOverlayManager()
        hotKeyManager = HotKeyManager()

        controller = ZonesController(
            permission: AccessibilityPermission(notificationCenter: center, trustProvider: { true }),
            settings: settings,
            layouts: LayoutStore(storage: InMemorySettingsStorage()),
            displays: DisplayObserver(sourceCenter: center, notificationCenter: center),
            dragMonitor: dragMonitor,
            overlayManager: overlayManager,
            hotKeyManager: hotKeyManager
        )
    }

    override func tearDown() {
        controller = nil
        super.tearDown()
    }

    func testDraggingReadsTheControllersSettingsAsTheyChange() {
        settings.update {
            $0.activationPolicy = .alwaysWhileDragging
            $0.excludedBundleIdentifiers = [Self.excludedApp]
        }

        XCTAssertEqual(dragMonitor.settingsProvider().activationPolicy, .alwaysWhileDragging)
        XCTAssertEqual(dragMonitor.settingsProvider().excludedBundleIdentifiers, [Self.excludedApp])
    }

    func testTheOverlayReadsTheControllersSettingsAsTheyChange() {
        settings.update { $0.overlayOpacity = Self.changedOpacity }

        XCTAssertEqual(overlayManager.settingsProvider().overlayOpacity, Self.changedOpacity)
    }

    func testTheShortcutsReadTheControllersSettingsAsTheyChange() {
        settings.update {
            $0.shortcuts[.openEditor] = Self.editorShortcut
            $0.zoneGap = Self.changedGap
        }

        XCTAssertEqual(hotKeyManager.shortcutsProvider()[.openEditor], Self.editorShortcut)
        XCTAssertEqual(hotKeyManager.spacingProvider().gap, Self.changedGap)
    }
}
