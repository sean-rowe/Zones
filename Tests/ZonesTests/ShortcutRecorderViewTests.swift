import XCTest
import AppKit
import Carbon.HIToolbox
@testable import ZonesCore

/// The recorder's key handling, driven with synthesized key events so no
/// window or event monitor is needed.
final class ShortcutRecorderViewTests: XCTestCase {
    private var recorder: ShortcutRecorderView!
    private var recordedCombos: [KeyCombo] = []
    private var warnings: [String] = []
    private var acceptsShadowedChords = true
    private var interceptionObserver: NSObjectProtocol?
    private var suspensions: [Bool] = []

    override func setUp() {
        super.setUp()
        recorder = ShortcutRecorderView(frame: .zero)
        recordedCombos = []
        warnings = []
        acceptsShadowedChords = true
        suspensions = []
        recorder.onKeyComboChanged = { [weak self] combo in self?.recordedCombos.append(combo) }
        recorder.confirmShadowedChord = { [weak self] _, warning in
            self?.warnings.append(warning)

            return self?.acceptsShadowedChords ?? false
        }
        interceptionObserver = NotificationCenter.default.addObserver(
            forName: .hotKeyInterceptionChanged, object: nil, queue: nil
        ) { [weak self] note in
            if let suspended = note.userInfo?[ShortcutRecorderView.suspendedUserInfoKey] as? Bool {
                self?.suspensions.append(suspended)
            }
        }
    }

    override func tearDown() {
        if let interceptionObserver {
            NotificationCenter.default.removeObserver(interceptionObserver)
        }
        recorder.stopRecording()
        recorder = nil
        super.tearDown()
    }

    private func keyDown(_ keyCode: Int, _ modifiers: NSEvent.ModifierFlags = []) throws -> NSEvent {
        try XCTUnwrap(NSEvent.keyEvent(with: .keyDown, location: .zero, modifierFlags: modifiers,
                                       timestamp: 0, windowNumber: 0, context: nil,
                                       characters: "", charactersIgnoringModifiers: "",
                                       isARepeat: false, keyCode: UInt16(keyCode)))
    }

    func testRecordingSuspendsTheHotKeyTapAndStoppingResumesIt() {
        recorder.startRecording()
        recorder.stopRecording()
        XCTAssertEqual(suspensions, [true, false])
    }

    func testAChordWithModifiersIsRecordedAndEndsRecording() throws {
        recorder.startRecording()
        recorder.handleKeyDown(try keyDown(kVK_ANSI_1, [.control, .option, .command]))

        let expected = KeyCombo(keyCode: UInt16(kVK_ANSI_1),
                                modifierFlags: NSEvent.ModifierFlags([.control, .option, .command]).rawValue)
        XCTAssertEqual(recorder.keyCombo, expected)
        XCTAssertEqual(recordedCombos, [expected])
        XCTAssertTrue(warnings.isEmpty, "⌃⌥⌘1 shadows nothing")
        XCTAssertEqual(suspensions, [true, false], "recording a chord must hand keys back to the tap")
    }

    func testAConfirmedShadowedChordIsRecorded() throws {
        recorder.startRecording()
        recorder.handleKeyDown(try keyDown(kVK_ANSI_1, .command))

        let commandOne = KeyCombo(keyCode: UInt16(kVK_ANSI_1), modifierFlags: NSEvent.ModifierFlags.command.rawValue)
        XCTAssertEqual(warnings.count, 1, "⌘1 is asked about before it is taken")
        XCTAssertEqual(recordedCombos, [commandOne])
        XCTAssertEqual(recorder.keyCombo, commandOne)
    }

    func testADeclinedShadowedChordKeepsTheShortcutAndEndsRecording() throws {
        let existing = KeyCombo(keyCode: UInt16(kVK_ANSI_2), modifierFlags: NSEvent.ModifierFlags.control.rawValue)
        recorder.keyCombo = existing
        acceptsShadowedChords = false

        recorder.startRecording()
        recorder.handleKeyDown(try keyDown(kVK_ANSI_1, .command))

        XCTAssertEqual(warnings.count, 1)
        XCTAssertEqual(recorder.keyCombo, existing)
        XCTAssertTrue(recordedCombos.isEmpty)
        XCTAssertEqual(suspensions, [true, false], "a declined chord still hands keys back to the tap")
    }

    func testWithNoOneToAskAShadowedChordIsRecorded() throws {
        recorder.confirmShadowedChord = nil

        recorder.startRecording()
        recorder.handleKeyDown(try keyDown(kVK_ANSI_1, .command))

        XCTAssertEqual(recordedCombos.count, 1)
    }

    func testABareKeyIsIgnoredAndRecordingContinues() throws {
        recorder.startRecording()
        recorder.handleKeyDown(try keyDown(kVK_ANSI_A))
        XCTAssertTrue(recordedCombos.isEmpty)
        XCTAssertEqual(suspensions, [true], "the tap stays suspended until a chord, Escape or Delete")
    }

    func testEscapeCancelsAndKeepsTheShortcut() throws {
        let existing = KeyCombo(keyCode: UInt16(kVK_ANSI_2), modifierFlags: NSEvent.ModifierFlags.control.rawValue)
        recorder.keyCombo = existing
        recorder.startRecording()
        recorder.handleKeyDown(try keyDown(kVK_Escape))
        XCTAssertEqual(recorder.keyCombo, existing)
        XCTAssertTrue(recordedCombos.isEmpty)
        XCTAssertEqual(suspensions, [true, false])
    }

    func testDeleteClearsTheShortcut() throws {
        recorder.keyCombo = KeyCombo(keyCode: UInt16(kVK_ANSI_2),
                                     modifierFlags: NSEvent.ModifierFlags.control.rawValue)
        recorder.startRecording()
        recorder.handleKeyDown(try keyDown(kVK_Delete))
        XCTAssertEqual(recorder.keyCombo, .empty)
        XCTAssertEqual(recordedCombos, [.empty])
    }

    func testAnArchivedRecorderIsNotBuilt() {
        let coder = NSKeyedArchiver(requiringSecureCoding: false)
        XCTAssertNil(ShortcutRecorderView(coder: coder))
    }
}
