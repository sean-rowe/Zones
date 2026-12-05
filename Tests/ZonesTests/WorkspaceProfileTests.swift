import XCTest
import AppKit
import ApplicationServices
import Carbon.HIToolbox
@testable import ZonesCore

/// ZONES-218: the workspace store, the activator's edge cases, the
/// Workspaces settings tab and the save prompt.
final class WorkspaceProfileTests: XCTestCase {
    private static let display = ScreenGeometry(
        identity: DisplayIdentity(key: "only-display", source: .uuid),
        frame: CGRect(x: 0, y: 0, width: 1920, height: 1080),
        visibleFrame: CGRect(x: 0, y: 0, width: 1920, height: 1055)
    )

    private static let terminal = "com.apple.Terminal"
    private static let notes = "com.apple.Notes"
    private static let columns = 3
    private static let commandOptionW = KeyCombo(keyCode: UInt16(kVK_ANSI_W),
                                                 modifierFlags: NSEvent.ModifierFlags([.command, .option]).rawValue)
    private static let refusedWindowFrame = CGRect(x: 200, y: 200, width: 658, height: 423)
    private static let refusedPlacedMessage = "A window that refused both axes must not be reported as placed"
    private static let refusedSkippedMessage = "A window that refused both axes must be skipped"
    private static let refusedMemoryMessage = "A window that refused both axes must not be recorded in zone memory"

    private var storage: InMemorySettingsStorage!
    private var store: WorkspaceProfileStore!
    private var settings: Settings!
    private var layouts: LayoutStore!
    private var layout: ZoneLayout!
    private var assignmentsURL: URL!
    private var windows: [WindowInfo] = []
    private var resolvedTitles: [CGWindowID: String] = [:]
    private var launchable: Set<String> = []
    private var runningApps: Set<String> = []
    private var launchedAppsShowAWindow = false
    private var launched: [String] = []
    private var moved: [String] = []
    private var snapsSucceed = true

    override func setUp() {
        super.setUp()
        storage = InMemorySettingsStorage()
        store = WorkspaceProfileStore(storage: storage, notificationCenter: NotificationCenter())
        settings = Settings(storage: InMemorySettingsStorage(), notificationCenter: NotificationCenter())
        layouts = LayoutStore(storage: InMemorySettingsStorage())
        layout = LayoutTemplate.columns(Self.columns)
        layouts.save(layout)
        layouts.assign(layoutID: layout.id, to: Self.display.identity)
        assignmentsURL = FileManager.default.temporaryDirectory
            .appendingPathComponent("workspace_profile_tests_\(UUID().uuidString).json")
        windows = []
        resolvedTitles = [:]
        launchable = []
        runningApps = []
        launchedAppsShowAWindow = false
        launched = []
        moved = []
        snapsSucceed = true
    }

    override func tearDown() {
        try? FileManager.default.removeItem(at: assignmentsURL)
        super.tearDown()
    }

    // MARK: - Store

    func testSavedProfilesAreThereAfterARelaunch() {
        let profile = makeProfile(placing: [Self.terminal], shortcut: Self.commandOptionW)
        store.save(profile)

        let reopened = WorkspaceProfileStore(storage: storage, notificationCenter: NotificationCenter())

        XCTAssertEqual(reopened.profiles, [profile])
    }

    func testSavingAProfileAgainReplacesIt() {
        var profile = makeProfile(placing: [Self.terminal])
        store.save(profile)
        profile.name = "Renamed"
        store.save(profile)

        XCTAssertEqual(store.profiles.map(\.name), ["Renamed"])
    }

    func testDeletingAProfileForgetsIt() {
        let profile = makeProfile(placing: [Self.terminal])
        store.save(profile)
        store.delete(id: profile.id)

        XCTAssertTrue(store.profiles.isEmpty)
        XCTAssertTrue(WorkspaceProfileStore(storage: storage, notificationCenter: NotificationCenter()).profiles.isEmpty)
    }

    func testUnreadableProfilesAreSetAsideNotOverwritten() throws {
        let unreadable = Data("not profiles".utf8)
        storage.set(unreadable, forKey: WorkspaceProfileStore.storageKey)

        let opened = WorkspaceProfileStore(storage: storage, notificationCenter: NotificationCenter())
        opened.save(makeProfile(placing: [Self.terminal]))

        XCTAssertEqual(storage.data(forKey: WorkspaceProfileStore.unreadableStorageKey), unreadable)
        XCTAssertEqual(opened.profiles.count, 1)
    }

