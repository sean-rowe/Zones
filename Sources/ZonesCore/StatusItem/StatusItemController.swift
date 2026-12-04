import AppKit

/// The ⊞ menu bar icon and its menu.
///
/// As on PineOS, clicking the icon opens the zone editor; the menu (status,
/// updates, About, Quit) is on a right-click or Control-click, the way the
/// FancyZones tray icon on Windows keeps its menu on the secondary click.
/// The menu is attached only for that one click — a status item with a
/// permanent `menu` never sends its button action at all.
public final class StatusItemController {
    /// What the icon's clicks and the menu's items do, and what the menu says.
    public struct Actions {
        /// The first, unclickable line: whether Zones is working.
        public var statusTitle: () -> String
        /// The trial line, or nil when there is nothing to say.
        public var trialLine: () -> String?
        public var openEditor: () -> Void
        public var openCheckout: () -> Void
        public var openSettings: () -> Void
        /// The saved workspaces, in the order the submenu lists them.
        public var workspaces: () -> [WorkspaceProfile]
        public var restoreWorkspace: (UUID) -> Void
        public var saveWorkspace: () -> Void
        public var checkForUpdates: () -> Void
        public var showAbout: () -> Void

        /// The editor's shortcut as the user has set it, shown beside its item.
        public var editorShortcut: () -> KeyCombo

        /// - Parameters:
        ///   - statusTitle: Gives the first, unclickable line of the menu.
        ///   - trialLine: Gives the trial line, or nil to leave it out.
        ///   - openEditor: Opens the zone editor.
        ///   - openCheckout: Opens the page where Zones is bought.
        ///   - openSettings: Opens the Settings window.
        ///   - workspaces: Gives the saved workspaces.
        ///   - restoreWorkspace: Restores the workspace with an identity.
        ///   - saveWorkspace: Saves the current workspace as a new profile.
        ///   - checkForUpdates: Asks the updater to look for a new version.
        ///   - showAbout: Shows the About window.
        ///   - editorShortcut: Gives the editor's current shortcut; the
        ///     default one when not given.
        public init(statusTitle: @escaping () -> String,
                    trialLine: @escaping () -> String?,
                    openEditor: @escaping () -> Void,
                    openCheckout: @escaping () -> Void,
                    openSettings: @escaping () -> Void,
                    workspaces: @escaping () -> [WorkspaceProfile],
                    restoreWorkspace: @escaping (UUID) -> Void,
                    saveWorkspace: @escaping () -> Void,
                    checkForUpdates: @escaping () -> Void,
                    showAbout: @escaping () -> Void,
                    editorShortcut: @escaping () -> KeyCombo = { ZoneShortcuts.defaults[.openEditor] }) {
            self.statusTitle = statusTitle
            self.trialLine = trialLine
            self.openEditor = openEditor
            self.openCheckout = openCheckout
            self.openSettings = openSettings
            self.workspaces = workspaces
            self.restoreWorkspace = restoreWorkspace
            self.saveWorkspace = saveWorkspace
            self.checkForUpdates = checkForUpdates
            self.showAbout = showAbout
            self.editorShortcut = editorShortcut
        }
    }

    /// The tag that picks out the status line among the menu's items.
    static let statusMenuItemTag = 1001

    private static let symbolName = "square.grid.2x2"
    private static let accessibilityDescription = "Zones"
    private static let toolTip = "Zones — click to edit zones, right-click for the menu"
    private static let autosaveName = "ZonesStatusItem"

    private static let settingsKeyEquivalent = ","
    private static let quitKeyEquivalent = "q"

    /// The Workspaces submenu's own items.
    static let workspacesTitle = "Workspaces"
    static let saveWorkspaceTitle = "Save Current Workspace as Profile…"
    static let noWorkspacesTitle = "No Saved Workspaces"

    /// How long after installing the icon its position is logged, in seconds.
    /// The menu bar has not finished laying itself out before then.
    private static let placementLogDelay: TimeInterval = 2

    public private(set) var menu = NSMenu()

