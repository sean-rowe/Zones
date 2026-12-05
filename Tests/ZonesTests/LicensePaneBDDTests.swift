import XCTest
@testable import ZonesCore

final class LicensePaneBDDTests: BDDTestCase {
    private var steps: LicensePaneSteps!

    override func registerSteps() {
        steps = LicensePaneSteps()
        steps.register(in: registry)
    }

    func testLicensePane() {
        runFeature("license_pane")
    }
}
