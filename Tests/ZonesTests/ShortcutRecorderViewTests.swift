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
        recorder.handleKeyDown(try keyDown(kVK_ANSI_E, [.control, .option, .command]))

        let expected = KeyCombo(keyCode: UInt16(kVK_ANSI_E),
                                modifierFlags: NSEvent.ModifierFlags([.control, .option, .command]).rawValue)
        XCTAssertEqual(recorder.keyCombo, expected)
        XCTAssertEqual(recordedCombos, [expected])
        XCTAssertTrue(warnings.isEmpty, "⌃⌥⌘E shadows nothing")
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

    func testShiftOnlyNonFunctionChordsAreRejectedAndRecordingContinues() throws {
        recorder.startRecording()

        for keyCode in [kVK_ANSI_E, kVK_ANSI_1, kVK_RightArrow] {
            recorder.handleKeyDown(try keyDown(keyCode, .shift))
        }

        recorder.handleKeyDown(try keyDown(kVK_ANSI_E))

        XCTAssertTrue(recordedCombos.isEmpty)
        XCTAssertTrue(warnings.isEmpty)
        XCTAssertTrue(recorder.isRecording)
        XCTAssertEqual(suspensions, [true])
    }

    func testFunctionKeysAreAcceptedBareAndWithShift() throws {
        let sampleKeyCodes = [kVK_F1, kVK_F12, kVK_F20]

        for keyCode in sampleKeyCodes {
            for modifiers: NSEvent.ModifierFlags in [[], .shift] {
                recordedCombos = []
                suspensions = []
                recorder.startRecording()
                recorder.handleKeyDown(try keyDown(keyCode, modifiers))

                let expected = KeyCombo(keyCode: UInt16(keyCode), modifierFlags: modifiers.rawValue)
                XCTAssertEqual(recorder.keyCombo, expected)
                XCTAssertEqual(recordedCombos, [expected])
                XCTAssertFalse(recorder.isRecording)
                XCTAssertEqual(suspensions, [true, false])
            }
        }
    }

    func testWindowResignKeyAndReentrantKeysDuringShadowedConfirmationDoNotInterruptRecording() throws {
        let window = NSWindow(contentRect: NSRect(x: 0, y: 0, width: 200, height: 100),
                              styleMask: [],
                              backing: .buffered,
                              defer: true)
        window.contentView?.addSubview(recorder)

        let secondKey = try keyDown(kVK_ANSI_2, .command)
        var wasRecordingDuringConfirm = false
        var suspensionsDuringConfirm: [Bool] = []
        var sentReentrantKey = false

        recorder.confirmShadowedChord = { [weak self] _, warning in
            guard let self else {
                return false
            }

            self.warnings.append(warning)

            if !sentReentrantKey {
                sentReentrantKey = true
                NotificationCenter.default.post(name: NSWindow.didResignKeyNotification, object: window)
                _ = self.recorder.resignFirstResponder()
                self.recorder.handleKeyDown(secondKey)
                wasRecordingDuringConfirm = self.recorder.isRecording
                suspensionsDuringConfirm = self.suspensions
            }

            return true
        }

        recorder.startRecording()
        recorder.handleKeyDown(try keyDown(kVK_ANSI_1, .command))

        let commandOne = KeyCombo(keyCode: UInt16(kVK_ANSI_1), modifierFlags: NSEvent.ModifierFlags.command.rawValue)
        XCTAssertTrue(wasRecordingDuringConfirm, "confirming an alert must not drop recording mid-prompt")
        XCTAssertEqual(suspensionsDuringConfirm, [true], "hot key tap must stay suspended while confirming")
        XCTAssertEqual(warnings.count, 1, "re-entrant key presses during confirmation must be ignored")
        XCTAssertEqual(recordedCombos, [commandOne])
        XCTAssertEqual(recorder.keyCombo, commandOne)
        XCTAssertFalse(recorder.isRecording)
        XCTAssertEqual(suspensions, [true, false])
    }

    func testDecliningShadowedChordAfterResignKeyKeepsShortcutAndResumesTapOnce() throws {
        let window = NSWindow(contentRect: NSRect(x: 0, y: 0, width: 200, height: 100),
                              styleMask: [],
                              backing: .buffered,
                              defer: true)
        window.contentView?.addSubview(recorder)

        let existing = KeyCombo(keyCode: UInt16(kVK_ANSI_2), modifierFlags: NSEvent.ModifierFlags.control.rawValue)
        recorder.keyCombo = existing

        var wasRecordingDuringConfirm = false

        recorder.confirmShadowedChord = { [weak self] _, _ in
            NotificationCenter.default.post(name: NSWindow.didResignKeyNotification, object: window)
            wasRecordingDuringConfirm = self?.recorder.isRecording ?? false

            return false
        }

        recorder.startRecording()
        recorder.handleKeyDown(try keyDown(kVK_ANSI_1, .command))

        XCTAssertTrue(wasRecordingDuringConfirm)
        XCTAssertEqual(recorder.keyCombo, existing)
        XCTAssertTrue(recordedCombos.isEmpty)
        XCTAssertFalse(recorder.isRecording)
        XCTAssertEqual(suspensions, [true, false])
    }

    func testStoppingRecordingDuringConfirmationCancelsSavingTheChord() throws {
        let existing = KeyCombo(keyCode: UInt16(kVK_ANSI_2), modifierFlags: NSEvent.ModifierFlags.control.rawValue)
        recorder.keyCombo = existing

        recorder.confirmShadowedChord = { [weak self] _, _ in
            self?.recorder.stopRecording()

            return true
        }

        recorder.startRecording()
        recorder.handleKeyDown(try keyDown(kVK_ANSI_1, .command))

        XCTAssertEqual(recorder.keyCombo, existing)
        XCTAssertTrue(recordedCombos.isEmpty)
        XCTAssertEqual(suspensions, [true, false])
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
