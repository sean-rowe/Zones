import AppKit
import PinyridgeLicensing

/// Wires the subsystems together.
///
/// Mirrors Tack's TackController: one place that knows what exists and in what
/// order it starts. The menu bar icon belongs to `StatusItemController` and a
/// drag's journey to a snapped window to `DragSnapCoordinator`; this class
/// starts them, and handles permission, displays, the editor and the trial
/// reminders.
public final class ZonesController {
    private let permission: AccessibilityPermission
    private let settings: Settings
    private let layouts: LayoutStore
    private let displays: DisplayObserver
    private let dragMonitor: DragMonitor
    private let overlayManager: ZoneOverlayManager
    private let hotKeyManager: HotKeyManager
    private let assignmentStore: ZoneAssignmentStore
    private let windowRestorer: WindowRestorer
    private let workspaces: WorkspaceProfileStore
    private let workspaceActivator: WorkspaceActivator
    private let licensing: ZonesLicensing
    public let updater: UpdaterService
    public let aboutWindowController: AboutWindowController
    let trialExpiredNotice = TrialExpiredNotice()

    private var permissionWindow: PermissionWindowController?
    private var onboarding: OnboardingWindowController?
    private var editor: ZoneEditor?

    /// The Settings window, built the first time it is asked for.
    private lazy var settingsWindowController = SettingsWindowController(settings: settings, workspaces: workspaces,
                                                                         license: licenseCoordinator.paneModel)

    /// The License pane's model, the activation link and the launch check.
    lazy var licenseCoordinator = LicenseCoordinator(
        licensing: licensing,
        openURL: { [weak self] in self?.openURL($0) },
        licenseDidChange: { [weak self] in self?.rebuildMenu() }
    )

    private lazy var statusItemController = StatusItemController(actions: makeStatusItemActions())
    private let dragSnapCoordinator: DragSnapCoordinator

    /// Seam: tests record the address instead of opening a browser.
    var openURL: (URL) -> Void = { url in
        NSWorkspace.shared.open(url)
    }

    /// The status item's menu.
    public var statusMenu: NSMenu { statusItemController.menu }

    /// Test seam: stands in for the editor, which would otherwise open a real window.
    var openEditorOverride: (() -> Void)? {
        get { statusItemController.openEditorOverride }
        set { statusItemController.openEditorOverride = newValue }
    }

    /// Test seam: stands in for the menu, which would otherwise drop down for real.
    var showMenuOverride: (() -> Void)? {
        get { statusItemController.showMenuOverride }
        set { statusItemController.showMenuOverride = newValue }
    }

