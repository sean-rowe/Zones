import AppKit
import PinyridgeLicensing
import XCTest
@testable import ZonesCore

/// ZONES-299: the License pane says where the install stands, takes a key,
/// and reports what the store said about it.
final class LicensePaneModelTests: XCTestCase {
    /// Days into a fourteen-day trial at which one day is left.
    private static let daysUntilOneLeft = 13

    private var harness: LicensePaneHarness!

    override func setUpWithError() throws {
        try super.setUpWithError()
        harness = try LicensePaneHarness()
    }

    override func tearDown() {
        harness.tearDown()
        harness = nil
        super.tearDown()
    }

    // MARK: - States

    func testATrialShowsTheDaysLeftAndTakesAKey() {
        let model = harness.makeModel()

        XCTAssertEqual(model.statusText, "Trial: 14 days left")
        XCTAssertTrue(model.takesKey)
        XCTAssertTrue(model.offersPurchase)
        XCTAssertFalse(model.offersDeactivation)
        XCTAssertEqual(model.feedbackText, "")
    }

    func testTheLastDayOfATrialReadsInTheSingular() {
        _ = harness.fixture.licensing.trialManager.state
        harness.fixture.advance(days: Self.daysUntilOneLeft)

        XCTAssertEqual(harness.makeModel().statusText, "Trial: 1 day left")
    }

    func testAnExpiredTrialSaysWhatALicenseBringsBack() {
        harness.fixture.expireTrial()
        let model = harness.makeModel()

        XCTAssertEqual(model.statusText, "Trial expired — a license brings snapping back")
        XCTAssertTrue(model.takesKey)
        XCTAssertTrue(model.offersPurchase)
        XCTAssertFalse(model.offersDeactivation)
    }

    func testALicensedInstallIsThankedAndOfferedOnlyDeactivation() {
        harness.fixture.activation = LicenseScript.activation
        let model = harness.makeModel()

        XCTAssertEqual(model.statusText, "Licensed — thank you!")
        XCTAssertFalse(model.takesKey)
        XCTAssertFalse(model.offersPurchase)
        XCTAssertTrue(model.offersDeactivation)
    }

    func testRefreshingPicksUpATrialThatMovedOn() {
        let model = harness.makeModel()
        harness.fixture.expireTrial()

        model.refresh()

        XCTAssertEqual(model.statusText, LicensePaneModel.Text.trialExpired)
    }

    // MARK: - Activating

    func testActivatingWithNoKeyAsksForOneAndSendsNothing() {
        let model = harness.makeModel()
        model.enteredKey = "   "

        model.activate()

        XCTAssertEqual(model.feedbackText, "Paste the key from your purchase email first.")
        XCTAssertFalse(model.isActivating)
        XCTAssertTrue(harness.fixture.requests.isEmpty)
    }

    func testWhileTheStoreIsAskedThePaneSaysSoAndSendsTheKeyOnce() throws {
        var answer: ((Data?, Error?) -> Void)?
        var requestCount = 0

        harness.fixture.licensing.store.transport = { _, completion in
            requestCount += 1
            answer = completion
        }

        let model = harness.makeModel()
        model.enteredKey = LicenseScript.validKey

        model.activate()
        model.activate()

        XCTAssertEqual(model.feedbackText, "Checking with the store…")
        XCTAssertTrue(model.isActivating)
        XCTAssertEqual(requestCount, 1, "a second click while waiting must not send the key again")

        try XCTUnwrap(answer)(try JSONSerialization.data(withJSONObject: LicenseScript.accepted), nil)

        XCTAssertFalse(model.isActivating)
        XCTAssertEqual(model.statusText, LicensePaneModel.Text.licensed)
    }

    func testAnAcceptedKeyLicensesTheInstallAndTellsTheRestOfTheApp() {
        harness.fixture.serverAnswer = LicenseScript.accepted
        let model = harness.makeModel()
        var changeCount = 0
        model.onChange = { changeCount += 1 }
        model.enteredKey = "  \(LicenseScript.validKey)\n"

        model.activate()

        XCTAssertEqual(harness.fixture.activation, LicenseScript.activation)
        XCTAssertEqual(model.statusText, "Licensed — thank you!")
        XCTAssertEqual(model.feedbackText, "")
        XCTAssertFalse(model.takesKey)
        XCTAssertFalse(model.isActivating)
        XCTAssertEqual(harness.licenseChangeCount, 1)
        XCTAssertGreaterThan(changeCount, 0, "the pane must be told to redraw")
    }

