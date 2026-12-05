import AppKit
import PinyridgeLicensing
import XCTest
@testable import ZonesCore

/// ZONES-299: a `zones://activate?key=…` link activates the key it carries,
/// a remembered license is checked at launch, and the status menu follows.
final class LicenseCoordinatorTests: XCTestCase {
    private var harness: LicensePaneHarness!
    /// What each link's alert would have said, in order.
    private var announced: [LicenseCoordinator.Announcement] = []

    /// Held for the duration of each test: menu items hold their target weakly.
    private var retained: ZonesController?

    override func setUpWithError() throws {
        try super.setUpWithError()
        harness = try LicensePaneHarness()
        announced = []
    }

    override func tearDown() {
        retained = nil
        harness.tearDown()
        harness = nil
        super.tearDown()
    }

    /// A coordinator over the scripted licensing that records what it would
    /// have said in an alert.
    ///
    /// - Returns: The coordinator.
    private func makeCoordinator() -> LicenseCoordinator {
        let coordinator = harness.makeCoordinator()
        coordinator.announce = { [unowned self] in
            self.announced.append(LicenseCoordinator.announcement(for: $0))
        }

        return coordinator
    }

    /// The text of the first request's body.
    ///
    /// - Returns: The body, as text.
    /// - Throws: When nothing was sent.
    private func firstRequestBody() throws -> String {
        let body = try XCTUnwrap(harness.fixture.requests.first?.httpBody)

        return try XCTUnwrap(String(data: body, encoding: .utf8))
    }

    // MARK: - Links

    func testAnActivateLinkLicensesTheAppAndSaysSo() throws {
        harness.fixture.serverAnswer = LicenseScript.accepted
        let coordinator = makeCoordinator()

        let handled = coordinator.handleLink(try LicenseScript.link(LicenseScript.activateLink))

        XCTAssertTrue(handled)
        XCTAssertEqual(harness.fixture.requests.count, 1)
        XCTAssertTrue(try firstRequestBody().contains(LicenseScript.validKey), "the link's key is the one sent")
        XCTAssertEqual(harness.fixture.activation, LicenseScript.activation)
        XCTAssertEqual(announced.map(\.title), ["Zones is licensed — thank you!"])
        XCTAssertEqual(harness.licenseChangeCount, 1)
        XCTAssertEqual(coordinator.paneModel.statusText, "Licensed — thank you!")
    }

    func testALinkWithALowerCaseKeyStillActivates() throws {
        harness.fixture.serverAnswer = LicenseScript.accepted
        let coordinator = makeCoordinator()

        coordinator.handleLink(try LicenseScript.link("ZONES://activate?key=zone-abcd-ef23-4567"))

        XCTAssertEqual(harness.fixture.activation, LicenseScript.activation)
    }

    func testARefusedLinkSaysWhyAndChangesNothing() throws {
        harness.fixture.serverAnswer = LicenseScript.refused
        let coordinator = makeCoordinator()

        coordinator.handleLink(try LicenseScript.link(LicenseScript.activateLink))

        XCTAssertEqual(announced, [.init(title: "That key was refused", detail: LicenseScript.refusalReason)])
        XCTAssertNil(harness.fixture.activation)
        XCTAssertEqual(harness.licenseChangeCount, 0)
        XCTAssertEqual(coordinator.paneModel.statusText, "Trial: 14 days left")
    }

    func testALinkThatCannotReachTheStoreSaysSo() throws {
        harness.fixture.serverAnswer = nil
        let coordinator = makeCoordinator()

        coordinator.handleLink(try LicenseScript.link(LicenseScript.activateLink))

        XCTAssertEqual(announced.map(\.title), ["Could not reach the store"])
        XCTAssertNil(harness.fixture.activation)
    }

    func testAnyOtherLinkIsIgnored() throws {
        harness.fixture.serverAnswer = LicenseScript.accepted
        let coordinator = makeCoordinator()

        for text in LicenseScript.unusableLinks {
            XCTAssertFalse(coordinator.handleLink(try LicenseScript.link(text)), "\(text) must be ignored")
        }

        XCTAssertTrue(harness.fixture.requests.isEmpty)
        XCTAssertTrue(announced.isEmpty)
        XCTAssertNil(harness.fixture.activation)
    }

    func testTheAlertSaysWhatHappened() {
        XCTAssertEqual(
            LicenseCoordinator.announcement(for: .success(())),
            .init(title: "Zones is licensed — thank you!",
                  detail: "This Mac is activated. The same key covers up to 3 Macs."))

        XCTAssertEqual(
            LicenseCoordinator.announcement(for: .failure(.refused(reason: LicenseScript.refusalReason))),
            .init(title: "That key was refused", detail: LicenseScript.refusalReason))

        XCTAssertEqual(
            LicenseCoordinator.announcement(for: .failure(.unreachable)),
            .init(title: "Could not reach the store",
                  detail: "Check your connection and try again from Settings → License."))
    }