    /// - Parameters:
    ///   - permission: Reports and watches Accessibility trust.
    ///   - settings: The user's settings.
    ///   - layouts: The saved layouts and which display uses which.
    ///   - displays: Reports when the display arrangement has settled.
    ///   - dragMonitor: Reports window drags.
    ///   - overlayManager: Draws the zones.
    ///   - snapper: Moves a window into a zone.
    ///   - hotKeyManager: Handles the global shortcuts.
    ///   - assignmentStore: Remembers which zone a window is in.
    ///   - workspaces: The saved workspace profiles.
    ///   - workspaceActivator: Saves and restores workspaces; built from the
    ///     stores above when nil.
    ///   - windowRestorer: Puts remembered windows back; made from the other parts when nil.
    ///   - licensing: The license store, the trial clock that says whether
    ///     snapping is allowed, and the trial reminder.
    ///   - updater: Looks for new versions.
    ///   - aboutWindowController: Shows the About window.
    public init(permission: AccessibilityPermission = .shared,
                settings: Settings = .shared,
                layouts: LayoutStore = .shared,
                displays: DisplayObserver = .shared,
                dragMonitor: DragMonitor = DragMonitor(),
                overlayManager: ZoneOverlayManager = ZoneOverlayManager(),
                snapper: WindowSnapper = WindowSnapper(),
                hotKeyManager: HotKeyManager = HotKeyManager(),
                assignmentStore: ZoneAssignmentStore = .shared,
                workspaces: WorkspaceProfileStore = .shared,
                workspaceActivator: WorkspaceActivator? = nil,
                windowRestorer: WindowRestorer? = nil,
                licensing: ZonesLicensing = ZonesLicensing(),
                updater: UpdaterService = .shared,
                aboutWindowController: AboutWindowController = AboutWindowController()) {
        self.permission = permission
        self.settings = settings
        self.layouts = layouts
        self.displays = displays
        self.dragMonitor = dragMonitor
        self.overlayManager = overlayManager
        self.hotKeyManager = hotKeyManager
        self.assignmentStore = assignmentStore
        self.licensing = licensing
        self.updater = updater
        self.aboutWindowController = aboutWindowController

        self.workspaces = workspaces

        self.workspaceActivator = workspaceActivator ?? WorkspaceActivator(
            layouts: layouts,
            settings: settings,
            assignmentStore: assignmentStore,
            snapper: snapper
        )

        self.windowRestorer = windowRestorer ?? WindowRestorer(
            assignmentStore: assignmentStore,
            settings: settings,
            layouts: layouts,
            snapper: snapper,
            notificationCenter: displays.notificationCenter
        )

        // A workspace that opens an app places its window itself; the
        // restorer's snap-on-launch must not move it back to an older zone.
        self.workspaceActivator.willPlaceLaunchedApp = { [windowRestorer = self.windowRestorer] bundleIdentifier in
            windowRestorer.leaveNextLaunchAlone(of: bundleIdentifier)
        }

        let dragParts = DragSnapCoordinator.Dependencies(
            dragMonitor: dragMonitor,
            overlayManager: overlayManager,
            snapper: snapper,
            assignmentStore: assignmentStore,
            layouts: layouts,
            trialManager: licensing.trialManager,
            trialExpiredNotice: trialExpiredNotice
        )

        self.dragSnapCoordinator = DragSnapCoordinator(dependencies: dragParts) {
            Self.assignedLayouts(in: layouts)
        }

        readSettingsFromOneStore()

        hotKeyManager.workspaceShortcutHandler = { [weak self] event in
            self?.restoreWorkspace(forShortcut: event) ?? false
        }

        let windowProvider = WindowListProvider()
        hotKeyManager.assignmentStore = assignmentStore

        hotKeyManager.windowInfoProvider = { element in
            HotKeyManager.resolveWindowInfo(for: element, using: windowProvider)
        }
    }

    /// Points every part that reads the settings at this controller's store,
    /// so what the Settings window saves is what dragging, the overlay and
    /// the shortcuts use. Each part reads on use, so a change takes effect
    /// without relaunching.
    private func readSettingsFromOneStore() {
        dragMonitor.settingsProvider = { [settings] in
            settings.current
        }

        overlayManager.settingsProvider = { [settings] in
            settings.current
        }

        hotKeyManager.shortcutsProvider = { [settings] in
            settings.current.shortcuts
        }

        hotKeyManager.spacingProvider = { [settings] in
            ZoneSpacing(settings: settings.current)
        }
    }

    /// A controller with its own drag, overlay, snapping and shortcut parts.
    ///
    /// - Parameters:
    ///   - permission: Reports and watches Accessibility trust.
    ///   - settings: The user's settings.
    ///   - layouts: The saved layouts and which display uses which.
    ///   - displays: Reports when the display arrangement has settled.
    public convenience init(permission: AccessibilityPermission = .shared,
                            settings: Settings = .shared,
                            layouts: LayoutStore = .shared,
                            displays: DisplayObserver = .shared) {
        self.init(permission: permission,
                  settings: settings,
                  layouts: layouts,
                  displays: displays,
                  dragMonitor: DragMonitor(),
                  overlayManager: ZoneOverlayManager(),
                  snapper: WindowSnapper(),
                  hotKeyManager: HotKeyManager(),
                  assignmentStore: .shared)
    }

    /// Finishes the work a quit must not cut off: the zone memory that is
    /// still being written in the background.
    public func finishPendingWrites() {
        assignmentStore.waitForPendingWrites()
    }

