import AppKit

/// Shown once, on first run, before the permission ask.
///
/// The flow comes from Tack; the words are Zones' own. It exists so the
/// Accessibility prompt arrives with context rather than as a bare system
/// dialog the user has no reason to trust.
public final class OnboardingWindowController: NSWindowController, NSWindowDelegate {
    /// The defaults key recording that onboarding has been seen.
    private static let hasRunKey = "com.pinyridgelabs.Zones.hasCompletedOnboarding"

    /// Return, so the keyboard's main key presses Continue.
    private static let defaultButtonKeyEquivalent = "\r"

    /// The window's fixed layout, in points from its bottom-left corner.
    private enum Metrics {
        static let contentSize = NSSize(width: 480, height: 300)
        static let headingFrame = NSRect(x: 24, y: 238, width: 432, height: 26)
        static let bodyFrame = NSRect(x: 24, y: 120, width: 432, height: 108)
        static let continueButtonFrame = NSRect(x: 356, y: 24, width: 100, height: 32)
        static let headingFontSize: CGFloat = 17
        static let bodyFontSize: CGFloat = 12
    }

    private let defaults: UserDefaults
    private var onFinish: (() -> Void)?

    /// Build the welcome window without showing it.
    ///
    /// - Parameter defaults: Where "onboarding has been seen" is recorded.
    public init(defaults: UserDefaults = .standard) {
        self.defaults = defaults

        let window = NSWindow(
            contentRect: NSRect(origin: .zero, size: Metrics.contentSize),
            styleMask: [.titled, .closable],
            backing: .buffered,
            defer: false
        )

        window.title = "Welcome to Zones"
        window.center()
        super.init(window: window)
        window.delegate = self
        window.contentView = makeContentView()
    }

    /// The window is only ever built in code, so decoding one yields nothing.
    ///
    /// - Parameter coder: The archive, which is not read.
    @available(*, unavailable)
    required init?(coder: NSCoder) {
        return nil
    }

    /// Whether onboarding still needs to run.
    public var isPending: Bool {
        !defaults.bool(forKey: Self.hasRunKey)
    }

    /// Show the welcome window on a first run, and carry on with startup
    /// once it closes; on any later run, carry on straight away.
    ///
    /// - Parameter finish: The rest of startup. Called exactly once.
    public func presentIfNeeded(then finish: @escaping () -> Void) {
        guard isPending else {
            finish()

            return
        }

        onFinish = finish
        NSApplication.shared.activate(ignoringOtherApps: true)
        showWindow(nil)
        window?.makeKeyAndOrderFront(nil)
    }

    /// Build the window's contents: a heading, the explanation and Continue.
    ///
    /// - Returns: The view to use as the window's content.
    private func makeContentView() -> NSView {
        let container = NSView(frame: NSRect(origin: .zero, size: Metrics.contentSize))

        let heading = NSTextField(labelWithString: "Snap windows into your own layouts")
        heading.font = .systemFont(ofSize: Metrics.headingFontSize, weight: .semibold)
        heading.frame = Metrics.headingFrame

        let body = NSTextField(wrappingLabelWithString:
            "Build a layout of zones for each display, then drag any window while "
            + "holding Shift. The zones light up, and dropping the window snaps it "
            + "into the one under your cursor.\n\n"
            + "Zones needs Accessibility access to move other applications' windows. "
            + "That is the only permission it asks for.")

        body.font = .systemFont(ofSize: Metrics.bodyFontSize)
        body.textColor = .secondaryLabelColor
        body.frame = Metrics.bodyFrame

        let next = NSButton(title: "Continue", target: self, action: #selector(finish))
        next.bezelStyle = .rounded
        next.keyEquivalent = Self.defaultButtonKeyEquivalent
        next.frame = Metrics.continueButtonFrame

        for subview in [heading, body, next] {
            container.addSubview(subview)
        }

        return container
    }

    /// The Continue button: close the window, which is what continues startup.
    @objc private func finish() {
        window?.close()
    }

    /// Closing the window by any route continues startup.
    ///
    /// Routing both the Continue button and the red close button through here
    /// is deliberate: an earlier version only continued from the button, so
    /// closing the window left the app running with no status item and no way
    /// to reach it.
    ///
    /// - Parameter notification: The window's will-close notification.
    public func windowWillClose(_ notification: Notification) {
        // Record completion here rather than in finish(), so closing with the
        // red button also counts. Persisting only on the Continue button meant
        // a user who closed the window was shown onboarding again every launch.
        defaults.set(true, forKey: Self.hasRunKey)

        let finish = onFinish
        onFinish = nil
        finish?()
    }
}
