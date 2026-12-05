import AppKit
import ApplicationServices

/// What restoring a workspace did with each of its placements.
public struct WorkspaceActivation: Equatable {
    /// Placements whose window was found and moved into its zone.
    public var placed: [ProfilePlacement] = []

    /// Placements whose app is being opened; its window is moved when it
    /// appears.
    public var launching: [ProfilePlacement] = []

    /// Placements left alone: no window of the app was open (and it was not
    /// to be opened), the display is not attached, the layout is gone, or
    /// the window could not be moved.
    public var skipped: [ProfilePlacement] = []
}

/// Opens an app for a workspace and hands over its first window.
public protocol AppLauncher {
    /// Opens an app, and calls back with its first window once it has one.
    ///
    /// - Parameters:
    ///   - bundleIdentifier: The app to open.
    ///   - place: Called on the main queue with the app's first window.
    /// - Returns: false when no app with that identifier is installed.
    func launch(bundleIdentifier: String, then place: @escaping (AXUIElement) -> Void) -> Bool
}

/// Opens apps through the workspace, as the Dock does.
public struct WorkspaceAppLauncher: AppLauncher {
    private static let logCategory = "Workspace"

    /// A launcher using the shared workspace.
    public init() {}

    /// Opens an app, and calls back with its first window once it has one.
    ///
    /// - Parameters:
    ///   - bundleIdentifier: The app to open.
    ///   - place: Called on the main queue with the app's first window; not
    ///     called when the app does not open or shows no window in time.
    /// - Returns: false when no app with that identifier is installed.
    public func launch(bundleIdentifier: String, then place: @escaping (AXUIElement) -> Void) -> Bool {
        guard let appURL = NSWorkspace.shared.urlForApplication(withBundleIdentifier: bundleIdentifier) else {
            return false
        }

        NSWorkspace.shared.openApplication(at: appURL, configuration: NSWorkspace.OpenConfiguration()) { app, error in
            guard let app else {
                ZonesLog.error(Self.logCategory, "\(bundleIdentifier) did not open: \(String(describing: error))")

                return
            }

            DispatchQueue.main.async {
                WindowAppearanceWaiter.waitForWindow(pid: app.processIdentifier) { window in
                    if let window {
                        place(window)
                    }
                }
            }
        }

        return true
    }
}

/// Restores a workspace profile: puts each display's layout back and moves
/// each named window into its zone.
///
/// A class because the controller keeps one and tests replace its seams.
public final class WorkspaceActivator {
    private static let logCategory = "Workspace"
    private static let initialGeneration = 0
    private static let generationStep = 1

    /// Where a placement's window goes.
    private struct Target {
        let display: DisplayIdentity
        let layoutID: UUID
        let frame: CGRect
    }

    /// An open window two ways.
    private struct OpenWindow {
        /// As `listWindows()` gives it. Zone memory is keyed by this: the
        /// drag and display-change paths record from that list, whose titles
        /// the window server may withhold.
        let listed: WindowInfo

        /// With its title read through Accessibility where the window server
        /// withheld it, so an app's windows can be told apart.
        let titled: WindowInfo
    }

    private let layouts: LayoutStore
    private let settings: Settings
    private let assignmentStore: ZoneAssignmentStore
    private let windowProvider: WindowProvider
    private let launcher: AppLauncher
    private var activationGeneration = WorkspaceActivator.initialGeneration

    /// The attached displays.
    public var displaysProvider: () -> [ScreenGeometry] = ScreenGeometry.attached

    /// Moves an open window to a frame in CG screen coordinates, reporting
    /// whether it could.
    public var snapWindow: (WindowInfo, CGRect) -> Bool

    /// Moves a just-opened app's window to a frame in CG screen coordinates.
    public var snapLaunchedWindow: (AXUIElement, CGRect) -> Void

    /// The window-server listing of a just-opened app's window, so zone
    /// memory can name it; nil when it is not listed yet.
    public var listedWindow: (AXUIElement) -> WindowInfo?