    /// Puts the icon in the menu bar, starts watching permission, displays and
    /// the trial, and shows onboarding on a first launch.
    public func start() {
        // Status item first and unconditionally.
        statusItemController.install()
        observeEnvironment()
        prepareTrialReminders()
        checkTrialReminders()
        licenseCoordinator.revalidateRemembered()

        let onboarding = OnboardingWindowController()
        self.onboarding = onboarding

        onboarding.presentIfNeeded { [weak self] in
            self?.resolvePermission()
        }
    }

    /// Subscribes to the changes this controller reacts to.
    private func observeEnvironment() {
        permission.notificationCenter.addObserver(
            self,
            selector: #selector(accessibilityTrustDidChange),
            name: .accessibilityTrustDidChange,
            object: nil
        )

        permission.startMonitoring()

        displays.notificationCenter.addObserver(
            self,
            selector: #selector(displayConfigurationDidSettle),
            name: .displayConfigurationDidSettle,
            object: nil
        )

        // Trial reminders: at launch, when the day rolls over, and on wake —
        // a Mac that sleeps through midnight never sees the day change.
        NotificationCenter.default.addObserver(
            self, selector: #selector(checkTrialReminders),
            name: .NSCalendarDayChanged, object: nil)

        NSWorkspace.shared.notificationCenter.addObserver(
            self, selector: #selector(checkTrialReminders),
            name: NSWorkspace.didWakeNotification, object: nil)
    }

    /// Makes a click on a trial reminder open the page where Zones is bought.
    ///
    /// Before this a reminder said the trial was ending and a click on it did
    /// nothing at all.
    func prepareTrialReminders() {
        licensing.reminder.setupDelegate { [weak self] in
            self?.openCheckout()
        }
    }

    /// Tell a trial user where the clock stands, once per milestone.
    @objc private func checkTrialReminders() {
        DispatchQueue.main.async { [weak self] in
            self?.licensing.deliverDueReminder()
        }
    }

    /// Starts window management, or asks for Accessibility access, once
    /// onboarding is out of the way.
    private func resolvePermission() {
        DispatchQueue.main.async { [weak self] in self?.onboarding = nil }

        if permission.isTrusted {
            activateWindowManagement()
        } else {
            ZonesLog.info("Zones", "not trusted at launch; showing permission window")
            showPermissionWindow()
        }
    }

    // MARK: - Status item

    /// The status item menu, built exactly as `start()` builds it.
    ///
    /// - Returns: The menu, freshly rebuilt.
    func menuForTesting() -> NSMenu {
        rebuildMenu()

        return statusMenu
    }

    /// Which click on the icon shows the menu rather than the editor.
    ///
    /// - Parameters:
    ///   - type: The kind of mouse event that reached the icon.
    ///   - modifiers: The modifier keys held during it.
    /// - Returns: True for a right-click or a Control-click.
    static func statusClickOpensMenu(type: NSEvent.EventType?,
                                     modifiers: NSEvent.ModifierFlags) -> Bool {
        StatusItemController.clickOpensMenu(type: type, modifiers: modifiers)
    }

    /// Routes one click on the icon.
    ///
    /// - Parameters:
    ///   - type: The kind of mouse event that reached the icon.
    ///   - modifiers: The modifier keys held during it.
    func handleStatusClick(type: NSEvent.EventType?, modifiers: NSEvent.ModifierFlags) {
        statusItemController.handleClick(type: type, modifiers: modifiers)
    }

    /// Rebuilds the status item's menu from the current state.
    public func rebuildMenu() {
        statusItemController.rebuildMenu()
    }

    /// Asks the updater to look for a new version.
    @objc public func checkForUpdates() {
        updater.checkForUpdates()
    }

    /// Shows the About window.
    @objc public func showAbout() {
        aboutWindowController.show()
    }

