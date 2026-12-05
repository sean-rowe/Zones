import XCTest
@testable import ZonesCore

final class LicenseValidationBDDTests: BDDTestCase {
    private var steps: LicenseValidationSteps!

    override func registerSteps() {
        steps = LicenseValidationSteps()
        steps.register(in: registry)
    }

    func testLicenseValidation() {
        runFeature("license_validation")
    }
}
