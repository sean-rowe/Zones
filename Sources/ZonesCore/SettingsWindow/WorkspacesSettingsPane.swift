import AppKit

/// The Workspaces tab: each saved workspace with its shortcut, whether it
/// opens missing apps, and a way to delete it.
///
/// Workspaces are saved from the menu bar menu, where the windows to capture
/// are; this tab manages them afterwards.
final class WorkspacesSettingsPane: NSView, SettingsPane {
    /// The controls of one workspace's row.
    struct Row {
        let recorder: ShortcutRecorderView
        let launchCheckbox: NSButton
        let deleteButton: NSButton
    }

    private static let launchCheckboxTitle = "Open missing apps"
    private static let deleteButtonTitle = "Delete"

    let title = "Workspaces"

    /// The rows, by workspace identity.
    private(set) var rows: [UUID: Row] = [:]

    private let store: WorkspaceProfileStore
    private let confirmShadowedChord: (KeyCombo, String) -> Bool
    private let rowsStack = NSStackView()
    private let emptyNote = SettingsLayout.note(
        "No saved workspaces. Arrange your windows in zones, then choose Workspaces › "
            + "Save Current Workspace as Profile… in the menu bar menu."
    )

    /// The workspaces, in the order the rows show them.
    private var shownIDs: [UUID] = []
    private var storeObserver: NSObjectProtocol?

    /// A pane showing and editing one store's workspaces.
    ///
    /// - Parameters:
    ///   - store: The saved workspaces.
    ///   - confirmShadowedChord: Asks whether to take a chord other apps
    ///     commonly own, given the chord and what it would shadow.
    init(store: WorkspaceProfileStore,
         confirmShadowedChord: @escaping (KeyCombo, String) -> Bool = ShortcutsSettingsPane.askToShadow) {
        self.store = store
        self.confirmShadowedChord = confirmShadowedChord
        super.init(frame: .zero)

        rowsStack.orientation = .vertical
        rowsStack.alignment = .leading
        rowsStack.spacing = SettingsLayout.rowSpacing

        SettingsLayout.fill(self, with: [
            SettingsLayout.header("Saved Workspaces"),
            rowsStack,
            SettingsLayout.note("A workspace's shortcut puts every display's layout back and moves each "
                + "of its windows into its zone. Apps that are not open are skipped unless "
                + "“Open missing apps” is on."),
        ])

        storeObserver = store.notificationCenter.addObserver(
            forName: .workspaceProfilesDidChange, object: store, queue: .main
        ) { [weak self] _ in
            self?.reloadFromSettings()
        }

        reloadFromSettings()
    }

    /// Not supported: the pane is built in code.
    ///
    /// - Parameter coder: Unused.
    required init?(coder: NSCoder) {
        nil
    }

    /// Stops listening to the store.
    deinit {
        if let storeObserver {
            store.notificationCenter.removeObserver(storeObserver)
        }
    }

    /// Shows the store's workspaces.
    ///
    /// When the same workspaces are shown already, their rows are updated in
    /// place: a change this pane made itself arrives here while the control
    /// that made it is still handling the event, and must not be torn down.
    func reloadFromSettings() {
        let profiles = store.profiles

        if profiles.map(\.id) != shownIDs {
            rebuildRows(for: profiles)
        }

        for profile in profiles {
            update(rows[profile.id], from: profile)
        }
    }

    // MARK: - Rows

    /// Replaces every row with one per workspace.
    ///
    /// - Parameter profiles: The workspaces, in order.
    private func rebuildRows(for profiles: [WorkspaceProfile]) {
        rowsStack.arrangedSubviews.forEach { $0.removeFromSuperview() }
        rows = [:]
        shownIDs = profiles.map(\.id)

        if profiles.isEmpty {
            rowsStack.addArrangedSubview(emptyNote)

            return
        }

        for profile in profiles {
            let row = makeRow(for: profile.id)
            rows[profile.id] = row

            let controls = NSStackView(views: [row.recorder, row.launchCheckbox, row.deleteButton])
            controls.orientation = .horizontal
            controls.spacing = SettingsLayout.labelSpacing
            controls.alignment = .firstBaseline

            let line = SettingsLayout.row(profile.name, controls)
            rowsStack.addArrangedSubview(line)
        }
    }

    /// Builds one workspace's controls, each writing back to the store.
    ///
    /// - Parameter id: The workspace's identity.
    /// - Returns: The controls.
    private func makeRow(for id: UUID) -> Row {
        let recorder = ShortcutRecorderView()
        recorder.confirmShadowedChord = { [confirmShadowedChord] combo, warning in
            confirmShadowedChord(combo, warning)
        }
        recorder.onKeyComboChanged = { [weak self] combo in
            self?.edit(id) { $0.shortcut = combo }
        }

        let launchCheckbox = NSButton(checkboxWithTitle: Self.launchCheckboxTitle, target: self,
                                      action: #selector(launchCheckboxChanged(_:)))
        launchCheckbox.identifier = NSUserInterfaceItemIdentifier(id.uuidString)

        let deleteButton = NSButton(title: Self.deleteButtonTitle, target: self,
                                    action: #selector(deleteButtonClicked(_:)))
        deleteButton.bezelStyle = .rounded
        deleteButton.identifier = NSUserInterfaceItemIdentifier(id.uuidString)

        return Row(recorder: recorder, launchCheckbox: launchCheckbox, deleteButton: deleteButton)
    }

    /// Sets a row's controls from its workspace.
    ///
    /// - Parameters:
    ///   - row: The row, if the workspace has one.
    ///   - profile: The workspace.
    private func update(_ row: Row?, from profile: WorkspaceProfile) {
        guard let row else {
            return
        }

        row.recorder.keyCombo = profile.shortcut
        row.launchCheckbox.state = profile.launchesMissingApps ? .on : .off
    }

    // MARK: - Actions

    /// A "Open missing apps" checkbox was clicked.
    ///
    /// - Parameter sender: The checkbox, named for its workspace.
    @objc private func launchCheckboxChanged(_ sender: NSButton) {
        guard let id = Self.workspaceID(of: sender) else {
            return
        }

        edit(id) { $0.launchesMissingApps = sender.state == .on }
    }

    /// A Delete button was clicked.
    ///
    /// - Parameter sender: The button, named for its workspace.
    @objc private func deleteButtonClicked(_ sender: NSButton) {
        guard let id = Self.workspaceID(of: sender) else {
            return
        }

        store.delete(id: id)
    }

    /// Changes one workspace and saves it.
    ///
    /// - Parameters:
    ///   - id: The workspace's identity.
    ///   - change: The edit to make.
    private func edit(_ id: UUID, _ change: (inout WorkspaceProfile) -> Void) {
        guard var profile = store.profile(id: id) else {
            return
        }

        change(&profile)
        store.save(profile)
    }

    /// The workspace a row's control belongs to.
    ///
    /// - Parameter control: A checkbox or Delete button from a row.
    /// - Returns: The workspace's identity, or nil for a control from no row.
    private static func workspaceID(of control: NSView) -> UUID? {
        control.identifier.flatMap { UUID(uuidString: $0.rawValue) }
    }
}
