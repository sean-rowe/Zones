import Foundation
import PinyridgeLicensing

/// Zones' one license store, one trial clock and one trial reminder.
///
/// The licensing code itself lives in `PinyridgeLicensing`, shared with
/// Tack; this is the place Zones makes its copies of those objects, points
/// their logging at `ZonesLog`, and hands them to whatever needs them. There
/// are no singletons: the controller is given one of these and passes its
/// parts on.
public struct ZonesLicensing {
    /// The log prefix for the license store and the addresses it talks to.
    static let licenseLogPrefix = "License"

    /// The log prefix for the trial clock and its reminders.
    static let trialLogPrefix = "Trial"

    /// Zones, as the shared licensing code needs it described.
    public let product: LicensedProduct

    /// Activates a key and remembers the activation.
    public let store: LicenseStore

    /// The trial clock and the gate on snapping.
    public let trialManager: TrialManager

    /// Tells a trial user the clock is running.
    public let reminder: TrialReminder

    /// Where the trial clock and the delivered reminders are recorded.
    private let defaults: UserDefaults

    /// Makes the three objects for one product, sharing one defaults store.
    ///
    /// - Parameters:
    ///   - product: The product being licensed.
    ///   - defaults: Where the trial clock, the delivered reminders and this
    ///     Mac's seat identifier are recorded.
    ///   - keychain: The keychain calls the activation and the trial anchor
    ///     are kept with.
    public init(product: LicensedProduct = .zones,
                defaults: UserDefaults = .standard,
                keychain: KeychainItem.Operations = .system) {
        let store = LicenseStore(product: product, defaults: defaults,
                                 keychain: keychain, log: Self.logLicenseProblem)

        let trialManager = TrialManager(product: product, licenseStore: store,
                                        keychain: keychain, log: Self.logTrialProblem)

        trialManager.defaults = defaults

        self.product = product
        self.store = store
        self.trialManager = trialManager
        self.reminder = TrialReminder(product: product, log: Self.logTrialEvent)
        self.defaults = defaults
    }

    /// Tells a trial user where the clock stands, if a reminder is due and
    /// has not been delivered before. Safe to call as often as the day might
    /// have changed.
    public func deliverDueReminder() {
        reminder.check(state: trialManager.state, defaults: defaults)
    }

    /// Records something the license store could not read, save or send.
    ///
    /// - Parameter message: What went wrong, in the shared code's words.
    private static func logLicenseProblem(_ message: String) {
        ZonesLog.error(licenseLogPrefix, message)
    }

    /// Records something the trial clock could not read or save.
    ///
    /// - Parameter message: What went wrong, in the shared code's words.
    private static func logTrialProblem(_ message: String) {
        ZonesLog.error(trialLogPrefix, message)
    }

    /// Records a trial reminder being delivered.
    ///
    /// - Parameter message: What happened, in the shared code's words.
    private static func logTrialEvent(_ message: String) {
        ZonesLog.info(trialLogPrefix, message)
    }
}

extension TrialManager {
    /// The one gate, in Zones' own word: snapping works while the trial runs
    /// or a license holds.
    public var canSnap: Bool {
        canUseProduct
    }
}
