import CoreGraphics
import Foundation

/// Which way a divider runs.
public enum SplitterAxis: String, Codable, Sendable {
    /// A vertical line; dragging it changes zone widths.
    case vertical
    /// A horizontal line; dragging it changes zone heights.
    case horizontal
}

/// A shared internal edge between two groups of zones.
///
/// Derived from the layout rather than held as view state. A grid has obvious
/// dividers, but a custom layout's divider may be shared by three zones on one
/// side and one on the other, and only the zones that actually meet along it
/// should move. Deriving it keeps that correct; storing it would not survive
/// the first split.
public struct Splitter: Equatable, Identifiable, Sendable {
    /// Which way the divider runs.
    public let axis: SplitterAxis
    /// Normalized position on the perpendicular axis: x for vertical, y for horizontal.
    public let position: Double
    /// Zones whose trailing edge lies on this splitter.
    public let leadingZoneIDs: [UUID]
    /// Zones whose leading edge lies on this splitter.
    public let trailingZoneIDs: [UUID]
    /// Extent along the splitter itself, used for hit-testing its drawn length.
    public let span: ClosedRange<Double>

    /// Stable for as long as the divider stays where it is, which is all a
    /// drag gesture needs.
    public var id: String { "\(axis.rawValue)@\(position)-\(span.lowerBound)" }
}

/// Pure edits to a layout. No AppKit, so every rule here is testable.
public enum LayoutEditing {

    /// Smallest fraction of a display a zone may be reduced to by dragging.
    ///
    /// Not zero, and not a point value: the editor works in normalized space,
    /// and a zone that reaches zero width cannot be grabbed again to undo it.
    public static let minimumZoneFraction: Double = 0.05

    /// How far apart two normalized values may be and still count as equal.
    /// Zone edges come out of divisions, so exact comparison would miss
    /// edges that are the same line.
    static let epsilon = 0.0001

    /// Fewest zones a merge can combine.
    private static let minimumMergeCount = 2

    // MARK: - Splitters

    /// Every draggable divider in a layout.
    ///
    /// - Parameter layout: The layout to inspect.
    /// - Returns: The dividers, ordered by axis, position, then span.
    public static func splitters(in layout: ZoneLayout) -> [Splitter] {
        var candidates: [Splitter] = []

        for zone in layout.zones {
            for other in layout.zones where other.id != zone.id {
                candidates.append(contentsOf: sharedEdges(from: zone, to: other))
            }
        }

        return coalesce(candidates)
    }

    /// The dividers formed where `zone`'s trailing edges meet `other`'s
    /// leading edges.
    ///
    /// - Parameters:
    ///   - zone: The zone on the leading (left or top) side.
    ///   - other: The zone on the trailing (right or bottom) side.
    /// - Returns: Up to one vertical and one horizontal single-pair splitter.
    private static func sharedEdges(from zone: Zone, to other: Zone) -> [Splitter] {
        var result: [Splitter] = []

        // Vertical: zone's right edge meets other's left edge.
        if abs(zone.rect.maxX - other.rect.minX) < epsilon,
           let span = sharedSpan(from: max(zone.rect.minY, other.rect.minY),
                                 to: min(zone.rect.maxY, other.rect.maxY)) {
            result.append(Splitter(axis: .vertical, position: Double(zone.rect.maxX),
                                   leadingZoneIDs: [zone.id],
                                   trailingZoneIDs: [other.id], span: span))
        }

        // Horizontal: zone's bottom edge (larger normalized Y) meets
        // other's top edge.
        if abs(zone.rect.maxY - other.rect.minY) < epsilon,
           let span = sharedSpan(from: max(zone.rect.minX, other.rect.minX),
                                 to: min(zone.rect.maxX, other.rect.maxX)) {
            result.append(Splitter(axis: .horizontal, position: Double(zone.rect.maxY),
                                   leadingZoneIDs: [zone.id],
                                   trailingZoneIDs: [other.id], span: span))
        }

        return result
    }

