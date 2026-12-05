import XCTest
import AppKit
import Carbon.HIToolbox
@testable import ZonesCore

/// The menu bar icon's menu and click routing, without a real status item.
final class StatusItemControllerTests: XCTestCase {
    private var opened: [String] = []
    private var statusTitle = "Zones is active"
    private var trialLine: String?
    private var editorShortcut = ZoneShortcuts.defaults[.openEditor]
    private var workspaces: [WorkspaceProfile] = []
    private var restoredWorkspaces: [UUID] = []

    /// Two saved workspaces for the submenu to list.
    private static let coding = WorkspaceProfile(name: "Coding", displayLayouts: [], placements: [])
    private static let writing = WorkspaceProfile(name: "Writing", displayLayouts: [], placements: [])

    private func makeController() -> StatusItemController {
        let actions = StatusItemController.Actions(
            statusTitle: { [unowned self] in self.statusTitle },
            trialLine: { [unowned self] in self.trialLine },
            openEditor: { [unowned self] in self.opened.append("editor") },
            openCheckout: { [unowned self] in self.opened.append("checkout") },
            openSettings: { [unowned self] in self.opened.append("settings") },
            workspaces: { [unowned self] in self.workspaces },
            restoreWorkspace: { [unowned self] in self.restoredWorkspaces.append($0) },
            saveWorkspace: { [unowned self] in self.opened.append("save workspace") },
            checkForUpdates: { [unowned self] in self.opened.append("updates") },
            showAbout: { [unowned self] in self.opened.append("about") },
            editorShortcut: { [unowned self] in self.editorShortcut }
        )

        return StatusItemController(actions: actions)
    }

    /// Sends a menu item's action to its target, as a click would.
    private func choose(_ prefix: String, in controller: StatusItemController) throws {
        let item = try XCTUnwrap(controller.menu.items.first { $0.title.hasPrefix(prefix) })
        let action = try XCTUnwrap(item.action)
        XCTAssertTrue(NSApplication.shared.sendAction(action, to: item.target, from: item))
    }

    func testTheMenuLeadsWithAnUnclickableStatusLine() {
        let controller = makeController()
        controller.rebuildMenu()

        XCTAssertEqual(controller.menu.items.first?.title, "Zones is active")
        XCTAssertEqual(controller.menu.items.first?.isEnabled, false)
        XCTAssertEqual(controller.menu.items.first?.tag, StatusItemController.statusMenuItemTag)
    }

    func testTheTrialLineAppearsOnlyWhenThereIsOne() {
        let controller = makeController()
        controller.rebuildMenu()
        let withoutTrial = controller.menu.items.count

        trialLine = "Trial: 2 days left — Buy Zones…"
        controller.rebuildMenu()

        XCTAssertEqual(controller.menu.items.count, withoutTrial + 1)
        XCTAssertEqual(controller.menu.items[1].title, "Trial: 2 days left — Buy Zones…")
    }

    func testRebuildingDoesNotPileUpItems() {
        let controller = makeController()
        controller.rebuildMenu()
        let count = controller.menu.items.count
        controller.rebuildMenu()

        XCTAssertEqual(controller.menu.items.count, count)
    }

    func testRefreshingTheStatusLineChangesOnlyItsTitle() {
        let controller = makeController()
        controller.rebuildMenu()
        let count = controller.menu.items.count

        statusTitle = "Accessibility access needed"
        controller.refreshStatusLine()

        XCTAssertEqual(controller.menu.items.first?.title, "Accessibility access needed")
        XCTAssertEqual(controller.menu.items.count, count)
    }

    func testEachMenuItemReachesItsAction() throws {
        trialLine = "Trial expired — Buy Zones…"
        let controller = makeController()
        controller.rebuildMenu()

        try choose("Trial expired", in: controller)
        try choose("Edit Layout", in: controller)
        try choose("Settings", in: controller)
        try choose("Check for Updates", in: controller)
        try choose("About Zones", in: controller)

        XCTAssertEqual(opened, ["checkout", "editor", "settings", "updates", "about"])
    }

    func testEveryActionableMenuItemIsEnabledAndTargeted() {
        trialLine = "Trial expired — Buy Zones…"
        // With a workspace saved, the Workspaces submenu has no disabled
        // placeholder line, so every item below the status line acts.
        workspaces = [Self.coding]
        let controller = makeController()
        controller.rebuildMenu()

        let actionable = Self.leafItems(of: controller.menu).filter {
            !$0.isSeparatorItem && $0.tag != StatusItemController.statusMenuItemTag
        }

        for item in actionable {
            guard let action = item.action else {
                XCTFail("\(item.title) does nothing")
                continue
            }

            XCTAssertTrue(item.isEnabled, "\(item.title) is disabled")

            // A nil target goes up the responder chain, as Quit's does.
            XCTAssertNotNil(NSApplication.shared.target(forAction: action, to: item.target, from: item),
                            "nothing handles \(item.title)")
        }

        let settings = controller.menu.items.first { $0.title.hasPrefix("Settings") }
        XCTAssertEqual(settings?.keyEquivalent, ",")
    }

