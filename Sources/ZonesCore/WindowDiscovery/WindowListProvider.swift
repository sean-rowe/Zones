import CoreGraphics
import AppKit

/// Where the app gets its list of windows from. A protocol so tests can hand
/// over windows that are not really on screen.
public protocol WindowProvider {
    /// The windows Zones may move.
    ///
    /// - Returns: every admitted window, front to back.
    func listWindows() -> [WindowInfo]

    /// The icon of the application that owns a window.
    ///
    /// - Parameter pid: the owning process.
    /// - Returns: the icon, or nil when the process is gone.
    func appIcon(for pid: pid_t) -> NSImage?

    /// The windows Zones may move, with titles filled in where the window
    /// server withheld them.
    ///
    /// - Returns: every admitted window, front to back.
    func listWindowsResolvingTitles() -> [WindowInfo]

    /// One window with its title filled in where the window server withheld
    /// it, for naming a window without listing the rest.
    ///
    /// - Parameter window: the window as listed.
    /// - Returns: the window, with a title when one can be had.
    func resolvingTitle(of window: WindowInfo) -> WindowInfo
}

extension WindowProvider {
    /// By default a provider has no better source of titles than its list.
    ///
    /// - Returns: the same windows `listWindows()` gives.
    public func listWindowsResolvingTitles() -> [WindowInfo] { listWindows() }

    /// By default a provider has no better source of titles than its list.
    ///
    /// - Parameter window: the window as listed.
    /// - Returns: the same window.
    public func resolvingTitle(of window: WindowInfo) -> WindowInfo { window }
}

/// What `listWindows` decided about one window the system reported.
public enum WindowAdmission: Equatable {
    case admitted
    /// Not on the normal window layer. Menus, panels, overlays and some
    /// meeting windows live above it; a window Zones moves has to be one the
    /// user thinks of as a window.
    case notNormalLayer(Int)
    /// Smaller than "50"pt on a side — utility and invisible windows.
    case tooSmall(CGSize)
    case zonesOwn
    case noBounds
    /// The window server named no owning process, so there is no application
    /// to ask for the window.
    case noOwner

    /// True when the window may be moved by Zones.
    public var isAdmitted: Bool { self == .admitted }

    /// The verdict in words.
    public var reason: String {
        switch self {
        case .admitted:
            return "admitted"

        case .notNormalLayer(let layer):
            return "rejected: layer \(layer), not \(WindowServerList.normalLayer)"

        case .tooSmall(let size):
            return "rejected: \(Int(size.width))x\(Int(size.height)), "
                + "under \(Int(WindowListProvider.minimumSideLength))pt"

        case .zonesOwn:
            return "rejected: Zones' own window"

        case .noBounds:
            return "rejected: no bounds reported"

        case .noOwner:
            return "rejected: no owning process reported"
        }
    }
}

/// Enumerates visible windows on the system using CGWindowListCopyWindowInfo
public struct WindowListProvider: WindowProvider {
    /// A window must be larger than this on both sides, in points, to be one
    /// Zones moves. Anything smaller is a utility or invisible window.
    public static let minimumSideLength: CGFloat = 50

    /// Creates the provider; it holds no state.
    public init() {}

    /// Returns all visible, normal-layer windows (excluding our own, desktop elements, tiny windows)
    ///
    /// - Returns: the admitted windows, front to back; empty when the window
    ///   server gave no list.
    public func listWindows() -> [WindowInfo] {
        guard let entries = WindowServerList.onScreenEntries() else { return [] }

        let myPID = ProcessInfo.processInfo.processIdentifier

        return entries.compactMap { Self.windowInfo(from: $0, myPID: myPID) }
    }

    /// Apply the same rules `listWindows` applies, but keep the verdict.
    ///
    /// - Parameters:
    ///   - layer: the window-server layer, if the entry gave one.
    ///   - ownerPID: the owning process, if the entry gave one.
    ///   - myPID: Zones' own process, whose windows are never moved.
    ///   - bounds: the window's bounds, if the entry gave them.
    /// - Returns: `.admitted`, or the first reason the window is held back.
    public static func admit(layer: Int?, ownerPID: pid_t?, myPID: pid_t,
                             bounds: CGRect?) -> WindowAdmission {
        guard let layer else { return .notNormalLayer(-1) }

        guard let ownerPID else { return .noOwner }

        guard layer == WindowServerList.normalLayer else { return .notNormalLayer(layer) }

        guard ownerPID != myPID else { return .zonesOwn }

        guard let bounds else { return .noBounds }

        guard bounds.width > minimumSideLength && bounds.height > minimumSideLength else {
            return .tooSmall(bounds.size)
        }

        return .admitted
    }

    /// Get the app icon for a given PID
    ///
    /// - Parameter pid: the owning process.
    /// - Returns: the icon, or nil when the process is gone.
    public func appIcon(for pid: pid_t) -> NSImage? {
        NSRunningApplication(processIdentifier: pid)?.icon
    }

