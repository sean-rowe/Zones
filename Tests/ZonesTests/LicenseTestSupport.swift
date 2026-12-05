import Foundation
import PinyridgeLicensing
import XCTest
@testable import ZonesCore

/// A clipboard that exists only in the test: what it holds, how often it
/// changed and how often it was read.
final class ScriptedClipboard {
    /// The text on the clipboard, or nil when it holds none.
    private(set) var text: String?

    /// How many times something was copied.
    private(set) var changeCount = 0

    /// How many times the clipboard's text was read.
    private(set) var readCount = 0

    /// Puts text on the clipboard, as a copy does.
    ///
    /// - Parameter text: The text copied.
    func copy(_ text: String) {
        self.text = text
        changeCount += 1
    }

    /// The clipboard as the License pane's model takes it.
    var clipboard: LicenseClipboard {
        LicenseClipboard(
            read: { [unowned self] in
                self.readCount += 1

                return self.text
            },
            changeCount: { [unowned self] in self.changeCount }
        )
    }
}

/// The keys, answers and addresses the License pane's and the activation
/// link's tests are written around.
enum LicenseScript {
    static let validKey = "ZONE-ABCD-EF23-4567"
    static let instanceID = "inst_pane_123"
    static let refusalReason = "This license key has been revoked"
    static let checkoutAddress = "https://zones.pinyridgelabs.com/#pricing"
    static let activateLink = "zones://activate?key=ZONE-ABCD-EF23-4567"

    /// Links that are not a well-formed Zones activate link: no key, a key of
    /// the wrong shape, a web address, another product's scheme, a path after
    /// the host, and another host.
    static let unusableLinks = [
        "zones://activate",
        "zones://activate?key=not-a-key",
        "https://zones.pinyridgelabs.com/activate?key=ZONE-ABCD-EF23-4567",
        "tack://activate?key=ZONE-ABCD-EF23-4567",
        "zones://activate/extra?key=ZONE-ABCD-EF23-4567",
        "zones://preset?key=ZONE-ABCD-EF23-4567",
    ]

    /// The license server's answer to a key it accepts.
    static let accepted: [String: Any] = ["activated": true, "instance": ["id": instanceID]]

    /// The license server's answer to a key it turns down.
    static let refused: [String: Any] = ["activated": false, "error": refusalReason]

    /// The license server's answer when a remembered license still stands.
    static let stillValid: [String: Any] = ["valid": true]

    /// The license server's answer when a remembered license was withdrawn.
    static let withdrawn: [String: Any] = ["valid": false]

    /// The activation an install that already holds a license remembers.
    static let activation = LicenseStore.Activation(key: validKey, instanceID: instanceID)

    /// A link as the app receives it.
    ///
    /// - Parameter text: The link's text.
    /// - Returns: The link.
    /// - Throws: When the text is not a URL.
    static func link(_ text: String) throws -> URL {
        try XCTUnwrap(URL(string: text), "not a URL: \(text)")
    }
}

/// A License pane model over scripted licensing, with a record of what it
/// asked the rest of the app to do.
final class LicensePaneHarness {
    /// The scripted clock, keychain and license server.
    let fixture: LicensingFixture

    /// The scripted clipboard.
    let clipboard = ScriptedClipboard()

    /// The addresses the model asked to have opened, in order.
    private(set) var openedURLs: [URL] = []

    /// How many times the model said the license had changed.
    private(set) var licenseChangeCount = 0

    /// - Throws: When the scripted licensing cannot be made.
    init() throws {
        fixture = try LicensingFixture()
    }

    /// Removes what the scripted licensing stored.
    func tearDown() {
        fixture.tearDown()
    }

    /// Makes a model over the fixture as it stands now.
    ///
    /// - Returns: The model.
    func makeModel() -> LicensePaneModel {
        LicensePaneModel(dependencies: .init(
            store: fixture.licensing.store,
            trialManager: fixture.licensing.trialManager,
            clipboard: clipboard.clipboard,
            openURL: { [unowned self] in self.openedURLs.append($0) },
            licenseDidChange: { [unowned self] in self.licenseChangeCount += 1 }
        ))
    }

    /// Makes a coordinator over the fixture as it stands now.
    ///
    /// - Returns: The coordinator.
    func makeCoordinator() -> LicenseCoordinator {
        LicenseCoordinator(
            licensing: fixture.licensing,
            clipboard: clipboard.clipboard,
            openURL: { [unowned self] in self.openedURLs.append($0) },
            licenseDidChange: { [unowned self] in self.licenseChangeCount += 1 }
        )
    }
}