    func testARefusedKeyShowsTheStoresReasonAndKeepsTheField() {
        harness.fixture.serverAnswer = LicenseScript.refused
        let model = harness.makeModel()
        model.enteredKey = LicenseScript.validKey

        model.activate()

        XCTAssertEqual(model.feedbackText, "The store refused this key: This license key has been revoked")
        XCTAssertTrue(model.takesKey)
        XCTAssertFalse(model.isActivating)
        XCTAssertEqual(model.enteredKey, LicenseScript.validKey)
        XCTAssertNil(harness.fixture.activation)
        XCTAssertEqual(harness.licenseChangeCount, 0)
    }

    func testAnUnreachableStoreSaysToTryAgain() {
        harness.fixture.serverAnswer = nil
        let model = harness.makeModel()
        model.enteredKey = LicenseScript.validKey

        model.activate()

        XCTAssertEqual(model.feedbackText, "Could not reach the store — check your connection and try again.")
        XCTAssertFalse(model.isActivating)
        XCTAssertNil(harness.fixture.activation)
    }

    // MARK: - Buying and forgetting

    func testBuyingOpensTheCheckout() {
        harness.makeModel().buy()

        XCTAssertEqual(harness.openedURLs.map(\.absoluteString), [LicenseScript.checkoutAddress])
    }

    func testDeactivatingForgetsTheLicenseOnThisMacAlone() {
        harness.fixture.activation = LicenseScript.activation
        let model = harness.makeModel()

        model.deactivate()

        XCTAssertNil(harness.fixture.activation)
        XCTAssertEqual(model.statusText, "Trial: 14 days left")
        XCTAssertTrue(model.takesKey)
        XCTAssertFalse(model.offersDeactivation)
        XCTAssertEqual(harness.licenseChangeCount, 1)
        XCTAssertTrue(harness.fixture.requests.isEmpty, "forgetting a license does not ask the store")
    }

    // MARK: - Clipboard

    func testAKeyOnTheClipboardIsOfferedInTheField() {
        harness.clipboard.copy("  zone-abcd-ef23-4567\n")
        let model = harness.makeModel()

        model.paneBecameVisible()

        XCTAssertEqual(model.enteredKey, LicenseScript.validKey)
    }

    func testTheClipboardIsLeftAloneUntilThePaneIsLookedAt() {
        harness.clipboard.copy(LicenseScript.validKey)
        let model = harness.makeModel()

        model.refresh()

        XCTAssertEqual(harness.clipboard.readCount, 0, "making or refreshing the model must not read the clipboard")
        XCTAssertEqual(model.enteredKey, "")
    }

    func testBecomingLicensedClearsWhatAnEarlierAttemptSaid() {
        harness.fixture.serverAnswer = LicenseScript.refused
        let model = harness.makeModel()
        model.enteredKey = LicenseScript.validKey
        model.activate()
        XCTAssertFalse(model.feedbackText.isEmpty)

        // A link activates the install while the pane still shows the refusal.
        harness.fixture.activation = LicenseScript.activation
        model.refresh()

        XCTAssertEqual(model.feedbackText, "")
        XCTAssertEqual(model.statusText, "Licensed — thank you!")
    }

    func testOrdinaryTextOnTheClipboardStaysOutOfTheField() {
        harness.clipboard.copy("meet at the usual place at 6")
        let model = harness.makeModel()

        model.paneBecameVisible()

        XCTAssertEqual(model.enteredKey, "")
    }

    func testTheClipboardIsReadOncePerCopy() {
        harness.clipboard.copy("ordinary text")
        let model = harness.makeModel()

        model.paneBecameVisible()
        model.paneBecameVisible()

        XCTAssertEqual(harness.clipboard.readCount, 1)

        harness.clipboard.copy(LicenseScript.validKey)
        model.paneBecameVisible()

        XCTAssertEqual(harness.clipboard.readCount, 2)
        XCTAssertEqual(model.enteredKey, LicenseScript.validKey)
    }

    func testAKeyAlreadyTypedIsNotReplacedByTheClipboard() {
        let model = harness.makeModel()
        model.enteredKey = "ZONE-TYPE"
        harness.clipboard.copy(LicenseScript.validKey)

        model.paneBecameVisible()

        XCTAssertEqual(model.enteredKey, "ZONE-TYPE")
    }

    func testALicensedInstallNeverReadsTheClipboard() {
        harness.fixture.activation = LicenseScript.activation
        harness.clipboard.copy(LicenseScript.validKey)

        let model = harness.makeModel()

        model.paneBecameVisible()

        XCTAssertEqual(harness.clipboard.readCount, 0)
        XCTAssertEqual(model.enteredKey, "")
    }

