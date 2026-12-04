import XCTest
@testable import ZonesCore

final class SparkleUpdaterBDDTests: BDDTestCase {
    private var steps: SparkleUpdaterSteps!

    /// Runs before every scenario, so the previous scenario's steps are
    /// torn down first: otherwise only the last scenario's are.
    override func registerSteps() {
        steps?.tearDown()
        steps = SparkleUpdaterSteps()
        steps.register(in: registry)
    }

    override func tearDown() {
        steps?.tearDown()
        super.tearDown()
    }

    func testSparkleUpdater() {
        runFeature("sparkle_updater")
    }
}