    /// Told the bundle identifier of each app this activator opens, before
    /// its window appears, so whatever else places launched apps can leave
    /// that one alone.
    public var willPlaceLaunchedApp: (String) -> Void = { _ in }

    /// Reports whether an app with the given bundle identifier is already
    /// running, even when it has no window listed on screen.
    public var isAppRunning: (String) -> Bool = { bundleIdentifier in
        !NSRunningApplication.runningApplications(withBundleIdentifier: bundleIdentifier).isEmpty
    }

    /// An activator working on the given stores.
    ///
    /// - Parameters:
    ///   - layouts: The layouts, and which display uses which.
    ///   - settings: The user's settings, for zone spacing.
    ///   - assignmentStore: Zone memory, updated for every window moved.
    ///   - windowProvider: Lists the open windows.
    ///   - launcher: Opens apps that are not running.
    ///   - snapper: Moves windows.
    public init(layouts: LayoutStore, settings: Settings, assignmentStore: ZoneAssignmentStore,
                windowProvider: WindowProvider = WindowListProvider(),
                launcher: AppLauncher = WorkspaceAppLauncher(),
                snapper: WindowSnapper = WindowSnapper()) {
        self.layouts = layouts
        self.settings = settings
        self.assignmentStore = assignmentStore
        self.windowProvider = windowProvider
        self.launcher = launcher

        self.snapWindow = { window, frame in
            snapper.snap(window: window, to: frame) != nil
        }

        self.snapLaunchedWindow = { element, frame in
            snapper.snap(element: element, to: frame)
        }

        self.listedWindow = { element in
            WindowMatcher().cgWindowID(for: element).flatMap { id in
                windowProvider.listWindows().first { $0.windowID == id }
            }
        }
    }

    /// The workspace as it is now, as a new profile: every attached display's
    /// layout and every open window still in the zone it was snapped into.
    ///
    /// - Parameter name: What the menu will call the profile.
    /// - Returns: The profile, not yet saved.
    public func captureCurrentWorkspace(named name: String) -> WorkspaceProfile {
        let windows = openWindows()
        let listedByID = Dictionary(windows.map { ($0.titled.windowID, $0.listed) }) { first, _ in first }

        return WorkspaceProfile.capture(named: name, displays: displaysProvider(), layouts: layouts,
                                        windows: windows.map(\.titled)) { [assignmentStore] window in
            assignmentStore.assignment(for: listedByID[window.windowID] ?? window)
        }
    }

    /// Restores a profile.
    ///
    /// Each display named by the profile and attached now gets its layout
    /// back. Then each placement takes one open window of its app, the one
    /// with the saved title when there is one, and moves it into its zones.
    /// An app with no open window is opened when the profile says so. A
    /// placement with nothing to move is skipped without disturbing the rest.
    ///
    /// - Parameter profile: The profile to restore.
    /// - Returns: What happened to each placement.
    @discardableResult
    public func activate(_ profile: WorkspaceProfile) -> WorkspaceActivation {
        activationGeneration &+= Self.generationStep
        let generation = activationGeneration
        let displays = displaysProvider()
        let layoutIDs = Dictionary(profile.displayLayouts.map { ($0.display, $0.layoutID) }) { first, _ in first }
        let windows = openWindows()
        let listedByID = Dictionary(windows.map { ($0.titled.windowID, $0.listed) }) { first, _ in first }
        var appsWithWindows = Set(windows.compactMap(\.titled.bundleIdentifier))
        var activation = WorkspaceActivation()

        applyLayouts(layoutIDs, on: displays)

        let targets = profile.placements.map { target(of: $0, layoutIDs: layoutIDs, on: displays) }
        let claims = Self.claimWindows(for: profile.placements.indices.filter { targets[$0] != nil }
                                           .map { ($0, profile.placements[$0].matcher) },
                                       from: windows.map(\.titled))

        for (index, placement) in profile.placements.enumerated() {
            guard let target = targets[index] else {
                activation.skipped.append(placement)

                continue
            }

            if let window = claims[index] {
                if place(window, listedAs: listedByID[window.windowID] ?? window, for: placement, at: target) {
                    activation.placed.append(placement)
                } else {
                    activation.skipped.append(placement)
                }

                continue
            }

            if shouldLaunch(placement, of: profile, appsWithWindows: appsWithWindows),
               launch(placement, at: target, generation: generation) {
                appsWithWindows.insert(placement.matcher.bundleIdentifier)
                activation.launching.append(placement)
            } else {
                activation.skipped.append(placement)
            }
        }

        logSkipped(activation.skipped, in: profile)

        return activation
    }

