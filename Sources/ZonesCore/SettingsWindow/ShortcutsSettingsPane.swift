import AppKit

/// The Shortcuts tab: one recorder per changeable keyboard action.
///
/// A chord other applications commonly own (⌘1, ⌘T, ⌃Tab…) is taken only
/// after the user confirms it, because while it is Zones' shortcut the app in
/// front never sees it.
final class ShortcutsSettingsPane: NSView, SettingsPane {
    /// The alert's buttons, in the order they are added. Cancel is first so
    /// that Return, which presses the first button, keeps the key with the app.
    private enum ConfirmButton {
        static let cancel = "Cancel"
        static let useAnyway = "Use Anyway"
        static let useAnywayResponse = NSApplication.ModalResponse.alertSecondButtonReturn
    }

    let title = "Shortcuts"

    /// One recorder per action, in the order shown.
    let recorders: [ZoneShortcutAction: ShortcutRecorderView]

    let restoreDefaultsButton = NSButton(title: "Restore Defaults", target: nil, action: nil)

    private let settings: Settings
    private let confirmShadowedChord: (KeyCombo, String) -> Bool
    private let releaseFromWorkspaces: (KeyCombo) -> Void

    /// A pane showing and editing one settings store's shortcuts.
    ///
    /// - Parameters:
    ///   - settings: The settings the recorders read and write.
    ///   - confirmShadowedChord: Asks whether to take a chord other apps
    ///     commonly own, given the chord and what it would shadow.
    ///   - releaseFromWorkspaces: Clears a chord from any saved workspace
    ///     that has it, once an action has taken it.
    init(settings: Settings,
         confirmShadowedChord: @escaping (KeyCombo, String) -> Bool = ShortcutsSettingsPane.askToShadow,
         releaseFromWorkspaces: @escaping (KeyCombo) -> Void = { _ in }) {
        self.settings = settings
        self.confirmShadowedChord = confirmShadowedChord
        self.releaseFromWorkspaces = releaseFromWorkspaces
        self.recorders = Dictionary(uniqueKeysWithValues: ZoneShortcutAction.allCases.map { ($0, ShortcutRecorderView()) })
        super.init(frame: .zero)

        configureControls()
        layOut()
        reloadFromSettings()
    }

    /// Not supported: the pane is built in code.
    ///
    /// - Parameter coder: Unused.
    required init?(coder: NSCoder) {
        nil
    }

    /// Sets every recorder from the current settings, ending any recording:
    /// a field still recording would show its prompt over the new value and
    /// take the next chord typed.
    func reloadFromSettings() {
        let shortcuts = settings.current.shortcuts

        for (action, recorder) in recorders {
            recorder.stopRecording()
            recorder.keyCombo = shortcuts[action]
        }
    }

    // MARK: - Actions

    /// Resets every action shortcut to its default and releases those chords
    /// from any saved workspace holding them.
    @objc private func restoreDefaults() {
        settings.update { $0.shortcuts = .defaults }

        for action in ZoneShortcutAction.allCases {
            let combo = ZoneShortcuts.defaults[action]

            if !combo.isEmpty {
                releaseFromWorkspaces(combo)
            }
        }

        reloadFromSettings()
    }

    // MARK: - Building

    /// Points each recorder at its setting and the confirmation.
    private func configureControls() {
        for (action, recorder) in recorders {
            recorder.confirmShadowedChord = { [confirmShadowedChord] combo, warning in
                confirmShadowedChord(combo, warning)
            }
            recorder.onKeyComboChanged = { [weak self] combo in
                self?.settings.update { $0.shortcuts.assign(combo, to: action) }

                if !combo.isEmpty {
                    self?.releaseFromWorkspaces(combo)
                }

                // An action whose shortcut was just taken shows it cleared.
                self?.reloadFromSettings()
            }
        }

        restoreDefaultsButton.target = self
        restoreDefaultsButton.action = #selector(restoreDefaults)
        restoreDefaultsButton.bezelStyle = .rounded
    }

    /// Arranges a row per action, the fixed zone keys, and Restore Defaults.
    private func layOut() {
        let rows: [NSView] = ZoneShortcutAction.allCases.compactMap { action in
            recorders[action].map { SettingsLayout.row(action.title, $0) }
        }

        SettingsLayout.fill(self, with: [SettingsLayout.header("Keyboard Shortcuts")] + rows + [
            SettingsLayout.note("Click a shortcut, then type the new one. Delete clears it; Escape keeps it. "
                + "A shortcut another action has moves to this one."),
            SettingsLayout.sectionGap(),
            SettingsLayout.header("Zones 1–9"),
            SettingsLayout.note("⌃⌥⌘1 to ⌃⌥⌘9 move the front window to that zone of its display's layout."),
            SettingsLayout.sectionGap(),
            restoreDefaultsButton,
        ])
    }

    // MARK: - Confirmation

    /// Asks, in an alert, whether to take a chord another app commonly owns.
    ///
    /// - Parameters:
    ///   - combo: The chord about to be recorded.
    ///   - warning: What the chord is commonly used for.
    /// - Returns: true when the user chose to use it anyway.
    static func askToShadow(_ combo: KeyCombo, _ warning: String) -> Bool {
        let alert = NSAlert()
        alert.alertStyle = .warning
        alert.messageText = "Use \(combo.displayString) for Zones?"
        alert.informativeText = warning
        alert.addButton(withTitle: ConfirmButton.cancel)
        alert.addButton(withTitle: ConfirmButton.useAnyway)

        return alert.runModal() == ConfirmButton.useAnywayResponse
    }
}