    /// What the status item's clicks and menu items do.
    ///
    /// - Returns: The actions, each holding this controller weakly.
    private func makeStatusItemActions() -> StatusItemController.Actions {
        StatusItemController.Actions(
            statusTitle: { [weak self] in self?.statusTitle ?? "" },
            trialLine: { [weak self] in self?.licensing.trialManager.menuLine },
            openEditor: { [weak self] in self?.openEditor() },
            openCheckout: { [weak self] in self?.openCheckout() },
            openSettings: { [weak self] in self?.openSettings() },
            workspaces: { [weak self] in self?.workspaces.profiles ?? [] },
            restoreWorkspace: { [weak self] in self?.restoreWorkspace(id: $0) },
            saveWorkspace: { [weak self] in self?.saveCurrentWorkspace() },
            checkForUpdates: { [weak self] in self?.checkForUpdates() },
            showAbout: { [weak self] in self?.showAbout() },
            editorShortcut: { [settings] in settings.current.shortcuts[.openEditor] }
        )
    }

    // MARK: - Workspaces

    /// Asks what to call a new workspace. Replaced in tests, which cannot
    /// answer an alert.
    var askForWorkspaceName: (_ suggested: String) -> String? = ZonesController.promptForWorkspaceName(suggested:)

    /// Saves the current workspace as a new profile, under a name the user
    /// gives.
    func saveCurrentWorkspace() {
        let suggested = "Workspace \(workspaces.profiles.count + 1)"

        guard let name = askForWorkspaceName(suggested) else {
            return
        }

        let trimmed = name.trimmingCharacters(in: .whitespacesAndNewlines)
        workspaces.save(workspaceActivator.captureCurrentWorkspace(named: trimmed.isEmpty ? suggested : trimmed))
    }

    /// Restores a saved workspace and flashes the zones it put back, if the
    /// user wants that.
    ///
    /// - Parameter id: The workspace's identity.
    /// - Returns: What restoring did, or nil when no such workspace is saved.
    @discardableResult
    func restoreWorkspace(id: UUID) -> WorkspaceActivation? {
        guard let profile = workspaces.profile(id: id) else {
            return nil
        }

        let activation = workspaceActivator.activate(profile)
        flashZonesIfEnabled()

        return activation
    }

    /// Restores the workspace a key press is the shortcut of.
    ///
    /// - Parameter event: A key-down event.
    /// - Returns: true when the press was a workspace's shortcut.
    private func restoreWorkspace(forShortcut event: NSEvent) -> Bool {
        guard let profile = workspaces.profile(forShortcut: event) else {
            return false
        }

        restoreWorkspace(id: profile.id)

        return true
    }

    /// Asks, in an alert, what to call a new workspace.
    ///
    /// - Parameter suggested: The name the field starts with.
    /// - Returns: The name typed, or nil when the user cancelled.
    private static func promptForWorkspaceName(suggested: String) -> String? {
        let field = NSTextField(string: suggested)
        field.frame = NSRect(origin: .zero, size: WorkspacePrompt.fieldSize)

        let alert = NSAlert()
        alert.messageText = "Save Current Workspace"
        alert.informativeText = "Saves each display's layout and the windows in its zones, so you can put them back in one step."
        alert.accessoryView = field
        alert.addButton(withTitle: WorkspacePrompt.save)
        alert.addButton(withTitle: WorkspacePrompt.cancel)
        alert.window.initialFirstResponder = field
        NSApplication.shared.activate(ignoringOtherApps: true)

        return alert.runModal() == WorkspacePrompt.saveResponse ? field.stringValue : nil
    }

    /// The workspace name prompt's field and buttons. Save is first, so
    /// Return saves.
    private enum WorkspacePrompt {
        static let fieldSize = NSSize(width: 260, height: 24)
        static let save = "Save"
        static let cancel = "Cancel"
        static let saveResponse = NSApplication.ModalResponse.alertFirstButtonReturn
    }

    /// Opens the Settings window, showing the current values.
    private func openSettings() {
        settingsWindowController.present()
    }

    /// Opens the page where Zones is bought.
    private func openCheckout() {
        openURL(licensing.product.store.checkoutURL)
    }