    func testEditLayoutShowsTheShortcutSetInSettings() throws {
        editorShortcut = KeyCombo(keyCode: UInt16(kVK_RightArrow),
                                  modifierFlags: NSEvent.ModifierFlags([.control, .option]).rawValue)
        let controller = makeController()
        controller.rebuildMenu()

        let edit = try XCTUnwrap(controller.menu.items.first { $0.title.hasPrefix("Edit Layout") })

        XCTAssertEqual(edit.keyEquivalent, editorShortcut.menuKeyEquivalent)
        XCTAssertEqual(edit.keyEquivalentModifierMask, [.control, .option])
    }

    func testEditLayoutShowsNoShortcutOnceItIsCleared() throws {
        editorShortcut = .empty
        let controller = makeController()
        controller.rebuildMenu()

        let edit = try XCTUnwrap(controller.menu.items.first { $0.title.hasPrefix("Edit Layout") })

        XCTAssertEqual(edit.keyEquivalent, "")
    }

    func testEditLayoutDisablesAutomaticKeyEquivalentMirroring() throws {
        editorShortcut = KeyCombo(keyCode: UInt16(kVK_RightArrow),
                                  modifierFlags: NSEvent.ModifierFlags([.control, .option]).rawValue)
        let controller = makeController()
        controller.rebuildMenu()

        let edit = try XCTUnwrap(controller.menu.items.first { $0.title.hasPrefix("Edit Layout") })

        XCTAssertFalse(edit.allowsAutomaticKeyEquivalentMirroring)
    }

    // MARK: - Workspaces (ZONES-218)

    func testTheWorkspacesSubmenuListsEachWorkspaceThenSave() throws {
        workspaces = [Self.coding, Self.writing]
        let controller = makeController()
        controller.rebuildMenu()

        let submenu = try XCTUnwrap(workspacesSubmenu(of: controller))

        XCTAssertEqual(submenu.items.map(\.title),
                       [Self.coding.name, Self.writing.name, "", StatusItemController.saveWorkspaceTitle])
    }

    func testWithNoWorkspacesTheSubmenuSaysSoAndOffersSave() throws {
        let controller = makeController()
        controller.rebuildMenu()

        let submenu = try XCTUnwrap(workspacesSubmenu(of: controller))

        XCTAssertEqual(submenu.items.first?.title, StatusItemController.noWorkspacesTitle)
        XCTAssertEqual(submenu.items.first?.isEnabled, false)
        XCTAssertEqual(submenu.items.last?.title, StatusItemController.saveWorkspaceTitle)
    }

    func testChoosingAWorkspaceRestoresIt() throws {
        workspaces = [Self.coding, Self.writing]
        let controller = makeController()
        controller.rebuildMenu()

        let item = try XCTUnwrap(workspacesSubmenu(of: controller)?.items.first { $0.title == Self.writing.name })

        XCTAssertTrue(NSApplication.shared.sendAction(try XCTUnwrap(item.action), to: item.target, from: item))
        XCTAssertEqual(restoredWorkspaces, [Self.writing.id])
    }

    func testChoosingSaveSavesTheWorkspace() throws {
        let controller = makeController()
        controller.rebuildMenu()

        let item = try XCTUnwrap(workspacesSubmenu(of: controller)?.items.last)

        XCTAssertTrue(NSApplication.shared.sendAction(try XCTUnwrap(item.action), to: item.target, from: item))
        XCTAssertEqual(opened, ["save workspace"])
    }

    /// The Workspaces item's submenu.
    ///
    /// - Parameter controller: The controller whose menu to search.
    /// - Returns: The submenu, or nil when the menu has no Workspaces item.
    private func workspacesSubmenu(of controller: StatusItemController) -> NSMenu? {
        controller.menu.items.first { $0.title == StatusItemController.workspacesTitle }?.submenu
    }

    /// Every item a click can reach: the menu's own, and its submenus' in
    /// place of the items that hold them.
    ///
    /// - Parameter menu: The menu.
    /// - Returns: The items.
    private static func leafItems(of menu: NSMenu) -> [NSMenuItem] {
        menu.items.flatMap { item in
            item.submenu.map(leafItems) ?? [item]
        }
    }

    func testAPlainClickOpensTheEditorAndASecondaryClickTheMenu() {
        let controller = makeController()
        var menus = 0
        controller.showMenuOverride = { menus += 1 }

        controller.handleClick(type: .leftMouseUp, modifiers: [])
        controller.handleClick(type: .rightMouseUp, modifiers: [])
        controller.handleClick(type: .leftMouseUp, modifiers: [.control])

        XCTAssertEqual(opened, ["editor"])
        XCTAssertEqual(menus, 2)
    }
}