    /// Combine candidates that are genuinely the same divider.
    ///
    /// Same axis and position is not enough. Two column pairs stacked one above
    /// the other share an x but are two separate dividers, and merging them
    /// would make dragging either one move zones in the other. They only
    /// combine when their spans also touch or overlap.
    ///
    /// - Parameter candidates: Single-pair splitters, in any order.
    /// - Returns: One splitter per real divider, ordered by axis, position,
    ///   then span.
    static func coalesce(_ candidates: [Splitter]) -> [Splitter] {
        var groups: [Splitter] = []

        for candidate in candidates {
            // Absorb every existing group this candidate connects to — it may
            // bridge two that were previously disjoint.
            var merged = candidate
            var remaining: [Splitter] = []

            for group in groups {
                if isSameDivider(group, merged) {
                    merged = combine(group, merged)
                } else {
                    remaining.append(group)
                }
            }

            remaining.append(merged)
            groups = remaining
        }

        return groups.sorted(by: isOrdered(_:before:))
    }

    /// Whether two splitters lie on the same line and meet along it.
    ///
    /// - Parameters:
    ///   - first: One splitter.
    ///   - second: The other.
    /// - Returns: `true` when they should be one divider.
    private static func isSameDivider(_ first: Splitter, _ second: Splitter) -> Bool {
        first.axis == second.axis
            && abs(first.position - second.position) < epsilon
            && spansTouch(first.span, second.span)
    }

    /// The order splitters are reported in: by axis, then position, then
    /// where the span starts. Fixed so callers and tests see a stable list.
    ///
    /// - Parameters:
    ///   - first: The splitter that may come first.
    ///   - second: The splitter it is compared with.
    /// - Returns: `true` when `first` sorts before `second`.
    private static func isOrdered(_ first: Splitter, before second: Splitter) -> Bool {
        (first.axis.rawValue, first.position, first.span.lowerBound)
            < (second.axis.rawValue, second.position, second.span.lowerBound)
    }

    /// Whether two spans along the same line overlap or meet end to end.
    ///
    /// - Parameters:
    ///   - first: One span.
    ///   - second: The other.
    /// - Returns: `true` when they form one continuous length.
    private static func spansTouch(_ first: ClosedRange<Double>, _ second: ClosedRange<Double>) -> Bool {
        // Touching counts: two zones stacked against the same divider meet at a
        // shared boundary and form one continuous grab area.
        first.lowerBound <= second.upperBound + epsilon && second.lowerBound <= first.upperBound + epsilon
    }

    /// Join two splitters known to be the same divider.
    ///
    /// - Parameters:
    ///   - first: The splitter whose axis, position and zone order are kept.
    ///   - second: The splitter folded into it.
    /// - Returns: One splitter covering both spans and both sets of zones.
    private static func combine(_ first: Splitter, _ second: Splitter) -> Splitter {
        let lower = min(first.span.lowerBound, second.span.lowerBound)
        let upper = max(first.span.upperBound, second.span.upperBound)
        var leading = first.leadingZoneIDs

        for id in second.leadingZoneIDs where !leading.contains(id) {
            leading.append(id)
        }

        var trailing = first.trailingZoneIDs

        for id in second.trailingZoneIDs where !trailing.contains(id) {
            trailing.append(id)
        }

        return Splitter(axis: first.axis, position: first.position,
                        leadingZoneIDs: leading, trailingZoneIDs: trailing,
                        span: lower...upper)
    }

    /// The length two zones share along a divider.
    ///
    /// - Parameters:
    ///   - lower: The larger of the two zones' starting coordinates.
    ///   - upper: The smaller of the two zones' ending coordinates.
    /// - Returns: The shared span, or `nil` when the zones only meet at a
    ///   corner or not at all.
    private static func sharedSpan(from lower: CGFloat, to upper: CGFloat) -> ClosedRange<Double>? {
        guard upper - lower > epsilon else { return nil }

        return Double(lower)...Double(upper)
    }

