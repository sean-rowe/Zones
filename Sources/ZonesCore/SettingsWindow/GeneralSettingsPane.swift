import AppKit

/// The General tab: how a drag summons zones, how the overlay looks, and
/// what Zones does with windows on its own.
final class GeneralSettingsPane: NSView, SettingsPane {
    /// What each modifier is called in the menus, with its symbol.
    private static let modifierTitles: [ActivationModifier: String] = [
        .shift: "Shift (⇧)",
        .control: "Control (⌃)",
        .option: "Option (⌥)",
        .command: "Command (⌘)",
    ]

    /// What each activation policy is called in its menu.
    private static let policyTitles: [ActivationPolicy: String] = [
        .holdModifier: "While the drag key is held",
        .alwaysWhileDragging: "Whenever a window is dragged",
    ]

    /// Overlay opacity is stored as 0...1 and shown as a percentage.
    private static let percent: Double = 100

    /// Width of the opacity slider, in points. A horizontal slider has no
    /// width of its own, so without one it takes whatever the stack gives it.
    static let opacitySliderWidth: CGFloat = 200

    let title = "General"

    let dragModifierPopUp = NSPopUpButton()
    let spanModifierPopUp = NSPopUpButton()
    let policyPopUp = NSPopUpButton()
    let secondaryClickCheckbox = NSButton(checkboxWithTitle: "A right-click during a drag turns zones on or off",
                                          target: nil, action: nil)
    let opacitySlider = NSSlider(value: 0, minValue: 0, maxValue: 1, target: nil, action: nil)
    let opacityLabel = NSTextField(labelWithString: "")
    let snapOnLaunchCheckbox = NSButton(checkboxWithTitle: "Put an app's window back in its zone when the app opens",
                                        target: nil, action: nil)
    let restoreCheckbox = NSButton(checkboxWithTitle: "Put windows back in their zones when a display reconnects",
                                   target: nil, action: nil)
    let flashCheckbox = NSButton(checkboxWithTitle: "Briefly show the zones when a display's layout changes",
                                 target: nil, action: nil)

    private let settings: Settings

    /// A pane showing and editing one settings store.
    ///
    /// - Parameter settings: The settings the controls read and write.
    init(settings: Settings) {
        self.settings = settings
        super.init(frame: .zero)

        configureControls()
        layOut()
        reloadFromSettings()
    }

    /// Not supported: the pane is built in code.
    ///
    /// - Parameter coder: Unused.
    required init?(coder: NSCoder) {
        nil
    }

    /// Sets every control from the current settings.
    func reloadFromSettings() {
        let current = settings.current

        select(current.activationModifier, in: dragModifierPopUp)
        select(current.spanModifier, in: spanModifierPopUp)
        policyPopUp.selectItem(at: ActivationPolicy.allCases.firstIndex(of: current.activationPolicy) ?? 0)
        secondaryClickCheckbox.state = current.enableSecondaryClickToggle ? .on : .off
        opacitySlider.doubleValue = current.overlayOpacity
        showOpacity(current.overlayOpacity)
        snapOnLaunchCheckbox.state = current.snapOnAppLaunch ? .on : .off
        restoreCheckbox.state = current.restoreOnDisplayChange ? .on : .off
        flashCheckbox.state = current.flashZonesOnLayoutSwitch ? .on : .off
    }

    // MARK: - Actions

    @objc private func dragModifierChanged() {
        let modifier = ActivationModifier.allCases[dragModifierPopUp.indexOfSelectedItem]

        settings.update { $0.activationModifier = modifier }
    }

    @objc private func spanModifierChanged() {
        let modifier = ActivationModifier.allCases[spanModifierPopUp.indexOfSelectedItem]

        settings.update { $0.spanModifier = modifier }
    }

    @objc private func policyChanged() {
        let policy = ActivationPolicy.allCases[policyPopUp.indexOfSelectedItem]

        settings.update { $0.activationPolicy = policy }
    }

    @objc private func secondaryClickToggled() {
        let isOn = secondaryClickCheckbox.state == .on

        settings.update { $0.enableSecondaryClickToggle = isOn }
    }

    @objc private func opacityChanged() {
        let opacity = opacitySlider.doubleValue

        settings.update { $0.overlayOpacity = opacity }
        showOpacity(settings.current.overlayOpacity)
    }

    @objc private func snapOnLaunchToggled() {
        let isOn = snapOnLaunchCheckbox.state == .on

        settings.update { $0.snapOnAppLaunch = isOn }
    }

    @objc private func restoreToggled() {
        let isOn = restoreCheckbox.state == .on

        settings.update { $0.restoreOnDisplayChange = isOn }
    }

    @objc private func flashToggled() {
        let isOn = flashCheckbox.state == .on

        settings.update { $0.flashZonesOnLayoutSwitch = isOn }
    }

    // MARK: - Building

    /// Fills the menus and points every control at its action.
    private func configureControls() {
        for popUp in [dragModifierPopUp, spanModifierPopUp] {
            popUp.addItems(withTitles: ActivationModifier.allCases.map { Self.modifierTitles[$0] ?? $0.rawValue })
        }

        policyPopUp.addItems(withTitles: ActivationPolicy.allCases.map { Self.policyTitles[$0] ?? $0.rawValue })

        let actions: [(NSControl, Selector)] = [
            (dragModifierPopUp, #selector(dragModifierChanged)),
            (spanModifierPopUp, #selector(spanModifierChanged)),
            (policyPopUp, #selector(policyChanged)),
            (secondaryClickCheckbox, #selector(secondaryClickToggled)),
            (opacitySlider, #selector(opacityChanged)),
            (snapOnLaunchCheckbox, #selector(snapOnLaunchToggled)),
            (restoreCheckbox, #selector(restoreToggled)),
            (flashCheckbox, #selector(flashToggled)),
        ]

        for (control, action) in actions {
            control.target = self
            control.action = action
        }

        opacitySlider.isContinuous = true
    }

    /// Arranges the sections top-down.
    private func layOut() {
        let opacityControls = NSStackView(views: [opacitySlider, opacityLabel])
        opacityControls.spacing = SettingsLayout.labelSpacing
        opacitySlider.widthAnchor.constraint(equalToConstant: Self.opacitySliderWidth).isActive = true

        SettingsLayout.fill(self, with: [
            SettingsLayout.header("Dragging"),
            SettingsLayout.row("Show zones:", policyPopUp),
            SettingsLayout.row("Drag key:", dragModifierPopUp),
            SettingsLayout.row("Span several zones with:", spanModifierPopUp),
            secondaryClickCheckbox,
            SettingsLayout.sectionGap(),
            SettingsLayout.header("Overlay"),
            SettingsLayout.row("Zone opacity:", opacityControls),
            SettingsLayout.sectionGap(),
            SettingsLayout.header("Windows"),
            snapOnLaunchCheckbox,
            restoreCheckbox,
            flashCheckbox,
        ])
    }

    /// Selects a modifier in one of the modifier menus.
    ///
    /// - Parameters:
    ///   - modifier: The modifier to select.
    ///   - popUp: The menu.
    private func select(_ modifier: ActivationModifier, in popUp: NSPopUpButton) {
        popUp.selectItem(at: ActivationModifier.allCases.firstIndex(of: modifier) ?? 0)
    }

    /// Shows an opacity as a whole percentage beside the slider.
    ///
    /// - Parameter opacity: The opacity, 0...1.
    private func showOpacity(_ opacity: Double) {
        opacityLabel.stringValue = "\(Int((opacity * Self.percent).rounded()))%"
    }
}