    // MARK: - The pane

    func testThePaneDrawsATrialAndThenALicense() {
        harness.fixture.serverAnswer = LicenseScript.accepted
        let pane = LicenseSettingsPane(model: harness.makeModel())

        XCTAssertEqual(pane.title, "License")
        XCTAssertEqual(pane.statusLabel.stringValue, "Trial: 14 days left")
        XCTAssertFalse(pane.keyField.isHidden)
        XCTAssertFalse(pane.activateButton.isHidden)
        XCTAssertFalse(pane.buyButton.isHidden)
        XCTAssertTrue(pane.deactivateButton.isHidden)
        XCTAssertEqual(pane.buyButton.title, "Buy Zones…")
        XCTAssertEqual(pane.deactivateButton.title, "Deactivate This Mac")

        pane.keyField.stringValue = LicenseScript.validKey
        pane.activateButton.performClick(nil)

        XCTAssertEqual(pane.statusLabel.stringValue, "Licensed — thank you!")
        XCTAssertTrue(pane.keyField.isHidden)
        XCTAssertTrue(pane.activateButton.isHidden)
        XCTAssertTrue(pane.buyButton.isHidden)
        XCTAssertFalse(pane.deactivateButton.isHidden)
    }

    func testThePaneDisablesActivateWhileTheStoreIsAskedAndShowsARefusal() throws {
        var answer: ((Data?, Error?) -> Void)?
        harness.fixture.licensing.store.transport = { _, completion in answer = completion }
        let pane = LicenseSettingsPane(model: harness.makeModel())
        pane.keyField.stringValue = LicenseScript.validKey

        pane.activateButton.performClick(nil)

        XCTAssertFalse(pane.activateButton.isEnabled)
        XCTAssertEqual(pane.feedbackLabel.stringValue, "Checking with the store…")

        try XCTUnwrap(answer)(try JSONSerialization.data(withJSONObject: LicenseScript.refused), nil)

        XCTAssertTrue(pane.activateButton.isEnabled)
        XCTAssertEqual(pane.feedbackLabel.stringValue,
                       "The store refused this key: This license key has been revoked")
        XCTAssertEqual(pane.keyField.stringValue, LicenseScript.validKey)
    }

    func testThePaneShowsAKeyPickedOffTheClipboardOnceItIsOnScreen() {
        let pane = LicenseSettingsPane(model: harness.makeModel())
        harness.clipboard.copy(LicenseScript.validKey)

        // Settings reloads every pane when it opens; this one is not showing.
        pane.reloadFromSettings()

        XCTAssertEqual(harness.clipboard.readCount, 0, "a pane that is not on screen must not read the clipboard")
        XCTAssertEqual(pane.keyField.stringValue, "")

        // Choosing the tab puts the pane in the window.
        let window = NSWindow(contentRect: .zero, styleMask: [], backing: .buffered, defer: true)
        window.isReleasedWhenClosed = false
        window.contentView?.addSubview(pane)

        XCTAssertEqual(pane.keyField.stringValue, LicenseScript.validKey)
    }

    func testTheSettingsWindowGainsALicenseTabWhenGivenAModel() {
        let center = NotificationCenter()
        let settings = Settings(storage: InMemorySettingsStorage(), notificationCenter: center)
        let workspaces = WorkspaceProfileStore(storage: InMemorySettingsStorage(), notificationCenter: center)

        let controller = SettingsWindowController(settings: settings, workspaces: workspaces,
                                                  license: harness.makeModel())

        XCTAssertEqual(controller.panes.map(\.title),
                       ["General", "Shortcuts", "Workspaces", "Excluded Apps", "License"])
    }

    func testTheLicenseTabFitsTheWindowWithoutResizingIt() throws {
        let center = NotificationCenter()
        let settings = Settings(storage: InMemorySettingsStorage(), notificationCenter: center)
        let workspaces = WorkspaceProfileStore(storage: InMemorySettingsStorage(), notificationCenter: center)
        harness.fixture.serverAnswer = LicenseScript.refused
        let model = harness.makeModel()
        let controller = SettingsWindowController(settings: settings, workspaces: workspaces, license: model)
        let tabView = try XCTUnwrap(controller.window?.contentView as? NSTabView)
        let sizeBefore = controller.window?.frame.size

        // The tallest the pane gets: a trial, with a refusal showing.
        model.enteredKey = LicenseScript.validKey
        model.activate()
        tabView.selectTabViewItem(at: controller.panes.count - 1)
        controller.window?.layoutIfNeeded()

        XCTAssertEqual(controller.window?.frame.size, sizeBefore)
    }
}