    func testOnlyAProfilesOwnShortcutFindsIt() throws {
        let withShortcut = makeProfile(placing: [Self.terminal], shortcut: Self.commandOptionW)
        store.save(makeProfile(placing: [Self.notes]))
        store.save(withShortcut)

        XCTAssertEqual(store.profile(forShortcut: try keyDown(Self.commandOptionW))?.id, withShortcut.id)
        XCTAssertNil(store.profile(forShortcut: try keyDown(KeyCombo(keyCode: UInt16(kVK_ANSI_X),
                                                                     modifierFlags: Self.commandOptionW.modifierFlags))))
    }

    func testChangesAreAnnounced() {
        let announced = expectation(forNotification: .workspaceProfilesDidChange, object: store,
                                    notificationCenter: store.notificationCenter)

        store.save(makeProfile(placing: [Self.terminal]))

        wait(for: [announced], timeout: 1)
    }

    // MARK: - Activator edge cases

    func testAPlacementOnADisplayThatIsNotAttachedIsSkipped() {
        let elsewhere = DisplayIdentity(key: "unplugged", source: .uuid)
        let profile = WorkspaceProfile(
            name: "Away",
            displayLayouts: [ProfileDisplayLayout(display: elsewhere, layoutID: layout.id)],
            placements: [ProfilePlacement(matcher: AppMatcher(bundleIdentifier: Self.terminal),
                                          display: elsewhere, zoneIndices: [0])]
        )
        open(Self.terminal)

        let activation = makeActivator().activate(profile)

        XCTAssertEqual(activation.skipped, profile.placements)
        XCTAssertTrue(moved.isEmpty)
    }

    func testAPlacementWhoseLayoutWasDeletedIsSkippedAndTheDisplayKeepsItsLayout() {
        let profile = makeProfile(placing: [Self.terminal])
        layouts.save(LayoutTemplate.columns(Self.columns))
        layouts.delete(id: layout.id)
        let current = layouts.layouts[0]
        layouts.assign(layoutID: current.id, to: Self.display.identity)
        open(Self.terminal)

        let activation = makeActivator().activate(profile)

        XCTAssertEqual(activation.skipped, profile.placements)
        XCTAssertEqual(layouts.assignedLayout(for: Self.display.identity)?.id, current.id)
    }

    func testAZoneTheLayoutNoLongerHasIsSkipped() {
        let profile = WorkspaceProfile(
            name: "Wide",
            displayLayouts: [ProfileDisplayLayout(display: Self.display.identity, layoutID: layout.id)],
            placements: [ProfilePlacement(matcher: AppMatcher(bundleIdentifier: Self.terminal),
                                          display: Self.display.identity, zoneIndices: [Self.columns])]
        )
        open(Self.terminal)

        XCTAssertEqual(makeActivator().activate(profile).skipped, profile.placements)
    }

    func testAMissingAppNamedTwiceIsOpenedOnce() {
        launchable = [Self.notes]
        var profile = makeProfile(placing: [Self.notes, Self.notes])
        profile.launchesMissingApps = true

        let activation = makeActivator().activate(profile)

        XCTAssertEqual(launched, [Self.notes])
        XCTAssertEqual(activation.launching.count, 1)
        XCTAssertEqual(activation.skipped.count, 1)
    }

    func testAMissingAppThatIsNotInstalledIsSkipped() {
        var profile = makeProfile(placing: [Self.notes])
        profile.launchesMissingApps = true

        let activation = makeActivator().activate(profile)

        XCTAssertEqual(activation.skipped, profile.placements)
    }

    func testRestoringRemembersEachMovedWindowsZone() throws {
        let profile = makeProfile(placing: [Self.terminal])
        let window = open(Self.terminal)
        let assignments = ZoneAssignmentStore(fileURL: assignmentsURL)

        makeActivator(assignments: assignments).activate(profile)

        let remembered = try XCTUnwrap(assignments.assignment(for: window))
        XCTAssertEqual(remembered.layoutID, layout.id)
        XCTAssertEqual(remembered.zoneIndices, profile.placements[0].zoneIndices)
    }

