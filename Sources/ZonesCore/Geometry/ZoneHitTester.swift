import CoreGraphics
import Foundation

/// Result of hit-testing a cursor position against resolved zone rects.
public struct ZoneHitTestResult: Equatable, Sendable {
    /// The indices of all zones covered by this hit test.
    public let zoneIndices: Set<Int>

    /// The bounding rect covering all highlighted zones (in CoreGraphics screen coordinates).
    public let boundingCGFrame: CGRect

    /// The primary zone directly under the cursor.
    public let primaryIndex: Int?

    /// Makes a result.
    ///
    /// - Parameters:
    ///   - zoneIndices: Every zone the hit covers.
    ///   - boundingCGFrame: The rect covering all of them, in CoreGraphics screen coordinates.
    ///   - primaryIndex: The zone directly under the cursor.
    public init(zoneIndices: Set<Int>, boundingCGFrame: CGRect, primaryIndex: Int?) {
        self.zoneIndices = zoneIndices
        self.boundingCGFrame = boundingCGFrame
        self.primaryIndex = primaryIndex
    }
}

/// Hit-tests cursor screen coordinates against resolved zone rectangles.
public struct ZoneHitTester {
    /// Distance from an internal divider edge to trigger multi-zone border snapping.
    public static let defaultDividerProximity: CGFloat = 16.0

    /// The widest space between two zones' facing edges at which they still
    /// count as neighbours. Zones are drawn a gap apart, so their edges do
    /// not touch.
    private static let neighbourEdgeTolerance: CGFloat = 30

    /// How much of an edge two zones must share, in points, before the edge
    /// counts as a divider between them. Zones that only meet at a corner
    /// share none.
    private static let minimumSharedEdgeLength: CGFloat = 20

    /// Hit test a point against a list of indexed zone rects (in CG coordinates).
    ///
    /// - Parameters:
    ///   - point: The cursor, in CoreGraphics screen coordinates.
    ///   - zones: Each zone's index and rect. Indices are unique.
    ///   - isSpanHeld: Whether the span key is held, which adds the zone
    ///     under the cursor to those already passed through and turns
    ///     divider snapping off.
    ///   - previouslyAccumulated: The zones a spanning drag has passed through so far.
    ///   - dividerProximity: How close to a divider the cursor must be to
    ///     select the zones on both sides. Zero turns that off.
    /// - Returns: The zones selected, or nil when the cursor is over none.
    public static func hitTest(
        point: CGPoint,
        zones: [(index: Int, rect: CGRect)],
        isSpanHeld: Bool = false,
        previouslyAccumulated: Set<Int> = [],
        dividerProximity: CGFloat = defaultDividerProximity
    ) -> ZoneHitTestResult? {
        guard !zones.isEmpty else {
            return nil
        }

        // A cursor near a divider selects both neighbours, and that is
        // checked before plain containment because the divider band lies
        // partly inside each of them.
        if !isSpanHeld, dividerProximity > 0,
           let borderSnap = checkBorderProximity(point: point, zones: zones, threshold: dividerProximity) {
            return borderSnap
        }

        guard let direct = zones.first(where: { $0.rect.contains(point) }) else {
            return nil
        }

        guard isSpanHeld else {
            return ZoneHitTestResult(
                zoneIndices: [direct.index],
                boundingCGFrame: direct.rect,
                primaryIndex: direct.index
            )
        }

        return spanResult(adding: direct.index, to: previouslyAccumulated, zones: zones)
    }

    /// The result of a spanning drag: the zone under the cursor together
    /// with those passed through before, and the rect that covers them all.
    ///
    /// - Parameters:
    ///   - directIndex: The zone under the cursor.
    ///   - previouslyAccumulated: The zones passed through so far.
    ///   - zones: Each zone's index and rect.
    /// - Returns: The combined result, or nil when none of the indices
    ///   belongs to a zone in the list.
    private static func spanResult(
        adding directIndex: Int,
        to previouslyAccumulated: Set<Int>,
        zones: [(index: Int, rect: CGRect)]
    ) -> ZoneHitTestResult? {
        let accumulated = previouslyAccumulated.union([directIndex])
        let matchingRects = zones.filter { accumulated.contains($0.index) }.map { $0.rect }

        guard let first = matchingRects.first else {
            return nil
        }

        let bounding = matchingRects.dropFirst().reduce(first) { $0.union($1) }

        return ZoneHitTestResult(
            zoneIndices: accumulated,
            boundingCGFrame: bounding,
            primaryIndex: directIndex
        )
    }

