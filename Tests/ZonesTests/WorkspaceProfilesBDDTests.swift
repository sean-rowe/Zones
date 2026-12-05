import XCTest
@testable import ZonesCore

/// ZONES-218: workspace profiles, scenario by scenario.
final class WorkspaceProfilesBDDTests: BDDTestCase {
    private var steps: WorkspaceProfileSteps?

    /// Called before each scenario: the previous scenario's world is torn
    /// down first, so none of its files outlive it.
    override func registerSteps() {
        self.steps?.tearDown()

        let steps = WorkspaceProfileSteps()
        steps.register(in: registry)
        self.steps = steps
    }

    override func tearDown() {
        steps?.tearDown()
        steps = nil
        super.tearDown()
    }

    func testWorkspaceProfiles() {
        runFeature("workspace_profiles")
    }
}