    /// Takes each placement's window out of the open ones, in two passes:
    /// first the windows whose saved title is open, then any window of the
    /// app for the placements still without one. One pass would let an
    /// earlier placement's fallback take the window a later one names.
    ///
    /// - Parameters:
    ///   - matchers: Each claiming placement's index and matcher, in order.
    ///   - windows: The open windows, front to back.
    /// - Returns: The window each placement claimed, by placement index.
    static func claimWindows(for matchers: [(index: Int, matcher: AppMatcher)],
                             from windows: [WindowInfo]) -> [Int: WindowInfo] {
        var unclaimed = windows
        var claims: [Int: WindowInfo] = [:]

        for match in [AppMatcher.isSameWindow(as:), AppMatcher.isSameApp(as:)] {
            for (index, matcher) in matchers where claims[index] == nil {
                if let found = unclaimed.firstIndex(where: match(matcher)) {
                    claims[index] = unclaimed.remove(at: found)
                }
            }
        }

        return claims
    }

    /// The open windows, both as listed and with their titles resolved.
    ///
    /// - Returns: The windows, front to back.
    private func openWindows() -> [OpenWindow] {
        let listedByID = Dictionary(windowProvider.listWindows().map { ($0.windowID, $0) }) { first, _ in first }

        return windowProvider.listWindowsResolvingTitles().map {
            OpenWindow(listed: listedByID[$0.windowID] ?? $0, titled: $0)
        }
    }

    /// Gives each attached display the layout the profile names for it, when
    /// that layout still exists.
    ///
    /// - Parameters:
    ///   - layoutIDs: The profile's layout for each display.
    ///   - displays: The attached displays.
    private func applyLayouts(_ layoutIDs: [DisplayIdentity: UUID], on displays: [ScreenGeometry]) {
        for display in displays {
            if let layoutID = layoutIDs[display.identity], layouts.layout(id: layoutID) != nil {
                layouts.assign(layoutID: layoutID, to: display.identity)
            }
        }
    }

    /// Where a placement's window goes: its zones' bounding box on its display.
    ///
    /// - Parameters:
    ///   - placement: The placement.
    ///   - layoutIDs: The profile's layout for each display.
    ///   - displays: The attached displays.
    /// - Returns: The target, or nil when the display is not attached, the
    ///   layout has been deleted, or it no longer has every zone named.
    private func target(of placement: ProfilePlacement, layoutIDs: [DisplayIdentity: UUID],
                        on displays: [ScreenGeometry]) -> Target? {
        guard let display = displays.first(where: { $0.identity == placement.display }),
              let layoutID = layoutIDs[placement.display],
              let layout = layouts.layout(id: layoutID),
              !placement.zoneIndices.isEmpty else {
            return nil
        }

        let frames = ZoneResolver.resolveAll(layout, in: display.visibleFrame,
                                             spacing: ZoneSpacing(settings: settings.current))

        guard placement.zoneIndices.allSatisfy(frames.indices.contains) else {
            return nil
        }

        let bounding = placement.zoneIndices.dropFirst().reduce(frames[placement.zoneIndices[0]]) {
            $0.union(frames[$1])
        }

        return Target(display: display.identity, layoutID: layoutID, frame: CoordinateConverter.appKitToCG(bounding))
    }

