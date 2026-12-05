import XCTest
import AppKit
import Carbon.HIToolbox
@testable import ZonesCore

/// ZONES-286: the Settings window's panes read and write the settings.
///
/// Every control is driven the way a click drives it, by sending its action
/// to its target, and every pane edits an in-memory store so the user's own
/// defaults are never touched.
final class SettingsWindowTests: XCTestCase {
    /// Apps the Excluded Apps pane offers in place of whatever is running.
    private static let alpha = ExcludableApp(bundleIdentifier: "com.example.alpha", name: "Alpha")
    private static let beta = ExcludableApp(bundleIdentifier: "com.example.beta", name: "Beta")

    /// A different app that happens to have Alpha's name.
    private static let otherAlpha = ExcludableApp(bundleIdentifier: "com.example.other-alpha", name: "Alpha")

    /// More saved workspaces than the Workspaces tab shows without scrolling.
    private static let manyWorkspaces = 20

    /// How far a laid-out width may differ from the one asked for.
    private static let layoutAccuracy: CGFloat = 0.5

    /// An opacity a slider can be set to, and the percentage it reads as.
    private static let sliderOpacity = 0.6
    private static let sliderOpacityLabel = "60%"

    private var settings: Settings!

    override func setUp() {
        super.setUp()

        // Presenting activates the app, which needs one to exist.
        _ = NSApplication.shared
        settings = Settings(storage: InMemorySettingsStorage(), notificationCenter: NotificationCenter())
    }

    // MARK: - General (AC2, AC3)

    func testThePaneOpensShowingTheCurrentSettings() {
        settings.update {
            $0.activationModifier = .option
            $0.spanModifier = .command
            $0.activationPolicy = .alwaysWhileDragging
            $0.enableSecondaryClickToggle = false
            $0.snapOnAppLaunch = true
        }

        let pane = GeneralSettingsPane(settings: settings)

        XCTAssertEqual(pane.dragModifierPopUp.indexOfSelectedItem, ActivationModifier.allCases.firstIndex(of: .option))
        XCTAssertEqual(pane.spanModifierPopUp.indexOfSelectedItem, ActivationModifier.allCases.firstIndex(of: .command))
        XCTAssertEqual(pane.policyPopUp.indexOfSelectedItem,
                       ActivationPolicy.allCases.firstIndex(of: .alwaysWhileDragging))
        XCTAssertEqual(pane.secondaryClickCheckbox.state, .off)
        XCTAssertEqual(pane.snapOnLaunchCheckbox.state, .on)
    }

    func testChoosingADragKeySavesIt() {
        let pane = GeneralSettingsPane(settings: settings)

        choose(.control, in: pane.dragModifierPopUp)

        XCTAssertEqual(settings.current.activationModifier, .control)
    }

    func testChoosingASpanKeySavesIt() {
        let pane = GeneralSettingsPane(settings: settings)

        choose(.option, in: pane.spanModifierPopUp)

        XCTAssertEqual(settings.current.spanModifier, .option)
    }

    func testChoosingWhenZonesAppearSavesIt() {
        let pane = GeneralSettingsPane(settings: settings)

        pane.policyPopUp.selectItem(at: ActivationPolicy.allCases.firstIndex(of: .alwaysWhileDragging)!)
        click(pane.policyPopUp)

        XCTAssertEqual(settings.current.activationPolicy, .alwaysWhileDragging)
    }

    func testEachCheckboxSavesItsSetting() {
        let pane = GeneralSettingsPane(settings: settings)
        let before = settings.current

        for checkbox in [pane.secondaryClickCheckbox, pane.snapOnLaunchCheckbox, pane.restoreCheckbox,
                         pane.flashCheckbox] {
            checkbox.state = checkbox.state == .on ? .off : .on
            click(checkbox)
        }

        XCTAssertEqual(settings.current.enableSecondaryClickToggle, !before.enableSecondaryClickToggle)
        XCTAssertEqual(settings.current.snapOnAppLaunch, !before.snapOnAppLaunch)
        XCTAssertEqual(settings.current.restoreOnDisplayChange, !before.restoreOnDisplayChange)
        XCTAssertEqual(settings.current.flashZonesOnLayoutSwitch, !before.flashZonesOnLayoutSwitch)
    }

    func testTheOpacitySliderSavesItsValueAndShowsAPercentage() {
        let pane = GeneralSettingsPane(settings: settings)

        pane.opacitySlider.doubleValue = Self.sliderOpacity
        click(pane.opacitySlider)

        XCTAssertEqual(settings.current.overlayOpacity, Self.sliderOpacity, accuracy: .ulpOfOne)
        XCTAssertEqual(pane.opacityLabel.stringValue, Self.sliderOpacityLabel)
    }

