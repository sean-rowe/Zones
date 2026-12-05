import XCTest
import AppKit
import ApplicationServices
import Carbon.HIToolbox
@testable import ZonesCore

/// Z-27: the action shortcuts are recorded in Settings, a chord other apps
/// commonly own is taken only once confirmed, and the shortcut in force is
/// whatever Settings holds.
final class ShortcutSettingsTests: XCTestCase {
    private static let commandOne = KeyCombo(keyCode: UInt16(kVK_ANSI_1),
                                             modifierFlags: NSEvent.ModifierFlags.command.rawValue)
    private static let controlOptionE = KeyCombo(keyCode: UInt16(kVK_ANSI_E),
                                                 modifierFlags: NSEvent.ModifierFlags([.control, .option]).rawValue)

    /// How far, in points, a label's centre may sit from its field's centre
    /// and still read as on the same line.
    private static let rowCentringTolerance: CGFloat = 2

    /// A size to lay the pane out at, as the Settings window holds it.
    private static let paneSize = NSSize(width: 560, height: 440)

    private var settings: Settings!
    private var confirmations: [(KeyCombo, String)] = []
    private var acceptsShadowedChords = false

    override func setUp() {
        super.setUp()
        settings = Settings(storage: InMemorySettingsStorage(), notificationCenter: NotificationCenter())
        confirmations = []
        acceptsShadowedChords = false
    }

    // MARK: - Recording (AC1)

    func testRecordingCommandOneAsksFirstAndDecliningKeepsTheOldShortcut() throws {
        let pane = makePane()
        let recorder = try XCTUnwrap(pane.recorders[.nextZone])

        record(Self.commandOne, in: recorder)

        XCTAssertEqual(confirmations.count, 1, "⌘1 must be confirmed before it is taken")
        XCTAssertEqual(confirmations.first?.0, Self.commandOne)
        XCTAssertEqual(settings.current.shortcuts[.nextZone], ZoneShortcuts.defaults[.nextZone])
        XCTAssertEqual(recorder.keyCombo, ZoneShortcuts.defaults[.nextZone])
    }

    func testConfirmingCommandOneSavesIt() throws {
        acceptsShadowedChords = true

        let pane = makePane()

        record(Self.commandOne, in: try XCTUnwrap(pane.recorders[.nextZone]))

        XCTAssertEqual(confirmations.count, 1)
        XCTAssertEqual(settings.current.shortcuts[.nextZone], Self.commandOne)
    }

    func testAChordNoAppOwnsIsSavedWithoutAsking() throws {
        let pane = makePane()

        record(Self.controlOptionE, in: try XCTUnwrap(pane.recorders[.openEditor]))

        XCTAssertTrue(confirmations.isEmpty)
        XCTAssertEqual(settings.current.shortcuts[.openEditor], Self.controlOptionE)
    }

    func testThePaneShowsTheSavedShortcuts() throws {
        settings.update { $0.shortcuts[.previousDisplay] = Self.controlOptionE }

        let pane = makePane()

        XCTAssertEqual(pane.recorders[.previousDisplay]?.keyCombo, Self.controlOptionE)
        XCTAssertEqual(pane.recorders[.nextDisplay]?.keyCombo, ZoneShortcuts.defaults[.nextDisplay])
    }

    func testRestoreDefaultsPutsEveryShortcutBack() throws {
        settings.update { $0.shortcuts[.openEditor] = Self.controlOptionE }

        let pane = makePane()
        let button = pane.restoreDefaultsButton

        XCTAssertTrue(NSApplication.shared.sendAction(try XCTUnwrap(button.action), to: button.target, from: button))
        XCTAssertEqual(settings.current.shortcuts, .defaults)
        XCTAssertEqual(pane.recorders[.openEditor]?.keyCombo, ZoneShortcuts.defaults[.openEditor])
    }

    func testTakingAnotherActionsShortcutClearsItThere() throws {
        let taken = ZoneShortcuts.defaults[.nextZone]
        let pane = makePane()

        record(taken, in: try XCTUnwrap(pane.recorders[.previousZone]))

        XCTAssertEqual(settings.current.shortcuts[.previousZone], taken)
        XCTAssertEqual(settings.current.shortcuts[.nextZone], .empty, "one chord would do two things")
        XCTAssertEqual(pane.recorders[.nextZone]?.keyCombo, .empty, "the row it was taken from still shows it")
    }

    func testRestoreDefaultsEndsARecordingInProgress() throws {
        let pane = makePane()
        let recorder = try XCTUnwrap(pane.recorders[.openEditor])
        let button = pane.restoreDefaultsButton

        recorder.startRecording()
        defer { recorder.stopRecording() }
        XCTAssertTrue(NSApplication.shared.sendAction(try XCTUnwrap(button.action), to: button.target, from: button))

        XCTAssertFalse(recorder.isRecording, "the field would take the next chord typed over the default")
    }

