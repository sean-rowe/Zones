import PinyridgeLicensing
import XCTest
@testable import ZonesCore

/// The menu is the only way into Zones, so its wiring is worth asserting. A menu
/// item with a nil target silently does nothing when clicked, which looks
/// identical to a broken feature.
final class ZonesControllerMenuTests: XCTestCase {

    /// Held for the duration of each test.
    ///
    /// `NSMenuItem.target` is a WEAK reference, so a menu outliving its
    /// controller has nil targets and every item silently does nothing. In the
    /// app `AppDelegate` holds the controller for the process lifetime; a test
    /// has to hold it deliberately or it is asserting against a dead object.
    private var retained: ZonesController?

    /// The addresses the controller asked to have opened, in order.
    private var openedURLs: [URL] = []

    /// Where Zones is bought.
    private static let checkoutAddress = "https://zones.pinyridgelabs.com/#pricing"

    override func tearDown() {
        retained = nil
        openedURLs = []
        super.tearDown()
    }

    private func controller(trusted: Bool) -> ZonesController {
        let center = NotificationCenter()
        let controller = ZonesController(
            permission: AccessibilityPermission(notificationCenter: center,
                                                trustProvider: { trusted }),
            settings: Settings(storage: InMemorySettingsStorage(),
                               notificationCenter: center),
            layouts: LayoutStore(storage: InMemorySettingsStorage()),
            displays: DisplayObserver(sourceCenter: center, notificationCenter: center)
        )
        retained = controller
        return controller
    }

    /// A controller whose licensing is scripted, with a record of every
    /// address it would have opened in a browser.
    ///
    /// - Parameter fixture: The scripted licensing to hand the controller.
    /// - Returns: The controller, held for the rest of the test.
    private func controller(licensedBy fixture: LicensingFixture) -> ZonesController {
        let center = NotificationCenter()

        let controller = ZonesController(
            permission: AccessibilityPermission(notificationCenter: center, trustProvider: { true }),
            settings: Settings(storage: InMemorySettingsStorage(), notificationCenter: center),
            layouts: LayoutStore(storage: InMemorySettingsStorage()),
            displays: DisplayObserver(sourceCenter: center, notificationCenter: center),
            licensing: fixture.licensing
        )

        controller.openURL = { [unowned self] in self.openedURLs.append($0) }
        retained = controller

        return controller
    }

    /// Makes scripted licensing and removes its defaults when the test ends.
    ///
    /// - Returns: The fixture.
    /// - Throws: When the defaults suite cannot be created.
    private func makeLicensing() throws -> LicensingFixture {
        let fixture = try LicensingFixture()
        addTeardownBlock { fixture.tearDown() }

        return fixture
    }

    func testTheMenuOffersTheEditorAndQuit() {
        let titles = controller(trusted: true).menuForTesting().items.map(\.title)
        XCTAssertTrue(titles.contains { $0.hasPrefix("Edit Layout") },
                      "no way to reach the editor; have \(titles)")
        XCTAssertTrue(titles.contains { $0.hasPrefix("Quit") })
    }

    func testTheEditorItemHasATargetAndAnAction() {
        let menu = controller(trusted: true).menuForTesting()
        guard let item = menu.items.first(where: { $0.title.hasPrefix("Edit Layout") }) else {
            return XCTFail("no editor menu item")
        }
        // Both are required: an item with an action but no target sends to the
        // responder chain and quietly does nothing here.
        XCTAssertNotNil(item.action)
        XCTAssertNotNil(item.target)
    }

    func testTheStatusLineReportsWhenAccessibilityIsMissing() {
        let untrusted = controller(trusted: false).menuForTesting()
        let first = untrusted.items.first?.title ?? ""
        XCTAssertTrue(first.lowercased().contains("accessibility"),
                      "an untrusted launch must say so in the menu; got \(first)")
    }

    func testTheStatusLineReportsWhenActive() {
        let trusted = controller(trusted: true).menuForTesting()
        XCTAssertEqual(trusted.items.first?.title, "Zones is active")
    }

    func testTheStatusLineIsNotClickable() {
        let menu = controller(trusted: true).menuForTesting()
        XCTAssertFalse(menu.items[0].isEnabled, "the status line is a label, not an action")
    }
}