    func testTheOpacitySliderCannotLeaveZeroToOne() {
        let pane = GeneralSettingsPane(settings: settings)

        XCTAssertEqual(pane.opacitySlider.minValue, 0)
        XCTAssertEqual(pane.opacitySlider.maxValue, 1)
    }

    func testTheOpacitySliderKeepsItsWidthWhenLaidOut() throws {
        let controller = SettingsWindowController(settings: settings, workspaces: makeWorkspaceStore())
        let general = try XCTUnwrap(controller.panes.first as? GeneralSettingsPane)

        controller.window?.contentView?.layoutSubtreeIfNeeded()

        XCTAssertEqual(general.opacitySlider.frame.width, GeneralSettingsPane.opacitySliderWidth,
                       accuracy: Self.layoutAccuracy)
    }

    // MARK: - Excluded apps (AC4)

    func testTheAddMenuOffersRunningAppsNotYetExcluded() {
        settings.update { $0.excludedBundleIdentifiers = [Self.alpha.bundleIdentifier] }

        let pane = makeExcludedAppsPane()

        XCTAssertEqual(pane.addPopUp.itemArray.compactMap { $0.representedObject as? String },
                       [Self.beta.bundleIdentifier])
    }

    func testTwoAppsWithTheSameNameAreBothOffered() {
        let pane = makeExcludedAppsPane { [Self.alpha, Self.otherAlpha] }

        XCTAssertEqual(offeredIdentifiers(in: pane), [Self.alpha.bundleIdentifier, Self.otherAlpha.bundleIdentifier])
        XCTAssertEqual(Set(pane.addPopUp.itemTitles).count, pane.addPopUp.numberOfItems,
                       "two items share a title, so the user cannot tell them apart")
    }

    func testAnAppRunningTwiceIsOfferedOnce() {
        let pane = makeExcludedAppsPane { [Self.alpha, Self.alpha] }

        XCTAssertEqual(offeredIdentifiers(in: pane), [Self.alpha.bundleIdentifier])
    }

    func testTheAddMenuListsAppsStartedAfterThePaneOpened() throws {
        var running = [Self.alpha]
        let pane = makeExcludedAppsPane { running }
        let menu = try XCTUnwrap(pane.addPopUp.menu)

        running.append(Self.beta)
        menu.delegate?.menuNeedsUpdate?(menu)

        XCTAssertEqual(offeredIdentifiers(in: pane), [Self.alpha.bundleIdentifier, Self.beta.bundleIdentifier])
    }

    func testWithNothingToAddTheMenuSaysSo() throws {
        settings.update {
            $0.excludedBundleIdentifiers = [Self.alpha.bundleIdentifier, Self.beta.bundleIdentifier]
        }

        let pane = makeExcludedAppsPane()

        // Validate the items as AppKit does before showing the menu.
        pane.addPopUp.menu?.update()
        let placeholder = try XCTUnwrap(pane.addPopUp.lastItem)

        XCTAssertTrue(pane.addPopUp.isEnabled, "the menu still opens, to say why it is empty")
        XCTAssertEqual(placeholder.title, ExcludedAppsSettingsPane.nothingToAddTitle)
        XCTAssertFalse(placeholder.isEnabled)
        XCTAssertTrue(offeredIdentifiers(in: pane).isEmpty)
    }

    func testAddingARunningAppExcludesIt() {
        let pane = makeExcludedAppsPane()

        let betaItem = pane.addPopUp.itemArray.first { $0.representedObject as? String == Self.beta.bundleIdentifier }
        pane.addPopUp.select(betaItem)
        click(pane.addPopUp)

        XCTAssertEqual(settings.current.excludedBundleIdentifiers, [Self.beta.bundleIdentifier])
        XCTAssertEqual(pane.tableView.numberOfRows, 1)
        XCTAssertEqual(pane.tableView.dataSource?.tableView?(pane.tableView, objectValueFor: nil, row: 0) as? String,
                       Self.beta.name)
    }

    func testAnAppIsNotExcludedTwice() {
        let pane = makeExcludedAppsPane()

        pane.exclude(Self.alpha.bundleIdentifier)
        pane.exclude(Self.alpha.bundleIdentifier)

        XCTAssertEqual(settings.current.excludedBundleIdentifiers, [Self.alpha.bundleIdentifier])
    }

