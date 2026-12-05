import Foundation
import PinyridgeLicensing
import XCTest
@testable import ZonesCore

/// Steps for license_pane.feature, driven through the License pane's model
/// with the clock, keychain, server and clipboard scripted.
final class LicensePaneSteps {
    private var harness: LicensePaneHarness?
    private var model: LicensePaneModel?

    deinit {
        harness?.tearDown()
    }

    /// Registers every step of the feature.
    ///
    /// - Parameter registry: The registry the scenario's steps are looked up in.
    func register(in registry: StepRegistry) {
        registerStateSteps(in: registry)
        registerActionSteps(in: registry)
        registerOutcomeSteps(in: registry)
    }

    // MARK: - Registration

    /// Registers the steps that set the pane up and say what it shows.
    ///
    /// - Parameter registry: The registry to add the steps to.
    private func registerStateSteps(in registry: StepRegistry) {
        registry.given("the license pane during a trial") { _ in try self.showPane { _ in } }
        registry.given("the license pane after expiry") { _ in try self.showPane { $0.expireTrial() } }

        registry.given("the license pane for a licensed install") { _ in
            try self.showPane { $0.activation = LicenseScript.activation }
        }

        registry.then("it shows the days remaining and takes a key") { _ in try self.assertTrialTakingAKey() }
        registry.then("it offers the purchase page") { _ in XCTAssertTrue(try self.current().offersPurchase) }
        registry.then("choosing it opens the checkout") { _ in try self.assertBuyingOpensCheckout() }
        registry.then("it thanks the owner and hides the sales pitch") { _ in try self.assertThanked() }
    }

    /// Registers the steps that press the pane's buttons.
    ///
    /// - Parameter registry: The registry to add the steps to.
    private func registerActionSteps(in registry: StepRegistry) {
        registry.when("a key the store accepts is activated in the pane") { _ in
            try self.activate(answeredWith: LicenseScript.accepted)
        }

        registry.when("a key the store refuses is activated in the pane") { _ in
            try self.activate(answeredWith: LicenseScript.refused)
        }

        registry.when("a key is activated in the pane while the store cannot be reached") { _ in
            try self.activate(answeredWith: nil)
        }

        registry.when("this Mac is deactivated in the pane") { _ in try self.current().deactivate() }
    }

    /// Registers the steps about what pressing a button came to.
    ///
    /// - Parameter registry: The registry to add the steps to.
    private func registerOutcomeSteps(in registry: StepRegistry) {
        registry.then("the status menu is told the license changed") { _ in
            XCTAssertEqual(try self.currentHarness().licenseChangeCount, 1)
        }

        registry.then("the pane shows the store's reason and still takes a key") { _ in
            try self.assertStillTakingAKey(saying: LicensePaneModel.Text.refused(LicenseScript.refusalReason))
        }

        registry.then("the pane says the store could not be reached and still takes a key") { _ in
            try self.assertStillTakingAKey(saying: LicensePaneModel.Text.unreachable)
        }

        registry.then("the pane is back to the trial and takes a key") { _ in try self.assertBackToTrial() }
    }

    // MARK: - Arranging

    /// The scripted licensing the scenario's Given step made.
    ///
    /// - Returns: The harness.
    /// - Throws: When no Given step has made one.
    private func currentHarness() throws -> LicensePaneHarness {
        try XCTUnwrap(harness, "the scenario has no Given step that shows the pane")
    }

    /// The pane's model the scenario's Given step made.
    ///
    /// - Returns: The model.
    /// - Throws: When no Given step has made one.
    private func current() throws -> LicensePaneModel {
        try XCTUnwrap(model, "the scenario has no Given step that shows the pane")
    }

    /// Makes the pane's model over scripted licensing in some state.
    ///
    /// - Parameter arrange: Puts the scripted licensing in the state wanted.
    /// - Throws: When the scripted licensing cannot be made.
    private func showPane(arrange: (LicensingFixture) -> Void) throws {
        let harness = try LicensePaneHarness()
        arrange(harness.fixture)
        self.harness = harness
        model = harness.makeModel()
    }

    /// Enters a key and presses Activate.
    ///
    /// - Parameter answer: What the store says; nil when it cannot be reached.
    /// - Throws: When no Given step has shown the pane.
    private func activate(answeredWith answer: [String: Any]?) throws {
        try currentHarness().fixture.serverAnswer = answer
        let model = try current()
        model.enteredKey = LicenseScript.validKey
        model.activate()
    }

    // MARK: - Asserting

    /// A fresh trial shows its days and has a field for a key.
    ///
    /// - Throws: When no Given step has shown the pane.
    private func assertTrialTakingAKey() throws {
        let model = try current()

        XCTAssertEqual(model.statusText, "Trial: 14 days left")
        XCTAssertTrue(model.takesKey)
        XCTAssertFalse(model.offersDeactivation)
    }

    /// Buy opens the page where Zones is bought, and nothing else.
    ///
    /// - Throws: When no Given step has shown the pane.
    private func assertBuyingOpensCheckout() throws {
        try current().buy()

        XCTAssertEqual(try currentHarness().openedURLs.map(\.absoluteString), [LicenseScript.checkoutAddress])
    }

    /// A licensed install is thanked and shown neither the field nor Buy.
    ///
    /// - Throws: When no Given step has shown the pane.
    private func assertThanked() throws {
        let model = try current()

        XCTAssertEqual(model.statusText, "Licensed — thank you!")
        XCTAssertFalse(model.takesKey)
        XCTAssertFalse(model.offersPurchase)
        XCTAssertTrue(model.offersDeactivation)
    }

    /// A failed activation says why and leaves the pane ready for another go.
    ///
    /// - Parameter feedback: What the pane must say about the failure.
    /// - Throws: When no Given step has shown the pane.
    private func assertStillTakingAKey(saying feedback: String) throws {
        let model = try current()

        XCTAssertEqual(model.feedbackText, feedback)
        XCTAssertTrue(model.takesKey)
        XCTAssertFalse(model.isActivating)
        XCTAssertNil(try currentHarness().fixture.activation)
    }

    /// Deactivating left nothing stored, asked the store nothing and put the
    /// pane back to the trial.
    ///
    /// - Throws: When no Given step has shown the pane.
    private func assertBackToTrial() throws {
        let model = try current()
        let fixture = try currentHarness().fixture

        XCTAssertNil(fixture.activation)
        XCTAssertTrue(fixture.requests.isEmpty, "forgetting a license does not ask the store")
        XCTAssertEqual(model.statusText, "Trial: 14 days left")
        XCTAssertTrue(model.takesKey)
    }
}
