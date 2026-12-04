import Foundation

/// Facts about the process the code is running in.
public enum RuntimeEnvironment {
    /// The class every XCTest bundle loads, and nothing else does.
    private static let testCaseClassName = "XCTestCase"

    /// Whether this process is a test run.
    ///
    /// The keychain, the notification centre and the trial exemption all
    /// belong to the real app: a test that touched them would read and write
    /// the developer's own license and trial.
    public static var isRunningTests: Bool {
        NSClassFromString(testCaseClassName) != nil
    }
}
