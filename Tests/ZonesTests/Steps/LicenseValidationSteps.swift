import Foundation
import PinyridgeLicensing
import XCTest
@testable import ZonesCore

/// Steps for license_validation.feature: the check of a remembered license
/// at launch, with the keychain and the server scripted.
final class LicenseValidationSteps {
    private var harness: LicensePaneHarness?
    private var coordinator: LicenseCoordinator?

    deinit {
        harness?.tearDown()
    }

    /// Registers every step of the feature.
    ///
    /// - Parameter registry: The registry the scenario's steps are looked up in.
    func register(in registry: StepRegistry) {
        registerArrangingSteps(in: registry)
        registerOutcomeSteps(in: registry)
    }

    // MARK: - Registration

    /// Registers the steps that say what is remembered and what the store
    /// will answer, and the one that runs the check.
    ///
    /// - Parameter registry: The registry to add the steps to.
    private func registerArrangingSteps(in registry: StepRegistry) {
        registry.given("a remembered activation and a store that cannot be reached") { _ in
            try self.start(remembering: LicenseScript.activation, answer: nil)
        }

        registry.given("a remembered activation the store still honours") { _ in
            try self.start(remembering: LicenseScript.activation, answer: LicenseScript.stillValid)
        }

        registry.given("a remembered activation the store has withdrawn") { _ in
            try self.start(remembering: LicenseScript.activation, answer: LicenseScript.withdrawn)
        }

        registry.given("an install with no remembered activation") { _ in
            try self.start(remembering: nil, answer: LicenseScript.stillValid)
        }

        registry.when("the remembered activation is revalidated at launch") { _ in
            try self.current().revalidateRemembered()
        }
    }

    /// Registers the steps about what the check left behind.
    ///
    /// - Parameter registry: The registry to add the steps to.
    private func registerOutcomeSteps(in registry: StepRegistry) {
        registry.then("the install stays licensed on the cached activation") { _ in try self.assertStillLicensed() }
        registry.then("the install is no longer licensed") { _ in try self.assertNoLongerLicensed() }

        registry.then("the license pane and the status menu show the trial again") { _ in
            XCTAssertEqual(try self.current().paneModel.statusText, "Trial: 14 days left")
            XCTAssertEqual(try self.currentHarness().licenseChangeCount, 1)
        }

        registry.then("the store is not asked") { _ in
            XCTAssertTrue(try self.currentHarness().fixture.requests.isEmpty)
        }
    }

    // MARK: - Arranging

    /// The scripted licensing the scenario's Given step made.
    ///
    /// - Returns: The harness.
    /// - Throws: When no Given step has made one.
    private func currentHarness() throws -> LicensePaneHarness {
        try XCTUnwrap(harness, "the scenario has no Given step that sets up licensing")
    }

    /// The coordinator the scenario's Given step made.
    ///
    /// - Returns: The coordinator.
    /// - Throws: When no Given step has made one.
    private func current() throws -> LicenseCoordinator {
        try XCTUnwrap(coordinator, "the scenario has no Given step that sets up licensing")
    }

    /// Sets up an install as it is when it launches.
    ///
    /// - Parameters:
    ///   - activation: What the keychain remembers, or nil for nothing.
    ///   - answer: What the store says; nil when it cannot be reached.
    /// - Throws: When the scripted licensing cannot be made.
    private func start(remembering activation: LicenseStore.Activation?, answer: [String: Any]?) throws {
        let harness = try LicensePaneHarness()
        harness.fixture.activation = activation
        harness.fixture.serverAnswer = answer
        self.harness = harness
        coordinator = harness.makeCoordinator()
    }

    // MARK: - Asserting

    /// The store was asked once and the activation is still there.
    ///
    /// - Throws: When no Given step has set up licensing.
    private func assertStillLicensed() throws {
        let harness = try currentHarness()

        XCTAssertEqual(harness.fixture.requests.count, 1)
        XCTAssertEqual(harness.fixture.activation, LicenseScript.activation)
        XCTAssertEqual(harness.fixture.licensing.trialManager.state, .licensed)
        XCTAssertEqual(harness.licenseChangeCount, 0)
    }

    /// The activation is gone and the trial clock is running again.
    ///
    /// - Throws: When no Given step has set up licensing.
    private func assertNoLongerLicensed() throws {
        let fixture = try currentHarness().fixture

        XCTAssertNil(fixture.activation)
        XCTAssertNotEqual(fixture.licensing.trialManager.state, .licensed)
    }
}
