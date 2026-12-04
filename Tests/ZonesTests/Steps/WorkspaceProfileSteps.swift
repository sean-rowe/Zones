import XCTest
import AppKit
import ApplicationServices
import Carbon.HIToolbox
@testable import ZonesCore

/// Steps for workspace_profiles.feature.
///
/// The controller, the stores and the activator are the real ones. Only the
/// edges are replaced: the window list, the call that moves a window, and the
/// call that opens an app, none of which a test can make for real.
final class WorkspaceProfileSteps {
    /// Two displays side by side, as a test describes them.
    private enum Geometry {
        static let displaySize = CGSize(width: 1920, height: 1080)
        static let menuBarHeight: CGFloat = 25
        static let windowFrame = CGRect(x: 200, y: 200, width: 600, height: 400)
    }

    /// The most a restore may take, from AC-2.
    private static let restoreTimeLimit: TimeInterval = 0.3

    /// Zone numbers in the scenarios count from 1; indices count from 0.
    private static let firstZoneNumber = 1

    /// The layout a display switches to after a profile was saved.
    private static let otherLayoutColumns = 4

    /// The shortcut the shortcut scenario gives its profile.
    private static let controlOptionC = KeyCombo(keyCode: UInt16(kVK_ANSI_C),
                                                 modifierFlags: NSEvent.ModifierFlags([.control, .option]).rawValue)

    /// The apps the scenarios name, by the name they use.
    private static let bundleIdentifiers = [
        "Terminal": "com.apple.Terminal",
        "Safari": "com.apple.Safari",
        "Notes": "com.apple.Notes",
        "Mail": "com.apple.mail",
    ]

    private let left = WorkspaceProfileSteps.display(named: "left-display", originX: 0)
    private let right = WorkspaceProfileSteps.display(named: "right-display", originX: Geometry.displaySize.width)

    private var settings: Settings!
    private var layouts: LayoutStore!
    private var assignmentsURL: URL!
    private var assignments: ZoneAssignmentStore!
    private var profiles: WorkspaceProfileStore!
    private var openWindows: OpenWindows!
    private var launcher: RecordingLauncher!
    private var hotKeyManager: HotKeyManager!
    private var controller: ZonesController!

    private var nextWindowID: CGWindowID = 1
    private var movedWindows: [CGWindowID: CGRect] = [:]
    private var launchedWindowFrame: CGRect?
    private var lastActivation: WorkspaceActivation?
    private var restoreDuration: TimeInterval = 0
    private var savedProfileName = ""

    /// Builds the world the scenarios share and registers the steps.
    ///
    /// - Parameter registry: Where the steps are registered.
    func register(in registry: StepRegistry) {
        buildWorld()
        registerDisplaySteps(in: registry)
        registerSavingSteps(in: registry)
        registerRestoringSteps(in: registry)
        registerMissingAppSteps(in: registry)
    }

    /// Puts the coordinate seam back and removes the zone memory file.
    func tearDown() {
        CoordinateConverter.primaryScreenHeightProvider = nil
        try? FileManager.default.removeItem(at: assignmentsURL)
    }

    // MARK: - World

    /// The stores, fakes and controller every scenario starts from.
    private func buildWorld() {
        let center = NotificationCenter()
        CoordinateConverter.primaryScreenHeightProvider = { Geometry.displaySize.height }

        settings = Settings(storage: InMemorySettingsStorage(), notificationCenter: center)
        settings.update { $0.flashZonesOnLayoutSwitch = false }
        layouts = LayoutStore(storage: InMemorySettingsStorage())
        profiles = WorkspaceProfileStore(storage: InMemorySettingsStorage(), notificationCenter: center)
        openWindows = OpenWindows()
        launcher = RecordingLauncher()
        hotKeyManager = HotKeyManager()

        assignmentsURL = FileManager.default.temporaryDirectory
            .appendingPathComponent("workspace_profile_steps_\(UUID().uuidString).json")
        assignments = ZoneAssignmentStore(fileURL: assignmentsURL)

        let activator = WorkspaceActivator(layouts: layouts, settings: settings, assignmentStore: assignments,
                                           windowProvider: openWindows, launcher: launcher)
        activator.displaysProvider = { [left, right] in [left, right] }
        activator.snapWindow = { [unowned self] window, frame in
            self.movedWindows[window.windowID] = frame

            return true
        }
        activator.snapLaunchedWindow = { [unowned self] _, frame in
            self.launchedWindowFrame = frame
        }

        controller = ZonesController(
            permission: AccessibilityPermission(notificationCenter: center, trustProvider: { true }),
            settings: settings,
            layouts: layouts,
            displays: DisplayObserver(sourceCenter: center, notificationCenter: center),
            hotKeyManager: hotKeyManager,
            assignmentStore: assignments,
            workspaces: profiles,
            workspaceActivator: activator
        )
    }

