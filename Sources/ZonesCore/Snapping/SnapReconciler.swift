import CoreGraphics
import Foundation

/// Verdict of whether a window accepted a target snap rectangle.
public enum SnapVerdict: Equatable, Sendable {
    /// The window accepted the frame within quantisation slack on both axes.
    case accepted
    /// The window refused one or both axes beyond quantisation slack (e.g. minimum size constraints).
    case axisRefused(widthRefused: Bool, heightRefused: Bool, actual: CGRect, target: CGRect)

    /// True when the window ended up where it was asked to go.
    public var isAccepted: Bool {
        self == .accepted
    }

    /// True when the window moved into the zone well enough to count as placed.
    ///
    /// A single-axis refusal (such as a minimum-size clamp) still counts as
    /// placed; refusing both size axes means the snap did not take.
    public var countsAsPlaced: Bool {
        switch self {
        case .accepted:
            return true

        case .axisRefused(let isWidthRefused, let isHeightRefused, _, _):
            return !(isWidthRefused && isHeightRefused)
        }
    }
}

/// Evaluates whether an actual window frame complies with a requested snap frame,
/// accounting for macOS character-cell quantization and minimum-size clamping.
///
/// NOTE: Never uses exact CGRect equality (`==`).
public enum SnapReconciler {
    /// Maximum deviation (in points) permitted on each axis to consider the snap successful.
    /// Covers character-cell stepping (Terminal) and minor platform insets.
    public static let quantisationSlack: CGFloat = 16.0

    /// Compares actual frame against target frame using slack tolerance on all edges.
    ///
    /// - Parameters:
    ///   - actual: the frame the window reports after the snap.
    ///   - target: the frame it was asked to take.
    ///   - slack: the largest difference, in points, that still counts as a match.
    /// - Returns: `.accepted`, or `.axisRefused` saying which size axis was
    ///   refused. A window that took the size but sits in the wrong place is
    ///   refused with both flags false.
    public static func reconcile(actual: CGRect, target: CGRect, slack: CGFloat = quantisationSlack) -> SnapVerdict {
        let isWidthRefused = abs(actual.width - target.width) > slack
        let isHeightRefused = abs(actual.height - target.height) > slack
        let isPositionRefused = abs(actual.origin.x - target.origin.x) > slack
            || abs(actual.origin.y - target.origin.y) > slack

        guard isWidthRefused || isHeightRefused || isPositionRefused else { return .accepted }

        return .axisRefused(
            widthRefused: isWidthRefused,
            heightRefused: isHeightRefused,
            actual: actual,
            target: target
        )
    }
}
