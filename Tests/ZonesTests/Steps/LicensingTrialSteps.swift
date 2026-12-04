import Foundation
import PinyridgeLicensing
import XCTest
@testable import ZonesCore

/// Steps for licensing_trial.feature, driven through Zones' own licensing
/// objects with the clock, keychain, server and notification centre scripted.
final class LicensingTrialSteps {
    /// The values the scenarios are written around.
    private enum Expected {
        static let trialLengthDays = 14
        static let daysUntilThreeLeft = 11
        static let daysFromThreeLeftToExpiry = 4
        static let expiredMenuLine = "Trial expired — Buy Zones…"
        static let validKey = "ZONE-ABCD-EF23-4567"
        static let revokedKey = "ZONE-BADK-EY99-2222"
        static let misshapenKey = "not-a-zones-key"
        static let instanceID = "inst_valid_999"
        static let revokedReason = "This license key has been revoked"
        static let unknownKeyReason = "This license key is not known"
        static let host = "zones.pinyridgelabs.com"
        static let activateAddress = "https://zones.pinyridgelabs.com/api/licenses/activate"
        static let contentTypeHeader = "Content-Type"
        static let formContentType = "application/x-www-form-urlencoded"
        static let machineIdentifierKey = "Zones.MachineIdentifier"
        static let placeholderHosts = ["localhost", "example.com"]
    }

    /// The names of the fields exchanged with the license server.
    private enum Field {
        static let activated = "activated"
        static let instance = "instance"
        static let identifier = "id"
        static let error = "error"
        static let licenseKey = "license_key"
        static let instanceID = "instance_id"
    }

    /// The punctuation of a URL-encoded form.
    private enum Form {
        static let pairSeparator: Character = "&"
        static let nameValueSeparator: Character = "="
        static let encodedSpace = "+"
        static let space = " "
    }

    private var fixture: LicensingFixture?
    private var keyToActivate = ""
    private var activationResult: Result<Void, LicenseStore.ActivationError>?

    /// The reason this scenario's server gives for turning the key down, or
    /// nil when the scenario scripts no refusal.
    private var scriptedRefusalReason: String?

    deinit {
        fixture?.tearDown()
    }

    /// Registers every step of the feature.
    ///
    /// - Parameter registry: The registry the scenario's steps are looked up in.
    func register(in registry: StepRegistry) {
        registerTrialSteps(in: registry)
        registerKeySteps(in: registry)
        registerActivationSteps(in: registry)
        registerRequestSteps(in: registry)
        registerHostnameSteps(in: registry)
    }

    // MARK: - Registration

    /// Registers the steps about the trial clock and its reminders.
    ///
    /// - Parameter registry: The registry to add the steps to.
    private func registerTrialSteps(in registry: StepRegistry) {
        registry.given("a fresh install") { _ in try self.startFresh() }
        registry.then("a trial period begins") { _ in try self.assertTrialBegins() }
        registry.then("I am reminded as it nears expiry") { _ in try self.assertRemindedNearExpiry() }

        registry.then("an expired trial degrades predictably rather than crashing") { _ in
            try self.assertExpiredTrialBlocksSnapping()
        }
    }

    /// Registers the steps that say which key is about to be activated.
    ///
    /// - Parameter registry: The registry to add the steps to.
    private func registerKeySteps(in registry: StepRegistry) {
        registry.given("a valid licence key") { _ in
            try self.prepare(key: Expected.validKey, answer: Self.acceptingAnswer)
        }

        registry.given("an invalid key") { _ in
            try self.prepareRefusal(of: Expected.revokedKey, reason: Expected.revokedReason)
        }

        registry.given("a key of the wrong shape") { _ in
            try self.prepareRefusal(of: Expected.misshapenKey, reason: Expected.unknownKeyReason)
        }

        registry.given("an activated licence") { _ in try self.startActivated() }
    }

    /// Registers the steps about activating and forgetting a licence.
    ///
    /// - Parameter registry: The registry to add the steps to.
    private func registerActivationSteps(in registry: StepRegistry) {
        registry.when("I activate it") { _ in try self.activate() }
        registry.when("I forget the licence") { _ in try self.current().licensing.store.deactivate() }
        registry.then("the app is licensed") { _ in try self.assertLicensed() }
        registry.then("it is still licensed after relaunch") { _ in try self.assertActivationRemembered() }
        registry.then("I am told why it was refused") { _ in try self.assertRefusedWithReason() }
        registry.then("the app is no longer licensed") { _ in try self.assertNotLicensed() }
    }

    /// Registers the steps about what is sent to the licence server.
    ///
    /// - Parameter registry: The registry to add the steps to.
    private func registerRequestSteps(in registry: StepRegistry) {
        registry.then("the key is sent to the Zones licence server as a form") { _ in
            try self.assertKeySentAsForm()
        }

        registry.then("a second attempt names this Mac by the same remembered identifier") { _ in
            try self.assertSecondAttemptNamesSameMac()
        }

        registry.then("the licence server is asked") { _ in
            XCTAssertEqual(try self.current().requests.count, 1)
        }

        registry.then("the licence server is not asked") { _ in
            XCTAssertEqual(try self.current().requests.count, 0)
        }
    }