    func testEachShortcutSitsOnTheLineOfItsLabel() throws {
        let pane = makePane()
        pane.frame = NSRect(origin: .zero, size: Self.paneSize)
        pane.layoutSubtreeIfNeeded()

        for action in ZoneShortcutAction.allCases {
            let recorder = try XCTUnwrap(pane.recorders[action])
            let row = try XCTUnwrap(recorder.superview as? NSStackView)
            let label = try XCTUnwrap(row.arrangedSubviews.first as? NSTextField)

            let labelCentre = pane.convert(label.bounds, from: label).midY
            let recorderCentre = pane.convert(recorder.bounds, from: recorder).midY

            XCTAssertEqual(labelCentre, recorderCentre, accuracy: Self.rowCentringTolerance,
                           "\(action.title) is not level with its shortcut")
        }
    }

    // MARK: - The shortcut in force

    func testARecordedShortcutIsTheOneTheHotKeysAnswerTo() throws {
        settings.update { $0.shortcuts[.openEditor] = Self.controlOptionE }

        let manager = HotKeyManager()
        var opened = 0
        manager.onOpenEditor = { opened += 1 }
        manager.shortcutsProvider = { [settings] in settings!.current.shortcuts }

        XCTAssertTrue(manager.handleKeyEvent(try keyDown(Self.controlOptionE)))
        XCTAssertFalse(manager.handleKeyEvent(try keyDown(ZoneShortcuts.defaults[.openEditor])),
                       "the old shortcut is left to the app once replaced")
        XCTAssertEqual(opened, 1)
    }

    func testAClearedShortcutDoesNothing() throws {
        settings.update { $0.shortcuts[.openEditor] = .empty }

        let manager = HotKeyManager()
        var opened = 0
        manager.onOpenEditor = { opened += 1 }
        manager.shortcutsProvider = { [settings] in settings!.current.shortcuts }

        XCTAssertFalse(manager.handleKeyEvent(try keyDown(ZoneShortcuts.defaults[.openEditor])))
        XCTAssertEqual(opened, 0)
    }

    // MARK: - Storage

    func testSettingsWrittenBeforeShortcutsExistedLoadTheDefaults() throws {
        let stored = try JSONEncoder().encode(["zoneGap": 12])
        let loaded = try JSONDecoder().decode(AppSettings.self, from: stored)

        XCTAssertEqual(loaded.shortcuts, .defaults)
    }

    func testAStoredTableMissingAnActionKeepsThatActionsDefault() throws {
        let stored = try JSONEncoder().encode([ZoneShortcutAction.nextZone.rawValue: Self.controlOptionE])
        let loaded = try JSONDecoder().decode(ZoneShortcuts.self, from: stored)

        XCTAssertEqual(loaded[.nextZone], Self.controlOptionE)
        XCTAssertEqual(loaded[.openEditor], ZoneShortcuts.defaults[.openEditor])
    }

    func testDecodingStoredChordDisplacesMissingActionsDefault() throws {
        let openEditorDefault = ZoneShortcuts.defaults[.openEditor]
        let storedLater = try JSONEncoder().encode([ZoneShortcutAction.nextZone.rawValue: openEditorDefault])
        let loadedLater = try JSONDecoder().decode(ZoneShortcuts.self, from: storedLater)

        XCTAssertEqual(loadedLater[.nextZone], openEditorDefault)
        XCTAssertEqual(loadedLater[.openEditor], .empty, "stored chord must displace the seeded default")

        let nextZoneDefault = ZoneShortcuts.defaults[.nextZone]
        let storedEarlier = try JSONEncoder().encode([ZoneShortcutAction.openEditor.rawValue: nextZoneDefault])
        let loadedEarlier = try JSONDecoder().decode(ZoneShortcuts.self, from: storedEarlier)

        XCTAssertEqual(loadedEarlier[.openEditor], nextZoneDefault)
        XCTAssertEqual(loadedEarlier[.nextZone], .empty, "stored chord must displace the seeded default")
    }

    func testDecodingDuplicateStoredChordsKeepsOnlyTheLaterAction() throws {
        let stored = try JSONEncoder().encode([
            ZoneShortcutAction.openEditor.rawValue: Self.controlOptionE,
            ZoneShortcutAction.nextZone.rawValue: Self.controlOptionE,
        ])
        let loaded = try JSONDecoder().decode(ZoneShortcuts.self, from: stored)

        XCTAssertEqual(loaded[.openEditor], .empty)
        XCTAssertEqual(loaded[.nextZone], Self.controlOptionE)
    }