    // MARK: - Displays

    private func registerDisplaySteps(in registry: StepRegistry) {
        registry.given("two displays side by side") { _ in
            // The activator was given the two displays when the world was built.
        }

        registry.given("the left display uses a (\\d+)-column layout and the right a (\\d+)-column layout") { args in
            self.useColumns(Int(args[0])!, on: self.left)
            self.useColumns(Int(args[1])!, on: self.right)
        }

        registry.given("the (left|right) display has since switched to another layout") { args in
            self.useColumns(Self.otherLayoutColumns, on: self.display(args[0]))
        }
    }

    // MARK: - Saving (AC-1)

    private func registerSavingSteps(in registry: StepRegistry) {
        registry.given("(\\w+) is snapped into zone (\\d+) of the (left|right) display") { args in
            let display = self.display(args[2])
            let layoutID = try XCTUnwrap(self.layouts.assignedLayout(for: display.identity)).id

            self.snap(self.open(args[0]), intoZone: Int(args[1])!, on: display, layoutID: layoutID)
        }

        registry.given("(\\w+) is open but was snapped under a layout the display no longer uses") { args in
            self.snap(self.open(args[0]), intoZone: Self.firstZoneNumber, on: self.left, layoutID: UUID())
        }

        registry.when("I save the current workspace as \"([^\"]+)\"") { args in
            self.savedProfileName = args[0]
            self.controller.askForWorkspaceName = { _ in args[0] }
            self.controller.saveCurrentWorkspace()
        }

        registry.then("the \"([^\"]+)\" profile records the layout of both displays") { args in
            let profile = try self.profile(named: args[0])
            let expected = try [self.left, self.right].map { display in
                ProfileDisplayLayout(display: display.identity,
                                     layoutID: try XCTUnwrap(self.layouts.assignedLayout(for: display.identity)).id)
            }

            XCTAssertEqual(Set(profile.displayLayouts), Set(expected))
        }

        registry.then("it puts (\\w+) in zone (\\d+) of the (left|right) display") { args in
            let placement = try self.placement(of: args[0])

            XCTAssertEqual(placement.display, self.display(args[2]).identity)
            XCTAssertEqual(placement.zoneIndices, [Int(args[1])! - Self.firstZoneNumber])
        }

        registry.then("it does not put (\\w+) anywhere") { args in
            let bundleIdentifier = try self.bundleIdentifier(of: args[0])
            let placements = try self.profile(named: self.savedProfileName).placements

            XCTAssertFalse(placements.contains { $0.matcher.bundleIdentifier == bundleIdentifier })
        }

        registry.then("it remembers each window's title") { _ in
            for placement in try self.profile(named: self.savedProfileName).placements {
                let window = self.openWindows.windows.first(where: placement.matcher.isSameApp)

                XCTAssertEqual(placement.matcher.windowTitle, window?.windowTitle)
            }
        }
    }

    // MARK: - Restoring (AC-2)

