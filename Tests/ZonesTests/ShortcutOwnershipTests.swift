import XCTest
import AppKit
import Carbon.HIToolbox
@testable import ZonesCore

/// ZONES-296: a chord belongs to one action or one workspace. The hot keys
/// answer actions first and then workspaces, so a chord held twice would do
/// only one of its two things.
final class ShortcutOwnershipTests: XCTestCase {
    /// A chord no default uses.
    private static let controlOptionE = KeyCombo(keyCode: UInt16(kVK_ANSI_E),
                                                 modifierFlags: NSEvent.ModifierFlags([.control, .option]).rawValue)

    private var settings: Settings!
    private var workspaces: WorkspaceProfileStore!
    private var coding: WorkspaceProfile!
    private var writing: WorkspaceProfile!

    override func setUp() {
        super.setUp()

        _ = NSApplication.shared
        settings = Settings(storage: InMemorySettingsStorage(), notificationCenter: NotificationCenter())
        workspaces = WorkspaceProfileStore(storage: InMemorySettingsStorage(), notificationCenter: NotificationCenter())
        coding = WorkspaceProfile(name: "Coding", displayLayouts: [], placements: [])
        writing = WorkspaceProfile(name: "Writing", displayLayouts: [], placements: [])
        workspaces.save(coding)
        workspaces.save(writing)
    }

    func testAWorkspaceTakingAnActionsShortcutClearsTheAction() throws {
        let taken = ZoneShortcuts.defaults[.nextZone]
        let controller = SettingsWindowController(settings: settings, workspaces: workspaces)

        try record(taken, in: workspaceRecorder(for: coding.id, in: controller))

        XCTAssertEqual(workspaces.profile(id: coding.id)?.shortcut, taken)
        XCTAssertEqual(settings.current.shortcuts[.nextZone], .empty)
    }

    func testAnActionTakingAWorkspacesShortcutClearsTheWorkspace() throws {
        set(Self.controlOptionE, on: coding)
        let controller = SettingsWindowController(settings: settings, workspaces: workspaces)

        try record(Self.controlOptionE, in: actionRecorder(for: .openEditor, in: controller))

        XCTAssertEqual(settings.current.shortcuts[.openEditor], Self.controlOptionE)
        XCTAssertEqual(workspaces.profile(id: coding.id)?.shortcut, .empty)
    }

    func testAWorkspaceTakingAnotherWorkspacesShortcutClearsItThere() throws {
        set(Self.controlOptionE, on: coding)
        let controller = SettingsWindowController(settings: settings, workspaces: workspaces)

        try record(Self.controlOptionE, in: workspaceRecorder(for: writing.id, in: controller))

        XCTAssertEqual(workspaces.profile(id: writing.id)?.shortcut, Self.controlOptionE)
        XCTAssertEqual(workspaces.profile(id: coding.id)?.shortcut, .empty)
        XCTAssertEqual(try workspaceRecorder(for: coding.id, in: controller).keyCombo, .empty)
    }

    func testTheShortcutsTabShowsAShortcutAWorkspaceTook() throws {
        let taken = ZoneShortcuts.defaults[.nextZone]
        let controller = SettingsWindowController(settings: settings, workspaces: workspaces)
        let tabView = try XCTUnwrap(controller.window?.contentView as? NSTabView)
        let shortcutsTab = try XCTUnwrap(controller.panes.firstIndex { $0 is ShortcutsSettingsPane })
        let workspacesTab = try XCTUnwrap(controller.panes.firstIndex { $0 is WorkspacesSettingsPane })

        tabView.selectTabViewItem(at: workspacesTab)
        try record(taken, in: workspaceRecorder(for: coding.id, in: controller))
        tabView.selectTabViewItem(at: shortcutsTab)

        XCTAssertEqual(try actionRecorder(for: .nextZone, in: controller).keyCombo, .empty)
    }

    func testClearingAShortcutTakesNothingFromAnyoneElse() throws {
        set(Self.controlOptionE, on: coding)
        let controller = SettingsWindowController(settings: settings, workspaces: workspaces)

        try record(.empty, in: workspaceRecorder(for: writing.id, in: controller))

        XCTAssertEqual(workspaces.profile(id: coding.id)?.shortcut, Self.controlOptionE)
        XCTAssertEqual(settings.current.shortcuts, .defaults)
    }

