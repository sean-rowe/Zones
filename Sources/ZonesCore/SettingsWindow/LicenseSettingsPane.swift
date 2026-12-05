import AppKit

/// The License tab: where the install stands (days of trial left, expired,
/// or licensed), where a key goes, and where buying starts.
///
/// The pane only draws `LicensePaneModel` and forwards clicks to it, so what
/// it says and when is decided, and tested, there.
final class LicenseSettingsPane: NSView, SettingsPane, NSTextFieldDelegate {
    /// The tab's label and the pane's heading.
    static let paneTitle = "License"

    /// What the pane's controls say.
    private enum Label {
        static let keyPlaceholder = "License key from your purchase email"
        static let activate = "Activate"
        static let buy = "Buy Zones…"
        static let deactivate = "Deactivate This Mac"
    }

    /// Size of the status line and the key, in points.
    private static let bodyFontSize: CGFloat = 12

    /// Narrowest the key field gets, in points: room for a whole key.
    private static let keyFieldMinimumWidth: CGFloat = 320

    let title = LicenseSettingsPane.paneTitle

    let statusLabel = NSTextField(labelWithString: "")
    let keyField = NSTextField(string: "")
    let activateButton = NSButton(title: Label.activate, target: nil, action: nil)
    let feedbackLabel = SettingsLayout.note("")
    let buyButton = NSButton(title: Label.buy, target: nil, action: nil)
    let deactivateButton = NSButton(title: Label.deactivate, target: nil, action: nil)

    private let model: LicensePaneModel

    /// A pane drawing one model.
    ///
    /// - Parameter model: What the pane shows and what its buttons do.
    init(model: LicensePaneModel) {
        self.model = model
        super.init(frame: .zero)

        configureControls()
        layOut()

        model.onChange = { [weak self] in
            self?.render()
        }

        render()
    }

    /// Not supported: the pane is built in code.
    ///
    /// - Parameter coder: Unused.
    required init?(coder: NSCoder) {
        nil
    }

    /// The License tab for a Settings window, when there is a license to show.
    ///
    /// - Parameter model: The License pane's model, or nil for a window
    ///   without the tab.
    /// - Returns: The pane in a list, or an empty list.
    static func panes(for model: LicensePaneModel?) -> [SettingsPane] {
        guard let model else {
            return []
        }

        return [LicenseSettingsPane(model: model)]
    }

    /// Re-reads where the license stands; the trial may have moved on, or a
    /// key been copied, while the window was closed.
    ///
    /// The clipboard is offered only while this tab is the one on screen:
    /// Settings reloads every pane when it opens, whichever tab is showing.
    func reloadFromSettings() {
        if window == nil {
            model.refresh()
        } else {
            model.paneBecameVisible()
        }
    }

    /// The tab view puts a pane in the window when its tab is chosen, which
    /// is the moment the user starts looking at it.
    override func viewDidMoveToWindow() {
        super.viewDidMoveToWindow()

        guard window != nil else {
            return
        }

        model.paneBecameVisible()
    }

    /// Keeps the model's key in step with what is typed in the field.
    ///
    /// - Parameter obj: The field's did-change notification.
    func controlTextDidChange(_ obj: Notification) {
        model.enteredKey = keyField.stringValue
    }

    // MARK: - Actions

    /// The Activate button, or Return in the key field.
    @objc private func activateTapped() {
        model.enteredKey = keyField.stringValue
        model.activate()
    }

    /// The Buy button.
    @objc private func buyTapped() {
        model.buy()
    }

    /// The Deactivate This Mac button.
    @objc private func deactivateTapped() {
        model.deactivate()
    }

    // MARK: - Building

    /// Styles the controls and points each at its action.
    private func configureControls() {
        statusLabel.font = .systemFont(ofSize: Self.bodyFontSize)

        keyField.placeholderString = Label.keyPlaceholder
        keyField.font = .monospacedSystemFont(ofSize: Self.bodyFontSize, weight: .regular)
        keyField.widthAnchor.constraint(greaterThanOrEqualToConstant: Self.keyFieldMinimumWidth).isActive = true
        keyField.delegate = self

        let actions: [(NSControl, Selector)] = [
            (keyField, #selector(activateTapped)),
            (activateButton, #selector(activateTapped)),
            (buyButton, #selector(buyTapped)),
            (deactivateButton, #selector(deactivateTapped)),
        ]

        for (control, action) in actions {
            control.target = self
            control.action = action
        }
    }

    /// Arranges the status, the key row, the feedback and the buttons
    /// top-down.
    private func layOut() {
        let entryRow = NSStackView(views: [keyField, activateButton])
        entryRow.orientation = .horizontal
        entryRow.spacing = SettingsLayout.labelSpacing

        SettingsLayout.fill(self, with: [
            SettingsLayout.header(Self.paneTitle),
            statusLabel,
            entryRow,
            feedbackLabel,
            buyButton,
            deactivateButton,
        ])
    }

    /// Draws the model as it stands.
    private func render() {
        statusLabel.stringValue = model.statusText
        feedbackLabel.stringValue = model.feedbackText
        feedbackLabel.isHidden = model.feedbackText.isEmpty

        keyField.isHidden = !model.takesKey
        activateButton.isHidden = !model.takesKey
        activateButton.isEnabled = !model.isActivating
        buyButton.isHidden = !model.offersPurchase
        deactivateButton.isHidden = !model.offersDeactivation

        // Only when they differ: setting a field's text moves the insertion
        // point to the end, under someone who is typing.
        if keyField.stringValue != model.enteredKey {
            keyField.stringValue = model.enteredKey
        }
    }
}
