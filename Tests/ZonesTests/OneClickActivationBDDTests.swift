import XCTest
@testable import ZonesCore

final class OneClickActivationBDDTests: BDDTestCase {
    private var steps: OneClickActivationSteps!

    override func registerSteps() {
        steps = OneClickActivationSteps()
        steps.register(in: registry)
    }

    func testOneClickActivation() {
        runFeature("one_click_activation")
    }
}