    /// Registers the steps about the addresses compiled into the app.
    ///
    /// - Parameter registry: The registry to add the steps to.
    private func registerHostnameSteps(in registry: StepRegistry) {
        // Nothing to arrange: the addresses are compiled into the target.
        registry.given("a release build") { _ in }

        registry.then("its licence API host is the final agreed hostname") { _ in
            XCTAssertEqual(LicensedProduct.zones.store.licenseAPIBaseURL.host, Expected.host)
        }

        registry.then("its appcast URL is the final agreed hostname") { _ in
            XCTAssertEqual(ZonesStoreConfig.appcastURL.host, Expected.host)
        }

        registry.then("neither is a placeholder") { _ in self.assertNoPlaceholderAddresses() }
    }

    // MARK: - Arranging

    /// The fixture the scenario's Given step made.
    ///
    /// - Returns: The fixture.
    /// - Throws: When no Given step has made one.
    private func current() throws -> LicensingFixture {
        try XCTUnwrap(fixture, "the scenario has no Given step that sets up licensing")
    }

    /// Sets up an install that has never run and holds no licence.
    ///
    /// - Throws: When the fixture cannot be made.
    private func startFresh() throws {
        fixture = try LicensingFixture()
    }

    /// Sets up an unlicensed install about to activate a key.
    ///
    /// - Parameters:
    ///   - key: The key the user will enter.
    ///   - answer: What the licence server will say to it.
    /// - Throws: When the fixture cannot be made.
    private func prepare(key: String, answer: [String: Any]) throws {
        let fixture = try LicensingFixture()
        fixture.serverAnswer = answer
        self.fixture = fixture
        keyToActivate = key
    }

    /// Sets up an unlicensed install about to activate a key the server
    /// turns down, and notes the reason it will give.
    ///
    /// - Parameters:
    ///   - key: The key the user will enter.
    ///   - reason: Why the server says it turned the key down.
    /// - Throws: When the fixture cannot be made.
    private func prepareRefusal(of key: String, reason: String) throws {
        try prepare(key: key, answer: Self.refusal(reason))
        scriptedRefusalReason = reason
    }

    /// Sets up an install that already holds an activation.
    ///
    /// - Throws: When the fixture cannot be made.
    private func startActivated() throws {
        let fixture = try LicensingFixture()
        fixture.activation = LicenseStore.Activation(key: Expected.validKey, instanceID: Expected.instanceID)
        self.fixture = fixture
    }

    /// The licence server's answer to a key it accepts.
    private static var acceptingAnswer: [String: Any] {
        [Field.activated: true, Field.instance: [Field.identifier: Expected.instanceID]]
    }

    /// The licence server's answer to a key it turns down.
    ///
    /// - Parameter reason: Why the server says it turned the key down.
    /// - Returns: The answer's JSON object.
    private static func refusal(_ reason: String) -> [String: Any] {
        [Field.activated: false, Field.error: reason]
    }

    /// Activates the prepared key and keeps the outcome. The scripted server
    /// answers at once, so there is nothing to wait for.
    ///
    /// - Throws: When no Given step has set up licensing.
    private func activate() throws {
        try current().licensing.store.activate(key: keyToActivate) { self.activationResult = $0 }
    }

    // MARK: - Asserting

    /// A fresh install is in a full trial and may snap.
    ///
    /// - Throws: When no Given step has set up licensing.
    private func assertTrialBegins() throws {
        let trial = try current().licensing.trialManager

        XCTAssertEqual(trial.state, .trial(daysRemaining: Expected.trialLengthDays))
        XCTAssertTrue(trial.canSnap)
    }

    /// With three days left the first reminder is delivered, once.
    ///
    /// - Throws: When no Given step has set up licensing.
    private func assertRemindedNearExpiry() throws {
        let fixture = try current()
        fixture.advance(days: Expected.daysUntilThreeLeft)
        fixture.licensing.deliverDueReminder()
        fixture.licensing.deliverDueReminder()

        XCTAssertEqual(fixture.licensing.trialManager.state, .trial(daysRemaining: 3))
        XCTAssertEqual(fixture.postedMoments, [.threeDaysLeft])
    }

    /// Past the last day the trial reads as expired, snapping is off and the
    /// menu offers to buy.
    ///
    /// - Throws: When no Given step has set up licensing.
    private func assertExpiredTrialBlocksSnapping() throws {
        let fixture = try current()
        fixture.advance(days: Expected.daysFromThreeLeftToExpiry)
        let trial = fixture.licensing.trialManager

        XCTAssertEqual(trial.state, .trialExpired)
        XCTAssertFalse(trial.canSnap, "Expired trial must block snapping gracefully")
        XCTAssertEqual(trial.menuLine, Expected.expiredMenuLine)
    }

    /// The activation succeeded and the trial clock reads as licensed.
    ///
    /// - Throws: When no Given step has set up licensing.
    private func assertLicensed() throws {
        let licensing = try current().licensing

        guard case .success = activationResult else {
            XCTFail("expected the activation to succeed, got \(String(describing: activationResult))")

            return
        }

        XCTAssertTrue(licensing.store.isActivated)
        XCTAssertEqual(licensing.trialManager.state, .licensed)
    }