    // MARK: - Revalidation

    func testAnUnlicensedInstallAsksTheStoreNothingAtLaunch() {
        makeCoordinator().revalidateRemembered()

        XCTAssertTrue(harness.fixture.requests.isEmpty)
        XCTAssertEqual(harness.licenseChangeCount, 0)
    }

    func testARememberedLicenseSurvivesAStoreThatCannotBeReached() {
        harness.fixture.activation = LicenseScript.activation
        harness.fixture.serverAnswer = nil

        makeCoordinator().revalidateRemembered()

        XCTAssertEqual(harness.fixture.requests.count, 1)
        XCTAssertEqual(harness.fixture.activation, LicenseScript.activation)
        XCTAssertEqual(harness.licenseChangeCount, 0)
    }

    func testARememberedLicenseTheStoreStillHonoursStays() {
        harness.fixture.activation = LicenseScript.activation
        harness.fixture.serverAnswer = LicenseScript.stillValid

        makeCoordinator().revalidateRemembered()

        XCTAssertEqual(harness.fixture.requests.first?.url?.lastPathComponent, "validate")
        XCTAssertEqual(harness.fixture.activation, LicenseScript.activation)
        XCTAssertEqual(harness.licenseChangeCount, 0)
    }

    func testALicenseTheStoreWithdrewIsDroppedAndThePaneAndMenuFollow() {
        harness.fixture.activation = LicenseScript.activation
        harness.fixture.serverAnswer = LicenseScript.withdrawn
        let coordinator = makeCoordinator()

        coordinator.revalidateRemembered()

        XCTAssertNil(harness.fixture.activation)
        XCTAssertEqual(coordinator.paneModel.statusText, "Trial: 14 days left")
        XCTAssertEqual(harness.licenseChangeCount, 1)
        XCTAssertTrue(announced.isEmpty, "a dropped license is not announced in an alert")
    }

    // MARK: - The app

    /// A controller over the scripted licensing whose link alerts are recorded.
    ///
    /// - Returns: The controller, held for the rest of the test.
    private func makeController() -> ZonesController {
        let center = NotificationCenter()

        let controller = ZonesController(
            permission: AccessibilityPermission(notificationCenter: center, trustProvider: { true }),
            settings: Settings(storage: InMemorySettingsStorage(), notificationCenter: center),
            layouts: LayoutStore(storage: InMemorySettingsStorage()),
            displays: DisplayObserver(sourceCenter: center, notificationCenter: center),
            licensing: harness.fixture.licensing
        )

        controller.licenseCoordinator.announce = { [unowned self] in
            self.announced.append(LicenseCoordinator.announcement(for: $0))
        }
        retained = controller

        return controller
    }

    func testALinkTheAppReceivesTakesTheTrialLineOutOfTheMenu() throws {
        harness.fixture.expireTrial()
        harness.fixture.serverAnswer = LicenseScript.accepted
        let controller = makeController()

        XCTAssertTrue(controller.menuForTesting().items.contains { $0.title == "Trial expired — Buy Zones…" })

        XCTAssertTrue(controller.handleLink(try LicenseScript.link(LicenseScript.activateLink)))

        XCTAssertFalse(controller.statusMenu.items.contains { $0.title.hasPrefix("Trial") },
                       "the menu must be rebuilt without the trial line")
        XCTAssertTrue(harness.fixture.licensing.trialManager.canSnap)
        XCTAssertEqual(announced.count, 1)
    }

    func testActivatingInThePaneTakesTheTrialLineOutOfTheMenu() {
        harness.fixture.serverAnswer = LicenseScript.accepted
        let controller = makeController()
        let model = controller.licenseCoordinator.paneModel

        XCTAssertTrue(controller.menuForTesting().items.contains { $0.title == "Trial: 14 days left" })

        model.enteredKey = LicenseScript.validKey
        model.activate()

        XCTAssertFalse(controller.statusMenu.items.contains { $0.title.hasPrefix("Trial") })
        XCTAssertTrue(announced.isEmpty, "the pane shows its own result; no alert")
    }

    func testTheAppDelegateHandsEveryLinkOn() throws {
        let delegate = AppDelegate(controller: makeController())
        var received: [URL] = []
        delegate.openLink = { received.append($0) }
        let links = try LicenseScript.unusableLinks.map(LicenseScript.link)

        delegate.application(NSApplication.shared, open: links)

        XCTAssertEqual(received, links)
    }

    func testALinkOpenedThroughTheAppDelegateReachesTheStore() throws {
        harness.fixture.serverAnswer = LicenseScript.accepted
        let delegate = AppDelegate(controller: makeController())

        delegate.application(NSApplication.shared, open: [try LicenseScript.link(LicenseScript.activateLink)])

        XCTAssertEqual(harness.fixture.activation, LicenseScript.activation)
    }
}
