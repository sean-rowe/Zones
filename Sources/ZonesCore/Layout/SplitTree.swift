import CoreGraphics
import Foundation

/// The zone editor's model: the display recursively divided by binary splits.
///
/// A port of PineOS's `fz_split_tree.c`. Every leaf is a zone and every inner
/// node a divider, so gaps and overlaps cannot exist. Rects are normalized,
/// top-left origin, matching `Zone.rect`.
public indirect enum SplitTree: Equatable, Sendable {
    /// A zone: a region with no further divisions.
    case leaf
    /// `vertical` is a left|right divider. `ratio` places it within the node's rect.
    case split(vertical: Bool, ratio: Double, first: SplitTree, second: SplitTree)

    /// Smallest share of its parent a dragged or clicked divider may give a side.
    public static let minimumRatio = 0.10

    /// The whole display in normalized coordinates; the rect the root node occupies.
    public static let unitRect = CGRect(x: 0, y: 0, width: 1, height: 1)

    /// Every ratio a divider may take, so neither side drops below `minimumRatio`.
    private static let allowedRatios = minimumRatio...(1 - minimumRatio)

    /// How far apart two zone edges may be and still count as the same cut
    /// when a tree is rebuilt from flat zones. Loose, because stored layouts
    /// carry rounding from the gap and from earlier drags.
    private static let cutTolerance = 0.01

    /// Smallest share a side may have before its inner divider is rescaled
    /// during a drag; below this the division would blow up.
    private static let minimumRescalableShare = 0.01

    /// Path to a node: `false` steps into `first`, `true` into `second`.
    public typealias Path = [Bool]

    // MARK: Presets

    /// The editor's four presets, bound to keys 1–4 as on PineOS.
    public enum Preset: Int, CaseIterable, Sendable {
        case halves, thirds, quarters, widescreen

        /// The name shown on the preset's toolbar button.
        public var title: String {
            switch self {
            case .halves: return "Halves"
            case .thirds: return "Thirds"
            case .quarters: return "Quarters"
            case .widescreen: return "Widescreen"
            }
        }
    }

    /// Divider positions the presets are built from.
    private enum PresetRatio {
        /// An even split.
        static let half = 0.5
        /// The first of three equal parts.
        static let third = 1.0 / 3.0
        /// Widescreen's left column: 30% of the display.
        static let widescreenSide = 0.3
        /// Widescreen's centre within the remaining 70%, which makes it 40%
        /// of the display and leaves 30% for the right column.
        static let widescreenCentre = 4.0 / 7.0
    }

    /// Build one of the editor's presets.
    ///
    /// - Parameter preset: The preset to build.
    public init(preset: Preset) {
        switch preset {
        case .halves:
            self = .split(vertical: true, ratio: PresetRatio.half, first: .leaf, second: .leaf)
        case .thirds:
            self = .split(vertical: true, ratio: PresetRatio.third, first: .leaf,
                          second: .split(vertical: true, ratio: PresetRatio.half, first: .leaf, second: .leaf))
        case .quarters:
            let column = SplitTree.split(vertical: false, ratio: PresetRatio.half, first: .leaf, second: .leaf)
            self = .split(vertical: true, ratio: PresetRatio.half, first: column, second: column)
        case .widescreen:
            // 30 / 40 / 30.
            self = .split(vertical: true, ratio: PresetRatio.widescreenSide, first: .leaf,
                          second: .split(vertical: true, ratio: PresetRatio.widescreenCentre,
                                         first: .leaf, second: .leaf))
        }
    }

    // MARK: Zones

    /// Rebuild a tree from flat zones by finding a clean vertical, then
    /// horizontal, cut. Zones that cannot be expressed as binary splits
    /// collapse to one leaf, as on PineOS.
    ///
    /// - Parameters:
    ///   - zones: Normalized zone rects.
    ///   - rect: The rect the zones tile.
    public init(zones: [CGRect], in rect: CGRect = SplitTree.unitRect) {
        self = SplitTree.build(zones, in: rect)
    }

    /// Recursively cut `zones` into a tree, trying vertical cuts before
    /// horizontal ones so a grid comes back as columns of rows, as on PineOS.
    ///
    /// - Parameters:
    ///   - zones: The zones still to be separated.
    ///   - rect: The rect those zones tile.
    /// - Returns: The tree, or a single leaf when no clean cut exists.
    private static func build(_ zones: [CGRect], in rect: CGRect) -> SplitTree {
        guard zones.count > 1 else { return .leaf }

        return cut(zones, in: rect, vertical: true)
            ?? cut(zones, in: rect, vertical: false)
            ?? .leaf
    }

    /// Find a line along one axis that separates `zones` into two non-empty
    /// groups without passing through any zone, and split there.
    ///
    /// - Parameters:
    ///   - zones: The zones to separate.
    ///   - rect: The rect those zones tile.
    ///   - vertical: `true` to look for a left|right cut, `false` for top|bottom.
    /// - Returns: The split with both sides rebuilt, or `nil` when no zone
    ///   edge is a clean cut on this axis.
    private static func cut(_ zones: [CGRect], in rect: CGRect, vertical: Bool) -> SplitTree? {
        let rectStart = start(of: rect, vertical: vertical)
        let rectEnd = end(of: rect, vertical: vertical)
        let extent = vertical ? rect.width : rect.height

        for zone in zones {
            let position = end(of: zone, vertical: vertical)

            guard position > rectStart + cutTolerance, position < rectEnd - cutTolerance else { continue }

            let before = zones.filter {
                end(of: $0, vertical: vertical) <= position + cutTolerance
                    && start(of: $0, vertical: vertical) >= rectStart - cutTolerance
            }

            let after = zones.filter { start(of: $0, vertical: vertical) >= position - cutTolerance }

            // A zone straddling the line lands in neither group, so the
            // counts only add up when the cut is clean.
            guard !before.isEmpty, !after.isEmpty, before.count + after.count == zones.count else { continue }

            let ratio = (position - rectStart) / extent

            let (firstRect, secondRect) = rect.divided(atDistance: extent * ratio,
                                                       from: vertical ? .minXEdge : .minYEdge)

            return .split(vertical: vertical, ratio: ratio,
                          first: build(before, in: firstRect), second: build(after, in: secondRect))
        }

        return nil
    }

    /// A rect's leading coordinate on the axis a cut runs across.
    ///
    /// - Parameters:
    ///   - rect: The rect to read.
    ///   - vertical: `true` for the left edge, `false` for the top edge.
    /// - Returns: `minX` or `minY`.
    private static func start(of rect: CGRect, vertical: Bool) -> CGFloat {
        vertical ? rect.minX : rect.minY
    }

    /// A rect's trailing coordinate on the axis a cut runs across.
    ///
    /// - Parameters:
    ///   - rect: The rect to read.
    ///   - vertical: `true` for the right edge, `false` for the bottom edge.
    /// - Returns: `maxX` or `maxY`.
    private static func end(of rect: CGRect, vertical: Bool) -> CGFloat {
        vertical ? rect.maxX : rect.maxY
    }

    /// Leaf rects in reading order (first before second, depth first).
    ///
    /// - Parameter rect: The rect this node occupies.
    /// - Returns: One rect per zone.
    public func zoneRects(in rect: CGRect = SplitTree.unitRect) -> [CGRect] {
        switch self {
        case .leaf:
            return [rect]
        case let .split(vertical, ratio, first, second):
            let (firstRect, secondRect) = SplitTree.divide(rect, vertical: vertical, ratio: ratio)

            return first.zoneRects(in: firstRect) + second.zoneRects(in: secondRect)
        }
    }

    /// How many zones the tree describes.
    public var leafCount: Int {
        switch self {
        case .leaf: return 1
        case let .split(_, _, first, second): return first.leafCount + second.leafCount
        }
    }

    /// Cut a rect in two the way a `.split` node does.
    ///
    /// - Parameters:
    ///   - rect: The rect to divide.
    ///   - vertical: `true` for left|right, `false` for top|bottom.
    ///   - ratio: The first side's share of the rect.
    /// - Returns: The first and second sides.
    static func divide(_ rect: CGRect, vertical: Bool, ratio: Double) -> (CGRect, CGRect) {
        if vertical {
            let firstWidth = rect.width * ratio

            return (CGRect(x: rect.minX, y: rect.minY, width: firstWidth, height: rect.height),
                    CGRect(x: rect.minX + firstWidth, y: rect.minY,
                           width: rect.width - firstWidth, height: rect.height))
        }

        let firstHeight = rect.height * ratio

        return (CGRect(x: rect.minX, y: rect.minY, width: rect.width, height: firstHeight),
                CGRect(x: rect.minX, y: rect.minY + firstHeight,
                       width: rect.width, height: rect.height - firstHeight))
    }

    // MARK: Hit testing

    /// A node found under a point, and where it sits.
    public struct Hit: Equatable {
        /// How to reach the node from the root.
        public let path: Path
        /// The rect the hit node occupies (for a divider, the rect it divides).
        public let rect: CGRect
    }

    /// The leaf containing a normalized point.
    ///
    /// - Parameters:
    ///   - point: The normalized point to test.
    ///   - rect: The rect this node occupies.
    ///   - path: The path that led to this node.
    /// - Returns: The leaf, or `nil` when the point is outside `rect`.
    public func leaf(at point: CGPoint, in rect: CGRect = SplitTree.unitRect,
                     path: Path = []) -> Hit? {
        switch self {
        case .leaf:
            // Half-open, so a point on a shared edge belongs to exactly one zone.
            let isInside = point.x >= rect.minX && point.x < rect.maxX
                && point.y >= rect.minY && point.y < rect.maxY

            return isInside ? Hit(path: path, rect: rect) : nil
        case let .split(vertical, ratio, first, second):
            let (firstRect, secondRect) = SplitTree.divide(rect, vertical: vertical, ratio: ratio)

            return first.leaf(at: point, in: firstRect, path: path + [false])
                ?? second.leaf(at: point, in: secondRect, path: path + [true])
        }
    }

    /// The divider within `grab` of a normalized point. Deeper dividers win.
    ///
    /// - Parameters:
    ///   - point: The normalized point to test.
    ///   - grab: How far from a divider still counts, per axis, normalized.
    ///   - rect: The rect this node occupies.
    ///   - path: The path that led to this node.
    /// - Returns: The divider's node, or `nil` when none is close enough.
    public func divider(at point: CGPoint, grab: CGSize,
                        in rect: CGRect = SplitTree.unitRect,
                        path: Path = []) -> Hit? {
        guard case let .split(vertical, ratio, first, second) = self else { return nil }

        let (firstRect, secondRect) = SplitTree.divide(rect, vertical: vertical, ratio: ratio)

        if let hit = first.divider(at: point, grab: grab, in: firstRect, path: path + [false]) {
            return hit
        }

        if let hit = second.divider(at: point, grab: grab, in: secondRect, path: path + [true]) {
            return hit
        }

        return ownDividerIsNear(point, grab: grab, in: rect) ? Hit(path: path, rect: rect) : nil
    }

    /// Whether this node's own divider line is within `grab` of a point.
    ///
    /// - Parameters:
    ///   - point: The normalized point to test.
    ///   - grab: How far from the divider still counts, per axis, normalized.
    ///   - rect: The rect this node occupies.
    /// - Returns: `false` for a leaf, which has no divider.
    private func ownDividerIsNear(_ point: CGPoint, grab: CGSize, in rect: CGRect) -> Bool {
        guard case let .split(vertical, ratio, _, _) = self else { return false }

        if vertical {
            let dividerX = rect.minX + rect.width * ratio

            return abs(point.x - dividerX) <= grab.width && point.y >= rect.minY && point.y <= rect.maxY
        }

        let dividerY = rect.minY + rect.height * ratio

        return abs(point.y - dividerY) <= grab.height && point.x >= rect.minX && point.x <= rect.maxX
    }

    // MARK: Edits

    /// The node a path leads to.
    ///
    /// - Parameter path: Steps from this node.
    /// - Returns: The node, or `nil` when the path runs past a leaf.
    func node(at path: Path) -> SplitTree? {
        guard let step = path.first else { return self }

        guard case let .split(_, _, first, second) = self else { return nil }

        return (step ? second : first).node(at: Array(path.dropFirst()))
    }

    /// A copy of the tree with the node at `path` swapped for another.
    ///
    /// - Parameters:
    ///   - path: Steps from this node to the one being replaced.
    ///   - node: The replacement.
    /// - Returns: The new tree; unchanged when the path runs past a leaf.
    func replacing(at path: Path, with node: SplitTree) -> SplitTree {
        guard let step = path.first else { return node }

        guard case let .split(vertical, ratio, first, second) = self else { return self }

        let rest = Array(path.dropFirst())

        return step
            ? .split(vertical: vertical, ratio: ratio, first: first, second: second.replacing(at: rest, with: node))
            : .split(vertical: vertical, ratio: ratio, first: first.replacing(at: rest, with: node), second: second)
    }

    /// Split the leaf under a normalized point where it was clicked.
    /// Returns the new tree and the new divider, ready to be dragged.
    ///
    /// - Parameters:
    ///   - point: The normalized point that was clicked.
    ///   - vertical: `true` for a left|right divider, `false` for top|bottom.
    /// - Returns: The new tree and its new divider, or `nil` when the point
    ///   is outside every zone.
    public func splitting(at point: CGPoint, vertical: Bool) -> (tree: SplitTree, divider: Hit)? {
        guard let hit = leaf(at: point) else { return nil }

        let ratio = Self.clampedRatio(for: point, in: hit.rect, vertical: vertical)

        let tree = replacing(at: hit.path, with: .split(vertical: vertical, ratio: ratio,
                                                        first: .leaf, second: .leaf))

        return (tree, hit)
    }

    /// Merge the leaf under a point into its sibling. The last zone stays.
    ///
    /// - Parameter point: The normalized point that was clicked.
    /// - Returns: The new tree, or `nil` when there is nothing to merge with.
    public func merging(at point: CGPoint) -> SplitTree? {
        guard let hit = leaf(at: point), let isSecond = hit.path.last else { return nil }

        let parentPath = Array(hit.path.dropLast())

        guard case let .split(_, _, first, second)? = node(at: parentPath) else { return nil }

        let sibling = isSecond ? first : second

        return replacing(at: parentPath, with: sibling)
    }

    /// Move a divider to a normalized point, keeping same-direction zones on
    /// the far side of each child fixed so only the adjacent zones resize.
    ///
    /// - Parameters:
    ///   - divider: The divider being dragged, as returned by `divider(at:grab:in:path:)`.
    ///   - point: The normalized point it was dragged to.
    /// - Returns: The new tree; unchanged when the divider no longer exists.
    public func dragging(_ divider: Hit, to point: CGPoint) -> SplitTree {
        guard case let .split(vertical, oldRatio, first, second)? = node(at: divider.path) else { return self }

        let newRatio = Self.clampedRatio(for: point, in: divider.rect, vertical: vertical)
        let newFirst = first.rescaled(vertical: vertical, share: newRatio) { oldRatio * $0 / newRatio }
        let newSecond = second.rescaled(vertical: vertical, share: 1 - newRatio) {
            1 - (1 - oldRatio) * (1 - $0) / (1 - newRatio)
        }

        return replacing(at: divider.path, with: .split(vertical: vertical, ratio: newRatio,
                                                        first: newFirst, second: newSecond))
    }

    /// Where a point falls within a rect along one axis, as a divider ratio
    /// held inside `allowedRatios`.
    ///
    /// - Parameters:
    ///   - point: The normalized point.
    ///   - rect: The rect the divider divides.
    ///   - vertical: `true` to measure across, `false` to measure down.
    /// - Returns: The clamped ratio.
    private static func clampedRatio(for point: CGPoint, in rect: CGRect, vertical: Bool) -> Double {
        let raw = vertical ? (point.x - rect.minX) / rect.width
                           : (point.y - rect.minY) / rect.height

        return min(max(raw, allowedRatios.lowerBound), allowedRatios.upperBound)
    }

    /// Re-place this node's divider after its parent's divider moved, so the
    /// divider stays where it was on screen instead of sliding with the drag.
    ///
    /// Only applies to a child split running the same way as the parent; a
    /// perpendicular child simply stretches. When the adjusted ratio would
    /// leave the allowed range the child is left alone, as on PineOS.
    ///
    /// - Parameters:
    ///   - vertical: The direction of the parent divider being dragged.
    ///   - share: This child's new share of the parent.
    ///   - adjusted: Maps the child's current ratio to the one that keeps its
    ///     divider fixed.
    /// - Returns: The child with its ratio adjusted, or unchanged.
    private func rescaled(vertical: Bool, share: Double, adjusted: (Double) -> Double) -> SplitTree {
        guard case let .split(childVertical, childRatio, first, second) = self,
              childVertical == vertical, share > Self.minimumRescalableShare else { return self }

        let newRatio = adjusted(childRatio)

        guard Self.allowedRatios.contains(newRatio) else { return self }

        return .split(vertical: childVertical, ratio: newRatio, first: first, second: second)
    }
}