    /// The range a splitter may be dragged within, given the minimum zone size.
    ///
    /// - Parameters:
    ///   - splitter: The divider being dragged.
    ///   - layout: The layout it belongs to.
    /// - Returns: The normalized positions the divider may take.
    public static func allowedRange(for splitter: Splitter, in layout: ZoneLayout) -> ClosedRange<Double> {
        var lower = 0.0, upper = 1.0

        for zone in layout.zones {
            if splitter.leadingZoneIDs.contains(zone.id) {
                // Shrinking a leading zone moves the splitter down/left.
                let edge = splitter.axis == .vertical ? zone.rect.minX : zone.rect.minY
                lower = max(lower, Double(edge) + minimumZoneFraction)
            }

            if splitter.trailingZoneIDs.contains(zone.id) {
                let edge = splitter.axis == .vertical ? zone.rect.maxX : zone.rect.maxY
                upper = min(upper, Double(edge) - minimumZoneFraction)
            }
        }

        // A layout too tight to move at all still yields a valid single point.
        guard lower <= upper else {
            let fixed = (lower + upper) / 2

            return fixed...fixed
        }

        return lower...upper
    }

    /// Move a splitter, clamped so no zone drops below the minimum.
    ///
    /// The tiling stays exact because one group's trailing edge and the other's
    /// leading edge are set to the same value.
    ///
    /// - Parameters:
    ///   - splitter: The divider to move.
    ///   - position: Where to move it, normalized.
    ///   - layout: The layout it belongs to.
    /// - Returns: The layout with the adjacent zones resized.
    public static func move(_ splitter: Splitter, to position: Double,
                           in layout: ZoneLayout) -> ZoneLayout {
        let range = allowedRange(for: splitter, in: layout)
        let clamped = min(max(position, range.lowerBound), range.upperBound)
        let zones = layout.zones.map {
            Zone(id: $0.id, index: $0.index, rect: resizedRect(of: $0, along: splitter, to: clamped))
        }

        var updated = layout
        updated.replaceZones(zones)
        updated.origin = .custom   // no longer what the template generated

        return updated
    }

    /// A zone's rect after the splitter it touches has moved.
    ///
    /// - Parameters:
    ///   - zone: The zone to resize.
    ///   - splitter: The divider that moved.
    ///   - position: The divider's new normalized position.
    /// - Returns: The new rect; unchanged for a zone the divider does not touch.
    private static func resizedRect(of zone: Zone, along splitter: Splitter, to position: Double) -> CGRect {
        let rect = zone.rect
        let isVertical = splitter.axis == .vertical

        if splitter.leadingZoneIDs.contains(zone.id) {
            return isVertical
                ? CGRect(x: rect.minX, y: rect.minY, width: position - Double(rect.minX), height: rect.height)
                : CGRect(x: rect.minX, y: rect.minY, width: rect.width, height: position - Double(rect.minY))
        }

        if splitter.trailingZoneIDs.contains(zone.id) {
            return isVertical
                ? CGRect(x: position, y: rect.minY, width: Double(rect.maxX) - position, height: rect.height)
                : CGRect(x: rect.minX, y: position, width: rect.width, height: Double(rect.maxY) - position)
        }

        return rect
    }

    // MARK: - Split and merge

    /// Replace a zone with two halves along an axis.
    ///
    /// - Parameters:
    ///   - zoneID: The zone to split.
    ///   - axis: The direction of the new divider.
    ///   - layout: The layout the zone belongs to.
    /// - Returns: The new layout; unchanged when the zone is not in it.
    public static func split(zoneID: UUID, axis: SplitterAxis,
                             in layout: ZoneLayout) -> ZoneLayout {
        guard let target = layout.zones.first(where: { $0.id == zoneID }) else { return layout }

        let (firstHalf, secondHalf) = halves(of: target.rect, axis: axis)
        var zones: [Zone] = []

        for zone in layout.zones {
            if zone.id == zoneID {
                // First half keeps the original id, so anything pointing at
                // this zone still resolves to part of the same area.
                zones.append(Zone(id: zone.id, index: zone.index, rect: firstHalf))
                zones.append(Zone(index: zone.index + 1, rect: secondHalf))
            } else {
                zones.append(zone)
            }
        }

        var updated = layout
        updated.replaceZones(zones)
        updated.origin = .custom

        return updated
    }