    /// Checks if a cursor point is close to a shared boundary between two zones.
    ///
    /// - Parameters:
    ///   - point: The cursor.
    ///   - zones: Each zone's index and rect.
    ///   - threshold: How far either side of the divider still counts.
    /// - Returns: Both zones as one result when the cursor is near their
    ///   divider, otherwise nil. The first such pair in list order wins.
    private static func checkBorderProximity(
        point: CGPoint,
        zones: [(index: Int, rect: CGRect)],
        threshold: CGFloat
    ) -> ZoneHitTestResult? {
        for (position, first) in zones.enumerated() {
            for second in zones.dropFirst(position + 1) {
                guard let dividerBand = sharedDividerBand(rect1: first.rect, rect2: second.rect, threshold: threshold),
                      dividerBand.contains(point) else {
                    continue
                }

                return ZoneHitTestResult(
                    zoneIndices: [first.index, second.index],
                    boundingCGFrame: first.rect.union(second.rect),
                    primaryIndex: first.rect.contains(point) ? first.index : second.index
                )
            }
        }

        return nil
    }

    /// Calculates a proximity hit band around the shared edge between two adjacent rectangles.
    ///
    /// - Parameters:
    ///   - rect1: One zone.
    ///   - rect2: The other.
    ///   - threshold: Half the band's thickness.
    /// - Returns: The band, or nil when the two are not neighbours. Zones
    ///   beside each other are tried before zones stacked on each other.
    private static func sharedDividerBand(rect1: CGRect, rect2: CGRect, threshold: CGFloat) -> CGRect? {
        verticalDividerBand(rect1: rect1, rect2: rect2, threshold: threshold)
            ?? horizontalDividerBand(rect1: rect1, rect2: rect2, threshold: threshold)
    }

    /// The band around a vertical divider, for rects beside each other.
    ///
    /// - Parameters:
    ///   - rect1: One zone.
    ///   - rect2: The other.
    ///   - threshold: Half the band's width.
    /// - Returns: The band, as tall as the edge the two share, or nil when
    ///   they are not side by side.
    private static func verticalDividerBand(rect1: CGRect, rect2: CGRect, threshold: CGFloat) -> CGRect? {
        let shareVerticalEdge = abs(rect1.maxX - rect2.minX) <= neighbourEdgeTolerance
            || abs(rect2.maxX - rect1.minX) <= neighbourEdgeTolerance

        let verticalOverlap = max(0, min(rect1.maxY, rect2.maxY) - max(rect1.minY, rect2.minY))

        guard shareVerticalEdge, verticalOverlap > minimumSharedEdgeLength else {
            return nil
        }

        let midX = (rect1.maxX <= rect2.minX) ? (rect1.maxX + rect2.minX) / 2 : (rect2.maxX + rect1.minX) / 2
        let yMin = max(rect1.minY, rect2.minY)

        return CGRect(x: midX - threshold, y: yMin, width: threshold * 2, height: verticalOverlap)
    }

    /// The band around a horizontal divider, for rects stacked above/below each other.
    ///
    /// - Parameters:
    ///   - rect1: One zone.
    ///   - rect2: The other.
    ///   - threshold: Half the band's height.
    /// - Returns: The band, as wide as the edge the two share, or nil when
    ///   they are not stacked.
    private static func horizontalDividerBand(rect1: CGRect, rect2: CGRect, threshold: CGFloat) -> CGRect? {
        let shareHorizontalEdge = abs(rect1.maxY - rect2.minY) <= neighbourEdgeTolerance
            || abs(rect2.maxY - rect1.minY) <= neighbourEdgeTolerance

        let horizontalOverlap = max(0, min(rect1.maxX, rect2.maxX) - max(rect1.minX, rect2.minX))

        guard shareHorizontalEdge, horizontalOverlap > minimumSharedEdgeLength else {
            return nil
        }

        let midY = (rect1.maxY <= rect2.minY) ? (rect1.maxY + rect2.minY) / 2 : (rect2.maxY + rect1.minY) / 2
        let xMin = max(rect1.minX, rect2.minX)

        return CGRect(x: xMin, y: midY - threshold, width: horizontalOverlap, height: threshold * 2)
    }
}
