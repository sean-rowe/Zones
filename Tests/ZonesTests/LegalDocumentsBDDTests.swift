import XCTest
@testable import ZonesCore

final class LegalDocumentsBDDTests: BDDTestCase {
    private var steps: LegalDocumentsSteps!

    /// Runs before every scenario, so the previous scenario's steps are
    /// torn down first: otherwise only the last scenario's are.
    override func registerSteps() {
        steps?.tearDown()
        steps = LegalDocumentsSteps()
        steps.register(in: registry)
    }

    override func tearDown() {
        steps?.tearDown()
        super.tearDown()
    }

    func testLegalDocuments() {
        runFeature("legal_documents")
    }
}
