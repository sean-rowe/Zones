import AppKit

/// Explains why Zones needs Accessibility and sends the user to the pane.
///
/// Zones asks for exactly one permission. Tack also needs Screen Recording for
/// its tab-hover thumbnails; Zones has no equivalent surface, so this window is
/// the whole permission story and can afford to be clear rather than terse.
public final class PermissionWindowController: NSWindowController {
    /// Return, so the keyboard's main key presses Open System Settings.
    private static let defaultButtonKeyEquivalent = "\r"

    /// The window's fixed layout, in points from its bottom-left corner.
    private enum Metrics {
        static let contentSize = NSSize(width: 460, height: 260)
        static let headingFrame = NSRect(x: 24, y: 196, width: 412, height: 24)
        static let bodyFrame = NSRect(x: 24, y: 92, width: 412, height: 96)
        static let openSettingsButtonFrame = NSRect(x: 254, y: 24, width: 182, height: 32)
        static let laterButtonFrame = NSRect(x: 166, y: 24, width: 80, height: 32)
        static let headingFontSize: CGFloat = 16
        static let bodyFontSize: CGFloat = 12
    }

    private let permission: AccessibilityPermission

    /// Build the explanation window without showing it.
    ///
    /// - Parameter permission: What the window asks for trust through and
    ///   opens System Settings with.
    public init(permission: AccessibilityPermission = .shared) {
        self.permission = permission

        let window = NSWindow(
            contentRect: NSRect(origin: .zero, size: Metrics.contentSize),
            styleMask: [.titled, .closable],
            backing: .buffered,
            defer: false
        )

        window.title = "Zones needs Accessibility"
        window.center()
        super.init(window: window)
        window.contentView = makeContentView()
    }

    /// The window is only ever built in code, so decoding one yields nothing.
    ///
    /// - Parameter coder: The archive, which is not read.
    @available(*, unavailable)
    required init?(coder: NSCoder) {
        return nil
    }

    /// Bring the window in front of whatever the user is doing. Zones is an
    /// accessory app, so without activating it the window can open behind.
    public func present() {
        NSApplication.shared.activate(ignoringOtherApps: true)
        showWindow(nil)
        window?.makeKeyAndOrderFront(nil)
    }

    /// Build the window's contents: a heading, the explanation and the two
    /// buttons.
    ///
    /// - Returns: The view to use as the window's content.
    private func makeContentView() -> NSView {
        let container = NSView(frame: NSRect(origin: .zero, size: Metrics.contentSize))

        let heading = NSTextField(labelWithString: "Zones needs Accessibility access")
        heading.font = .systemFont(ofSize: Metrics.headingFontSize, weight: .semibold)
        heading.frame = Metrics.headingFrame

        let body = NSTextField(wrappingLabelWithString:
            "Zones moves and resizes the windows of other applications when you drop "
            + "them into a zone. macOS only allows that with Accessibility access.\n\n"
            + "Zones asks for no other permission. It does not record your screen and "
            + "does not read window contents.")

        body.font = .systemFont(ofSize: Metrics.bodyFontSize)
        body.textColor = .secondaryLabelColor
        body.frame = Metrics.bodyFrame

        let open = NSButton(title: "Open System Settings", target: self,
                            action: #selector(openSettings))
        open.bezelStyle = .rounded
        open.keyEquivalent = Self.defaultButtonKeyEquivalent
        open.frame = Metrics.openSettingsButtonFrame

        let later = NSButton(title: "Later", target: self, action: #selector(dismiss))
        later.bezelStyle = .rounded
        later.frame = Metrics.laterButtonFrame

        for subview in [heading, body, open, later] {
            container.addSubview(subview)
        }

        return container
    }

    /// The Open System Settings button: ask for trust, then show the pane.
    @objc private func openSettings() {
        // Prompt first: on a first run this is the dialog that actually adds
        // Zones to the Accessibility list, so the pane has a row to toggle.
        permission.requestTrust()
        permission.openSystemSettings()
    }

    /// The Later button: close the window and leave the permission ungranted.
    @objc private func dismiss() {
        window?.close()
    }
}
