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

    private let layouts: LayoutStore
    private let settings: Settings
    private let assignmentStore: ZoneAssignmentStore
    private let windowProvider: WindowProvider
    private let launcher: AppLauncher

    /// The attached displays.
    public var displaysProvider: () -> [ScreenGeometry] = ScreenGeometry.attached

    /// Moves an open window to a frame in CG screen coordinates, reporting
    /// whether it could.
    public var snapWindow: (WindowInfo, CGRect) -> Bool

    /// Moves a just-opened app's window to a frame in CG screen coordinates.
    public var snapLaunchedWindow: (AXUIElement, CGRect) -> Void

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
    }

    /// The workspace as it is now, as a new profile: every attached display's
    /// layout and every open window still in the zone it was snapped into.
    ///
    /// - Parameter name: What the menu will call the profile.
    /// - Returns: The profile, not yet saved.
    public func captureCurrentWorkspace(named name: String) -> WorkspaceProfile {
        WorkspaceProfile.capture(named: name, displays: displaysProvider(), layouts: layouts,
                                 windows: windowProvider.listWindows()) { [assignmentStore] window in
            assignmentStore.assignment(for: window)
        }
    }

    /// Restores a profile.
    ///
    /// Each display named by the profile and attached now gets its layout
    /// back. Then each placement takes one open window of its app, the one
    /// with the saved title when there is one, and moves it into its zones.
    /// A placement with nothing to move is skipped without disturbing the
    /// rest.
    ///
    /// - Parameter profile: The profile to restore.
    /// - Returns: What happened to each placement.
    @discardableResult
    public func activate(_ profile: WorkspaceProfile) -> WorkspaceActivation {
        let displays = displaysProvider()
        let layoutIDs = Dictionary(profile.displayLayouts.map { ($0.display, $0.layoutID) }) { first, _ in first }
        var unclaimed = windowProvider.listWindows()
        var launchedApps: Set<String> = []
        var activation = WorkspaceActivation()

        applyLayouts(layoutIDs, on: displays)

        for placement in profile.placements {
            guard let display = displays.first(where: { $0.identity == placement.display }),
                  let layoutID = layoutIDs[placement.display],
                  let frame = zoneFrame(of: placement, layoutID: layoutID, on: display) else {
                activation.skipped.append(placement)

                continue
            }

            if let window = Self.claimWindow(matching: placement.matcher, from: &unclaimed),
               snapWindow(window, frame) {
                assignmentStore.assign(window: window, display: display.identity, layoutID: layoutID,
                                       zoneIndex: placement.zoneIndices[0], zoneIndices: placement.zoneIndices,
                                       snappedRect: frame)
                activation.placed.append(placement)
            } else if shouldLaunch(placement, of: profile, launched: launchedApps),
                      launcher.launch(bundleIdentifier: placement.matcher.bundleIdentifier,
                                      then: { [snapLaunchedWindow] in snapLaunchedWindow($0, frame) }) {
                launchedApps.insert(placement.matcher.bundleIdentifier)
                activation.launching.append(placement)
            } else {
                activation.skipped.append(placement)
            }
        }

        logSkipped(activation.skipped, in: profile)

        return activation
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

    /// The frame a placement's window fills: its zones' bounding box.
    ///
    /// - Parameters:
    ///   - placement: The placement.
    ///   - layoutID: The layout the profile puts on its display.
    ///   - display: The display.
    /// - Returns: The frame in CG screen coordinates, or nil when the layout
    ///   has been deleted or no longer has every zone the placement names.
    private func zoneFrame(of placement: ProfilePlacement, layoutID: UUID, on display: ScreenGeometry) -> CGRect? {
        guard let layout = layouts.layout(id: layoutID), !placement.zoneIndices.isEmpty else {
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

        return CoordinateConverter.appKitToCG(bounding)
    }

    /// Takes the window a matcher names out of the unclaimed ones: the one
    /// with the saved title if open, otherwise the frontmost of its app.
    ///
    /// - Parameters:
    ///   - matcher: The window wanted.
    ///   - unclaimed: Windows no placement has taken yet, front to back.
    /// - Returns: The window, or nil when no window of the app is open.
    static func claimWindow(matching matcher: AppMatcher, from unclaimed: inout [WindowInfo]) -> WindowInfo? {
        guard let index = unclaimed.firstIndex(where: matcher.isSameWindow)
                ?? unclaimed.firstIndex(where: matcher.isSameApp) else {
            return nil
        }

        return unclaimed.remove(at: index)
    }

    /// Whether a placement with no open window should open its app.
    ///
    /// - Parameters:
    ///   - placement: The placement.
    ///   - profile: The profile it belongs to.
    ///   - launched: Apps this activation has already opened; an app opened
    ///     once has one first window to give, so a second placement of it
    ///     is skipped.
    /// - Returns: true when the profile opens missing apps and this one has
    ///   not been opened yet.
    private func shouldLaunch(_ placement: ProfilePlacement, of profile: WorkspaceProfile,
                              launched: Set<String>) -> Bool {
        profile.launchesMissingApps && !launched.contains(placement.matcher.bundleIdentifier)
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