    /// Lists windows and, for those the window server gave no title, asks the
    /// owning application for it over Accessibility.
    ///
    /// - Returns: the admitted windows, front to back.
    public func listWindowsResolvingTitles() -> [WindowInfo] {
        let windows = listWindows()
        let pidsNeedingTitles = Set(windows.filter(Self.lacksTitle).map(\.ownerPID))

        guard !pidsNeedingTitles.isEmpty else { return windows }

        var axWindowsByPID: [pid_t: [AccessibilityElement]] = [:]

        for pid in pidsNeedingTitles {
            axWindowsByPID[pid] = AccessibilityElement(pid: pid).windows ?? []
        }

        return windows.map { Self.resolvingTitle(of: $0, among: axWindowsByPID[$0.ownerPID] ?? []) }
    }

    /// Asks one window's application for its title over Accessibility, when
    /// the window server gave none.
    ///
    /// - Parameter window: the window as the window server lists it.
    /// - Returns: the window with a title, or unchanged when it already has
    ///   one or none can be found.
    public func resolvingTitle(of window: WindowInfo) -> WindowInfo {
        guard Self.lacksTitle(window) else { return window }

        return Self.resolvingTitle(of: window, among: AccessibilityElement(pid: window.ownerPID).windows ?? [])
    }

    /// Builds a `WindowInfo` from a window-server entry, if Zones may move
    /// the window.
    ///
    /// - Parameters:
    ///   - entry: one window's dictionary.
    ///   - myPID: Zones' own process.
    /// - Returns: nil when the entry is incomplete or the window is held back.
    private static func windowInfo(from entry: [String: Any], myPID: pid_t) -> WindowInfo? {
        guard let windowID = entry[kCGWindowNumber as String] as? CGWindowID,
              let ownerPID = entry[kCGWindowOwnerPID as String] as? pid_t,
              let ownerName = entry[kCGWindowOwnerName as String] as? String,
              let layer = entry[kCGWindowLayer as String] as? Int,
              let bounds = WindowServerList.bounds(of: entry) else { return nil }

        guard admit(layer: layer, ownerPID: ownerPID, myPID: myPID, bounds: bounds).isAdmitted else { return nil }

        return WindowInfo(
            windowID: windowID,
            ownerPID: ownerPID,
            ownerName: ownerName,
            windowTitle: entry[kCGWindowName as String] as? String,
            bounds: bounds,
            bundleIdentifier: NSRunningApplication(processIdentifier: ownerPID)?.bundleIdentifier,
            layer: layer,
            isOnScreen: entry[kCGWindowIsOnscreen as String] as? Bool ?? false
        )
    }

    /// Whether the window server gave a window no title.
    ///
    /// - Parameter window: the window to look at.
    /// - Returns: true when the title is missing or empty.
    private static func lacksTitle(_ window: WindowInfo) -> Bool {
        window.windowTitle?.isEmpty ?? true
    }

    /// Fills in a window's title from its application's Accessibility windows.
    ///
    /// - Parameters:
    ///   - window: the window as the window server lists it.
    ///   - axWindows: the Accessibility windows of the owning application.
    /// - Returns: the window with a title, or unchanged when it already has
    ///   one or none can be found.
    private static func resolvingTitle(of window: WindowInfo,
                                       among axWindows: [AccessibilityElement]) -> WindowInfo {
        guard lacksTitle(window) else { return window }

        let matcher = WindowMatcher()

        guard let title = counterpart(of: window, among: axWindows,
                                      windowID: { matcher.cgWindowID(for: $0.element) },
                                      frame: \.frame)?.title,
              !title.isEmpty else { return window }

        return window.retitled(title)
    }

    /// Picks a listed window's counterpart among its application's
    /// Accessibility windows: the one with the same window ID, else the only
    /// candidate when its ID is unknown, else a candidate with an unknown ID
    /// at the same frame. Candidates whose window ID is known to differ are
    /// never chosen by either fallback. The ID comes first because a window
    /// that has just been dragged or snapped is no longer where its listing
    /// says.
    ///
    /// - Parameters:
    ///   - window: the window as the window server lists it.
    ///   - candidates: the application's Accessibility windows.
    ///   - windowID: reads a candidate's window ID, nil when it cannot.
    ///   - frame: reads a candidate's frame, nil when it cannot.
    /// - Returns: the counterpart, or nil when none can be told apart.
    static func counterpart<Candidate>(of window: WindowInfo, among candidates: [Candidate],
                                       windowID: (Candidate) -> CGWindowID?,
                                       frame: (Candidate) -> CGRect?) -> Candidate? {
        let identified = candidates.map { (candidate: $0, id: windowID($0)) }

        if let sameID = identified.first(where: { $0.id == window.windowID }) {
            return sameID.candidate
        }

        let unidentified = identified.filter { $0.id == nil }

        if candidates.count == 1 {
            return unidentified.first?.candidate
        }

        let tolerance = WindowMatcher.frameMatchTolerance

        return unidentified.first { entry in
            guard let candidateFrame = frame(entry.candidate) else {
                return false
            }

            return abs(candidateFrame.origin.x - window.bounds.origin.x) < tolerance
                && abs(candidateFrame.origin.y - window.bounds.origin.y) < tolerance
                && abs(candidateFrame.width - window.bounds.width) < tolerance
                && abs(candidateFrame.height - window.bounds.height) < tolerance
        }?.candidate
    }
}