    /// Verifies that a placement whose snap refuses both axes is skipped and
    /// not recorded in zone memory when driven through the default snapWindow
    /// decision.
    func testAWindowRefusingBothAxesIsSkippedAndNotRemembered() {
        let profile = makeProfile(placing: [Self.terminal])
        let window = open(Self.terminal)
        let assignments = ZoneAssignmentStore(fileURL: assignmentsURL)
        let activator = makeActivator(assignments: assignments)

        activator.snapWindow = WorkspaceActivator.makeSnapWindow { _, target in
            SnapResult(
                verdict: .axisRefused(
                    widthRefused: true,
                    heightRefused: true,
                    actual: Self.refusedWindowFrame,
                    target: target
                ),
                targetFrame: target,
                actualFrame: Self.refusedWindowFrame
            )
        }

        let activation = activator.activate(profile)

        XCTAssertTrue(activation.placed.isEmpty, Self.refusedPlacedMessage)
        XCTAssertEqual(activation.skipped, profile.placements, Self.refusedSkippedMessage)
        XCTAssertNil(assignments.assignment(for: window), Self.refusedMemoryMessage)
    }

    // MARK: - Titles the window server withholds

    func testSavingNamesEachWindowByTheTitleAccessibilityReads() {
        let listed = open(Self.terminal, titled: "Build")
        let assignments = ZoneAssignmentStore(fileURL: assignmentsURL)
        assignments.assign(window: listed.retitled("Build"), display: Self.display.identity, layoutID: layout.id,
                           zoneIndex: 1, snappedRect: .zero)

        let profile = makeActivator(assignments: assignments).captureCurrentWorkspace(named: "Work")

        XCTAssertEqual(profile.placements.map(\.matcher.windowTitle), ["Build"])
        XCTAssertEqual(profile.placements.map(\.zoneIndices), [[1]])
    }

    func testRestoringFindsTheSavedTitleThroughAccessibility() {
        let assignments = ZoneAssignmentStore(fileURL: assignmentsURL)
        open(Self.terminal, titled: "Logs")
        let build = open(Self.terminal, titled: "Build")
        let profile = WorkspaceProfile(
            name: "Work",
            displayLayouts: [ProfileDisplayLayout(display: Self.display.identity, layoutID: layout.id)],
            placements: [ProfilePlacement(matcher: AppMatcher(bundleIdentifier: Self.terminal, windowTitle: "Build"),
                                          display: Self.display.identity, zoneIndices: [2])]
        )
        var movedIDs: [CGWindowID] = []
        let activator = makeActivator(assignments: assignments)
        activator.snapWindow = { window, _ in
            movedIDs.append(window.windowID)

            return true
        }

        activator.activate(profile)

        XCTAssertEqual(movedIDs, [build.windowID], "the frontmost window was taken instead of the one titled Build")
    }

    func testARestoredWindowIsRememberedByTheTitleAccessibilityReads() {
        let listed = open(Self.terminal, titled: "Build")
        let assignments = ZoneAssignmentStore(fileURL: assignmentsURL)

        makeActivator(assignments: assignments).activate(makeProfile(placing: [Self.terminal]))

        XCTAssertEqual(rememberedZones(of: listed.retitled("Build"), in: assignments), [0])
    }

    // MARK: - Which window each placement takes

    func testAWindowCarryingItsSavedTitleIsNotTakenByAnEarlierPlacement() {
        let assignments = ZoneAssignmentStore(fileURL: assignmentsURL)
        let news = open(Self.terminal, titled: "News", isTitleWithheld: false)
        let renamed = open(Self.terminal, titled: "GitHub", isTitleWithheld: false)
        let profile = WorkspaceProfile(
            name: "Reading",
            displayLayouts: [ProfileDisplayLayout(display: Self.display.identity, layoutID: layout.id)],
            placements: [
                ProfilePlacement(matcher: AppMatcher(bundleIdentifier: Self.terminal, windowTitle: "Docs"),
                                 display: Self.display.identity, zoneIndices: [0]),
                ProfilePlacement(matcher: AppMatcher(bundleIdentifier: Self.terminal, windowTitle: "News"),
                                 display: Self.display.identity, zoneIndices: [1]),
            ]
        )

        makeActivator(assignments: assignments).activate(profile)

        XCTAssertEqual(rememberedZones(of: news, in: assignments), [1])
        XCTAssertEqual(rememberedZones(of: renamed, in: assignments), [0])
    }