    /// The key and the server's instance id were written where a relaunch
    /// reads them from, and licensing objects made anew over that storage
    /// come up licensed.
    ///
    /// - Throws: When no Given step has set up licensing.
    private func assertActivationRemembered() throws {
        let fixture = try current()
        let expected = LicenseStore.Activation(key: Expected.validKey, instanceID: Expected.instanceID)
        let relaunched = fixture.relaunchedLicensing()

        XCTAssertEqual(fixture.activation, expected)
        XCTAssertFalse(relaunched.store === fixture.licensing.store, "a relaunch must not reuse the old store")
        XCTAssertTrue(relaunched.store.isActivated)
        XCTAssertEqual(relaunched.trialManager.state, .licensed)
    }

    /// The activation failed with the reason this scenario's server gave.
    ///
    /// - Throws: When the scenario's Given step scripted no refusal.
    private func assertRefusedWithReason() throws {
        let expected = try XCTUnwrap(scriptedRefusalReason, "the scenario's Given step scripted no refusal")

        guard case .failure(.refused(let reason)) = activationResult else {
            XCTFail("expected a refusal, got \(String(describing: activationResult))")

            return
        }

        XCTAssertEqual(reason, expected, "the reason shown must be this scenario's server's")
    }

    /// Forgetting the licence left nothing stored and the trial clock running.
    ///
    /// - Throws: When no Given step has set up licensing.
    private func assertNotLicensed() throws {
        let fixture = try current()

        XCTAssertNil(fixture.activation)
        XCTAssertFalse(fixture.licensing.store.isActivated)
        XCTAssertNotEqual(fixture.licensing.trialManager.state, .licensed)
    }

    /// The one request went to the activate endpoint as a form carrying the key.
    ///
    /// - Throws: When no Given step has set up licensing or nothing was sent.
    private func assertKeySentAsForm() throws {
        let request = try XCTUnwrap(try current().requests.first)

        XCTAssertEqual(request.url?.absoluteString, Expected.activateAddress)
        XCTAssertEqual(request.value(forHTTPHeaderField: Expected.contentTypeHeader), Expected.formContentType)
        XCTAssertEqual(try Self.formFields(of: request)[Field.licenseKey], Expected.validKey)
    }

    /// A retry sends the identifier stored for this Mac, so it lands on the
    /// seat the first attempt took instead of spending another.
    ///
    /// - Throws: When no Given step has set up licensing or nothing was sent.
    private func assertSecondAttemptNamesSameMac() throws {
        let fixture = try current()
        try activate()
        let remembered = try XCTUnwrap(fixture.defaults.string(forKey: Expected.machineIdentifierKey))

        XCTAssertEqual(fixture.requests.count, 2)

        for request in fixture.requests {
            let fields = try Self.formFields(of: request)

            XCTAssertEqual(fields[Field.licenseKey], keyToActivate)
            XCTAssertEqual(fields[Field.instanceID], remembered)
        }
    }

    /// Neither compiled-in address points at a development stand-in.
    private func assertNoPlaceholderAddresses() {
        let addresses = [LicensedProduct.zones.store.licenseAPIBaseURL, ZonesStoreConfig.appcastURL]

        for address in addresses {
            for placeholder in Expected.placeholderHosts {
                XCTAssertFalse(address.absoluteString.contains(placeholder), "\(address) is a placeholder")
            }
        }
    }

    /// A request's body, decoded as the form it carries.
    ///
    /// - Parameter request: The request the store sent.
    /// - Returns: Each field's percent-decoded value by its percent-decoded
    ///   name.
    /// - Throws: When the request has no body, it is not UTF-8, a pair has
    ///   no "=", a name or value is not validly percent-encoded, or a name
    ///   is sent twice.
    private static func formFields(of request: URLRequest) throws -> [String: String] {
        let body = try XCTUnwrap(String(data: try XCTUnwrap(request.httpBody), encoding: .utf8))
        var fields: [String: String] = [:]

        for pair in body.split(separator: Form.pairSeparator) {
            let parts = pair.split(separator: Form.nameValueSeparator, maxSplits: 1, omittingEmptySubsequences: false)
            let name = try formDecoded(try XCTUnwrap(parts.first))
            let value = try formDecoded(try XCTUnwrap(parts.dropFirst().first, "\(pair) has no value"))

            XCTAssertNil(fields[name], "\(name) is sent more than once")
            fields[name] = value
        }

        return fields
    }

    /// One name or value of a form, with its encoding undone.
    ///
    /// - Parameter text: The name or value as it was sent.
    /// - Returns: The text with "+" read as a space and percent escapes decoded.
    /// - Throws: When the text is not validly percent-encoded.
    private static func formDecoded(_ text: Substring) throws -> String {
        let spaced = text.replacingOccurrences(of: Form.encodedSpace, with: Form.space)

        return try XCTUnwrap(spaced.removingPercentEncoding, "\(text) is not validly percent-encoded")
    }
}
