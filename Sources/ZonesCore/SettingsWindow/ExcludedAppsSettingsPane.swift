import AppKit

/// An application the user can pick to exclude.
struct ExcludableApp: Equatable {
    /// The bundle identifier the exclusion list stores.
    let bundleIdentifier: String

    /// The name shown in the list and the menu.
    let name: String
}

/// The Excluded Apps tab: applications whose windows never show zones when
/// dragged.
///
/// Apps are added from those running now, because that is the moment a user
/// notices one misbehave, and a running app is the one whose bundle
/// identifier Zones can read without a file picker.
final class ExcludedAppsSettingsPane: NSView, SettingsPane, NSTableViewDataSource, NSTableViewDelegate,
                                      NSMenuDelegate {
    /// The one column of the list.
    private static let columnIdentifier = NSUserInterfaceItemIdentifier("app")

    /// Height of the list, in points: room for about eight apps.
    private static let listHeight: CGFloat = 180

    /// Width of the list, in points.
    private static let listWidth: CGFloat = 400

    /// The first item of the Add menu, which is a title rather than an app.
    private static let addMenuTitle = "Add Running App…"

    /// What the Add menu says when every running app is already excluded.
    static let nothingToAddTitle = "No Other Apps Running"

    let title = "Excluded Apps"

    let tableView = NSTableView()
    let addPopUp = NSPopUpButton(frame: .zero, pullsDown: true)
    let removeButton = NSButton(title: "Remove", target: nil, action: nil)

    private let settings: Settings
    private let runningApps: () -> [ExcludableApp]
    private let appName: (String) -> String
    private var excluded: [String] = []

    /// A pane showing and editing one settings store's exclusion list.
    ///
    /// - Parameters:
    ///   - settings: The settings the list reads and writes.
    ///   - runningApps: The apps that could be added now.
    ///   - appName: The name to show for a stored bundle identifier.
    init(settings: Settings,
         runningApps: @escaping () -> [ExcludableApp] = ExcludedAppsSettingsPane.regularRunningApps,
         appName: @escaping (String) -> String = ExcludedAppsSettingsPane.installedAppName(for:)) {
        self.settings = settings
        self.runningApps = runningApps
        self.appName = appName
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

    /// Re-reads the list and rebuilds the Add menu from the apps running now.
    func reloadFromSettings() {
        excluded = settings.current.excludedBundleIdentifiers
        tableView.reloadData()
        rebuildAddMenu()
        updateRemoveButton()
    }

    /// Adds an app to the exclusion list.
    ///
    /// - Parameter bundleIdentifier: The app's bundle identifier. One already
    ///   excluded is not added twice.
    func exclude(_ bundleIdentifier: String) {
        guard !settings.current.excludedBundleIdentifiers.contains(bundleIdentifier) else {
            return
        }

        settings.update { $0.excludedBundleIdentifiers.append(bundleIdentifier) }
        reloadFromSettings()
    }

    /// Removes the apps selected in the list from the exclusion list.
    func removeSelected() {
        let selected = Set(tableView.selectedRowIndexes.compactMap { excluded.indices.contains($0) ? excluded[$0] : nil })

        guard !selected.isEmpty else {
            return
        }

        settings.update { $0.excludedBundleIdentifiers.removeAll { selected.contains($0) } }
        reloadFromSettings()
    }

    // MARK: - Table

    /// One row per excluded app.
    ///
    /// - Parameter tableView: The list.
    /// - Returns: How many apps are excluded.
    func numberOfRows(in tableView: NSTableView) -> Int {
        excluded.count
    }

    /// The app name shown in a row.
    ///
    /// - Parameters:
    ///   - tableView: The list.
    ///   - tableColumn: The one column.
    ///   - row: The row.
    /// - Returns: The app's name, or its bundle identifier when no installed
    ///   app has it.
    func tableView(_ tableView: NSTableView, objectValueFor tableColumn: NSTableColumn?, row: Int) -> Any? {
        guard excluded.indices.contains(row) else {
            return nil
        }

        return appName(excluded[row])
    }

    /// Keeps Remove in step with the selection, however it changed.
    ///
    /// - Parameter notification: The table's selection notice.
    func tableViewSelectionDidChange(_ notification: Notification) {
        updateRemoveButton()
    }

    // MARK: - Actions

    @objc private func addChosen() {
        guard let bundleIdentifier = addPopUp.selectedItem?.representedObject as? String else {
            return
        }

        exclude(bundleIdentifier)
    }

    @objc private func removeClicked() {
        removeSelected()
    }

    // MARK: - Add menu

    /// Rebuilds the Add menu as it opens, so it lists the apps running at
    /// that moment and not those running when the pane was shown.
    ///
    /// - Parameter menu: The Add menu.
    func menuNeedsUpdate(_ menu: NSMenu) {
        rebuildAddMenu()
    }

    // MARK: - Building

    /// Sets up the list and points the buttons at their actions.
    private func configureControls() {
        let column = NSTableColumn(identifier: Self.columnIdentifier)
        column.title = "Application"
        tableView.addTableColumn(column)
        tableView.headerView = nil
        tableView.allowsMultipleSelection = true
        tableView.dataSource = self
        tableView.delegate = self

        addPopUp.target = self
        addPopUp.action = #selector(addChosen)
        addPopUp.menu?.delegate = self

        // The placeholder shown when nothing can be added must stay disabled;
        // left on, the pop-up would enable every item itself.
        addPopUp.autoenablesItems = false
        removeButton.target = self
        removeButton.action = #selector(removeClicked)
        removeButton.bezelStyle = .rounded
    }

    /// Arranges the explanation, the list and its buttons.
    private func layOut() {
        let scroll = NSScrollView()
        scroll.documentView = tableView
        scroll.hasVerticalScroller = true
        scroll.borderType = .bezelBorder
        scroll.translatesAutoresizingMaskIntoConstraints = false
        NSLayoutConstraint.activate([
            scroll.heightAnchor.constraint(equalToConstant: Self.listHeight),
            scroll.widthAnchor.constraint(equalToConstant: Self.listWidth),
        ])

        let buttons = NSStackView(views: [addPopUp, removeButton])
        buttons.spacing = SettingsLayout.labelSpacing

        SettingsLayout.fill(self, with: [
            SettingsLayout.header("Excluded Apps"),
            SettingsLayout.note("Dragging a window of one of these apps never shows zones."),
            scroll,
            buttons,
        ])
    }

    /// Fills the Add menu with the running apps not already excluded, or
    /// with a disabled line saying there are none.
    ///
    /// Items are added as menu items, not by title: a pop-up button keeps
    /// only one item per title, so two apps with the same name would show
    /// as one.
    private func rebuildAddMenu() {
        guard let menu = addPopUp.menu else {
            return
        }

        menu.removeAllItems()
        menu.addItem(withTitle: Self.addMenuTitle, action: nil, keyEquivalent: "")

        let candidates = addableApps()

        for app in candidates {
            let item = NSMenuItem(title: menuTitle(for: app, among: candidates), action: nil, keyEquivalent: "")
            item.representedObject = app.bundleIdentifier
            menu.addItem(item)
        }

        if candidates.isEmpty {
            let placeholder = NSMenuItem(title: Self.nothingToAddTitle, action: nil, keyEquivalent: "")
            placeholder.isEnabled = false
            menu.addItem(placeholder)
        }
    }

    /// The running apps not yet excluded, one per bundle identifier (an app
    /// can run more than once), sorted by name.
    ///
    /// - Returns: The apps the Add menu offers.
    private func addableApps() -> [ExcludableApp] {
        var seen = Set(excluded)

        return runningApps()
            .filter { seen.insert($0.bundleIdentifier).inserted }
            .sorted { $0.name.localizedCaseInsensitiveCompare($1.name) == .orderedAscending }
    }

    /// An app's line in the Add menu: its name, with its bundle identifier
    /// added when another app offered has the same name.
    ///
    /// - Parameters:
    ///   - app: The app.
    ///   - candidates: Every app the menu offers.
    /// - Returns: The title to show.
    private func menuTitle(for app: ExcludableApp, among candidates: [ExcludableApp]) -> String {
        let sharesItsName = candidates.contains { $0.name == app.name && $0.bundleIdentifier != app.bundleIdentifier }

        return sharesItsName ? "\(app.name) (\(app.bundleIdentifier))" : app.name
    }

    /// Enables Remove only while something is selected.
    private func updateRemoveButton() {
        removeButton.isEnabled = !tableView.selectedRowIndexes.isEmpty
    }

    // MARK: - System lookups

    /// The apps running now that have windows and a bundle identifier.
    ///
    /// - Returns: One entry per such app, Zones itself left out.
    static func regularRunningApps() -> [ExcludableApp] {
        let ownIdentifier = Bundle.main.bundleIdentifier

        return NSWorkspace.shared.runningApplications.compactMap { app in
            guard app.activationPolicy == .regular,
                  let bundleIdentifier = app.bundleIdentifier,
                  bundleIdentifier != ownIdentifier else {
                return nil
            }

            return ExcludableApp(bundleIdentifier: bundleIdentifier, name: app.localizedName ?? bundleIdentifier)
        }
    }

    /// The name of the installed app with a bundle identifier.
    ///
    /// - Parameter bundleIdentifier: The identifier stored in the list.
    /// - Returns: The app's display name, or the identifier itself when no
    ///   installed app has it (it may have been deleted since).
    static func installedAppName(for bundleIdentifier: String) -> String {
        guard let url = NSWorkspace.shared.urlForApplication(withBundleIdentifier: bundleIdentifier) else {
            return bundleIdentifier
        }

        return FileManager.default.displayName(atPath: url.path)
    }
}
