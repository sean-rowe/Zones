import Foundation

/// Where an install stands with us.
public enum LicenseState: Equatable, Sendable {
    case trial(daysRemaining: Int)
    case trialExpired
    case licensed
}

/// The fourteen-day clock, and the one question the rest of the app asks:
/// may this install snap windows right now?
public final class TrialManager {
    public static let shared = TrialManager()

    public static let trialLengthDays = 14
    public static let defaultsKey = "ZonesTrialAnchor"
    public static let daysUsedKey = "ZonesTrialDaysUsed"
    public static let keychainService = KeychainItem.zonesService
    public static let keychainAccount = "trial-anchor"

    /// From this many days left, the menu line offers to buy.
    static let buyPromptThresholdDays = 3

    /// The keychain entry the anchor is kept in.
    private static let keychainItem = KeychainItem(account: keychainAccount)

    /// Seam: tests script the clock.
    public var now: () -> Date = { Date() }

    /// Seam: tests script the defaults store.
    public var defaults: UserDefaults = .standard

    /// Seam: tests script the keychain read. A test run never reads the real one.
    public lazy var readKeychainAnchor: () -> Date? = {
        guard !RuntimeEnvironment.isRunningTests else {
            return nil
        }

        return Self.keychainRead()
    }

    /// Seam: tests script the keychain write. A test run never writes the real one.
    public lazy var writeKeychainAnchor: (Date) -> Void = { date in
        guard !RuntimeEnvironment.isRunningTests else {
            return
        }

        Self.keychainWrite(date)
    }

    /// Answered by the license store's remembered activation.
    public var isLicensed: () -> Bool = { LicenseStore.shared.isActivated }

    /// Development builds never run out of trial: the anchor lives in the
    /// keychain, shared with the installed app, so the machine Zones is built
    /// on is the first one to expire — and an expired trial drops every drag
    /// without a word. Compiled out of release builds, so nothing shipped
    /// carries the exemption; off under XCTest so the clock stays testable.
    public var isDevelopmentBuild: () -> Bool = {
        #if DEBUG
        return !RuntimeEnvironment.isRunningTests
        #else
        return false
        #endif
    }

    /// Makes one with the real clock, stores and network; tests swap the seams.
    public init() {}

    /// The current state, establishing the anchor on first use.
    public var state: LicenseState {
        if isLicensed() || isDevelopmentBuild() {
            return .licensed
        }

        let anchor = establishedAnchor()
        let elapsed = Calendar.current.dateComponents([.day], from: anchor, to: now()).day ?? 0
        let used = daysUsed(atLeast: max(0, elapsed))
        let remaining = Self.trialLengthDays - used

        return remaining > 0 ? .trial(daysRemaining: remaining) : .trialExpired
    }

    /// Trial days spent: the count just made, or the highest ever recorded,
    /// whichever is larger. Reading it records it, so setting the clock back
    /// does not give days back.
    ///
    /// - Parameter counted: The days between the anchor and now.
    /// - Returns: The days of trial used up.
    private func daysUsed(atLeast counted: Int) -> Int {
        let recorded = defaults.integer(forKey: Self.daysUsedKey)
        let used = max(recorded, counted)

        if used != recorded {
            defaults.set(used, forKey: Self.daysUsedKey)
        }

        return used
    }

    /// The one gate: snapping works while the trial runs or a license holds.
    public var canSnap: Bool {
        switch state {
        case .trial, .licensed:
            return true

        case .trialExpired:
            return false
        }
    }

    /// The line the status menu shows, when there is something to say.
    public var menuLine: String? {
        switch state {
        case .trial(let days):
            return Self.trialMenuLine(daysRemaining: days)

        case .trialExpired:
            return "Trial expired — Buy Zones…"

        case .licensed:
            return nil
        }
    }

    /// The menu line for a running trial.
    ///
    /// - Parameter days: The days of trial left, at least one.
    /// - Returns: The line, offering to buy once the end is close.
    static func trialMenuLine(daysRemaining days: Int) -> String {
        if days == 1 {
            return "Trial ends tomorrow — Buy Zones…"
        }

        if days <= buyPromptThresholdDays {
            return "Trial: \(days) days left — Buy Zones…"
        }

        return "Trial: \(days) days left"
    }

    /// The anchor, reading keychain first (it survives reinstalls), then
    /// defaults, creating it on a genuinely fresh machine. The older copy
    /// wins, and both stores end up carrying it.
    ///
    /// - Returns: The date the trial began.
    private func establishedAnchor() -> Date {
        let keychainDate = readKeychainAnchor()
        let defaultsDate = defaults.object(forKey: Self.defaultsKey) as? Date
        let anchor = [keychainDate, defaultsDate].compactMap { $0 }.min() ?? now()

        if defaultsDate != anchor {
            defaults.set(anchor, forKey: Self.defaultsKey)
        }

        if keychainDate != anchor {
            writeKeychainAnchor(anchor)
        }

        return anchor
    }

    // MARK: - Keychain

    /// Reads the anchor from the keychain.
    ///
    /// - Returns: The anchor, or nil when none is stored or it cannot be read.
    private static func keychainRead() -> Date? {
        guard let stored = keychainItem.read() else {
            return nil
        }

        guard let interval = try? JSONDecoder().decode(TimeInterval.self, from: stored) else {
            ZonesLog.error("Trial", "the stored trial anchor could not be read")

            return nil
        }

        return Date(timeIntervalSince1970: interval)
    }

    /// Stores the anchor in the keychain.
    ///
    /// - Parameter date: The date the trial began.
    private static func keychainWrite(_ date: Date) {
        guard let encoded = try? JSONEncoder().encode(date.timeIntervalSince1970) else {
            ZonesLog.error("Trial", "could not encode the trial anchor; it was not saved")

            return
        }

        keychainItem.write(encoded)
    }
}