    // MARK: - Opening missing apps

    func testAWindowThatWillNotMoveIsSkippedAndItsAppNotOpenedAgain() {
        launchable = [Self.terminal]
        snapsSucceed = false
        open(Self.terminal)
        var profile = makeProfile(placing: [Self.terminal])
        profile.launchesMissingApps = true

        let activation = makeActivator().activate(profile)

        XCTAssertEqual(activation.skipped, profile.placements)
        XCTAssertTrue(launched.isEmpty)
    }

    func testAnOpenAppWithFewerWindowsThanPlacementsIsNotOpenedAgain() {
        launchable = [Self.terminal]
        open(Self.terminal)
        var profile = makeProfile(placing: [Self.terminal, Self.terminal])
        profile.launchesMissingApps = true

        let activation = makeActivator().activate(profile)

        XCTAssertEqual(activation.placed.count, 1)
        XCTAssertEqual(activation.skipped.count, 1)
        XCTAssertTrue(launched.isEmpty, "opening a running app hands back the window already placed")
    }

    func testAnOpenedAppsWindowIsRememberedInItsZone() {
        launchable = [Self.notes]
        launchedAppsShowAWindow = true
        let assignments = ZoneAssignmentStore(fileURL: assignmentsURL)
        let appeared = WindowInfo(windowID: 99, ownerPID: 1, ownerName: Self.notes, windowTitle: nil, bounds: .zero,
                                  bundleIdentifier: Self.notes, layer: 0, isOnScreen: true)
        var profile = makeProfile(placing: [Self.terminal, Self.notes])
        profile.launchesMissingApps = true
        let activator = makeActivator(assignments: assignments)
        activator.listedWindow = { _ in appeared }

        activator.activate(profile)

        XCTAssertEqual(rememberedZones(of: appeared, in: assignments), [1])
    }

    func testOpeningAnAppSaysSoBeforeItsWindowAppears() {
        launchable = [Self.notes]
        var profile = makeProfile(placing: [Self.notes])
        profile.launchesMissingApps = true
        var announced: [String] = []
        let activator = makeActivator()
        activator.willPlaceLaunchedApp = { announced.append($0) }

        activator.activate(profile)

        XCTAssertEqual(announced, [Self.notes])
    }

    func testAnAppThatIsNotInstalledIsNotAnnounced() {
        var profile = makeProfile(placing: [Self.notes])
        profile.launchesMissingApps = true
        var announced: [String] = []
        let activator = makeActivator()
        activator.willPlaceLaunchedApp = { announced.append($0) }

        activator.activate(profile)

        XCTAssertTrue(announced.isEmpty)
    }

    func testOpeningAnAlreadyRunningAppWithNoVisibleWindowsIsNotAnnounced() {
        launchable = [Self.notes]
        runningApps = [Self.notes]
        var profile = makeProfile(placing: [Self.notes])
        profile.launchesMissingApps = true
        var announced: [String] = []
        let activator = makeActivator()
        activator.willPlaceLaunchedApp = { announced.append($0) }

        let activation = activator.activate(profile)

        XCTAssertEqual(launched, [Self.notes])
        XCTAssertEqual(activation.launching, profile.placements)
        XCTAssertTrue(announced.isEmpty, "an already-running app emits no didLaunchApplication notification")
    }