    func testRestoringDefaultShortcutsReleasesThoseChordsFromWorkspaces() throws {
        let reading = WorkspaceProfile(name: "Reading", displayLayouts: [], placements: [])
        workspaces.save(reading)
        set(Self.controlOptionE, on: reading)

        let controller = SettingsWindowController(settings: settings, workspaces: workspaces)
        try record(ZoneShortcuts.defaults[.nextZone], in: workspaceRecorder(for: coding.id, in: controller))
        try record(ZoneShortcuts.defaults[.openEditor], in: workspaceRecorder(for: writing.id, in: controller))

        let shortcutsPane = try XCTUnwrap(controller.panes.compactMap { $0 as? ShortcutsSettingsPane }.first)
        let button = shortcutsPane.restoreDefaultsButton
        XCTAssertTrue(NSApplication.shared.sendAction(try XCTUnwrap(button.action), to: button.target, from: button))

        XCTAssertEqual(settings.current.shortcuts, .defaults)
        XCTAssertEqual(workspaces.profile(id: coding.id)?.shortcut, .empty,
                       "restoring defaults must release conflicting workspace shortcuts")
        XCTAssertEqual(workspaces.profile(id: writing.id)?.shortcut, .empty,
                       "restoring defaults must release conflicting workspace shortcuts")
        XCTAssertEqual(workspaces.profile(id: reading.id)?.shortcut, Self.controlOptionE,
                       "non-default workspace shortcuts must stay intact")
    }

    // MARK: - Helpers

    /// Gives a saved workspace a shortcut.
    ///
    /// - Parameters:
    ///   - combo: The shortcut.
    ///   - profile: The workspace.
    private func set(_ combo: KeyCombo, on profile: WorkspaceProfile) {
        var changed = profile
        changed.shortcut = combo
        workspaces.save(changed)
    }

    /// The Workspaces tab's recorder for one workspace.
    ///
    /// - Parameters:
    ///   - id: The workspace.
    ///   - controller: The Settings window.
    /// - Returns: The recorder.
    /// - Throws: When the tab or the row is missing.
    private func workspaceRecorder(for id: UUID, in controller: SettingsWindowController) throws -> ShortcutRecorderView {
        let pane = try XCTUnwrap(controller.panes.compactMap { $0 as? WorkspacesSettingsPane }.first)

        return try XCTUnwrap(pane.rows[id]?.recorder)
    }

    /// The Shortcuts tab's recorder for one action.
    ///
    /// - Parameters:
    ///   - action: The action.
    ///   - controller: The Settings window.
    /// - Returns: The recorder.
    /// - Throws: When the tab or the recorder is missing.
    private func actionRecorder(for action: ZoneShortcutAction,
                                in controller: SettingsWindowController) throws -> ShortcutRecorderView {
        let pane = try XCTUnwrap(controller.panes.compactMap { $0 as? ShortcutsSettingsPane }.first)

        return try XCTUnwrap(pane.recorders[action])
    }

    /// Types a chord into a recorder, as a user does after clicking it;
    /// `.empty` presses Delete, which clears it.
    ///
    /// - Parameters:
    ///   - combo: The chord.
    ///   - recorder: The recorder.
    /// - Throws: When the key event cannot be made.
    private func record(_ combo: KeyCombo, in recorder: ShortcutRecorderView) throws {
        let pressed = combo.isEmpty ? KeyCombo(keyCode: UInt16(kVK_Delete), modifierFlags: 0) : combo
        let event = try XCTUnwrap(NSEvent.keyEvent(with: .keyDown, location: .zero,
                                                   modifierFlags: pressed.nsModifierFlags, timestamp: 0,
                                                   windowNumber: 0, context: nil, characters: "",
                                                   charactersIgnoringModifiers: "", isARepeat: false,
                                                   keyCode: pressed.keyCode))

        recorder.startRecording()
        defer { recorder.stopRecording() }
        recorder.handleKeyDown(event)
    }
}
