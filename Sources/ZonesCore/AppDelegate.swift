import AppKit

/// Process lifecycle only. Everything else belongs to `ZonesController`.
public final class AppDelegate: NSObject, NSApplicationDelegate {
    private let controller: ZonesController

    /// Seam: offers the move to /Applications and says whether the app moved.
    /// The closure it is given runs if the moved copy then fails to start.
    var offerMove: (@escaping () -> Void) -> Bool = { onRelaunchFailed in
        MoveToApplications.offerMoveIfNeeded(onRelaunchFailed: onRelaunchFailed)
    }

    /// Seam: starts the app's work. The controller's `start()` by default.
    lazy var startApp: () -> Void = { [controller] in controller.start() }

    /// Seam: finishes the app's work as it quits. The controller's
    /// `finishPendingWrites()` by default.
    lazy var finishApp: () -> Void = { [controller] in controller.finishPendingWrites() }

    /// Seam: answers a link the app was opened with. The controller's
    /// `handleLink(_:)` by default.
    lazy var openLink: (URL) -> Void = { [controller] in controller.handleLink($0) }

    /// Hold the controller that does the app's actual work.
    ///
    /// - Parameter controller: The controller to start once the app has launched.
    public init(controller: ZonesController = ZonesController()) {
        self.controller = controller
        super.init()
    }

    /// Become a menu bar app, offer the move to /Applications, then start.
    ///
    /// - Parameter notification: The did-finish-launching notification.
    public func applicationDidFinishLaunching(_ notification: Notification) {
        // Accessory: menu bar only, no Dock icon, and the app never steals focus
        // on launch. LSUIElement in Info.plist says the same for a bundled build;
        // setting it here covers `swift run` during development too.
        NSApplication.shared.setActivationPolicy(.accessory)

        // Offer the move before anything else: an Accessibility grant made from
        // a translocated path does not survive the move, so asking afterwards
        // would make the user grant it twice.
        //
        // A copy that has just moved itself does not start: the installed copy
        // is launching and this one quits as soon as it is up. Starting here
        // put a second icon in the menu bar and could ask for Accessibility
        // from the very path that was being left.
        //
        // If the installed copy fails to launch, this one is all the user
        // has, so it starts after all.
        let hasMoved = offerMove { [weak self] in
            self?.startApp()
        }

        guard !hasMoved else {
            return
        }

        startApp()
    }

    /// zones:// links: the thanks page's one-click activation.
    ///
    /// - Parameters:
    ///   - application: The app.
    ///   - urls: The links it was opened with.
    public func application(_ application: NSApplication, open urls: [URL]) {
        for url in urls {
            openLink(url)
        }
    }

    /// Lets writes still in flight reach the disk before the process ends.
    ///
    /// - Parameter notification: The will-terminate notification.
    public func applicationWillTerminate(_ notification: Notification) {
        finishApp()
    }
}