    func testALaterActivationCancelsPendingWindowPlacementFromAnEarlierOne() {
        let launcher = DeferredLauncher(installed: [Self.notes])
        let assignments = ZoneAssignmentStore(fileURL: assignmentsURL)
        let appeared = WindowInfo(windowID: 99, ownerPID: 1, ownerName: Self.notes, windowTitle: nil, bounds: .zero,
                                  bundleIdentifier: Self.notes, layer: 0, isOnScreen: true)
        var snappedFrames: [CGRect] = []
        let activator = WorkspaceActivator(
            layouts: layouts,
            settings: settings,
            assignmentStore: assignments,
            windowProvider: FixedWindows(windows: []),
            launcher: launcher
        )
        activator.displaysProvider = { [Self.display] }
        activator.isAppRunning = { _ in false }
        activator.listedWindow = { _ in appeared }
        activator.snapLaunchedWindow = { _, frame in snappedFrames.append(frame) }

        let first = WorkspaceProfile(
            name: "First",
            launchesMissingApps: true,
            displayLayouts: [ProfileDisplayLayout(display: Self.display.identity, layoutID: layout.id)],
            placements: [ProfilePlacement(matcher: AppMatcher(bundleIdentifier: Self.notes),
                                          display: Self.display.identity, zoneIndices: [0])]
        )
        let second = WorkspaceProfile(
            name: "Second",
            launchesMissingApps: true,
            displayLayouts: [ProfileDisplayLayout(display: Self.display.identity, layoutID: layout.id)],
            placements: [ProfilePlacement(matcher: AppMatcher(bundleIdentifier: Self.notes),
                                          display: Self.display.identity, zoneIndices: [2])]
        )

        activator.activate(first)
        activator.activate(second)

        XCTAssertEqual(launcher.pending.count, 2)

        let standIn = AXUIElementCreateApplication(getpid())
        launcher.pending[0](standIn)

        XCTAssertTrue(snappedFrames.isEmpty, "stale launch callback must not move a window after a later activate")
        XCTAssertNil(rememberedZones(of: appeared, in: assignments))

        launcher.pending[1](standIn)

        XCTAssertEqual(snappedFrames.count, 1)
        XCTAssertEqual(rememberedZones(of: appeared, in: assignments), [2])
    }

    // MARK: - Displays sharing an identity

    func testSavingWithTwoDisplaysSharingAnIdentityKeepsOne() {
        let twin = ScreenGeometry(identity: Self.display.identity, frame: Self.display.frame,
                                  visibleFrame: Self.display.visibleFrame)

        let profile = WorkspaceProfile.capture(named: "Mirrored", displays: [Self.display, twin], layouts: layouts,
                                               windows: []) { _ in nil }

        XCTAssertEqual(profile.displayLayouts, [ProfileDisplayLayout(display: Self.display.identity,
                                                                     layoutID: layout.id)])
    }

    // MARK: - Workspaces tab

    func testWithNoWorkspacesTheTabSaysHowToSaveOne() {
        let pane = WorkspacesSettingsPane(store: store, confirmShadowedChord: { _, _ in false })

        XCTAssertTrue(Self.texts(in: pane).contains(WorkspacesSettingsPane.emptyNoteText))
    }

    func testTheTabShowsARowPerWorkspace() {
        let coding = makeProfile(placing: [Self.terminal], shortcut: Self.commandOptionW)
        store.save(coding)
        store.save(makeProfile(placing: [Self.notes]))

        let pane = WorkspacesSettingsPane(store: store, confirmShadowedChord: { _, _ in false })

        XCTAssertEqual(pane.rows.count, 2)
        XCTAssertEqual(pane.rows[coding.id]?.recorder.keyCombo, Self.commandOptionW)
    }

    func testRecordingAShortcutSavesItAndKeepsTheRow() throws {
        let coding = makeProfile(placing: [Self.terminal])
        store.save(coding)

        let pane = WorkspacesSettingsPane(store: store, confirmShadowedChord: { _, _ in false })
        let recorder = try XCTUnwrap(pane.rows[coding.id]?.recorder)

        recorder.startRecording()
        recorder.handleKeyDown(try keyDown(Self.commandOptionW))

        XCTAssertEqual(store.profile(id: coding.id)?.shortcut, Self.commandOptionW)
        XCTAssertTrue(pane.rows[coding.id]?.recorder === recorder, "the row was rebuilt under the recorder")
    }

    func testTheOpenMissingAppsCheckboxSavesIt() throws {
        let coding = makeProfile(placing: [Self.terminal])
        store.save(coding)

        let pane = WorkspacesSettingsPane(store: store, confirmShadowedChord: { _, _ in false })
        let checkbox = try XCTUnwrap(pane.rows[coding.id]?.launchCheckbox)
        checkbox.state = .on
        click(checkbox)

        XCTAssertEqual(store.profile(id: coding.id)?.launchesMissingApps, true)
    }

    func testDeleteRemovesTheWorkspaceAndItsRow() throws {
        let coding = makeProfile(placing: [Self.terminal])
        store.save(coding)

        let pane = WorkspacesSettingsPane(store: store, confirmShadowedChord: { _, _ in false })
        click(try XCTUnwrap(pane.rows[coding.id]?.deleteButton))

        XCTAssertTrue(store.profiles.isEmpty)
        XCTAssertTrue(pane.rows.isEmpty)
    }

