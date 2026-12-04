import Foundation
import UserNotifications

/// Tells a trial user the clock is running, before it runs out.
///
/// Three moments, each delivered at most once: three days left, one day left,
/// and the day snapping stops. No repetition, no badge, nothing while the app
/// is licensed.
public enum TrialReminder {
    public static let sentKey = "ZonesTrialRemindersSent"

    /// A point in the trial worth telling the user about. The raw value is
    /// what is recorded once the reminder has been delivered.
    public enum Moment: String, CaseIterable, Sendable {
        case threeDaysLeft = "trial-3"
        case oneDayLeft = "trial-1"
        case expired = "trial-expired"

        /// The notification's headline.
        public var title: String {
            switch self {
            case .threeDaysLeft: return "Three days left in your Zones trial"
            case .oneDayLeft:    return "One day left in your Zones trial"
            case .expired:       return "Your Zones trial has ended"
            }
        }

        /// The notification's second line.
        public var body: String {
            switch self {
            case .threeDaysLeft:
                return "Snapping keeps working until then. $39.99 once, for up to three Macs."
            case .oneDayLeft:
                return "After tomorrow zone snapping will stop until Zones is bought."
            case .expired:
                return "Zone snapping has stopped. Your windows are unchanged. Nothing was lost."
            }
        }
    }

    /// With this many days left, or fewer, the last-day reminder is due.
    static let lastDayThreshold = 1

    /// With this many days left, or fewer, the first reminder is due.
    static let firstReminderThreshold = 3

    /// What a reminder's notification identifier starts with.
    private static let identifierPrefix = "com.pinyridgelabs.Zones."

    /// Which moment, if any, this state calls for. Pure, so the schedule is
    /// testable without a notification centre or a clock.
    ///
    /// - Parameter state: Where the install stands.
    /// - Returns: The reminder due in that state, or nil when none is.
    public static func moment(for state: LicenseState) -> Moment? {
        switch state {
        case .licensed:
            return nil

        case .trialExpired:
            return .expired

        case .trial(let days):
            return moment(forDaysRemaining: days)
        }
    }

    /// The reminder due with a number of trial days left.
    ///
    /// - Parameter days: The days of trial left.
    /// - Returns: The reminder, or nil while the end is still far off.
    private static func moment(forDaysRemaining days: Int) -> Moment? {
        if days <= lastDayThreshold {
            return .oneDayLeft
        }

        if days <= firstReminderThreshold {
            return .threeDaysLeft
        }

        return nil
    }

    /// Whether this moment should be delivered now: it has not been delivered before.
    ///
    /// - Parameters:
    ///   - moment: The reminder that is due.
    ///   - alreadySent: The raw values of the reminders delivered so far.
    /// - Returns: Whether to deliver it.
    public static func shouldDeliver(_ moment: Moment, alreadySent: Set<String>) -> Bool {
        !alreadySent.contains(moment.rawValue)
    }

    /// Posts one moment and reports whether it reached the user.
    public typealias Poster = (Moment, @escaping (Bool) -> Void) -> Void

    /// Check the state and post a notification if a moment has arrived and has
    /// not been delivered before. A moment counts as delivered only once it
    /// was actually posted, so one refused while notifications are off is
    /// offered again on a later check instead of being lost.
    ///
    /// - Parameters:
    ///   - state: Where the install stands.
    ///   - defaults: Where the delivered reminders are recorded.
    ///   - post: What puts the reminder in front of the user.
    public static func deliverIfNeeded(
        state: LicenseState,
        defaults: UserDefaults = .standard,
        post: Poster = TrialReminder.postNotification
    ) {
        guard let moment = moment(for: state) else {
            return
        }

        guard shouldDeliver(moment, alreadySent: sentMoments(in: defaults)) else {
            return
        }

        post(moment) { wasDelivered in
            record(moment, wasDelivered: wasDelivered, in: defaults)
        }
    }

    /// The raw values of the reminders delivered so far.
    ///
    /// - Parameter defaults: Where they are recorded.
    /// - Returns: The recorded raw values.
    private static func sentMoments(in defaults: UserDefaults) -> Set<String> {
        Set(defaults.stringArray(forKey: sentKey) ?? [])
    }

    /// Notes the outcome of posting a reminder.
    ///
    /// - Parameters:
    ///   - moment: The reminder that was posted.
    ///   - wasDelivered: Whether it reached the user.
    ///   - defaults: Where delivered reminders are recorded.
    private static func record(_ moment: Moment, wasDelivered: Bool, in defaults: UserDefaults) {
        guard wasDelivered else {
            ZonesLog.info("Trial", "reminder \(moment.rawValue) not delivered; will try again")

            return
        }

        var sent = sentMoments(in: defaults)
        sent.insert(moment.rawValue)
        defaults.set(Array(sent), forKey: sentKey)
        ZonesLog.info("Trial", "reminder \(moment.rawValue) delivered")
    }

    /// The real poster: asks for permission the first time a reminder is due,
    /// never earlier, then posts it.
    ///
    /// - Parameters:
    ///   - moment: The reminder to post.
    ///   - completion: Called once, on the main queue, with whether it was posted.
    public static func postNotification(_ moment: Moment, completion: @escaping (Bool) -> Void) {
        // The notification centre needs a bundle; a test runner has none.
        guard !RuntimeEnvironment.isRunningTests, Bundle.main.bundleIdentifier != nil else {
            completion(false)

            return
        }

        let center = UNUserNotificationCenter.current()

        center.requestAuthorization(options: [.alert, .sound]) { isGranted, _ in
            guard isGranted else {
                DispatchQueue.main.async { completion(false) }

                return
            }

            center.add(request(for: moment)) { error in
                DispatchQueue.main.async { completion(error == nil) }
            }
        }
    }

    /// The notification request for a reminder.
    ///
    /// - Parameter moment: The reminder to post.
    /// - Returns: A request delivered at once.
    private static func request(for moment: Moment) -> UNNotificationRequest {
        let content = UNMutableNotificationContent()
        content.title = moment.title
        content.body = moment.body
        content.sound = .default

        return UNNotificationRequest(identifier: identifierPrefix + moment.rawValue,
                                     content: content, trigger: nil)
    }
}