    /// The menu's first line: whether Zones is working.
    private var statusTitle: String {
        permission.isTrusted ? "Zones is active" : "Accessibility access needed"
    }

    // MARK: - Permission

    /// Shows the window that asks for Accessibility access.
    private func showPermissionWindow() {
        let controller = PermissionWindowController(permission: permission)
        permissionWindow = controller
        controller.present()
    }

    /// Starts or suspends window management when Accessibility trust changes.
    @objc private func accessibilityTrustDidChange() {
        statusItemController.refreshStatusLine()

        guard permission.isTrusted else {
            suspendWindowManagement()

            return
        }

        permissionWindow?.window?.close()
        permissionWindow = nil
        activateWindowManagement()
    }

    /// Stops everything that needs Accessibility access.
    private func suspendWindowManagement() {
        ZonesLog.info("Zones", "accessibility revoked; window management suspended")
        dragMonitor.stop()
        overlayManager.hide()
        hotKeyManager.stop()
        windowRestorer.stop()
    }

    /// Starts everything that needs Accessibility access.
    private func activateWindowManagement() {
        statusItemController.refreshStatusLine()

        if layouts.installBuiltInsIfEmpty() {
            ZonesLog.info("Zones", "installed \(layouts.layouts.count) built-in layouts")
        }

        assignDefaultLayoutsToUnassignedDisplays()
        displays.start()
        dragSnapCoordinator.attach()
        dragMonitor.start()
        startHotKeys()
        windowRestorer.start()
        ZonesLog.info("Zones", "accessibility granted; window management active")

        if !licensing.trialManager.canSnap {
            // Otherwise the only symptom is drags that do nothing.
            ZonesLog.info("Zones", "trial expired and no license; drag snapping is off")
        }
    }

    /// Points the global shortcuts at the layouts and the editor, and starts them.
    private func startHotKeys() {
        hotKeyManager.layoutProvider = { [weak self] identity in
            self?.layouts.assignedLayout(for: identity)
        }

        hotKeyManager.onOpenEditor = { [weak self] in
            self?.openEditor()
        }

        hotKeyManager.start()
    }

    // MARK: - Layouts and displays

    /// The layout in use on each attached display.
    ///
    /// - Parameter layouts: The store that knows which display uses which layout.
    /// - Returns: The layouts, keyed by display; a display with none is left out.
    static func assignedLayouts(in layouts: LayoutStore) -> [DisplayIdentity: ZoneLayout] {
        var assigned: [DisplayIdentity: ZoneLayout] = [:]

        for (identity, _) in DisplayObserver.currentDisplays() {
            assigned[identity] = layouts.assignedLayout(for: identity)
        }

        return assigned
    }

    /// Give every display a layout, so a newly attached monitor is usable
    /// immediately rather than having no zones until the user opens the editor.
    private func assignDefaultLayoutsToUnassignedDisplays() {
        guard let fallback = layouts.layouts.first else {
            return
        }

        for (identity, _) in DisplayObserver.currentDisplays()
        where layouts.assignedLayout(for: identity) == nil {
            layouts.assign(layoutID: fallback.id, to: identity)
            ZonesLog.info("Zones", "assigned default layout to display \(identity.key)")
        }
    }

    /// Briefly shows the zones on every display, if the user wants that.
    private func flashZonesIfEnabled() {
        guard settings.current.flashZonesOnLayoutSwitch else {
            return
        }

        overlayManager.flashZones(layouts: Self.assignedLayouts(in: layouts))
    }

    /// Opens the zone editor on the display under the pointer.
    private func openEditor() {
        if editor == nil {
            let editor = ZoneEditor(store: layouts, settings: settings)

            editor.onApply = { [weak self] _, _ in
                self?.flashZonesIfEnabled()
            }

            self.editor = editor
        }

        editor?.present()
    }

    /// Gives a new display a layout and shows the zones once the display
    /// arrangement has stopped changing.
    @objc private func displayConfigurationDidSettle() {
        assignDefaultLayoutsToUnassignedDisplays()
        flashZonesIfEnabled()
    }
}