    /// Test seams: stand in for the editor and the menu, which would otherwise
    /// open real windows.
    var openEditorOverride: (() -> Void)?
    var showMenuOverride: (() -> Void)?

    private let actions: Actions
    private var statusItem: NSStatusItem?

    /// - Parameter actions: What the clicks and menu items do.
    public init(actions: Actions) {
        self.actions = actions
    }

    /// Puts the icon in the menu bar.
    public func install() {
        let item = NSStatusBar.system.statusItem(withLength: NSStatusItem.squareLength)

        if let button = item.button {
            configure(button)
        }

        item.autosaveName = Self.autosaveName
        item.isVisible = true
        rebuildMenu()
        statusItem = item
        logPlacement()
    }

    /// Rebuilds the menu's items from the current state.
    public func rebuildMenu() {
        menu.removeAllItems()

        for item in makeMenuItems() {
            menu.addItem(item)
        }
    }

    /// Brings the status line up to date without rebuilding the menu.
    public func refreshStatusLine() {
        menu.item(withTag: Self.statusMenuItemTag)?.title = actions.statusTitle()
    }

    /// Which click on the icon shows the menu rather than the editor.
    ///
    /// - Parameters:
    ///   - type: The kind of mouse event that reached the icon.
    ///   - modifiers: The modifier keys held during it.
    /// - Returns: True for a right-click or a Control-click.
    static func clickOpensMenu(type: NSEvent.EventType?,
                               modifiers: NSEvent.ModifierFlags) -> Bool {
        type == .rightMouseUp || type == .rightMouseDown || modifiers.contains(.control)
    }

    /// Routes one click on the icon. Split from the `@objc` action so tests can
    /// drive it without a real mouse event.
    ///
    /// - Parameters:
    ///   - type: The kind of mouse event that reached the icon.
    ///   - modifiers: The modifier keys held during it.
    func handleClick(type: NSEvent.EventType?, modifiers: NSEvent.ModifierFlags) {
        if Self.clickOpensMenu(type: type, modifiers: modifiers) {
            (showMenuOverride ?? showMenu)()
        } else {
            (openEditorOverride ?? actions.openEditor)()
        }
    }

    // MARK: - Icon

    /// Gives the icon's button its image, tooltip and click handling.
    ///
    /// - Parameter button: The status item's button.
    private func configure(_ button: NSStatusBarButton) {
        let image = NSImage(systemSymbolName: Self.symbolName,
                            accessibilityDescription: Self.accessibilityDescription)
        image?.isTemplate = true
        button.image = image
        button.toolTip = Self.toolTip
        button.target = self
        button.action = #selector(iconClicked(_:))
        button.sendAction(on: [.leftMouseUp, .rightMouseUp])
    }

    /// Records where the icon landed — the first thing to check when the icon
    /// "isn't there". Occlusion is deliberately not logged: with several
    /// displays the window AppKit hands back can be the copy on a display
    /// whose menu bar is hidden, which reads as invisible while the icon is
    /// showing on the active display.
    private func logPlacement() {
        DispatchQueue.main.asyncAfter(deadline: .now() + Self.placementLogDelay) { [weak self] in
            guard let window = self?.statusItem?.button?.window else {
                ZonesLog.error("Zones", "status item has no window")

                return
            }

            ZonesLog.info("Zones", "status item at \(NSStringFromRect(window.frame))")
        }
    }

    /// The button's action: a click of either button on the icon.
    ///
    /// - Parameter sender: The status item's button.
    @objc private func iconClicked(_ sender: Any?) {
        let event = NSApplication.shared.currentEvent
        handleClick(type: event?.type, modifiers: event?.modifierFlags ?? [])
    }

    /// Drops the menu down from the icon for one click.
    private func showMenu() {
        guard let item = statusItem, let button = item.button else {
            return
        }

        rebuildMenu()
        item.menu = menu
        button.performClick(nil)
        item.menu = nil
    }

    // MARK: - Menu

