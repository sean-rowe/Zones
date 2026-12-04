import AppKit

/// Which window a workspace puts in a zone: an app's, preferring the one
/// whose title was saved.
///
/// Titles change (a browser's follows its page), so the title is a
/// preference, not a requirement: a window of the right app is used when
/// none has the saved title.
public struct AppMatcher: Codable, Hashable, Sendable {
    /// The app's bundle identifier, or its process name when it has none.
    public let bundleIdentifier: String

    /// The title the window had when the workspace was saved.
    public let windowTitle: String?

    /// A matcher for an app and, optionally, a window title.
    ///
    /// - Parameters:
    ///   - bundleIdentifier: The app's bundle identifier.
    ///   - windowTitle: The window title to prefer.
    public init(bundleIdentifier: String, windowTitle: String? = nil) {
        self.bundleIdentifier = bundleIdentifier
        self.windowTitle = windowTitle
    }

    /// A matcher for the window as it is now.
    ///
    /// - Parameter window: The window.
    public init(window: WindowInfo) {
        self.init(bundleIdentifier: Self.appName(of: window), windowTitle: window.windowTitle)
    }

    /// Whether a window belongs to the app.
    ///
    /// - Parameter window: The window.
    /// - Returns: true when its app is this matcher's.
    public func isSameApp(as window: WindowInfo) -> Bool {
        Self.appName(of: window) == bundleIdentifier
    }

    /// Whether a window belongs to the app and has the saved title.
    ///
    /// - Parameter window: The window.
    /// - Returns: true when both match; false when no title was saved.
    public func isSameWindow(as window: WindowInfo) -> Bool {
        isSameApp(as: window) && windowTitle != nil && window.windowTitle == windowTitle
    }

    /// The name a window's app is known by, as zone memory names it.
    ///
    /// - Parameter window: The window.
    /// - Returns: Its bundle identifier, or its owner's name without one.
    private static func appName(of window: WindowInfo) -> String {
        window.bundleIdentifier ?? window.ownerName
    }
}

/// The layout a workspace puts on one display.
public struct ProfileDisplayLayout: Codable, Hashable, Sendable {
    /// The display.
    public let display: DisplayIdentity

    /// The layout it uses.
    public let layoutID: UUID

    /// A display's layout.
    ///
    /// - Parameters:
    ///   - display: The display.
    ///   - layoutID: The layout it uses.
    public init(display: DisplayIdentity, layoutID: UUID) {
        self.display = display
        self.layoutID = layoutID
    }
}

/// Where a workspace puts one window.
public struct ProfilePlacement: Codable, Hashable, Sendable {
    /// The window to place.
    public let matcher: AppMatcher

    /// The display it goes on.
    public let display: DisplayIdentity

    /// The zones it fills, the primary one first. One zone unless it spans.
    public let zoneIndices: [Int]

    /// A window's place.
    ///
    /// - Parameters:
    ///   - matcher: The window to place.
    ///   - display: The display it goes on.
    ///   - zoneIndices: The zones it fills, the primary one first.
    public init(matcher: AppMatcher, display: DisplayIdentity, zoneIndices: [Int]) {
        self.matcher = matcher
        self.display = display
        self.zoneIndices = zoneIndices
    }
}

/// A named arrangement of layouts and windows, restored in one step.
public struct WorkspaceProfile: Codable, Identifiable, Equatable, Sendable {
    /// The profile's identity, kept across renames.
    public let id: UUID

    /// What the menu calls it.
    public var name: String

    /// The shortcut that restores it, or `.empty` for none.
    public var shortcut: KeyCombo

    /// Whether restoring it opens the apps it names that are not running.
    public var launchesMissingApps: Bool

    /// Each display's layout.
    public var displayLayouts: [ProfileDisplayLayout]

    /// Each window's place.
    public var placements: [ProfilePlacement]

    /// A profile described directly.
    ///
    /// - Parameters:
    ///   - id: The profile's identity.
    ///   - name: What the menu calls it.
    ///   - shortcut: The shortcut that restores it.
    ///   - launchesMissingApps: Whether restoring it opens missing apps.
    ///   - displayLayouts: Each display's layout.
    ///   - placements: Each window's place.
    public init(id: UUID = UUID(), name: String, shortcut: KeyCombo = .empty,
                launchesMissingApps: Bool = false,
                displayLayouts: [ProfileDisplayLayout], placements: [ProfilePlacement]) {
        self.id = id
        self.name = name
        self.shortcut = shortcut
        self.launchesMissingApps = launchesMissingApps
        self.displayLayouts = displayLayouts
        self.placements = placements
    }

    /// The workspace as it is now: every display's layout, and every open
    /// window that is still in the zone it was last snapped into.
    ///
    /// A window counts only when its remembered snap was made under the
    /// layout its display uses now; a snap under an older layout names a
    /// zone that may no longer exist or be somewhere else.
    ///
    /// - Parameters:
    ///   - name: What the menu will call the profile.
    ///   - displays: The attached displays.
    ///   - layouts: Which layout each display uses.
    ///   - windows: The open windows, front to back.
    ///   - assignment: The zone a window was last snapped into, if any.
    /// - Returns: The profile.
    public static func capture(named name: String, displays: [ScreenGeometry], layouts: LayoutStore,
                               windows: [WindowInfo],
                               assignment: (WindowInfo) -> ZoneAssignment?) -> WorkspaceProfile {
        // Two displays can share an identity (a geometry key, when neither
        // has a hardware UUID); the layout store keeps one layout per
        // identity, so one entry each is all there is to save.
        var seenDisplays: Set<DisplayIdentity> = []
        let displayLayouts = displays.filter { seenDisplays.insert($0.identity).inserted }.compactMap { display in
            layouts.assignedLayout(for: display.identity).map {
                ProfileDisplayLayout(display: display.identity, layoutID: $0.id)
            }
        }

        let layoutByDisplay = Dictionary(uniqueKeysWithValues: displayLayouts.map { ($0.display, $0.layoutID) })

        let placements: [ProfilePlacement] = windows.compactMap { window in
            guard let snapped = assignment(window),
                  layoutByDisplay[snapped.displayIdentity] == snapped.layoutID else {
                return nil
            }

            return ProfilePlacement(matcher: AppMatcher(window: window), display: snapped.displayIdentity,
                                    zoneIndices: snapped.zoneIndices)
        }

        return WorkspaceProfile(name: name, displayLayouts: displayLayouts, placements: placements)
    }
}
