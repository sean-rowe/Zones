import PinyridgeLicensing
import XCTest
@testable import ZonesCore

/// Zones as the shared licensing code is told about it.
///
/// Customers' licenses and trial clocks already live under these names, and
/// these strings are what they read. If one of these tests fails, the change
/// is wrong, not the test.
final class ZonesProductTests: XCTestCase {
    /// The keychain service and defaults keys never change once shipped.
    func testThePersistedNamesAreTheOnesCustomersAlreadyHave() {
        let storage = LicensedProduct.zones.storage

        XCTAssertEqual(storage.keychainService, "com.pinyridgelabs.Zones")
        XCTAssertEqual(storage.trialAnchorKey, "ZonesTrialAnchor")
        XCTAssertEqual(storage.trialDaysUsedKey, "ZonesTrialDaysUsed")
        XCTAssertEqual(storage.remindersSentKey, "ZonesTrialRemindersSent")
        XCTAssertEqual(storage.machineIdentifierKey, "Zones.MachineIdentifier")
        XCTAssertEqual(LicenseStore.keychainAccount, "license-activation")
        XCTAssertEqual(TrialManager.keychainAccount, "trial-anchor")
    }

    /// ZONES-142 / ZONES-143: the final hostnames are compiled in.
    func testTheStoreAddressesAreTheFinalOnes() {
        let store = LicensedProduct.zones.store

        XCTAssertEqual(store.licenseAPIBaseURL.absoluteString, "https://zones.pinyridgelabs.com/api/licenses")
        XCTAssertEqual(store.checkoutURL.absoluteString, "https://zones.pinyridgelabs.com/#pricing")
        XCTAssertEqual(ZonesStoreConfig.appcastURL.absoluteString, "https://zones.pinyridgelabs.com/appcast.xml")
        XCTAssertEqual(ZonesStoreConfig.apiBase, store.licenseAPIBaseURL)
        XCTAssertEqual(ZonesStoreConfig.checkoutURL, store.checkoutURL)
    }

    /// The activate link's scheme and the shape of a key.
    func testTheActivateLinkAndKeyShapeAreZones() throws {
        let product = LicensedProduct.zones
        let links = LicenseURL(product: product)
        let link = try XCTUnwrap(URL(string: "zones://activate?key=zone-abcd-ef23-4567"))

        XCTAssertEqual(product.store.activationScheme, "zones")
        XCTAssertEqual(product.store.licenseKeyPattern, #"^ZONE[S]?(-[A-HJ-NP-Z2-9]{4}){3}$"#)
        XCTAssertEqual(links.activationKey(from: link), "ZONE-ABCD-EF23-4567")
        XCTAssertTrue(links.looksLikeLicenseKey("ZONES-ABCD-EF23-4567"))
        XCTAssertFalse(links.looksLikeLicenseKey("TACK-ABCD-EF23-4567"))
        XCTAssertFalse(links.looksLikeLicenseKey("ZONE-ABCD-EF23-456O"), "O is not in the key alphabet")
    }

    /// Fourteen days, no price in the menu, and development builds exempt.
    func testTheTrialIsFourteenDaysWithNoPriceAndSparesDevelopmentBuilds() {
        let product = LicensedProduct.zones

        XCTAssertEqual(product.displayName, "Zones")
        XCTAssertEqual(product.trial.lengthDays, 14)
        XCTAssertNil(product.trial.priceLabel)
        XCTAssertTrue(product.trial.exemptsDevelopmentBuilds)
    }

    /// The three reminders, word for word, and how their notifications are named.
    func testTheReminderCopyAndIdentifiersAreUnchanged() {
        let reminders = LicensedProduct.zones.reminders

        XCTAssertEqual(reminders.threeDaysLeft, LicensedProduct.ReminderText(
            title: "Three days left in your Zones trial",
            body: "Snapping keeps working until then. $39.99 once, for up to three Macs."
        ))

        XCTAssertEqual(reminders.oneDayLeft, LicensedProduct.ReminderText(
            title: "One day left in your Zones trial",
            body: "After tomorrow zone snapping will stop until Zones is bought."
        ))

        XCTAssertEqual(reminders.expired, LicensedProduct.ReminderText(
            title: "Your Zones trial has ended",
            body: "Zone snapping has stopped. Your windows are unchanged. Nothing was lost."
        ))

        XCTAssertEqual(reminders.notificationIdentifierPrefix, "com.pinyridgelabs.Zones.")
        XCTAssertEqual(reminders.notificationIdentifier(for: .threeDaysLeft), "com.pinyridgelabs.Zones.trial-3")
        XCTAssertEqual(reminders.notificationIdentifier(for: .oneDayLeft), "com.pinyridgelabs.Zones.trial-1")
        XCTAssertEqual(reminders.notificationIdentifier(for: .expired), "com.pinyridgelabs.Zones.trial-expired")
    }

    /// An address on the Zones host forms from a path and an optional anchor.
    func testAnAddressIsBuiltOnTheZonesHost() {
        XCTAssertEqual(ZonesStoreConfig.address(path: "/legal/terms").absoluteString,
                       "https://zones.pinyridgelabs.com/legal/terms")
        XCTAssertEqual(ZonesStoreConfig.address(path: "/", fragment: "faq").absoluteString,
                       "https://zones.pinyridgelabs.com/#faq")
    }

    /// A path that cannot follow a host yields an address nothing is served
    /// from, rather than a trap.
    func testAnAddressThatCannotBeFormedPointsNowhereUseful() {
        let unusable = ZonesStoreConfig.address(path: "no-leading-slash")

        XCTAssertTrue(unusable.isFileURL)
        XCTAssertNil(unusable.host)
    }
}
