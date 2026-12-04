import XCTest
@testable import ZonesCore

final class ZoneMemoryBDDTests: BDDTestCase {
    private var steps: ZoneMemorySteps!

    /// Runs before every scenario, so the previous scenario's steps are
    /// torn down first: otherwise only the last scenario's are.
    override func registerSteps() {
        steps?.tearDown()
        steps = ZoneMemorySteps()
        steps.register(in: registry)
    }

    override func tearDown() {
        steps?.tearDown()
        super.tearDown()
    }

    func testZoneMemory() {
        runFeature("zone_memory")
    }
}
