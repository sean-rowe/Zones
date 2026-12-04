import AppKit

/// Says why nothing is happening when an expired trial blocks a drag.
///
/// Without it the only symptom is a drag that shows no zones and snaps
/// nowhere. A small banner appears at the top of the display under the
/// pointer, at most once per drag, and takes no clicks or focus.
public final class TrialExpiredNotice {
    public static let title = "Your Zones trial has ended"
    public static let detail = "Zone snapping is off. Choose Buy Zones… from the menu bar icon to turn it back on."

    /// The banner's measurements, in points.
    private enum Metrics {
        static let titleFontSize: CGFloat = 15
        static let detailFontSize: CGFloat = 13
        static let detailOpacity: CGFloat = 0.85
        static let inset = CGSize(width: 22, height: 14)
        static let lineSpacing: CGFloat = 4
        static let cornerRadius: CGFloat = 12
        /// The gap between the banner and the top of the usable screen.
        static let topMargin: CGFloat = 48
    }

    /// How long the banner stays up, in seconds.
    public var displayDuration: TimeInterval = 4

    /// Seam: tests count presentations instead of putting a window on screen.
    public lazy var present: (CGPoint) -> Void = { [weak self] location in
        self?.showBanner(near: location)
    }

    private var hasShownThisDrag = false
    private(set) var panel: NSPanel?
    private var hideWork: DispatchWorkItem?

    /// Makes one with the real clock, stores and network; tests swap the seams.
    public init() {}

    /// A new drag may show the banner again.
    public func dragBegan() {
        hasShownThisDrag = false
    }

    /// Called for every blocked drag event. Shows the banner the first time
    /// the user asks for zones during this drag.
    ///
    /// - Parameters:
    ///   - isActivated: Whether the user is asking for zones at this moment.
    ///   - location: The pointer, in CG coordinates.
    /// - Returns: Whether the banner was shown by this call.
    @discardableResult
    public func dragBlocked(isActivated: Bool, at location: CGPoint) -> Bool {
        guard isActivated, !hasShownThisDrag else {
            return false
        }

        hasShownThisDrag = true
        ZonesLog.info("Trial", "drag blocked: trial expired and no license")
        present(location)

        return true
    }

    /// Takes the banner down, if it is up.
    public func hide() {
        hideWork?.cancel()
        hideWork = nil
        panel?.orderOut(nil)
        panel = nil
    }

    // MARK: - Banner

    /// Puts the banner at the top of the display under the pointer and
    /// schedules it to go away.
    ///
    /// - Parameter cgLocation: The pointer, in CG coordinates.
    private func showBanner(near cgLocation: CGPoint) {
        hide()

        let pointer = CoordinateConverter.cgToAppKit(cgLocation)
        let screens = NSScreen.screens

        guard let screen = screens.first(where: { NSMouseInRect(pointer, $0.frame, false) })
            ?? screens.first else {
            return
        }

        let content = Self.makeContentView()
        let visible = screen.visibleFrame
        let origin = CGPoint(x: visible.midX - content.frame.width / 2,
                             y: visible.maxY - content.frame.height - Metrics.topMargin)
        let panel = Self.makePanel(frame: NSRect(origin: origin, size: content.frame.size))
        panel.contentView = content
        panel.orderFrontRegardless()
        self.panel = panel

        let work = DispatchWorkItem { [weak self] in self?.hide() }
        hideWork = work
        DispatchQueue.main.asyncAfter(deadline: .now() + displayDuration, execute: work)
    }

    /// Builds the banner's two lines on their dark backing.
    ///
    /// Laid out by hand: the labels' own sizes decide the banner's, so a long
    /// line can never be squeezed or clipped.
    ///
    /// - Returns: The view, sized to fit its text.
    private static func makeContentView() -> NSView {
        let titleLabel = NSTextField(labelWithString: title)
        titleLabel.font = .systemFont(ofSize: Metrics.titleFontSize, weight: .semibold)
        titleLabel.textColor = .white

        let detailLabel = NSTextField(labelWithString: detail)
        detailLabel.font = .systemFont(ofSize: Metrics.detailFontSize)
        detailLabel.textColor = NSColor.white.withAlphaComponent(Metrics.detailOpacity)

        let inset = Metrics.inset
        let titleSize = titleLabel.intrinsicContentSize
        let detailSize = detailLabel.intrinsicContentSize
        let textHeight = titleSize.height + Metrics.lineSpacing + detailSize.height
        let size = CGSize(width: ceil(max(titleSize.width, detailSize.width)) + inset.width * 2,
                          height: ceil(textHeight) + inset.height * 2)

        detailLabel.frame = CGRect(x: (size.width - detailSize.width) / 2, y: inset.height,
                                   width: detailSize.width, height: detailSize.height)

        titleLabel.frame = CGRect(x: (size.width - titleSize.width) / 2,
                                  y: inset.height + detailSize.height + Metrics.lineSpacing,
                                  width: titleSize.width, height: titleSize.height)

        let background = NSVisualEffectView(frame: CGRect(origin: .zero, size: size))
        background.appearance = NSAppearance(named: .darkAqua)
        background.material = .hudWindow
        background.state = .active
        background.wantsLayer = true
        background.layer?.cornerRadius = Metrics.cornerRadius
        background.layer?.masksToBounds = true
        background.addSubview(titleLabel)
        background.addSubview(detailLabel)

        return background
    }

    /// Builds the window the banner sits in: above everything, on every
    /// Space, and taking no clicks or focus.
    ///
    /// - Parameter frame: Where the banner goes, in AppKit screen coordinates.
    /// - Returns: The panel, not yet on screen.
    private static func makePanel(frame: NSRect) -> NSPanel {
        let panel = NSPanel(contentRect: frame, styleMask: [.borderless, .nonactivatingPanel],
                            backing: .buffered, defer: false)
        panel.isOpaque = false
        panel.backgroundColor = .clear
        panel.hasShadow = true
        panel.level = .statusBar
        panel.ignoresMouseEvents = true
        panel.isReleasedWhenClosed = false
        panel.collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary, .transient]

        return panel
    }
}