    func testDecodingInvalidStoredChordsTurnsThemIntoEmpty() throws {
        let bareLetter = KeyCombo(keyCode: UInt16(kVK_ANSI_E), modifierFlags: 0)
        let shiftOnlyLetter = KeyCombo(keyCode: UInt16(kVK_ANSI_E),
                                       modifierFlags: NSEvent.ModifierFlags.shift.rawValue)
        let bareFunctionKey = KeyCombo(keyCode: UInt16(kVK_F5), modifierFlags: 0)
        let shiftFunctionKey = KeyCombo(keyCode: UInt16(kVK_F6),
                                        modifierFlags: NSEvent.ModifierFlags.shift.rawValue)
        let stored = try JSONEncoder().encode([
            ZoneShortcutAction.openEditor.rawValue: bareLetter,
            ZoneShortcutAction.nextZone.rawValue: shiftOnlyLetter,
            ZoneShortcutAction.previousZone.rawValue: bareFunctionKey,
            ZoneShortcutAction.nextDisplay.rawValue: shiftFunctionKey,
        ])
        let loaded = try JSONDecoder().decode(ZoneShortcuts.self, from: stored)

        XCTAssertEqual(loaded[.openEditor], .empty)
        XCTAssertEqual(loaded[.nextZone], .empty)
        XCTAssertEqual(loaded[.previousZone], bareFunctionKey)
        XCTAssertEqual(loaded[.nextDisplay], shiftFunctionKey)
    }

    func testAnActionLeftOutOfATableStaysClearedAfterSaving() throws {
        let shortcuts = ZoneShortcuts(byAction: [.nextZone: Self.controlOptionE])

        let reloaded = try JSONDecoder().decode(ZoneShortcuts.self, from: JSONEncoder().encode(shortcuts))

        XCTAssertEqual(reloaded[.openEditor], .empty)
        XCTAssertEqual(reloaded, shortcuts)
    }

    func testTablesGivingTheSameShortcutsAreEqual() {
        XCTAssertEqual(ZoneShortcuts(byAction: [:]), ZoneShortcuts(byAction: [.openEditor: .empty]))
    }

    func testAnArrowShortcutIsAMenuKeyEquivalent() {
        let combo = KeyCombo(keyCode: UInt16(kVK_RightArrow),
                             modifierFlags: NSEvent.ModifierFlags([.control, .option]).rawValue)

        XCTAssertEqual(combo.menuKeyEquivalent, String(Character(UnicodeScalar(UInt16(NSRightArrowFunctionKey))!)))
        XCTAssertEqual(combo.menuKeyEquivalentModifiers, [.control, .option])
    }

    func testNoShortcutIsNoMenuKeyEquivalent() {
        XCTAssertNil(KeyCombo.empty.menuKeyEquivalent)
    }

    func testShortcutsSurviveARoundTrip() throws {
        settings.update { $0.shortcuts[.previousZone] = Self.commandOne }

        let reloaded = try JSONDecoder().decode(AppSettings.self, from: JSONEncoder().encode(settings.current))

        XCTAssertEqual(reloaded.shortcuts[.previousZone], Self.commandOne)
    }

    // MARK: - Helpers

    /// A Shortcuts pane whose confirmation answers `acceptsShadowedChords`
    /// and remembers what it was asked.
    ///
    /// - Returns: The pane.
    private func makePane() -> ShortcutsSettingsPane {
        ShortcutsSettingsPane(settings: settings) { [weak self] combo, warning in
            self?.confirmations.append((combo, warning))

            return self?.acceptsShadowedChords ?? false
        }
    }

    /// Types a chord into a recorder, as a user does after clicking it.
    ///
    /// - Parameters:
    ///   - combo: The chord.
    ///   - recorder: The recorder.
    private func record(_ combo: KeyCombo, in recorder: ShortcutRecorderView) {
        recorder.startRecording()
        defer { recorder.stopRecording() }

        guard let event = try? keyDown(combo) else {
            return XCTFail("could not make a key event for \(combo.displayString)")
        }

        recorder.handleKeyDown(event)
    }

    /// A key-down event for a chord.
    ///
    /// - Parameter combo: The chord.
    /// - Returns: The event.
    private func keyDown(_ combo: KeyCombo) throws -> NSEvent {
        try XCTUnwrap(NSEvent.keyEvent(with: .keyDown, location: .zero, modifierFlags: combo.nsModifierFlags,
                                       timestamp: 0, windowNumber: 0, context: nil, characters: "",
                                       charactersIgnoringModifiers: "", isARepeat: false, keyCode: combo.keyCode))
    }
}