    /// Cut a rect down the middle.
    ///
    /// - Parameters:
    ///   - rect: The rect to cut.
    ///   - axis: The direction of the cut line.
    /// - Returns: The left and right halves, or the top and bottom halves.
    private static func halves(of rect: CGRect, axis: SplitterAxis) -> (CGRect, CGRect) {
        switch axis {
        case .vertical:
            let mid = rect.midX

            return (CGRect(x: rect.minX, y: rect.minY, width: mid - rect.minX, height: rect.height),
                    CGRect(x: mid, y: rect.minY, width: rect.maxX - mid, height: rect.height))
        case .horizontal:
            let mid = rect.midY

            return (CGRect(x: rect.minX, y: rect.minY, width: rect.width, height: mid - rect.minY),
                    CGRect(x: rect.minX, y: mid, width: rect.width, height: rect.maxY - mid))
        }
    }

    /// Whether a set of zones exactly tiles its own bounding rect.
    ///
    /// The test that makes merge safe. An L-shaped selection has a bounding
    /// rect larger than the sum of its parts, and merging it would swallow area
    /// belonging to a zone that was not selected.
    ///
    /// - Parameters:
    ///   - zoneIDs: The zones selected for merging.
    ///   - layout: The layout they belong to.
    /// - Returns: `true` when merging them is safe.
    public static func canMerge(zoneIDs: Set<UUID>, in layout: ZoneLayout) -> Bool {
        let selected = layout.zones.filter { zoneIDs.contains($0.id) }

        guard selected.count >= minimumMergeCount, let bounds = boundingRect(of: selected) else { return false }

        let boundsArea = Double(bounds.width * bounds.height)
        let sum = selected.reduce(0.0) { $0 + Double($1.rect.width * $1.rect.height) }

        guard abs(boundsArea - sum) < epsilon else { return false }

        // Equal areas with an overlap would also balance, so rule that out.
        return !hasOverlap(selected)
    }

    /// The smallest rect containing every zone.
    ///
    /// - Parameter zones: The zones to enclose.
    /// - Returns: Their bounding rect, or `nil` when there are no zones.
    private static func boundingRect(of zones: [Zone]) -> CGRect? {
        guard let first = zones.first else { return nil }

        return zones.dropFirst().reduce(first.rect) { $0.union($1.rect) }
    }

    /// Whether any two of the zones cover the same area.
    ///
    /// - Parameter zones: The zones to compare pairwise.
    /// - Returns: `true` when at least one pair overlaps.
    private static func hasOverlap(_ zones: [Zone]) -> Bool {
        for i in zones.indices {
            for j in zones.indices where j > i {
                let overlap = zones[i].rect.intersection(zones[j].rect)
                let area = overlap.isNull ? 0 : Double(overlap.width * overlap.height)

                if area > epsilon {
                    return true
                }
            }
        }

        return false
    }

    /// Merge zones into one covering their bounding rect, or return the layout
    /// unchanged when they do not form a rectangle.
    ///
    /// - Parameters:
    ///   - zoneIDs: The zones to merge.
    ///   - layout: The layout they belong to.
    /// - Returns: The new layout, or `layout` itself when the merge is not safe.
    public static func merge(zoneIDs: Set<UUID>, in layout: ZoneLayout) -> ZoneLayout {
        guard canMerge(zoneIDs: zoneIDs, in: layout) else { return layout }

        let selected = layout.zones.filter { zoneIDs.contains($0.id) }

        // The lowest-numbered zone survives, so the merged zone keeps the
        // earliest keyboard shortcut of the group.
        guard let bounds = boundingRect(of: selected),
              let survivor = selected.min(by: { $0.index < $1.index }) else { return layout }

        var zones: [Zone] = []

        for zone in layout.zones {
            if zone.id == survivor.id {
                zones.append(Zone(id: zone.id, index: zone.index, rect: bounds))
            } else if !zoneIDs.contains(zone.id) {
                zones.append(zone)
            }
        }

        var updated = layout
        updated.replaceZones(zones)
        updated.origin = .custom

        return updated
    }
}