    func testRemovingTheSelectedAppsUnexcludesThem() {
        settings.update {
            $0.excludedBundleIdentifiers = [Self.alpha.bundleIdentifier, Self.beta.bundleIdentifier]
        }

        let pane = makeExcludedAppsPane()

        XCTAssertFalse(pane.removeButton.isEnabled, "nothing is selected yet")

        pane.tableView.selectRowIndexes(IndexSet(integer: 0), byExtendingSelection: false)

        XCTAssertTrue(pane.removeButton.isEnabled)

        click(pane.removeButton)

        XCTAssertEqual(settings.current.excludedBundleIdentifiers, [Self.beta.bundleIdentifier])
    }

    // MARK: - The window (AC1, AC5)

    func testTheWindowHasATabForEachPane() {
        let controller = SettingsWindowController(settings: settings, workspaces: makeWorkspaceStore())

        XCTAssertEqual(controller.panes.map(\.title), ["General", "Shortcuts", "Workspaces", "Excluded Apps"])
        XCTAssertEqual(controller.window?.title, "Zones Settings")
    }

    func testEveryTabFitsTheWindowWithoutResizingItEvenWithManyWorkspaces() throws {
        let many = (0..<Self.manyWorkspaces).map {
            WorkspaceProfile(name: "Workspace \($0)", displayLayouts: [], placements: [])
        }
        let controller = SettingsWindowController(settings: settings, workspaces: makeWorkspaceStore(holding: many))
        let tabView = try XCTUnwrap(controller.window?.contentView as? NSTabView)
        var sizes: [String: NSSize] = [:]

        for (index, pane) in controller.panes.enumerated() {
            tabView.selectTabViewItem(at: index)
            controller.window?.layoutIfNeeded()
            sizes[pane.title] = controller.window?.frame.size
        }

        XCTAssertEqual(Set(sizes.values.map { "\($0)" }).count, 1, "the window changes size between tabs: \(sizes)")
    }

    func testEverySavedWorkspacesRowIsVisible() throws {
        let controller = SettingsWindowController(settings: settings,
                                                  workspaces: makeWorkspaceStore(holding: [Self.coding, Self.writing]))
        let tabView = try XCTUnwrap(controller.window?.contentView as? NSTabView)
        let index = try XCTUnwrap(controller.panes.firstIndex { $0 is WorkspacesSettingsPane })
        let pane = try XCTUnwrap(controller.panes[index] as? WorkspacesSettingsPane)

        tabView.selectTabViewItem(at: index)
        controller.window?.layoutIfNeeded()

        for row in pane.rows.values {
            XCTAssertEqual(row.recorder.visibleRect.size, row.recorder.bounds.size, "a row is hidden or cut off")
            XCTAssertGreaterThan(row.recorder.bounds.height, 0)
        }
    }

    func testPresentingShowsValuesChangedWhileTheWindowWasClosed() throws {
        let controller = SettingsWindowController(settings: settings, workspaces: makeWorkspaceStore())
        let general = try XCTUnwrap(controller.panes.first as? GeneralSettingsPane)

        settings.update { $0.activationModifier = .command }
        controller.present()
        defer { controller.close() }

        XCTAssertEqual(general.dragModifierPopUp.indexOfSelectedItem,
                       ActivationModifier.allCases.firstIndex(of: .command))
        XCTAssertEqual(controller.window?.isVisible, true)
    }

