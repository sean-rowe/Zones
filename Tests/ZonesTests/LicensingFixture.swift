import Foundation
import PinyridgeLicensing
import XCTest
@testable import ZonesCore

/// Zones' licensing with everything outside the process scripted: the clock,
/// the keychain, the license server and the notification centre.
///
/// A class because the scripted seams are closures that read and change its
/// state for as long as the licensing objects live.
final class LicensingFixture {
    /// The length of a day, in seconds.
    static let secondsPerDay: TimeInterval = 86_400

    /// What the scripted Mac is called, so no test asks the real host its name.
    static let machineName = "Test Mac"

    /// The licensing objects under test.
    let licensing: ZonesLicensing

    /// The defaults suite the trial clock, reminders and seat identifier use.
    let defaults: UserDefaults

    /// What the trial clock reads as the present.
    var now = Date()

    /// The trial anchor the scripted keychain holds.
    var keychainAnchor: Date?

    /// The activation the scripted keychain holds.
    var activation: LicenseStore.Activation?

    /// Whether the user allows notifications.
    var isNotificationAllowed = true

    /// What the license server answers with; nil means it cannot be reached.
    var serverAnswer: [String: Any]?

    /// The reminders handed to the notification centre, in order.
    private(set) var postedMoments: [TrialReminder.Moment] = []

    /// The requests sent to the license server, in order.
    private(set) var requests: [URLRequest] = []

    /// How many times permission to notify was asked for.
    private(set) var authorizationRequestCount = 0

    private let suiteName: String

    /// Makes the licensing objects over an empty defaults suite and scripts
    /// every seam, so nothing reaches the keychain, the network or the
    /// notification centre.
    ///
    /// - Parameter product: The product being licensed.
    /// - Throws: When the defaults suite cannot be created.
    init(product: LicensedProduct = .zones) throws {
        suiteName = "LicensingFixture-\(UUID().uuidString)"
        defaults = try XCTUnwrap(UserDefaults(suiteName: suiteName))
        licensing = ZonesLicensing(product: product, defaults: defaults)
        script(licensing)
    }

    /// Makes the licensing objects a relaunch would: new instances that
    /// share nothing with `licensing` but this fixture's defaults suite,
    /// scripted keychain, clock, server and notification centre.
    ///
    /// - Returns: The newly made licensing objects.
    func relaunchedLicensing() -> ZonesLicensing {
        let relaunched = ZonesLicensing(product: licensing.product, defaults: defaults)
        script(relaunched)

        return relaunched
    }

    /// Points every seam of some licensing objects at this fixture.
    ///
    /// - Parameter licensing: The licensing objects to script.
    private func script(_ licensing: ZonesLicensing) {
        scriptTrialClock(of: licensing)
        scriptLicenseStore(of: licensing)
        scriptReminder(of: licensing)
    }

    /// Removes the defaults suite the fixture made.
    func tearDown() {
        defaults.removePersistentDomain(forName: suiteName)
    }

    /// Moves the scripted clock.
    ///
    /// - Parameter days: The days to move it by; negative sets it back.
    func advance(days: Int) {
        now = now.addingTimeInterval(TimeInterval(days) * Self.secondsPerDay)
    }

    /// Starts the trial now and moves the clock past its last day.
    ///
    /// The trial begins the first time its state is read, so advancing the
    /// clock on an install that has never looked only moves the first launch.
    func expireTrial() {
        _ = licensing.trialManager.state
        advance(days: licensing.product.trial.lengthDays + 1)
    }

    /// Points the trial clock at the scripted time and keychain. A test run
    /// is never a development build, so the clock is enforced.
    ///
    /// - Parameter licensing: The licensing objects to script.
    private func scriptTrialClock(of licensing: ZonesLicensing) {
        let trial = licensing.trialManager
        trial.now = { [unowned self] in self.now }
        trial.readKeychainAnchor = { [unowned self] in self.keychainAnchor }
        trial.writeKeychainAnchor = { [unowned self] in self.keychainAnchor = $0 }
        trial.isDevelopmentBuild = { false }
    }

    /// Points the license store at the scripted keychain and server.
    ///
    /// - Parameter licensing: The licensing objects to script.
    private func scriptLicenseStore(of licensing: ZonesLicensing) {
        let store = licensing.store
        store.readActivation = { [unowned self] in self.activation }
        store.writeActivation = { [unowned self] in self.activation = $0 }
        store.machineName = { Self.machineName }

        store.transport = { [unowned self] request, completion in
            self.answer(request, completion: completion)
        }
    }

    /// Points the reminder at the scripted permission and notification centre.
    ///
    /// - Parameter licensing: The licensing objects to script.
    private func scriptReminder(of licensing: ZonesLicensing) {
        let reminder = licensing.reminder
        reminder.isBundledApp = { false }

        reminder.authorize = { [unowned self] done in
            self.authorizationRequestCount += 1
            done(self.isNotificationAllowed)
        }

        reminder.post = { [unowned self] in self.postedMoments.append($0) }
    }

    /// The scripted license server: notes the request and answers at once.
    ///
    /// - Parameters:
    ///   - request: The request the store sent.
    ///   - completion: Given the scripted answer's bytes, or an error when the
    ///     server is scripted as out of reach.
    private func answer(_ request: URLRequest, completion: (Data?, Error?) -> Void) {
        requests.append(request)

        guard let serverAnswer,
              let body = try? JSONSerialization.data(withJSONObject: serverAnswer)
        else {
            completion(nil, URLError(.notConnectedToInternet))

            return
        }

        completion(body, nil)
    }
}
