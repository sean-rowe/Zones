import AppKit

/// What the editor's toolbar asks of whoever owns the edit.
protocol ZoneEditorToolbarDelegate: AnyObject {

    /// A preset button was clicked.
    ///
    /// - Parameters:
    ///   - toolbar: The toolbar reporting the click.
    ///   - preset: The preset to load.
    func toolbar(_ toolbar: ZoneEditorToolbar, didChoose preset: SplitTree.Preset)

    /// One of the gap steppers was clicked.
    ///
    /// - Parameters:
    ///   - toolbar: The toolbar reporting the click.
    ///   - delta: The change to make to the gap, in points; negative to shrink it.
    func toolbar(_ toolbar: ZoneEditorToolbar, didStepGapBy delta: Double)

    /// Return was pressed in the gap field.
    ///
    /// - Parameters:
    ///   - toolbar: The toolbar reporting the entry.
    ///   - text: What was typed, unvalidated.
    func toolbar(_ toolbar: ZoneEditorToolbar, didCommitGapText text: String)

    /// Cancel was clicked.
    ///
    /// - Parameter toolbar: The toolbar reporting the click.
    func toolbarDidCancel(_ toolbar: ZoneEditorToolbar)

    /// Apply was clicked.
    ///
    /// - Parameter toolbar: The toolbar reporting the click.
    func toolbarDidApply(_ toolbar: ZoneEditorToolbar)
}

/// The editor's toolbar: PineOS's rounded dark panel holding the presets,
/// the gap control, Cancel and Apply.
///
/// It holds no editing state of its own. Clicks go to the delegate, and the
/// gap it shows is whatever it was last told.
final class ZoneEditorToolbar: NSView {

    /// Gap step, as PineOS's spin button.
    static let gapStep: Double = 2

    /// Sizes taken from PineOS's toolbar.
    private enum Metrics {
        static let cornerRadius: CGFloat = 8
        static let itemSpacing: CGFloat = 12
        static let verticalInset: CGFloat = 8
        static let horizontalInset: CGFloat = 16
        /// Width of the invisible separators either side of the gap control.
        static let spacerWidth: CGFloat = 8
        static let fontSize: CGFloat = 13
        static let gapFieldWidth: CGFloat = 44
        static let gapFieldCornerRadius: CGFloat = 4
        static let gapFieldBorderWidth: CGFloat = 1
        /// Space between the gap field and its steppers.
        static let gapControlSpacing: CGFloat = 2
    }

    /// Colours taken from PineOS's toolbar.
    private enum Palette {
        static let panel = NSColor(white: 30.0 / 255, alpha: 0.85)
        static let gapFieldFill = NSColor(white: 50.0 / 255, alpha: 0.9)
        static let gapFieldBorder = NSColor(white: 1, alpha: 0.2)
        static let label = NSColor(white: 1, alpha: 0.7)
    }

    /// Who acts on the toolbar's clicks. Weak, because the canvas that owns
    /// the toolbar is also its delegate.
    weak var delegate: ZoneEditorToolbarDelegate?

    /// The gap, in whole points, editable by typing.
    private let gapField = NSTextField()

    /// Create the toolbar with all of its controls.
    init() {
        super.init(frame: .zero)
        wantsLayer = true
        layer?.backgroundColor = Palette.panel.cgColor
        layer?.cornerRadius = Metrics.cornerRadius
        configureGapField()

        let stack = makeStack()
        addSubview(stack)
        stack.translatesAutoresizingMaskIntoConstraints = false

        NSLayoutConstraint.activate([
            stack.leadingAnchor.constraint(equalTo: leadingAnchor),
            stack.trailingAnchor.constraint(equalTo: trailingAnchor),
            stack.topAnchor.constraint(equalTo: topAnchor),
            stack.bottomAnchor.constraint(equalTo: bottomAnchor),
        ])
    }

    /// The toolbar is only ever built in code, so decoding one always fails.
    ///
    /// - Parameter coder: Unused.
    @available(*, unavailable)
    required init?(coder: NSCoder) {
        return nil
    }

    /// Show a gap in the field, as whole points.
    ///
    /// - Parameter gap: The gap to show. Must be finite; the editor clamps it first.
    func showGap(_ gap: Double) {
        gapField.stringValue = "\(Int(gap))"
    }

    /// Swallow the click, so one that lands on the panel between two
    /// controls never reaches the canvas underneath and splits a zone.
    ///
    /// - Parameter event: The click being discarded.
    override func mouseDown(with event: NSEvent) {
        // Deliberately empty: not calling super is what stops the event.
    }

