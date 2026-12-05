import XCTest
import AppKit
import Carbon.HIToolbox
@testable import ZonesCore

final class KeyComboTests: XCTestCase {
    func testShadowingWarningDetectsBrowserTabKeys() {
        let cmd1 = KeyCombo(keyCode: UInt16(kVK_ANSI_1), modifierFlags: NSEvent.ModifierFlags.command.rawValue)
        let warning = KeyCombo.shadowingWarning(for: cmd1)
        XCTAssertNotNil(warning, "⌘1 must produce a shadowing warning")
    }

    func testShadowingWarningDetectsTabCyclingKey() {
        let ctrlTab = KeyCombo(keyCode: UInt16(kVK_Tab), modifierFlags: NSEvent.ModifierFlags.control.rawValue)
        let warning = KeyCombo.shadowingWarning(for: ctrlTab)
        XCTAssertNotNil(warning, "⌃Tab must produce a shadowing warning")
    }

    func testAZoneKeyIsConfirmedBeforeItIsTaken() {
        let zoneOne = KeyCombo(keyCode: UInt16(kVK_ANSI_1),
                               modifierFlags: NSEvent.ModifierFlags([.control, .option, .command]).rawValue)

        XCTAssertNotNil(KeyCombo.shadowingWarning(for: zoneOne),
                        "⌃⌥⌘1 moves the front window to zone 1; taking it silently loses that")
    }

    func testAChordNothingUsesHasNoShadowingWarning() {
        let free = KeyCombo(keyCode: UInt16(kVK_ANSI_E),
                            modifierFlags: NSEvent.ModifierFlags([.control, .option]).rawValue)

        XCTAssertNil(KeyCombo.shadowingWarning(for: free))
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

    func testMenuKeyEquivalentMapsFunctionAndNavigationKeysToAppKitScalars() {
        let expectedMappings: [(keyCode: Int, scalar: Int)] = [
            (kVK_F1, NSF1FunctionKey),
            (kVK_F2, NSF2FunctionKey),
            (kVK_F3, NSF3FunctionKey),
            (kVK_F4, NSF4FunctionKey),
            (kVK_F5, NSF5FunctionKey),
            (kVK_F6, NSF6FunctionKey),
            (kVK_F7, NSF7FunctionKey),
            (kVK_F8, NSF8FunctionKey),
            (kVK_F9, NSF9FunctionKey),
            (kVK_F10, NSF10FunctionKey),
            (kVK_F11, NSF11FunctionKey),
            (kVK_F12, NSF12FunctionKey),
            (kVK_F13, NSF13FunctionKey),
            (kVK_F14, NSF14FunctionKey),
            (kVK_F15, NSF15FunctionKey),
            (kVK_F16, NSF16FunctionKey),
            (kVK_F17, NSF17FunctionKey),
            (kVK_F18, NSF18FunctionKey),
            (kVK_F19, NSF19FunctionKey),
            (kVK_F20, NSF20FunctionKey),
            (kVK_ForwardDelete, NSDeleteFunctionKey),
            (kVK_Home, NSHomeFunctionKey),
            (kVK_End, NSEndFunctionKey),
            (kVK_PageUp, NSPageUpFunctionKey),
            (kVK_PageDown, NSPageDownFunctionKey),
        ]

        for mapping in expectedMappings {
            let combo = KeyCombo(keyCode: UInt16(mapping.keyCode),
                                 modifierFlags: NSEvent.ModifierFlags.command.rawValue)
            let expected = String(Character(UnicodeScalar(UInt16(mapping.scalar))!))
            XCTAssertEqual(combo.menuKeyEquivalent, expected, "keyCode \(mapping.keyCode) should map to AppKit scalar")
        }
    }

    func testLayoutCharacterFallsBackToASCIICapableLayoutWhenPrimaryHasNoData() throws {
        let asciiData = try XCTUnwrap(KeyCombo.asciiCapableKeyboardLayoutData())
        let expected = try XCTUnwrap(KeyCombo.layoutCharacter(for: UInt16(kVK_ANSI_Grave),
                                                              primaryLayout: { asciiData },
                                                              fallbackLayout: { nil }))
        var fallbackCalled = false

        let resolved = KeyCombo.layoutCharacter(
            for: UInt16(kVK_ANSI_Grave),
            primaryLayout: { nil },
            fallbackLayout: {
                fallbackCalled = true

                return asciiData
            }
        )

        XCTAssertTrue(fallbackCalled)
        XCTAssertEqual(resolved, expected)
    }

    func testLayoutCharacterSkipsFallbackWhenPrimaryProvidesLayoutData() throws {
        let asciiData = try XCTUnwrap(KeyCombo.asciiCapableKeyboardLayoutData())
        var fallbackCalled = false

        let resolved = KeyCombo.layoutCharacter(
            for: UInt16(kVK_ANSI_Grave),
            primaryLayout: { asciiData },
            fallbackLayout: {
                fallbackCalled = true

                return nil
            }
        )

        XCTAssertFalse(fallbackCalled)
        XCTAssertNotNil(resolved)
    }

    func testLayoutCharacterReturnsNilWhenNeitherLayoutHasData() {
        let resolved = KeyCombo.layoutCharacter(for: UInt16(kVK_ANSI_Grave),
                                                primaryLayout: { nil },
                                                fallbackLayout: { nil })
        XCTAssertNil(resolved)
    }

    private func keyDown(keyCode: UInt16, modifiers: NSEvent.ModifierFlags) throws -> NSEvent {
        try XCTUnwrap(NSEvent.keyEvent(with: .keyDown, location: .zero, modifierFlags: modifiers,
                                       timestamp: 0, windowNumber: 0, context: nil,
                                       characters: "", charactersIgnoringModifiers: "",
                                       isARepeat: false, keyCode: keyCode))
    }
}