extension ZonesControllerMenuTests {
    func testAPlainClickOnTheIconOpensTheEditor() {
        XCTAssertFalse(ZonesController.statusClickOpensMenu(type: .leftMouseUp, modifiers: []))
    }

    func testARightOrControlClickOnTheIconShowsTheMenu() {
        XCTAssertTrue(ZonesController.statusClickOpensMenu(type: .rightMouseUp, modifiers: []))
        XCTAssertTrue(ZonesController.statusClickOpensMenu(type: .leftMouseUp, modifiers: [.control]))
    }

    func testTheEditorItemShowsTheGlobalShortcut() {
        let menu = controller(trusted: true).menuForTesting()
        let item = menu.items.first { $0.title.hasPrefix("Edit Layout") }
        XCTAssertEqual(item?.keyEquivalent, "`")
        XCTAssertEqual(item?.keyEquivalentModifierMask, [.control, .option, .command])
    }
}

extension ZonesControllerMenuTests {
    private func clicks(type: NSEvent.EventType?, modifiers: NSEvent.ModifierFlags) -> (editor: Int, menu: Int) {
        let zones = controller(trusted: true)
        var editor = 0, menu = 0
        zones.openEditorOverride = { editor += 1 }
        zones.showMenuOverride = { menu += 1 }
        zones.handleStatusClick(type: type, modifiers: modifiers)
        return (editor, menu)
    }

    func testAPlainClickRoutesToTheEditor() {
        let result = clicks(type: .leftMouseUp, modifiers: [])
        XCTAssertEqual(result.editor, 1)
        XCTAssertEqual(result.menu, 0)
    }

    func testARightClickRoutesToTheMenu() {
        let result = clicks(type: .rightMouseUp, modifiers: [])
        XCTAssertEqual(result.editor, 0)
        XCTAssertEqual(result.menu, 1)
    }

    func testAControlClickRoutesToTheMenu() {
        let result = clicks(type: .leftMouseUp, modifiers: [.control])
        XCTAssertEqual(result.editor, 0)
        XCTAssertEqual(result.menu, 1)
    }
}

extension ZonesControllerMenuTests {
    /// The menu's trial line comes from the trial clock the controller was given.
    func testTheMenuCarriesTheTrialLineOfTheGivenLicensing() throws {
        let fixture = try makeLicensing()
        let titles = controller(licensedBy: fixture).menuForTesting().items.map(\.title)

        XCTAssertTrue(titles.contains("Trial: 14 days left"), "no trial line; have \(titles)")
    }

    /// A licensed install has nothing to say about a trial.
    func testALicensedInstallShowsNoTrialLine() throws {
        let fixture = try makeLicensing()
        fixture.activation = LicenseStore.Activation(key: "ZONE-ABCD-EF23-4567", instanceID: "inst_1")
        let titles = controller(licensedBy: fixture).menuForTesting().items.map(\.title)

        XCTAssertFalse(titles.contains { $0.hasPrefix("Trial") }, "a licensed menu must not mention a trial")
    }

    /// Choosing the trial line opens the page where Zones is bought.
    func testChoosingTheTrialLineOpensCheckout() throws {
        let fixture = try makeLicensing()
        let menu = controller(licensedBy: fixture).menuForTesting()
        let item = try XCTUnwrap(menu.items.first { $0.title.hasPrefix("Trial") })
        let action = try XCTUnwrap(item.action)

        XCTAssertTrue(NSApplication.shared.sendAction(action, to: item.target, from: item))
        XCTAssertEqual(openedURLs.map(\.absoluteString), [Self.checkoutAddress])
    }

    /// A click on a delivered trial reminder opens checkout; a click on any
    /// other notification does not.
    func testClickingATrialReminderOpensCheckout() throws {
        let fixture = try makeLicensing()
        let zones = controller(licensedBy: fixture)
        zones.prepareTrialReminders()
        let delegate = try XCTUnwrap(fixture.licensing.reminder.delegate)

        XCTAssertFalse(delegate.respond(toNotificationIdentifier: "com.example.other.trial-3"))
        XCTAssertEqual(openedURLs, [])

        XCTAssertTrue(delegate.respond(toNotificationIdentifier: "com.pinyridgelabs.Zones.trial-3"))
        XCTAssertEqual(openedURLs.map(\.absoluteString), [Self.checkoutAddress])
    }
}