    /// Writes a PNG of each tab, as the window draws it, when
    /// ZONES_SETTINGS_SNAPSHOT_DIR is set, for checking the layout by eye.
    func testRenderSnapshots() throws {
        guard let directory = ProcessInfo.processInfo.environment["ZONES_SETTINGS_SNAPSHOT_DIR"] else {
            throw XCTSkip("set ZONES_SETTINGS_SNAPSHOT_DIR to render the panes")
        }

        settings.update { $0.excludedBundleIdentifiers = [Self.alpha.bundleIdentifier] }

        // The License tab as someone mid-trial sees it.
        let license = try LicensePaneHarness()
        defer { license.tearDown() }

        let controller = SettingsWindowController(panes: [
            GeneralSettingsPane(settings: settings),
            ShortcutsSettingsPane(settings: settings, confirmShadowedChord: { _, _ in false }),
            WorkspacesSettingsPane(store: makeWorkspaceStore(holding: [Self.coding, Self.writing]),
                                   confirmShadowedChord: { _, _ in false }),
            makeExcludedAppsPane(),
        ] + LicenseSettingsPane.panes(for: license.makeModel()))
        let tabView = try XCTUnwrap(controller.window?.contentView as? NSTabView)

        // Light, so text drawn for a dark appearance does not vanish into the
        // transparent parts of the PNG.
        controller.window?.appearance = NSAppearance(named: .aqua)
        controller.present()
        defer { controller.close() }

        // The first pass leaves the tab bar blank in the first picture; draw
        // the window once before capturing.
        controller.window?.displayIfNeeded()

        for (index, pane) in controller.panes.enumerated() {
            tabView.selectTabViewItem(at: index)
            tabView.layoutSubtreeIfNeeded()
            tabView.display()

            let content = try XCTUnwrap(tabView.bitmapImageRepForCachingDisplay(in: tabView.bounds))
            tabView.cacheDisplay(in: tabView.bounds, to: content)

            // The tab view draws no window background; lay it on one.
            let rep = try XCTUnwrap(NSBitmapImageRep(bitmapDataPlanes: nil, pixelsWide: content.pixelsWide,
                                                     pixelsHigh: content.pixelsHigh, bitsPerSample: 8,
                                                     samplesPerPixel: 4, hasAlpha: true, isPlanar: false,
                                                     colorSpaceName: .deviceRGB, bytesPerRow: 0, bitsPerPixel: 0))
            NSGraphicsContext.saveGraphicsState()
            NSGraphicsContext.current = NSGraphicsContext(bitmapImageRep: rep)
            NSColor.windowBackgroundColor.usingColorSpace(.deviceRGB)?.setFill()
            NSRect(x: 0, y: 0, width: content.pixelsWide, height: content.pixelsHigh).fill()
            content.draw(in: NSRect(x: 0, y: 0, width: content.pixelsWide, height: content.pixelsHigh))
            NSGraphicsContext.restoreGraphicsState()

            let url = URL(fileURLWithPath: directory).appendingPathComponent("settings-\(pane.title).png")
            try XCTUnwrap(rep.representation(using: .png, properties: [:])).write(to: url)
        }
    }

    // MARK: - Helpers

    /// Two saved workspaces for the snapshot to show.
    private static let coding = WorkspaceProfile(
        name: "Coding",
        shortcut: KeyCombo(keyCode: UInt16(kVK_ANSI_C), modifierFlags: ZoneShortcuts.defaultModifiers),
        displayLayouts: [], placements: []
    )
    private static let writing = WorkspaceProfile(name: "Writing", launchesMissingApps: true,
                                                  displayLayouts: [], placements: [])

    /// A workspace store kept in memory.
    ///
    /// - Parameter profiles: The workspaces it starts with.
    /// - Returns: The store.
    private func makeWorkspaceStore(holding profiles: [WorkspaceProfile] = []) -> WorkspaceProfileStore {
        let store = WorkspaceProfileStore(storage: InMemorySettingsStorage(), notificationCenter: NotificationCenter())
        profiles.forEach(store.save)

        return store
    }

    /// An Excluded Apps pane offering the given running apps.
    ///
    /// - Parameter runningApps: The apps running, Alpha and Beta when nil.
    /// - Returns: The pane.
    private func makeExcludedAppsPane(runningApps: (() -> [ExcludableApp])? = nil) -> ExcludedAppsSettingsPane {
        let names = [Self.alpha.bundleIdentifier: Self.alpha.name, Self.beta.bundleIdentifier: Self.beta.name]

        return ExcludedAppsSettingsPane(settings: settings, runningApps: runningApps ?? { [Self.alpha, Self.beta] },
                                        appName: { names[$0] ?? $0 })
    }

    /// The bundle identifiers the Add menu offers, in menu order.
    ///
    /// - Parameter pane: The Excluded Apps pane.
    /// - Returns: One identifier per app item.
    private func offeredIdentifiers(in pane: ExcludedAppsSettingsPane) -> [String] {
        pane.addPopUp.itemArray.compactMap { $0.representedObject as? String }
    }

    /// Picks a modifier in a modifier menu and sends the menu's action.
    ///
    /// - Parameters:
    ///   - modifier: The modifier.
    ///   - popUp: The menu.
    private func choose(_ modifier: ActivationModifier, in popUp: NSPopUpButton) {
        popUp.selectItem(at: ActivationModifier.allCases.firstIndex(of: modifier)!)
        click(popUp)
    }

    /// Sends a control's action to its target, as a click does.
    ///
    /// - Parameter control: The control.
    private func click(_ control: NSControl, file: StaticString = #filePath, line: UInt = #line) {
        guard let action = control.action else {
            return XCTFail("the control has no action", file: file, line: line)
        }

        XCTAssertTrue(NSApplication.shared.sendAction(action, to: control.target, from: control),
                      file: file, line: line)
    }
}