    private func registerRestoringSteps(in registry: StepRegistry) {
        registry.given("a saved \"([^\"]+)\" profile puts (\\w+) in zone (\\d+) and (\\w+) in zone (\\d+) of the (left|right) display") { args in
            let display = self.display(args[5])

            try self.saveProfile(named: args[0], placing: [
                (self.matcher(args[1]), display, Int(args[2])!),
                (self.matcher(args[3]), display, Int(args[4])!),
            ])
        }

        registry.given("a saved \"([^\"]+)\" profile puts the (\\w+) window titled \"([^\"]+)\" in zone (\\d+) of the (left|right) display") { args in
            try self.saveProfile(named: args[0], placing: [
                (self.matcher(args[1], titled: args[2]), self.display(args[4]), Int(args[3])!),
            ])
        }

        registry.given("the \"([^\"]+)\" profile's shortcut is Control-Option-C") { args in
            var profile = try self.profile(named: args[0])
            profile.shortcut = Self.controlOptionC
            self.profiles.save(profile)
        }

        registry.given("(\\w+) and (\\w+) are open somewhere else") { args in
            self.open(args[0])
            self.open(args[1])
        }

        registry.given("(\\w+) has a window titled \"([^\"]+)\" in front of one titled \"([^\"]+)\"") { args in
            self.open(args[0], titled: args[1])
            self.open(args[0], titled: args[2])
        }

        registry.when("I restore the \"([^\"]+)\" profile") { args in
            let id = try self.profile(named: args[0]).id
            let start = Date()

            self.lastActivation = self.controller.restoreWorkspace(id: id)
            self.restoreDuration = Date().timeIntervalSince(start)
        }

        registry.when("I press Control-Option-C") { _ in
            XCTAssertTrue(self.hotKeyManager.handleKeyEvent(try Self.keyDown(Self.controlOptionC)))
        }

        registry.then("the (left|right) display uses the profile's layout again") { args in
            let display = self.display(args[0])

            XCTAssertEqual(self.layouts.assignedLayout(for: display.identity)?.id, try self.savedLayoutID(for: display))
        }

        registry.then("(\\w+) fills zone (\\d+) of the (left|right) display") { args in
            let window = try XCTUnwrap(self.openWindows.windows.first { $0.ownerName == args[0] })

            XCTAssertEqual(self.movedWindows[window.windowID],
                           try self.zoneFrame(Int(args[1])!, on: self.display(args[2])))
        }

        registry.then("the (\\w+) window titled \"([^\"]+)\" fills zone (\\d+) of the (left|right) display") { args in
            let window = try self.window(of: args[0], titled: args[1])

            XCTAssertEqual(self.movedWindows[window.windowID],
                           try self.zoneFrame(Int(args[2])!, on: self.display(args[3])))
        }

        registry.then("the (\\w+) window titled \"([^\"]+)\" is not moved") { args in
            XCTAssertNil(self.movedWindows[try self.window(of: args[0], titled: args[1]).windowID])
        }

        registry.then("restoring took less than 300 ms") { _ in
            XCTAssertLessThan(self.restoreDuration, Self.restoreTimeLimit)
        }
    }

    // MARK: - Missing apps (AC-3)

    private func registerMissingAppSteps(in registry: StepRegistry) {
        registry.given("a saved \"([^\"]+)\" profile puts (\\w+), (\\w+) and (\\w+) in zones (\\d+), (\\d+) and (\\d+) of the (left|right) display") { args in
            let display = self.display(args[7])

            try self.saveProfile(named: args[0], placing: [
                (self.matcher(args[1]), display, Int(args[4])!),
                (self.matcher(args[2]), display, Int(args[5])!),
                (self.matcher(args[3]), display, Int(args[6])!),
            ])
        }

        registry.given("only (\\w+) and (\\w+) are open") { args in
            self.open(args[0])
            self.open(args[1])
        }

        registry.given("the \"([^\"]+)\" profile (does not open|opens) missing apps") { args in
            var profile = try self.profile(named: args[0])
            profile.launchesMissingApps = args[1] == "opens"
            self.profiles.save(profile)
        }

        registry.then("(\\w+) is skipped") { args in
            let skipped = try XCTUnwrap(self.lastActivation).skipped.map(\.matcher.bundleIdentifier)

            XCTAssertEqual(skipped, [try self.bundleIdentifier(of: args[0])])
        }

        registry.then("no app is opened") { _ in
            XCTAssertTrue(self.launcher.launched.isEmpty)
        }

        registry.then("(\\w+) is opened") { args in
            XCTAssertEqual(self.launcher.launched, [try self.bundleIdentifier(of: args[0])])
            XCTAssertNil(self.launchedWindowFrame, "nothing is moved before the window appears")
        }

        registry.then("when its window appears it fills zone (\\d+) of the (left|right) display") { args in
            let place = try XCTUnwrap(self.launcher.place)
            place(AXUIElementCreateApplication(getpid()))

            XCTAssertEqual(self.launchedWindowFrame, try self.zoneFrame(Int(args[0])!, on: self.display(args[1])))
        }
    }

