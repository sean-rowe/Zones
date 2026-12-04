import ApplicationServices
import CoreGraphics
import Foundation

/// What a snap asked for and what the window actually did.
public struct SnapResult: Equatable, Sendable {
    public let verdict: SnapVerdict
    public let targetFrame: CGRect
    public let actualFrame: CGRect

    /// Records the outcome of one snap.
    ///
    /// - Parameters:
    ///   - verdict: whether the window accepted the frame.
    ///   - targetFrame: the frame requested, in CG screen coordinates.
    ///   - actualFrame: the frame the window reported afterwards.
    public init(verdict: SnapVerdict, targetFrame: CGRect, actualFrame: CGRect) {
        self.verdict = verdict
        self.targetFrame = targetFrame
        self.actualFrame = actualFrame
    }
}

/// Applies target zone frames to windows via Accessibility APIs.
/// Strictly uses the size -> position -> size dance and avoids infinite retry loops.
///
/// A class because one snapper is shared by the controller, the hotkey manager
/// and the restorer, and its seams are set after it has been handed out.
public final class WindowSnapper {
    /// How far, in points, a window's origin may sit from the target before it
    /// is moved back. Below this the difference is rounding, not a refusal.
    private static let originDriftTolerance: CGFloat = 1.0

    private static let logCategory = "Snap"

    public var windowMatcher: WindowMatcher
    public var onSnapFrame: ((CGRect) -> Void)?

    /// Seam: the height of a Tack tab strip on top of this window, if the
    /// window is the active tab of a Tack group. See `TackTabStrip`.
    public var tabStripHeight: (AXUIElement) -> CGFloat?

    /// Creates a snapper.
    ///
    /// - Parameters:
    ///   - windowMatcher: finds the Accessibility element behind a window.
    ///   - tabStripDetector: looks for a Tack tab strip above a window.
    public init(windowMatcher: WindowMatcher = WindowMatcher(),
                tabStripDetector: TackTabStripDetector = TackTabStripDetector()) {
        self.windowMatcher = windowMatcher

        tabStripHeight = { element in
            guard let windowID = windowMatcher.cgWindowID(for: element) else { return nil }

            return tabStripDetector.stripHeight(forWindowID: windowID)
        }
    }

    /// Snaps a window identified by WindowInfo to a target frame in CoreGraphics screen coordinates.
    ///
    /// - Parameters:
    ///   - window: the window as the window server lists it.
    ///   - targetCGFrame: the zone to fill, in CG screen coordinates.
    /// - Returns: the outcome, or nil when the window has no Accessibility
    ///   element to move.
    @discardableResult
    public func snap(window: WindowInfo, to targetCGFrame: CGRect) -> SnapResult? {
        guard let axElement = windowMatcher.findAXElement(for: window) else {
            ZonesLog.error(Self.logCategory, "Could not find AXElement for window: \(window.logName)")

            return nil
        }

        return snap(element: axElement, to: targetCGFrame)
    }

    /// Snaps an AXUIElement to a target frame in CoreGraphics screen coordinates.
    ///
    /// - Parameters:
    ///   - element: the window's Accessibility element.
    ///   - zoneCGFrame: the zone to fill, in CG screen coordinates.
    /// - Returns: the frame asked for, the frame taken and the verdict.
    @discardableResult
    public func snap(element: AXUIElement, to zoneCGFrame: CGRect) -> SnapResult {
        let targetCGFrame = targetFrame(for: element, in: zoneCGFrame)
        onSnapFrame?(targetCGFrame)
        let window = AccessibilityElement(element)

        // 1. Apply the size -> position -> size dance
        window.setFrame(targetCGFrame)
        window.raise()

        // 2. Read what the window actually took
        let actual = anchoredFrame(of: window, at: targetCGFrame)

        // 3. Reconcile against target with quantisation slack
        let verdict = SnapReconciler.reconcile(actual: actual, target: targetCGFrame)
        log(verdict, target: targetCGFrame, actual: actual)

        return SnapResult(verdict: verdict, targetFrame: targetCGFrame, actualFrame: actual)
    }

    /// The frame the window itself should take inside a zone.
    ///
    /// - Parameters:
    ///   - element: the window's Accessibility element.
    ///   - zoneCGFrame: the whole zone, in CG screen coordinates.
    /// - Returns: the zone, less the band of a Tack tab strip if the window
    ///   wears one.
    private func targetFrame(for element: AXUIElement, in zoneCGFrame: CGRect) -> CGRect {
        // A window wearing a Tack tab strip gets the zone minus the strip, so
        // strip and window together fill the zone. Snapped to the whole zone,
        // Tack pushes the window down to make room and it overhangs the zone.
        guard let stripHeight = tabStripHeight(element) else { return zoneCGFrame }

        let targetCGFrame = TackTabStrip.frame(zoneCGFrame, leavingRoomFor: stripHeight)
        ZonesLog.info(Self.logCategory,
                      "Tack tab strip \(Int(stripHeight))pt above window; target \(zoneCGFrame) → \(targetCGFrame)")

        return targetCGFrame
    }

    /// Reads back where the window landed, moving it once more if it drifted.
    ///
    /// - Parameters:
    ///   - window: the window just resized.
    ///   - targetCGFrame: the frame it was asked to take.
    /// - Returns: the window's frame, or the target when the window will not
    ///   report one.
    private func anchoredFrame(of window: AccessibilityElement, at targetCGFrame: CGRect) -> CGRect {
        let actual = window.frame ?? targetCGFrame
        let xDrift = abs(actual.origin.x - targetCGFrame.origin.x)
        let yDrift = abs(actual.origin.y - targetCGFrame.origin.y)

        guard xDrift > Self.originDriftTolerance || yDrift > Self.originDriftTolerance else { return actual }

        // If the window clamped or shifted origin during sizing, ensure it is anchored at target origin
        window.position = targetCGFrame.origin

        return window.frame ?? actual
    }

    /// Writes the outcome of a snap to the log.
    ///
    /// - Parameters:
    ///   - verdict: what the reconciler decided.
    ///   - target: the frame requested.
    ///   - actual: the frame the window took.
    private func log(_ verdict: SnapVerdict, target: CGRect, actual: CGRect) {
        switch verdict {
        case .accepted:
            ZonesLog.info(Self.logCategory, "Snap accepted: target=\(target), actual=\(actual)")

        case .axisRefused(let isWidthRefused, let isHeightRefused, let refusedFrame, let wantedFrame):
            ZonesLog.info(Self.logCategory,
                          "Window refused axis: width=\(isWidthRefused), height=\(isHeightRefused), "
                              + "actual=\(refusedFrame), target=\(wantedFrame)")
        }
    }
}
