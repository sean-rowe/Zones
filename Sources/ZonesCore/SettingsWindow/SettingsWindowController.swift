import AppKit

/// The Settings window: one tab per pane.
///
/// Built on first use and kept, so it reopens where the user left it. Every
/// pane re-reads the settings each time the window is shown, because they may
/// have changed while it was closed.
final class SettingsWindowController: NSWindowController, NSTabViewDelegate {
    /// The window's size when first opened: wide enough for the widest tab
    /// (Workspaces, with room for a scroller), so switching tabs never
    /// resizes it.
    private static let contentSize = NSSize(width: 640, height: 440)

    /// The window's title.
    private static let windowTitle = "Zones Settings"

    /// Name the window's position is remembered under.
    private static let frameAutosaveName = "ZonesSettingsWindow"

    private let tabView = NSTabView()

    /// The panes, in tab order.
    let panes: [SettingsPane]

    /// A window holding the given panes.
    ///
    /// - Parameter panes: The tabs, in order.
    init(panes: [SettingsPane]) {
        self.panes = panes

        let window = NSWindow(contentRect: NSRect(origin: .zero, size: Self.contentSize),
                              styleMask: [.titled, .closable, .miniaturizable],
                              backing: .buffered, defer: false)
        window.title = Self.windowTitle
        window.isReleasedWhenClosed = false
        window.center()
        window.setFrameAutosaveName(Self.frameAutosaveName)

        super.init(window: window)

        for pane in panes {
            let item = NSTabViewItem()
            item.label = pane.title
            item.view = pane
            tabView.addTabViewItem(item)
        }

        tabView.delegate = self
        window.contentView = tabView
    }

    /// The standard set of panes.
    ///
    /// - Parameters:
    ///   - settings: The settings the panes read and write.
    ///   - workspaces: The saved workspaces the Workspaces tab manages.
    ///   - license: The License tab's model; nil leaves the tab out.
    convenience init(settings: Settings, workspaces: WorkspaceProfileStore, license: LicensePaneModel? = nil) {
        self.init(panes: [
            GeneralSettingsPane(settings: settings),
            ShortcutsSettingsPane(settings: settings,
                                  releaseFromWorkspaces: { workspaces.releaseShortcut($0) }),
            WorkspacesSettingsPane(store: workspaces,
                                   releaseFromActions: { combo in settings.update { $0.shortcuts.release(combo) } }),
            ExcludedAppsSettingsPane(settings: settings),
        ] + LicenseSettingsPane.panes(for: license))
    }

    /// Not supported: the window is built in code.
    ///
    /// - Parameter coder: Unused.
    required init?(coder: NSCoder) {
        nil
    }

    /// Refreshes every pane and brings the window to the front.
    ///
    /// Zones is a menu bar app with no Dock icon, so it activates itself
    /// first; otherwise the window would open behind the frontmost app.
    func present() {
        panes.forEach { $0.reloadFromSettings() }
        NSApplication.shared.activate(ignoringOtherApps: true)
        window?.makeKeyAndOrderFront(nil)
    }

    /// Refreshes a pane as its tab comes forward: another tab may have
    /// changed what it shows, as when a workspace takes an action's shortcut.
    ///
    /// - Parameters:
    ///   - tabView: The window's tabs.
    ///   - tabViewItem: The tab now showing.
    func tabView(_ tabView: NSTabView, didSelect tabViewItem: NSTabViewItem?) {
        (tabViewItem?.view as? SettingsPane)?.reloadFromSettings()
    }
}