    /// Moves an open window into its target and remembers it there.
    ///
    /// - Parameters:
    ///   - window: The window, with its title resolved.
    ///   - listed: The same window as zone memory names it.
    ///   - placement: The placement it fills.
    ///   - target: Where it goes.
    /// - Returns: Whether the window moved.
    private func place(_ window: WindowInfo, listedAs listed: WindowInfo, for placement: ProfilePlacement,
                       at target: Target) -> Bool {
        guard snapWindow(window, target.frame) else {
            return false
        }

        remember(listed, for: placement, at: target)

        return true
    }

    /// Opens a placement's app; its first window goes to the target once it
    /// appears, unless a newer `activate(_:)` call has superseded it.
    ///
    /// - Parameters:
    ///   - placement: The placement.
    ///   - target: Where its window goes.
    ///   - generation: The activation generation that requested the launch.
    /// - Returns: false when the app is not installed.
    private func launch(_ placement: ProfilePlacement, at target: Target, generation: Int) -> Bool {
        let bundleIdentifier = placement.matcher.bundleIdentifier
        let wasRunning = isAppRunning(bundleIdentifier)

        let isLaunching = launcher.launch(bundleIdentifier: bundleIdentifier) { [weak self] element in
            guard let self, self.activationGeneration == generation else {
                return
            }

            self.placeLaunchedWindow(element, for: placement, at: target)
        }

        // An already-running app (hidden, minimised, or on another Space) posts
        // no `didLaunchApplicationNotification`, so telling the restorer to
        // skip the next launch would linger until a later real launch.
        if isLaunching && !wasRunning {
            willPlaceLaunchedApp(bundleIdentifier)
        }

        return isLaunching
    }

    /// Moves a just-opened app's window into its target and remembers it
    /// there, once the window server lists it.
    ///
    /// - Parameters:
    ///   - element: The window.
    ///   - placement: The placement it fills.
    ///   - target: Where it goes.
    private func placeLaunchedWindow(_ element: AXUIElement, for placement: ProfilePlacement, at target: Target) {
        snapLaunchedWindow(element, target.frame)

        // Zone memory names a window as the window server lists it. One not
        // listed yet is still moved; it is remembered the next time it snaps.
        if let window = listedWindow(element) {
            remember(window, for: placement, at: target)
        }
    }

    /// Records in zone memory that a window fills a placement's zones.
    ///
    /// - Parameters:
    ///   - window: The window, as listed.
    ///   - placement: The placement.
    ///   - target: Where it went.
    private func remember(_ window: WindowInfo, for placement: ProfilePlacement, at target: Target) {
        assignmentStore.assign(window: window, display: target.display, layoutID: target.layoutID,
                               zoneIndex: placement.zoneIndices[0], zoneIndices: placement.zoneIndices,
                               snappedRect: target.frame)
    }

    /// Whether a placement with no window to claim should open its app.
    ///
    /// - Parameters:
    ///   - placement: The placement.
    ///   - profile: The profile it belongs to.
    ///   - appsWithWindows: Apps with a window open, or opened by this
    ///     activation. Opening one of those again would hand back a window
    ///     another placement has already placed, so it is skipped.
    /// - Returns: true when the profile opens missing apps and this one has
    ///   no window.
    private func shouldLaunch(_ placement: ProfilePlacement, of profile: WorkspaceProfile,
                              appsWithWindows: Set<String>) -> Bool {
        profile.launchesMissingApps && !appsWithWindows.contains(placement.matcher.bundleIdentifier)
    }

    /// Notes the placements that were skipped, for anyone wondering why a
    /// window did not move.
    ///
    /// - Parameters:
    ///   - skipped: The skipped placements.
    ///   - profile: The profile restored.
    private func logSkipped(_ skipped: [ProfilePlacement], in profile: WorkspaceProfile) {
        guard !skipped.isEmpty else {
            return
        }

        let apps = skipped.map(\.matcher.bundleIdentifier).joined(separator: ", ")
        ZonesLog.info(Self.logCategory, "Workspace '\(profile.name)' skipped: \(apps)")
    }
}
