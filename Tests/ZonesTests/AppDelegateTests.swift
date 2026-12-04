import AppKit
import XCTest
@testable import ZonesCore

/// What the app does at launch, around the offer to move to /Applications.
final class AppDelegateTests: XCTestCase {
    private var delegate: AppDelegate!
    private var startCount = 0
    private var relaunchFailed: (() -> Void)?

    override func setUp() {
        super.setUp()

        // The delegate sets the activation policy, which needs an application.
        _ = NSApplication.shared
        startCount = 0
        relaunchFailed = nil
        delegate = AppDelegate()
        delegate.startApp = { [unowned self] in self.startCount += 1 }
    }

    /// Run the launch with a stand-in for the move offer.
    ///
    /// - Parameter moved: What the offer reports about the app having moved.
    private func launch(moved: Bool) {
        delegate.offerMove = { [unowned self] onRelaunchFailed in
            self.relaunchFailed = onRelaunchFailed

            return moved
        }

        delegate.applicationDidFinishLaunching(
            Notification(name: NSApplication.didFinishLaunchingNotification)
        )
    }

    func testQuittingFinishesThePendingWrites() {
        var finishCount = 0
        delegate.finishApp = { finishCount += 1 }

        delegate.applicationWillTerminate(Notification(name: NSApplication.willTerminateNotification))

        XCTAssertEqual(finishCount, 1)
    }

    func testAnAppThatDidNotMoveStarts() {
        launch(moved: false)

        XCTAssertEqual(startCount, 1)
    }

    func testAnAppThatMovedLeavesStartingToTheInstalledCopy() {
        launch(moved: true)

        XCTAssertEqual(startCount, 0)
    }

    func testAnAppWhoseInstalledCopyFailedToLaunchStartsAfterAll() throws {
        launch(moved: true)

        try XCTUnwrap(relaunchFailed)()

        XCTAssertEqual(startCount, 1)
    }

    func testAFailedRelaunchTellsTheUserThenHandsBackWithoutQuitting() {
        var events: [String] = []

        MoveToApplications.finishRelaunch(
            failure: "no such app",
            onFailure: { events.append("resumed") },
            report: { _, _ in events.append("reported") },
            terminate: { events.append("quit") }
        )

        XCTAssertEqual(events, ["reported", "resumed"])
    }

    func testASuccessfulRelaunchQuitsThisCopy() {
        var events: [String] = []

        MoveToApplications.finishRelaunch(
            failure: nil,
            onFailure: { events.append("resumed") },
            report: { _, _ in events.append("reported") },
            terminate: { events.append("quit") }
        )

        XCTAssertEqual(events, ["quit"])
    }
}
