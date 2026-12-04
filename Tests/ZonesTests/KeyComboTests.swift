import XCTest
import AppKit
@testable import ZonesCore

final class KeyComboTests: XCTestCase {
    func testShadowingWarningDetectsBrowserTabKeys() {
        // ⌘1 is keyCode 18 with .command
        let cmd1 = KeyCombo(keyCode: 18, modifierFlags: NSEvent.ModifierFlags.command.rawValue)
        let warning = KeyCombo.shadowingWarning(for: cmd1)
        XCTAssertNotNil(warning, "⌘1 must produce a shadowing warning")
    }

    func testShadowingWarningDetectsTabCyclingKey() {
        // ⌃Tab is keyCode 48 with .control
        let ctrlTab = KeyCombo(keyCode: 48, modifierFlags: NSEvent.ModifierFlags.control.rawValue)
        let warning = KeyCombo.shadowingWarning(for: ctrlTab)
        XCTAssertNotNil(warning, "⌃Tab must produce a shadowing warning")
    }

    func testSafeChordHasNoShadowingWarning() {
        // ⌃⌥⌘1 has [.control, .option, .command]
        let safeChord = KeyCombo(
            keyCode: 18,
            modifierFlags: NSEvent.ModifierFlags([.control, .option, .command]).rawValue
        )
        let warning = KeyCombo.shadowingWarning(for: safeChord)
        XCTAssertNil(warning, "⌃⌥⌘1 is safe and must not produce a shadowing warning")
    }

    func testDisplayStringFormatsModifiers() {
        let combo = KeyCombo(
            keyCode: 18,
            modifierFlags: NSEvent.ModifierFlags([.control, .option, .command]).rawValue
        )
        XCTAssertEqual(combo.displayString, "⌃⌥⌘1")
    }

    func testEmptyComboDisplaysAsNoneAndMatchesNothing() throws {
        XCTAssertEqual(KeyCombo.empty.displayString, "None")
        XCTAssertTrue(KeyCombo.empty.isEmpty)
        XCTAssertFalse(KeyCombo.empty.matches(try keyDown(keyCode: 0, modifiers: [])))
    }

    func testDisplayStringNamesKeysWithNoPrintableCharacter() {
        let combo = KeyCombo(keyCode: 48, modifierFlags: NSEvent.ModifierFlags([.control, .shift]).rawValue)
        XCTAssertEqual(combo.displayString, "⌃⇧⇥")
    }

    func testDisplayStringOfALayoutKeyIsModifiersPlusOneKeyName() {
        // keyCode 0 is the A key on ANSI layouts; what it is called depends on
        // the keyboard layout of the machine running the test, and is "?" on
        // one with no Unicode layout, so only the shape is asserted.
        let combo = KeyCombo(keyCode: 0, modifierFlags: NSEvent.ModifierFlags.command.rawValue)
        let display = combo.displayString
        XCTAssertTrue(display.hasPrefix("⌘"), "got \(display)")
        XCTAssertGreaterThan(display.count, 1, "the key itself must be named, got \(display)")
    }

    func testMatchesIgnoresFlagsThatAreNotChordModifiers() throws {
        let combo = KeyCombo(keyCode: 18, modifierFlags: NSEvent.ModifierFlags.command.rawValue)
        XCTAssertTrue(combo.matches(try keyDown(keyCode: 18, modifiers: [.command, .capsLock])))
        XCTAssertFalse(combo.matches(try keyDown(keyCode: 18, modifiers: [.command, .shift])))
        XCTAssertFalse(combo.matches(try keyDown(keyCode: 19, modifiers: .command)))
    }

    private func keyDown(keyCode: UInt16, modifiers: NSEvent.ModifierFlags) throws -> NSEvent {
        try XCTUnwrap(NSEvent.keyEvent(with: .keyDown, location: .zero, modifierFlags: modifiers,
                                       timestamp: 0, windowNumber: 0, context: nil,
                                       characters: "", charactersIgnoringModifiers: "",
                                       isARepeat: false, keyCode: keyCode))
    }
}
