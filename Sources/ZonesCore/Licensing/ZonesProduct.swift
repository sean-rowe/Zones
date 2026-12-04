import Foundation
import PinyridgeLicensing

/// Where Zones sells, licenses and updates from. Checkout runs through
/// Stripe; licensing runs through our own server on the same domain as the
/// update feed.
public enum ZonesStoreConfig {
    /// Every address is served over this scheme.
    private static let scheme = "https"

    /// The one host everything Zones talks to lives on.
    private static let host = "zones.pinyridgelabs.com"

    /// The license server's base path; endpoints are appended to it.
    private static let licenseAPIPath = "/api/licenses"

    /// The page that carries the pricing section.
    private static let checkoutPath = "/"

    /// The pricing section's anchor on that page.
    private static let checkoutFragment = "pricing"

    /// The update feed's path.
    private static let appcastPath = "/appcast.xml"

    /// Where an address that could not be formed points instead: a file that
    /// holds nothing, so a request to it fails as "unreachable" and a browser
    /// opens nothing.
    private static let unusableAddressPath = "/dev/null"

    /// The license server's base address.
    public static let apiBase = address(path: licenseAPIPath)

    /// The page that buying starts on.
    public static let checkoutURL = address(path: checkoutPath, fragment: checkoutFragment)

    /// The update feed.
    public static let appcastURL = address(path: appcastPath)

    /// Builds an address on the Zones host.
    ///
    /// `URL(string:)` and `URLComponents.url` both answer with an optional,
    /// and these used to be published as optionals that every caller had to
    /// unwrap. The parts are constants, so the address always forms; the one
    /// way it cannot — a path that does not start with "/" — is logged and
    /// answered with an address nothing can be fetched from, rather than
    /// trapped on. `ZonesProductTests` pins the real strings, so that
    /// fallback cannot ship unnoticed.
    ///
    /// - Parameters:
    ///   - path: The path on the host, starting with "/".
    ///   - fragment: The anchor within the page, or nil for none.
    /// - Returns: The address, or the unusable one when it cannot be formed.
    static func address(path: String, fragment: String? = nil) -> URL {
        var components = URLComponents()
        components.scheme = scheme
        components.host = host
        components.path = path
        components.fragment = fragment

        guard let url = components.url else {
            ZonesLog.error(ZonesLicensing.licenseLogPrefix, "could not form an address for the path \(path)")

            return URL(fileURLWithPath: unusableAddressPath)
        }

        return url
    }
}

extension LicensedProduct {
    /// Zones' persisted names. Customers' licenses and trial clocks already
    /// live under these, so none of them ever changes: a renamed keychain
    /// service unlicenses every customer and a renamed defaults key restarts
    /// every trial.
    private enum ZonesStorage {
        static let keychainService = "com.pinyridgelabs.Zones"
        static let trialAnchorKey = "ZonesTrialAnchor"
        static let trialDaysUsedKey = "ZonesTrialDaysUsed"
        static let remindersSentKey = "ZonesTrialRemindersSent"
        static let machineIdentifierKey = "Zones.MachineIdentifier"
    }

    /// How Zones is named, linked to and keyed.
    private enum ZonesIdentity {
        static let displayName = "Zones"

        /// The scheme of the `zones://activate?key=…` link.
        static let activationScheme = "zones"

        /// ZONE or ZONES, then three groups of four from an alphabet without
        /// the look-alikes I, O, 0 and 1.
        static let licenseKeyPattern = #"^ZONE[S]?(-[A-HJ-NP-Z2-9]{4}){3}$"#

        /// How many days the trial lasts.
        static let trialLengthDays = 14

        /// What a reminder's notification identifier starts with.
        static let notificationIdentifierPrefix = "com.pinyridgelabs.Zones."
    }

    /// What Zones' three trial reminders say.
    private enum ZonesReminderCopy {
        static let threeDaysLeft = ReminderText(
            title: "Three days left in your Zones trial",
            body: "Snapping keeps working until then. $39.99 once, for up to three Macs."
        )

        static let oneDayLeft = ReminderText(
            title: "One day left in your Zones trial",
            body: "After tomorrow zone snapping will stop until Zones is bought."
        )

        static let expired = ReminderText(
            title: "Your Zones trial has ended",
            body: "Zone snapping has stopped. Your windows are unchanged. Nothing was lost."
        )
    }

    /// Zones, as the shared licensing code needs it described.
    ///
    /// The menu line quotes no price, and a development build counts as
    /// licensed: the trial anchor lives in the keychain, shared with the
    /// installed app, so the machine Zones is built on is the first one to
    /// expire — and an expired trial drops every drag.
    public static let zones = LicensedProduct(
        displayName: ZonesIdentity.displayName,
        store: Store(
            licenseAPIBaseURL: ZonesStoreConfig.apiBase,
            checkoutURL: ZonesStoreConfig.checkoutURL,
            activationScheme: ZonesIdentity.activationScheme,
            licenseKeyPattern: ZonesIdentity.licenseKeyPattern
        ),
        storage: Storage(
            keychainService: ZonesStorage.keychainService,
            trialAnchorKey: ZonesStorage.trialAnchorKey,
            trialDaysUsedKey: ZonesStorage.trialDaysUsedKey,
            remindersSentKey: ZonesStorage.remindersSentKey,
            machineIdentifierKey: ZonesStorage.machineIdentifierKey
        ),
        trial: Trial(
            lengthDays: ZonesIdentity.trialLengthDays,
            priceLabel: nil,
            exemptsDevelopmentBuilds: true
        ),
        reminders: Reminders(
            threeDaysLeft: ZonesReminderCopy.threeDaysLeft,
            oneDayLeft: ZonesReminderCopy.oneDayLeft,
            expired: ZonesReminderCopy.expired,
            notificationIdentifierPrefix: ZonesIdentity.notificationIdentifierPrefix
        )
    )
}