    // MARK: - Helpers

    /// A display of the shared size, with a menu bar, at a horizontal offset.
    ///
    /// - Parameters:
    ///   - name: Its identity's key.
    ///   - originX: Its left edge, in AppKit coordinates.
    /// - Returns: The display.
    private static func display(named name: String, originX: CGFloat) -> ScreenGeometry {
        let frame = CGRect(origin: CGPoint(x: originX, y: 0), size: Geometry.displaySize)
        var visible = frame
        visible.size.height -= Geometry.menuBarHeight

        return ScreenGeometry(identity: DisplayIdentity(key: name, source: .uuid), frame: frame, visibleFrame: visible)
    }

    /// The display a scenario names.
    ///
    /// - Parameter side: "left" or "right".
    /// - Returns: The display.
    private func display(_ side: String) -> ScreenGeometry {
        side == "left" ? left : right
    }

    /// Gives a display a new layout of equal columns.
    ///
    /// - Parameters:
    ///   - columns: How many columns.
    ///   - display: The display.
    private func useColumns(_ columns: Int, on display: ScreenGeometry) {
        let layout = LayoutTemplate.columns(columns)
        layouts.save(layout)
        layouts.assign(layoutID: layout.id, to: display.identity)
    }

    /// Opens a window of an app, behind the windows already open.
    ///
    /// - Parameters:
    ///   - app: The app's name in the scenario.
    ///   - title: The window's title; "<app> window" when not given.
    /// - Returns: The window.
    @discardableResult
    private func open(_ app: String, titled title: String? = nil) -> WindowInfo {
        let window = WindowInfo(windowID: nextWindowID, ownerPID: pid_t(nextWindowID), ownerName: app,
                                windowTitle: title ?? "\(app) window", bounds: Geometry.windowFrame,
                                bundleIdentifier: Self.bundleIdentifiers[app], layer: 0, isOnScreen: true)
        nextWindowID += 1
        openWindows.windows.append(window)

        return window
    }

    /// Records in zone memory that a window was snapped into a zone.
    ///
    /// - Parameters:
    ///   - window: The window.
    ///   - zone: The zone's number, counting from 1.
    ///   - display: The display.
    ///   - layoutID: The layout the snap was made under.
    private func snap(_ window: WindowInfo, intoZone zone: Int, on display: ScreenGeometry, layoutID: UUID) {
        assignments.assign(window: window, display: display.identity, layoutID: layoutID,
                           zoneIndex: zone - Self.firstZoneNumber, snappedRect: window.bounds)
    }

    /// Saves a profile placing the given windows under the displays' current
    /// layouts.
    ///
    /// - Parameters:
    ///   - name: The profile's name.
    ///   - placing: Each window's matcher, display and zone number.
    /// - Throws: When a display has no layout.
    private func saveProfile(named name: String,
                             placing: [(matcher: AppMatcher, display: ScreenGeometry, zone: Int)]) throws {
        let displayLayouts = try [left, right].map { display in
            ProfileDisplayLayout(display: display.identity,
                                 layoutID: try XCTUnwrap(layouts.assignedLayout(for: display.identity)).id)
        }

        let placements = placing.map {
            ProfilePlacement(matcher: $0.matcher, display: $0.display.identity,
                             zoneIndices: [$0.zone - Self.firstZoneNumber])
        }

        savedProfileName = name
        profiles.save(WorkspaceProfile(name: name, displayLayouts: displayLayouts, placements: placements))
    }

    /// The saved profile with a name.
    ///
    /// - Parameter name: The name.
    /// - Returns: The profile.
    /// - Throws: When no profile has that name.
    private func profile(named name: String) throws -> WorkspaceProfile {
        try XCTUnwrap(profiles.profiles.first { $0.name == name }, "no profile named \(name)")
    }

    /// The saved profile's placement of an app.
    ///
    /// - Parameter app: The app's name in the scenario.
    /// - Returns: The placement.
    /// - Throws: When the profile does not place the app.
    private func placement(of app: String) throws -> ProfilePlacement {
        let bundleIdentifier = try bundleIdentifier(of: app)

        return try XCTUnwrap(try profile(named: savedProfileName).placements.first {
            $0.matcher.bundleIdentifier == bundleIdentifier
        })
    }