    func testAWorkspaceSavedWhileTheTabIsOpenAppears() {
        let pane = WorkspacesSettingsPane(store: store, confirmShadowedChord: { _, _ in false })
        let coding = makeProfile(placing: [Self.terminal])

        store.save(coding)

        XCTAssertNotNil(pane.rows[coding.id])
    }

    // MARK: - Saving from the menu

    func testCancellingTheNameSavesNothing() {
        let controller = makeController()
        controller.askForWorkspaceName = { _ in nil }

        controller.saveCurrentWorkspace()

        XCTAssertTrue(store.profiles.isEmpty)
    }

    func testABlankNameTakesTheSuggestedOne() {
        let controller = makeController()
        var suggested = ""
        controller.askForWorkspaceName = { offered in
            suggested = offered

            return "   "
        }

        controller.saveCurrentWorkspace()

        XCTAssertFalse(suggested.isEmpty)
        XCTAssertEqual(store.profiles.map(\.name), [suggested])
    }

    // MARK: - Helpers

    /// A profile placing one window of each app, in zones from the left.
    ///
    /// - Parameters:
    ///   - apps: The apps' bundle identifiers.
    ///   - shortcut: The profile's shortcut.
    /// - Returns: The profile.
    private func makeProfile(placing apps: [String], shortcut: KeyCombo = .empty) -> WorkspaceProfile {
        WorkspaceProfile(
            name: "Profile \(store.profiles.count)",
            shortcut: shortcut,
            displayLayouts: [ProfileDisplayLayout(display: Self.display.identity, layoutID: layout.id)],
            placements: apps.enumerated().map { index, app in
                ProfilePlacement(matcher: AppMatcher(bundleIdentifier: app), display: Self.display.identity,
                                 zoneIndices: [index])
            }
        )
    }

    /// Opens a window of an app, behind those already open.
    ///
    /// - Parameters:
    ///   - app: The app's bundle identifier.
    ///   - title: The window's title, as Accessibility reads it.
    ///   - isTitleWithheld: Whether the window server withholds the title
    ///     from its list, as it does when Zones lacks Screen Recording.
    /// - Returns: The window as the window server lists it.
    @discardableResult
    private func open(_ app: String, titled title: String? = nil, isTitleWithheld: Bool = true) -> WindowInfo {
        let windowID = CGWindowID(windows.count + 1)
        let window = WindowInfo(windowID: windowID, ownerPID: 1, ownerName: app,
                                windowTitle: isTitleWithheld ? nil : title, bounds: .zero, bundleIdentifier: app,
                                layer: 0, isOnScreen: true)
        windows.append(window)
        resolvedTitles[windowID] = title

        return window
    }

    /// The zone memory a window is remembered in.
    ///
    /// - Parameters:
    ///   - window: The window, with its title resolved.
    ///   - assignments: Zone memory.
    /// - Returns: The zones, or nil when the window is not remembered.
    private func rememberedZones(of window: WindowInfo, in assignments: ZoneAssignmentStore) -> [Int]? {
        assignments.assignment(for: window)?.zoneIndices
    }

    /// An activator over this test's stores, recording what it moves and opens.
    ///
    /// - Parameter assignments: Zone memory; a fresh file when not given.
    /// - Returns: The activator.
    private func makeActivator(assignments: ZoneAssignmentStore? = nil) -> WorkspaceActivator {
        let activator = WorkspaceActivator(
            layouts: layouts, settings: settings,
            assignmentStore: assignments ?? ZoneAssignmentStore(fileURL: assignmentsURL),
            windowProvider: FixedWindows(windows: windows, resolvedTitles: resolvedTitles),
            launcher: ScriptedLauncher(installed: launchable, showsAWindow: launchedAppsShowAWindow) { [unowned self] in
                self.launched.append($0)
            }
        )
        activator.displaysProvider = { [Self.display] }
        activator.isAppRunning = { [unowned self] in self.runningApps.contains($0) }
        activator.snapWindow = { [unowned self] window, _ in
            guard self.snapsSucceed else {
                return false
            }

            self.moved.append(window.bundleIdentifier ?? window.ownerName)

            return true
        }
        activator.snapLaunchedWindow = { _, _ in }

        return activator
    }

