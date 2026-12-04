import AppKit

/// One tab of the Settings window.
///
/// Panes are built once and kept for the life of the window, so each must be
/// able to re-read what it shows: a setting can change while the window is
/// closed (the zone editor, another copy of the defaults), and a pane that
/// only read at construction would show the stale value.
protocol SettingsPane: NSView {
    /// The tab's label.
    var title: String { get }

    /// Re-reads every control's value from the settings.
    func reloadFromSettings()
}

/// Building blocks shared by the panes, so they line up with each other.
enum SettingsLayout {
    /// Points between a pane's edge and its content.
    static let margin: CGFloat = 20

    /// Points between rows inside a section.
    static let rowSpacing: CGFloat = 8

    /// Points between a row's label and its control.
    static let labelSpacing: CGFloat = 8

    /// Extra points above a section header, so sections read as separate.
    static let sectionSpacing: CGFloat = 16

    /// Width of the label column, so the controls of a section line up.
    static let labelWidth: CGFloat = 190

    /// Size of a section header.
    static let headerFontSize: CGFloat = 13

    /// Size of explanatory text under a control.
    static let noteFontSize: CGFloat = 11

    /// Widest an explanatory note wraps to.
    static let noteWidth: CGFloat = 400

    /// A bold section title.
    ///
    /// - Parameter text: The title.
    /// - Returns: The label.
    static func header(_ text: String) -> NSTextField {
        let label = NSTextField(labelWithString: text)
        label.font = .systemFont(ofSize: headerFontSize, weight: .semibold)

        return label
    }

    /// Small secondary text explaining the control above it.
    ///
    /// - Parameter text: The explanation.
    /// - Returns: The wrapping label.
    static func note(_ text: String) -> NSTextField {
        let label = NSTextField(wrappingLabelWithString: text)
        label.font = .systemFont(ofSize: noteFontSize)
        label.textColor = .secondaryLabelColor
        label.preferredMaxLayoutWidth = noteWidth

        return label
    }

    /// A label and its control side by side, the label right-aligned in a
    /// fixed-width column.
    ///
    /// - Parameters:
    ///   - text: The label.
    ///   - control: The control it names.
    /// - Returns: The row.
    static func row(_ text: String, _ control: NSView) -> NSStackView {
        let label = NSTextField(labelWithString: text)
        label.alignment = .right
        label.translatesAutoresizingMaskIntoConstraints = false
        label.widthAnchor.constraint(equalToConstant: labelWidth).isActive = true

        let row = NSStackView(views: [label, control])
        row.orientation = .horizontal
        row.spacing = labelSpacing
        row.alignment = .firstBaseline

        return row
    }

    /// Stacks a pane's rows top-down inside it, pinned to its top and sides.
    ///
    /// - Parameters:
    ///   - views: The rows, headers and notes, in order.
    ///   - pane: The pane to fill.
    static func fill(_ pane: NSView, with views: [NSView]) {
        let stack = NSStackView(views: views)
        stack.orientation = .vertical
        stack.alignment = .leading
        stack.spacing = rowSpacing
        stack.translatesAutoresizingMaskIntoConstraints = false
        pane.addSubview(stack)

        NSLayoutConstraint.activate([
            stack.topAnchor.constraint(equalTo: pane.topAnchor, constant: margin),
            stack.leadingAnchor.constraint(equalTo: pane.leadingAnchor, constant: margin),
            stack.trailingAnchor.constraint(lessThanOrEqualTo: pane.trailingAnchor, constant: -margin),
            stack.bottomAnchor.constraint(lessThanOrEqualTo: pane.bottomAnchor, constant: -margin),
        ])
    }

    /// Empty space between sections.
    ///
    /// - Returns: A fixed-height spacer.
    static func sectionGap() -> NSView {
        let spacer = NSView()
        spacer.translatesAutoresizingMaskIntoConstraints = false
        spacer.heightAnchor.constraint(equalToConstant: sectionSpacing).isActive = true

        return spacer
    }
}
