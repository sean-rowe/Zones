import AppKit

/// PineOS's three button styles: grey preset, grey cancel, blue action.
final class ToolbarButton: NSButton {

    /// Which of PineOS's looks the button takes.
    enum Style {
        /// Grey, lightens under the pointer. Presets and the gap steppers.
        case preset
        /// Grey, does not react to the pointer.
        case cancel
        /// Blue, lightens under the pointer. The one that commits.
        case action
    }

    /// Sizes taken from PineOS's toolbar.
    private enum Metrics {
        static let height: CGFloat = 28
        static let fontSize: CGFloat = 13
        static let cornerRadius: CGFloat = 4
        static let borderWidth: CGFloat = 1
        /// Space either side of a preset's title.
        static let presetPadding: CGFloat = 12
        /// Space either side of Cancel's and Apply's titles, which are wider set.
        static let commandPadding: CGFloat = 16
    }

    /// Colours taken from PineOS's toolbar.
    private enum Palette {
        static let actionFill = NSColor(srgbRed: 40 / 255, green: 120 / 255, blue: 220 / 255, alpha: 0.9)
        static let actionHoverFill = NSColor(srgbRed: 60 / 255, green: 140 / 255, blue: 240 / 255, alpha: 0.9)
        static let neutralFill = NSColor(white: 60 / 255, alpha: 0.9)
        static let presetHoverFill = NSColor(white: 80 / 255, alpha: 0.9)
        static let border = NSColor(white: 1, alpha: 0.2)
    }

    /// The look chosen at creation.
    private let style: Style

    /// What a click does.
    private let handler: () -> Void

    /// Whether the pointer is over the button; drives the hover colour.
    private var isHovering = false {
        didSet {
            updateColors()
        }
    }

    /// Create a toolbar button.
    ///
    /// - Parameters:
    ///   - title: The button's label.
    ///   - style: Which of PineOS's looks it takes.
    ///   - handler: What a click does.
    init(title: String, style: Style, handler: @escaping () -> Void) {
        self.style = style
        self.handler = handler
        super.init(frame: .zero)
        isBordered = false
        wantsLayer = true
        layer?.cornerRadius = Metrics.cornerRadius

        attributedTitle = NSAttributedString(string: title, attributes: [
            .font: NSFont.systemFont(ofSize: Metrics.fontSize),
            .foregroundColor: NSColor.white,
        ])

        target = self
        action = #selector(fire)
        updateColors()

        addTrackingArea(NSTrackingArea(rect: .zero,
                                       options: [.mouseEnteredAndExited, .activeAlways, .inVisibleRect],
                                       owner: self))
    }

    /// Buttons are only ever built in code, so decoding one always fails.
    ///
    /// - Parameter coder: Unused.
    @available(*, unavailable)
    required init?(coder: NSCoder) {
        return nil
    }

    /// The title's width plus the style's padding, at PineOS's fixed height.
    override var intrinsicContentSize: NSSize {
        let text = attributedTitle.size()
        let padding = style == .preset ? Metrics.presetPadding : Metrics.commandPadding

        return NSSize(width: ceil(text.width) + padding * 2, height: Metrics.height)
    }

    /// Start showing the hover colour.
    ///
    /// - Parameter event: The tracking event.
    override func mouseEntered(with event: NSEvent) {
        isHovering = true
    }

    /// Stop showing the hover colour.
    ///
    /// - Parameter event: The tracking event.
    override func mouseExited(with event: NSEvent) {
        isHovering = false
    }

    /// The button's own action: run the handler it was created with.
    @objc private func fire() {
        handler()
    }

    /// Paint the layer for the current style and hover state.
    private func updateColors() {
        switch style {
        case .action:
            let fill = isHovering ? Palette.actionHoverFill : Palette.actionFill
            layer?.backgroundColor = fill.cgColor
            layer?.borderWidth = 0
        case .preset, .cancel:
            // Cancel stays flat under the pointer, as on PineOS.
            let fill = (isHovering && style == .preset) ? Palette.presetHoverFill : Palette.neutralFill
            layer?.backgroundColor = fill.cgColor
            layer?.borderWidth = Metrics.borderWidth
            layer?.borderColor = Palette.border.cgColor
        }
    }
}