    /// A controller over this test's stores.
    ///
    /// - Returns: The controller.
    private func makeController() -> ZonesController {
        let center = NotificationCenter()

        return ZonesController(
            permission: AccessibilityPermission(notificationCenter: center, trustProvider: { true }),
            settings: settings,
            layouts: layouts,
            displays: DisplayObserver(sourceCenter: center, notificationCenter: center),
            workspaces: store,
            workspaceActivator: makeActivator()
        )
    }

    /// Every label's text in a view and its subviews.
    ///
    /// - Parameter view: The view.
    /// - Returns: The texts, depth first.
    private static func texts(in view: NSView) -> [String] {
        let own = (view as? NSTextField).map { [$0.stringValue] } ?? []

        return own + view.subviews.flatMap(texts(in:))
    }

    /// Sends a control's action to its target, as a click does.
    ///
    /// - Parameter control: The control.
    private func click(_ control: NSControl) {
        guard let action = control.action else {
            return XCTFail("the control has no action")
        }

        XCTAssertTrue(NSApplication.shared.sendAction(action, to: control.target, from: control))
    }

    /// A key-down event for a chord.
    ///
    /// - Parameter combo: The chord.
    /// - Returns: The event.
    private func keyDown(_ combo: KeyCombo) throws -> NSEvent {
        try XCTUnwrap(NSEvent.keyEvent(with: .keyDown, location: .zero, modifierFlags: combo.nsModifierFlags,
                                       timestamp: 0, windowNumber: 0, context: nil, characters: "",
                                       charactersIgnoringModifiers: "", isARepeat: false, keyCode: combo.keyCode))
    }
}

/// A window list that never changes, whose titles may be withheld from the
/// plain list and read only through Accessibility.
private struct FixedWindows: WindowProvider {
    let windows: [WindowInfo]
    var resolvedTitles: [CGWindowID: String] = [:]

    /// - Returns: The windows, as the window server lists them.
    func listWindows() -> [WindowInfo] {
        windows
    }

    /// - Returns: The windows with the titles Accessibility reads.
    func listWindowsResolvingTitles() -> [WindowInfo] {
        windows.map(resolvingTitle(of:))
    }

    /// Fills in a window's title from `resolvedTitles` when present.
    ///
    /// - Parameter window: The window as listed.
    /// - Returns: The window with its resolved title, or unchanged.
    func resolvingTitle(of window: WindowInfo) -> WindowInfo {
        guard let title = resolvedTitles[window.windowID] else {
            return window
        }

        return window.retitled(title)
    }

    /// - Parameter pid: Unused.
    /// - Returns: nil.
    func appIcon(for pid: pid_t) -> NSImage? {
        nil
    }
}

/// A launcher that opens only the apps it was told are installed.
private struct ScriptedLauncher: AppLauncher {
    let installed: Set<String>

    /// Whether an opened app's window appears straight away.
    var showsAWindow = false
    let onLaunch: (String) -> Void

    /// - Parameters:
    ///   - bundleIdentifier: The app to open.
    ///   - place: Called with a stand-in window when `showsAWindow`.
    /// - Returns: Whether the app is installed.
    func launch(bundleIdentifier: String, then place: @escaping (AXUIElement) -> Void) -> Bool {
        guard installed.contains(bundleIdentifier) else {
            return false
        }

        onLaunch(bundleIdentifier)

        if showsAWindow {
            place(AXUIElementCreateApplication(getpid()))
        }

        return true
    }
}

/// A launcher that holds each launch's window callback so a test can fire it
/// out of order or after another activation.
private final class DeferredLauncher: AppLauncher {
    let installed: Set<String>
    var pending: [(AXUIElement) -> Void] = []

    /// Creates a deferred launcher for the given installed bundle identifiers.
    ///
    /// - Parameter installed: Bundle identifiers this launcher accepts.
    init(installed: Set<String>) {
        self.installed = installed
    }

    /// Stores the callback for the test to trigger later.
    ///
    /// - Parameters:
    ///   - bundleIdentifier: The app to open.
    ///   - place: Callback retained in `pending`.
    /// - Returns: Whether the app is installed.
    func launch(bundleIdentifier: String, then place: @escaping (AXUIElement) -> Void) -> Bool {
        guard installed.contains(bundleIdentifier) else {
            return false
        }

        pending.append(place)

        return true
    }
}