    /// Builds the menu's items, top to bottom.
    ///
    /// - Returns: The items, not yet in any menu.
    private func makeMenuItems() -> [NSMenuItem] {
        let status = NSMenuItem(title: actions.statusTitle(), action: nil, keyEquivalent: "")
        status.isEnabled = false
        status.tag = Self.statusMenuItemTag

        var items = [status]

        if let trialLine = actions.trialLine() {
            items.append(actionItem(trialLine, #selector(openCheckout)))
        }

        // The editor item shows the global shortcut as the user has set it,
        // and none when it is cleared; a status menu has no key window, so
        // the equivalent is a label here and HotKeyManager does the work.
        let editorShortcut = actions.editorShortcut()
        let edit = actionItem("Edit Layout…", #selector(openEditor), key: editorShortcut.menuKeyEquivalent ?? "")
        edit.keyEquivalentModifierMask = editorShortcut.menuKeyEquivalentModifiers
        edit.allowsAutomaticKeyEquivalentMirroring = false

        let quit = NSMenuItem(title: "Quit Zones", action: #selector(NSApplication.terminate(_:)),
                              keyEquivalent: Self.quitKeyEquivalent)

        items += [
            .separator(),
            edit,
            workspacesItem(),
            actionItem("Settings…", #selector(openSettings), key: Self.settingsKeyEquivalent),
            .separator(),
            actionItem("Check for Updates…", #selector(checkForUpdates)),
            actionItem("About Zones", #selector(showAbout)),
            .separator(),
            quit,
        ]

        return items
    }

    /// The Workspaces item and its submenu: each saved workspace, then the
    /// item that saves a new one.
    ///
    /// - Returns: The item, with its submenu attached.
    private func workspacesItem() -> NSMenuItem {
        let submenu = NSMenu(title: Self.workspacesTitle)
        let workspaces = actions.workspaces()

        for workspace in workspaces {
            let item = actionItem(workspace.name, #selector(restoreWorkspace(_:)))
            item.representedObject = workspace.id
            submenu.addItem(item)
        }

        if workspaces.isEmpty {
            let none = NSMenuItem(title: Self.noWorkspacesTitle, action: nil, keyEquivalent: "")
            none.isEnabled = false
            submenu.addItem(none)
        }

        submenu.addItem(.separator())
        submenu.addItem(actionItem(Self.saveWorkspaceTitle, #selector(saveWorkspace)))

        let item = NSMenuItem(title: Self.workspacesTitle, action: nil, keyEquivalent: "")
        item.submenu = submenu

        return item
    }

    /// A menu item that calls back into this controller.
    ///
    /// - Parameters:
    ///   - title: What the item says.
    ///   - action: The method the item calls.
    ///   - key: The key equivalent shown beside it, if any.
    /// - Returns: The item, targeted at this controller. Both target and
    ///   action are needed: an item with an action but no target sends to the
    ///   responder chain and quietly does nothing here.
    private func actionItem(_ title: String, _ action: Selector, key: String = "") -> NSMenuItem {
        let item = NSMenuItem(title: title, action: action, keyEquivalent: key)
        item.target = self

        return item
    }

    /// Menu action: restores the workspace the chosen item names.
    ///
    /// - Parameter sender: The chosen item, carrying the workspace's identity.
    @objc private func restoreWorkspace(_ sender: NSMenuItem) {
        if let id = sender.representedObject as? UUID {
            actions.restoreWorkspace(id)
        }
    }

    /// Menu action: saves the current workspace as a new profile.
    @objc private func saveWorkspace() {
        actions.saveWorkspace()
    }

    /// Menu action: opens the zone editor.
    @objc private func openEditor() {
        actions.openEditor()
    }

    /// Menu action: opens the page where Zones is bought.
    @objc private func openCheckout() {
        actions.openCheckout()
    }

    /// Menu action: opens the Settings window.
    @objc private func openSettings() {
        actions.openSettings()
    }

    /// Menu action: looks for a new version.
    @objc private func checkForUpdates() {
        actions.checkForUpdates()
    }

    /// Menu action: shows the About window.
    @objc private func showAbout() {
        actions.showAbout()
    }
}
