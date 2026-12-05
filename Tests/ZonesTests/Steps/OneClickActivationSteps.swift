import Foundation
import PinyridgeLicensing
import XCTest
@testable import ZonesCore

/// Steps for one_click_activation.feature: the `zones://activate?key=…`
/// link and the key the License pane picks off the clipboard.
final class OneClickActivationSteps {
    /// Where the bundle's Info.plist is kept, and the keys the scheme is
    /// declared under.
    private enum Plist {
        static let path = "packaging/Info.plist"
        static let urlTypes = "CFBundleURLTypes"
        static let urlSchemes = "CFBundleURLSchemes"
        static let scheme = "zones"
    }

    /// How many path components to drop from this file's path to reach the
    /// repository's root: the file, Steps, ZonesTests, Tests.
    private static let levelsBelowRepoRoot = 4

    private var harness: LicensePaneHarness?
    private var coordinator: LicenseCoordinator?
    private var model: LicensePaneModel?
    private var announced: [LicenseCoordinator.Announcement] = []
    private var handled: [Bool] = []

    deinit {
        harness?.tearDown()
    }

    /// Registers every step of the feature.
    ///
    /// - Parameter registry: The registry the scenario's steps are looked up in.
    func register(in registry: StepRegistry) {
        registerLinkSteps(in: registry)
        registerLinkOutcomeSteps(in: registry)
        registerClipboardSteps(in: registry)
    }

    // MARK: - Registration

    /// Registers the steps in which a link arrives.
    ///
    /// - Parameter registry: The registry to add the steps to.
    private func registerLinkSteps(in registry: StepRegistry) {
        registry.given("the app registered the zones URL scheme") { _ in try self.startWithRegisteredScheme() }

        registry.when("an activate link with a key arrives") { _ in
            try self.open([LicenseScript.activateLink], answeredWith: LicenseScript.accepted)
        }

        registry.when("an activate link with a key the store refuses arrives") { _ in
            try self.open([LicenseScript.activateLink], answeredWith: LicenseScript.refused)
        }

        registry.when("a link without a usable key arrives") { _ in
            try self.open(LicenseScript.unusableLinks, answeredWith: LicenseScript.accepted)
        }
    }

    /// Registers the steps about what a link came to.
    ///
    /// - Parameter registry: The registry to add the steps to.
    private func registerLinkOutcomeSteps(in registry: StepRegistry) {
        registry.then("the key activates against the store and is remembered") { _ in
            try self.assertActivatedAndRemembered()
        }

        registry.then("the user is told Zones is licensed") { _ in
            XCTAssertEqual(self.announced, [LicenseCoordinator.announcement(for: .success(()))])
        }

        registry.then("no activation is attempted") { _ in try self.assertNothingAttempted() }

        registry.then("the user is told the key was refused, with the store's reason") { _ in
            XCTAssertEqual(self.announced.map(\.detail), [LicenseScript.refusalReason])
            XCTAssertNil(try self.currentHarness().fixture.activation)
        }
    }

    /// Registers the steps about the key the pane picks off the clipboard.
    ///
    /// - Parameter registry: The registry to add the steps to.
    private func registerClipboardSteps(in registry: StepRegistry) {
        registry.given("a license key on the clipboard") { _ in
            try self.startPane(copying: "  \(LicenseScript.validKey.lowercased())\n")
        }

        registry.given("ordinary text on the clipboard") { _ in
            try self.startPane(copying: "meet at the usual place at 6")
        }

        registry.when("the license pane refreshes") { _ in try XCTUnwrap(self.model).paneBecameVisible() }

        registry.then("the key field is pre-filled") { _ in
            XCTAssertEqual(try XCTUnwrap(self.model).enteredKey, LicenseScript.validKey)
        }

        registry.then("the key field stays empty") { _ in
            XCTAssertEqual(try XCTUnwrap(self.model).enteredKey, "")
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

    /// The schemes the bundle's Info.plist claims.
    ///
    /// - Returns: The schemes, in the order they are declared.
    /// - Throws: When the Info.plist cannot be read as a property list.
    private static func registeredSchemes() throws -> [String] {
        var root = URL(fileURLWithPath: #filePath)

        for _ in 0..<levelsBelowRepoRoot {
            root.deleteLastPathComponent()
        }

        let data = try Data(contentsOf: root.appendingPathComponent(Plist.path))
        let plist = try PropertyListSerialization.propertyList(from: data, format: nil) as? [String: Any]
        let urlTypes = plist?[Plist.urlTypes] as? [[String: Any]] ?? []

        return urlTypes.flatMap { $0[Plist.urlSchemes] as? [String] ?? [] }
    }

    /// Checks the bundle claims zones:// and sets up an unlicensed install
    /// whose link alerts are recorded rather than shown.
    ///
    /// - Throws: When the Info.plist cannot be read or the scripted licensing
    ///   cannot be made.
    private func startWithRegisteredScheme() throws {
        XCTAssertTrue(try Self.registeredSchemes().contains(Plist.scheme),
                      "the bundle must claim zones:// or no link ever arrives")

        let harness = try LicensePaneHarness()
        let coordinator = harness.makeCoordinator()

        coordinator.announce = { [unowned self] in
            self.announced.append(LicenseCoordinator.announcement(for: $0))
        }

        self.harness = harness
        self.coordinator = coordinator
    }

    /// Sets up the License pane of an unlicensed install with something
    /// already copied.
    ///
    /// - Parameter text: What is on the clipboard.
    /// - Throws: When the scripted licensing cannot be made.
    private func startPane(copying text: String) throws {
        let harness = try LicensePaneHarness()
        self.harness = harness

        // The pane exists before the copy, so the When step is what finds it.
        model = harness.makeModel()
        harness.clipboard.copy(text)
    }

    /// Hands links to the app, one after another.
    ///
    /// - Parameters:
    ///   - links: The links' text.
    ///   - answer: What the store says to any key it is asked about.
    /// - Throws: When no Given step has set up licensing, or a link's text
    ///   is not a URL.
    private func open(_ links: [String], answeredWith answer: [String: Any]) throws {
        try currentHarness().fixture.serverAnswer = answer
        let coordinator = try XCTUnwrap(self.coordinator)

        for link in links {
            handled.append(coordinator.handleLink(try LicenseScript.link(link)))
        }
    }

    // MARK: - Asserting

    /// The link's key was sent once and the store's answer was remembered.
    ///
    /// - Throws: When no Given step has set up licensing or nothing was sent.
    private func assertActivatedAndRemembered() throws {
        let fixture = try currentHarness().fixture
        let body = try XCTUnwrap(fixture.requests.first?.httpBody)

        XCTAssertEqual(handled, [true])
        XCTAssertEqual(fixture.requests.count, 1)
        XCTAssertTrue(try XCTUnwrap(String(data: body, encoding: .utf8)).contains(LicenseScript.validKey),
                      "the link's key is the one that travels")
        XCTAssertEqual(fixture.activation, LicenseScript.activation)
        XCTAssertEqual(fixture.licensing.trialManager.state, .licensed)
    }

    /// Every link was turned away without the store being asked or the user
    /// being told anything.
    ///
    /// - Throws: When no Given step has set up licensing.
    private func assertNothingAttempted() throws {
        let fixture = try currentHarness().fixture

        XCTAssertEqual(handled, LicenseScript.unusableLinks.map { _ in false })
        XCTAssertTrue(fixture.requests.isEmpty)
        XCTAssertNil(fixture.activation)
        XCTAssertTrue(announced.isEmpty)
    }
}
