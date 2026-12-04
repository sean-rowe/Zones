import PinyridgeLicensing
import XCTest
@testable import ZonesCore

/// Zones' side of licensing: how its one store, trial clock and reminder are
/// wired together, and the gate in Zones' own word. The clock, the server
/// exchange and the reminder schedule themselves are tested in the package.
final class ZonesLicensingTests: XCTestCase {
    /// How many days the Zones trial lasts.
    private static let trialLengthDays = 14

    /// Makes scripted licensing and removes its defaults when the test ends.
    ///
    /// - Returns: The fixture.
    /// - Throws: When the defaults suite cannot be created.
    private func makeFixture() throws -> LicensingFixture {
        let fixture = try LicensingFixture()
        addTeardownBlock { fixture.tearDown() }

        return fixture
    }

    /// The three objects describe the same product.
    func testEveryPartIsMadeForZones() throws {
        let licensing = try makeFixture().licensing

        XCTAssertEqual(licensing.product, .zones)
        XCTAssertEqual(licensing.store.product, .zones)
        XCTAssertEqual(licensing.trialManager.product, .zones)
        XCTAssertEqual(licensing.reminder.product, .zones)
    }

    /// Snapping is allowed through the trial and stops when it runs out.
    func testSnappingIsAllowedUntilTheTrialRunsOut() throws {
        let fixture = try makeFixture()
        let trial = fixture.licensing.trialManager

        XCTAssertEqual(trial.state, .trial(daysRemaining: Self.trialLengthDays))
        XCTAssertTrue(trial.canSnap)

        fixture.advance(days: Self.trialLengthDays + 1)

        XCTAssertEqual(trial.state, .trialExpired)
        XCTAssertFalse(trial.canSnap, "an expired trial must block snapping")
    }

    /// The menu line names Zones and quotes no price.
    func testTheMenuLineOffersZonesWithoutAPrice() throws {
        let fixture = try makeFixture()
        let trial = fixture.licensing.trialManager

        XCTAssertEqual(trial.menuLine, "Trial: 14 days left")

        fixture.advance(days: Self.trialLengthDays - 1)
        XCTAssertEqual(trial.menuLine, "Trial ends tomorrow — Buy Zones…")

        fixture.advance(days: 1)
        XCTAssertEqual(trial.menuLine, "Trial expired — Buy Zones…")
    }

    /// The trial clock asks the same store the app activates through.
    func testAnActivationInTheStoreLicensesTheTrialClock() throws {
        let fixture = try makeFixture()
        let trial = fixture.licensing.trialManager
        fixture.expireTrial()
        XCTAssertFalse(trial.canSnap)

        fixture.activation = LicenseStore.Activation(key: "ZONE-ABCD-EF23-4567", instanceID: "inst_1")

        XCTAssertEqual(trial.state, .licensed)
        XCTAssertTrue(trial.canSnap)
        XCTAssertNil(trial.menuLine)
    }

    /// Zones opts in to the exemption, so the Mac it is built on never expires.
    func testADevelopmentBuildIsNeverBlockedByAnExpiredTrial() throws {
        let fixture = try makeFixture()
        let trial = fixture.licensing.trialManager
        fixture.expireTrial()
        XCTAssertFalse(trial.canSnap)

        trial.isDevelopmentBuild = { true }

        XCTAssertEqual(trial.state, .licensed)
        XCTAssertTrue(trial.canSnap)
    }

    /// A test run is not a development build, so the clock stays testable.
    func testATestRunHasTheTrialClockEnforced() {
        let trial = ZonesLicensing().trialManager

        XCTAssertFalse(trial.isDevelopmentBuild())
    }

    /// The clock is kept in the defaults the licensing was given, under
    /// Zones' keys, not in the standard ones.
    func testTheTrialClockLivesInTheGivenDefaults() throws {
        let fixture = try makeFixture()
        fixture.advance(days: 2)
        _ = fixture.licensing.trialManager.state

        XCTAssertNotNil(fixture.defaults.object(forKey: "ZonesTrialAnchor"))
        XCTAssertEqual(fixture.defaults.integer(forKey: "ZonesTrialDaysUsed"), 0)

        fixture.advance(days: 2)
        _ = fixture.licensing.trialManager.state

        XCTAssertEqual(fixture.defaults.integer(forKey: "ZonesTrialDaysUsed"), 2)
    }

    /// Each milestone is delivered once and recorded under Zones' key.
    func testADueReminderIsDeliveredOncePerMilestone() throws {
        let fixture = try makeFixture()
        fixture.licensing.deliverDueReminder()
        XCTAssertEqual(fixture.postedMoments, [], "nothing to say with fourteen days left")
        XCTAssertEqual(fixture.authorizationRequestCount, 0, "permission is asked for only when there is something to say")

        fixture.advance(days: Self.trialLengthDays - 3)
        fixture.licensing.deliverDueReminder()
        fixture.licensing.deliverDueReminder()
        XCTAssertEqual(fixture.postedMoments, [.threeDaysLeft])

        fixture.advance(days: 3)
        fixture.licensing.deliverDueReminder()
        fixture.licensing.deliverDueReminder()
        XCTAssertEqual(fixture.postedMoments, [.threeDaysLeft, .expired])

        let recorded = Set(fixture.defaults.stringArray(forKey: "ZonesTrialRemindersSent") ?? [])
        XCTAssertEqual(recorded, ["trial-3", "trial-expired"])
    }

    /// A reminder refused while notifications are off is offered again.
    func testAReminderThatCouldNotBePostedIsOfferedAgain() throws {
        let fixture = try makeFixture()
        fixture.expireTrial()
        fixture.isNotificationAllowed = false

        fixture.licensing.deliverDueReminder()
        fixture.licensing.deliverDueReminder()
        XCTAssertEqual(fixture.postedMoments, [])
        XCTAssertEqual(fixture.authorizationRequestCount, 2, "a refused reminder is not marked as sent")

        fixture.isNotificationAllowed = true
        fixture.licensing.deliverDueReminder()
        fixture.licensing.deliverDueReminder()
        XCTAssertEqual(fixture.postedMoments, [.expired])
    }

    /// Nothing is said to someone who has bought Zones.
    func testALicensedInstallIsNeverReminded() throws {
        let fixture = try makeFixture()
        fixture.activation = LicenseStore.Activation(key: "ZONE-ABCD-EF23-4567", instanceID: "inst_1")
        fixture.expireTrial()

        fixture.licensing.deliverDueReminder()

        XCTAssertEqual(fixture.postedMoments, [])
    }

    /// Without the seams scripted, a test run still reaches neither the
    /// keychain nor the notification centre.
    func testUnscriptedLicensingStaysInsideTheProcessUnderTests() throws {
        let defaults = try makeFixture().defaults
        let licensing = ZonesLicensing(defaults: defaults)

        XCTAssertFalse(licensing.store.isActivated)
        XCTAssertNil(licensing.trialManager.readKeychainAnchor())
        XCTAssertFalse(licensing.reminder.isBundledApp())

        defaults.set(Self.trialLengthDays, forKey: "ZonesTrialDaysUsed")
        XCTAssertEqual(licensing.trialManager.state, .trialExpired)
        licensing.deliverDueReminder()

        XCTAssertNil(defaults.stringArray(forKey: "ZonesTrialRemindersSent"),
                     "with no application bundle nothing is posted, so nothing is recorded")
    }
}