    /// Swallow the right-click, so one that lands on the panel never
    /// reaches the canvas underneath and merges a zone.
    ///
    /// - Parameter event: The click being discarded.
    override func rightMouseDown(with event: NSEvent) {
        // Deliberately empty: not calling super is what stops the event.
    }

    // MARK: Construction

    /// Lay the controls out in PineOS's order: presets, gap, Cancel, Apply.
    ///
    /// - Returns: The row of controls, ready to be pinned to the panel.
    private func makeStack() -> NSStackView {
        let stack = NSStackView()
        stack.orientation = .horizontal
        stack.spacing = Metrics.itemSpacing
        stack.edgeInsets = NSEdgeInsets(top: Metrics.verticalInset, left: Metrics.horizontalInset,
                                        bottom: Metrics.verticalInset, right: Metrics.horizontalInset)

        for preset in SplitTree.Preset.allCases {
            stack.addArrangedSubview(makePresetButton(preset))
        }

        stack.addArrangedSubview(makeSpacer())
        stack.addArrangedSubview(makeLabel("Gap:"))
        stack.addArrangedSubview(makeGapControl())
        stack.addArrangedSubview(makeLabel("pt"))
        stack.addArrangedSubview(makeSpacer())
        stack.addArrangedSubview(ToolbarButton(title: "Cancel", style: .cancel) { [weak self] in self?.cancel() })
        stack.addArrangedSubview(ToolbarButton(title: "Apply", style: .action) { [weak self] in self?.apply() })

        return stack
    }

    /// A button that loads a preset, titled with the key that also loads it.
    ///
    /// - Parameter preset: The preset the button loads.
    /// - Returns: The button.
    private func makePresetButton(_ preset: SplitTree.Preset) -> ToolbarButton {
        ToolbarButton(title: "\(preset.rawValue + 1): \(preset.title)", style: .preset) { [weak self] in
            self?.choose(preset)
        }
    }

    /// The gap field with its − and + steppers.
    ///
    /// - Returns: The three controls as one unit.
    private func makeGapControl() -> NSStackView {
        let decrease = ToolbarButton(title: "−", style: .preset) { [weak self] in self?.stepGap(by: -Self.gapStep) }
        let increase = ToolbarButton(title: "+", style: .preset) { [weak self] in self?.stepGap(by: Self.gapStep) }
        let control = NSStackView(views: [gapField, decrease, increase])
        control.spacing = Metrics.gapControlSpacing

        return control
    }

    /// Style the gap field to match PineOS's entry and route Return to
    /// `gapFieldCommitted()`.
    private func configureGapField() {
        gapField.font = .systemFont(ofSize: Metrics.fontSize)
        gapField.textColor = .white
        gapField.drawsBackground = true
        gapField.backgroundColor = Palette.gapFieldFill
        gapField.isBordered = false
        gapField.focusRingType = .none
        gapField.alignment = .left
        gapField.wantsLayer = true
        gapField.layer?.cornerRadius = Metrics.gapFieldCornerRadius
        gapField.layer?.borderWidth = Metrics.gapFieldBorderWidth
        gapField.layer?.borderColor = Palette.gapFieldBorder.cgColor
        gapField.widthAnchor.constraint(equalToConstant: Metrics.gapFieldWidth).isActive = true
        gapField.target = self
        gapField.action = #selector(gapFieldCommitted)
    }

    /// A dimmed caption beside the gap field.
    ///
    /// - Parameter text: The caption.
    /// - Returns: The label.
    private func makeLabel(_ text: String) -> NSTextField {
        let label = NSTextField(labelWithString: text)
        label.textColor = Palette.label
        label.font = .systemFont(ofSize: Metrics.fontSize)

        return label
    }

    /// An empty view that widens the space between groups of controls.
    ///
    /// - Returns: The spacer.
    private func makeSpacer() -> NSView {
        let view = NSView()
        view.widthAnchor.constraint(equalToConstant: Metrics.spacerWidth).isActive = true

        return view
    }

    // MARK: Actions

    /// Report a preset button's click.
    ///
    /// - Parameter preset: The preset that was chosen.
    private func choose(_ preset: SplitTree.Preset) {
        delegate?.toolbar(self, didChoose: preset)
    }

    /// Report a stepper's click.
    ///
    /// - Parameter delta: The change to make to the gap, in points.
    private func stepGap(by delta: Double) {
        delegate?.toolbar(self, didStepGapBy: delta)
    }

    /// Report Cancel's click.
    private func cancel() {
        delegate?.toolbarDidCancel(self)
    }

    /// Report Apply's click.
    private func apply() {
        delegate?.toolbarDidApply(self)
    }

    /// The gap field's action: report what was typed.
    @objc private func gapFieldCommitted() {
        delegate?.toolbar(self, didCommitGapText: gapField.stringValue)
    }
}
