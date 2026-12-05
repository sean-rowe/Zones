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

    /// What the pane says when no workspace is saved.
    static let emptyNoteText = "No saved workspaces. Arrange your windows in zones, then choose Workspaces › "
        + "Save Current Workspace as Profile… in the menu bar menu."

    /// Height of the scrolling list of workspaces, in points: room for
    /// about eight before it scrolls, inside the Settings window's height.
    static let listHeight: CGFloat = 270

    let title = "Workspaces"

    /// The rows, by workspace identity.
    private(set) var rows: [UUID: Row] = [:]

    private let store: WorkspaceProfileStore
    private let confirmShadowedChord: (KeyCombo, String) -> Bool
    private let releaseFromActions: (KeyCombo) -> Void
    private let rowsStack = NSStackView()
    private let emptyNote = SettingsLayout.note(WorkspacesSettingsPane.emptyNoteText)

    /// The workspaces, in the order the rows show them; nil until the rows
    /// are first built, so an empty store still gets its note.
    private var shownIDs: [UUID]?
    private var storeObserver: NSObjectProtocol?

    /// A pane showing and editing one store's workspaces.
    ///
    /// - Parameters:
    ///   - store: The saved workspaces.
    ///   - confirmShadowedChord: Asks whether to take a chord other apps
    ///     commonly own, given the chord and what it would shadow.
    ///   - releaseFromActions: Clears a chord from any action that has it,
    ///     once a workspace has taken it.
    init(store: WorkspaceProfileStore,
         confirmShadowedChord: @escaping (KeyCombo, String) -> Bool = ShortcutsSettingsPane.askToShadow,
         releaseFromActions: @escaping (KeyCombo) -> Void = { _ in }) {
        self.store = store
        self.confirmShadowedChord = confirmShadowedChord
        self.releaseFromActions = releaseFromActions
        super.init(frame: .zero)

        rowsStack.orientation = .vertical
        rowsStack.alignment = .leading
        rowsStack.spacing = SettingsLayout.rowSpacing

        SettingsLayout.fill(self, with: [
            SettingsLayout.header("Saved Workspaces"),
            makeScrollingList(),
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

    /// The rows inside a fixed-height scroll view, so any number of saved
    /// workspaces fits the window.
    ///
    /// - Returns: The scroll view.
    private func makeScrollingList() -> NSScrollView {
        let document = TopAlignedView()
        rowsStack.translatesAutoresizingMaskIntoConstraints = false
        document.translatesAutoresizingMaskIntoConstraints = false
        document.addSubview(rowsStack)

        let scroll = NSScrollView()
        scroll.translatesAutoresizingMaskIntoConstraints = false
        scroll.hasVerticalScroller = true
        scroll.autohidesScrollers = true
        scroll.drawsBackground = false
        scroll.documentView = document

        NSLayoutConstraint.activate([
            scroll.heightAnchor.constraint(equalToConstant: Self.listHeight),

            // As wide as the rows, plus room for a scroller that takes space
            // (one does when a mouse is attached).
            scroll.widthAnchor.constraint(equalTo: rowsStack.widthAnchor,
                                          constant: NSScroller.scrollerWidth(for: .regular,
                                                                             scrollerStyle: .legacy)),
            rowsStack.topAnchor.constraint(equalTo: document.topAnchor),
            rowsStack.leadingAnchor.constraint(equalTo: document.leadingAnchor),
            rowsStack.trailingAnchor.constraint(lessThanOrEqualTo: document.trailingAnchor),
            rowsStack.bottomAnchor.constraint(equalTo: document.bottomAnchor),
            document.widthAnchor.constraint(equalTo: scroll.contentView.widthAnchor),
            document.topAnchor.constraint(equalTo: scroll.contentView.topAnchor),
        ])

        return scroll
    }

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

            // One chord does one thing: take it from the other workspaces and
            // the actions, which the hot keys would otherwise answer first.
            if !combo.isEmpty {
                self?.store.releaseShortcut(combo, keeping: id)
                self?.releaseFromActions(combo)
            }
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

/// A view whose origin is its top-left corner, so a list shorter than its
/// scroll view starts at the top rather than the bottom.
private final class TopAlignedView: NSView {
    override var isFlipped: Bool { true }
}
