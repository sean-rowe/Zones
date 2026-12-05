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

    private func makeController() -> StatusItemController {
        let actions = StatusItemController.Actions(
            statusTitle: { [unowned self] in self.statusTitle },
            trialLine: { [unowned self] in self.trialLine },
            openEditor: { [unowned self] in self.opened.append("editor") },
            openCheckout: { [unowned self] in self.opened.append("checkout") },
            openSettings: { [unowned self] in self.opened.append("settings") },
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
        let controller = makeController()
        controller.rebuildMenu()

        let actionable = controller.menu.items.filter {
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