    /// The layout the saved profile puts on a display.
    ///
    /// - Parameter display: The display.
    /// - Returns: The layout's identity.
    /// - Throws: When the profile names no layout for it.
    private func savedLayoutID(for display: ScreenGeometry) throws -> UUID {
        try XCTUnwrap(try profile(named: savedProfileName).displayLayouts.first {
            $0.display == display.identity
        }).layoutID
    }

    /// Where a zone of the saved profile's layout lies on a display.
    ///
    /// - Parameters:
    ///   - zone: The zone's number, counting from 1.
    ///   - display: The display.
    /// - Returns: The zone's frame, in CG screen coordinates.
    /// - Throws: When the layout or the zone does not exist.
    private func zoneFrame(_ zone: Int, on display: ScreenGeometry) throws -> CGRect {
        let layout = try XCTUnwrap(layouts.layout(id: try savedLayoutID(for: display)))
        let frames = ZoneResolver.resolveAll(layout, in: display.visibleFrame,
                                             spacing: ZoneSpacing(settings: settings.current))

        return CoordinateConverter.appKitToCG(frames[zone - Self.firstZoneNumber])
    }

    /// A matcher for one of the scenario's apps.
    ///
    /// - Parameters:
    ///   - app: The app's name in the scenario.
    ///   - title: The window title to prefer; "<app> window" when not given.
    /// - Returns: The matcher.
    private func matcher(_ app: String, titled title: String? = nil) throws -> AppMatcher {
        AppMatcher(bundleIdentifier: try bundleIdentifier(of: app), windowTitle: title ?? "\(app) window")
    }

    /// The bundle identifier of one of the scenario's apps.
    ///
    /// - Parameter app: The app's name in the scenario.
    /// - Returns: Its bundle identifier.
    /// - Throws: When the scenario names an app the steps do not know.
    private func bundleIdentifier(of app: String) throws -> String {
        try XCTUnwrap(Self.bundleIdentifiers[app], "unknown app \(app)")
    }

    /// An open window of an app with a title.
    ///
    /// - Parameters:
    ///   - app: The app's name in the scenario.
    ///   - title: The title.
    /// - Returns: The window.
    /// - Throws: When no such window is open.
    private func window(of app: String, titled title: String) throws -> WindowInfo {
        try XCTUnwrap(openWindows.windows.first { $0.ownerName == app && $0.windowTitle == title })
    }

    /// A key-down event for a chord.
    ///
    /// - Parameter combo: The chord.
    /// - Returns: The event.
    /// - Throws: When AppKit cannot make the event.
    private static func keyDown(_ combo: KeyCombo) throws -> NSEvent {
        try XCTUnwrap(NSEvent.keyEvent(with: .keyDown, location: .zero, modifierFlags: combo.nsModifierFlags,
                                       timestamp: 0, windowNumber: 0, context: nil, characters: "",
                                       charactersIgnoringModifiers: "", isARepeat: false, keyCode: combo.keyCode))
    }
}

/// The windows a scenario has open, front to back.
private final class OpenWindows: WindowProvider {
    var windows: [WindowInfo] = []

    /// - Returns: The open windows, front to back.
    func listWindows() -> [WindowInfo] {
        windows
    }

    /// - Parameter pid: Unused.
    /// - Returns: nil: the scenarios show no icons.
    func appIcon(for pid: pid_t) -> NSImage? {
        nil
    }
}

/// Records the apps a restore opens and keeps the callback that places the
/// window, so a scenario can decide when the window appears.
private final class RecordingLauncher: AppLauncher {
    private(set) var launched: [String] = []
    private(set) var place: ((AXUIElement) -> Void)?

    /// - Parameters:
    ///   - bundleIdentifier: The app to open.
    ///   - place: Places the app's first window.
    /// - Returns: true: every app the scenarios name is installed.
    func launch(bundleIdentifier: String, then place: @escaping (AXUIElement) -> Void) -> Bool {
        launched.append(bundleIdentifier)
        self.place = place

        return true
    }
}
