import CoreGraphics
import Foundation

/// Spacing applied when turning normalized zones into real rects.
public struct ZoneSpacing: Equatable, Sendable {
    /// The padding and the gap, in points, when none is given.
    public static let defaultSpacing: Double = 8

    /// No padding and no gap: zones fill the area edge to edge.
    public static let none = ZoneSpacing(outerPadding: 0, gap: 0)

    /// Inset from the display's visible frame.
    public var outerPadding: Double

    /// Space between adjacent zones. Applied as half the gap on each side of
    /// every internal edge, so two neighbours end up a full gap apart.
    public var gap: Double

    /// Makes a spacing. Negative values are taken as zero, because a
    /// negative inset would push zones off the display or over each other.
    ///
    /// - Parameters:
    ///   - outerPadding: Inset from the display's visible frame, in points.
    ///   - gap: Space between adjacent zones, in points.
    public init(outerPadding: Double = defaultSpacing, gap: Double = defaultSpacing) {
        self.outerPadding = max(0, outerPadding)
        self.gap = max(0, gap)
    }

    /// Makes the spacing the user has chosen.
    ///
    /// - Parameter settings: The user's settings.
    public init(settings: AppSettings) {
        self.init(outerPadding: settings.outerPadding, gap: settings.zoneGap)
    }
}

/// Turns normalized zones into rects on an actual display.
public enum ZoneResolver {
    /// How close to the unit square's edge a normalized coordinate must be
    /// to count as on it, allowing for rounding in stored layouts.
    private static let edgeEpsilon = 0.0001

    /// Resolve a zone against a display area.
    ///
    /// `area` must be the screen's **visibleFrame**, never its `frame`:
    /// visibleFrame excludes the menu bar and the Dock, and resolving against
    /// `frame` puts zones underneath both.
    /// `Zone.rect` is normalized **top-left origin, Y down** (CoreGraphics).
    /// `area` is an AppKit rect — **bottom-left origin, Y up** — because it
    /// comes from `NSScreen.visibleFrame`. The Y axis is therefore flipped
    /// here. Mapping `zone.rect.minY` straight onto `area.minY` puts the top
    /// row of a layout along the bottom of the display, which looks plausible
    /// on a symmetric layout and is wrong on every other one.
    ///
    /// - Parameters:
    ///   - zone: The zone to place.
    ///   - area: The display's visibleFrame, in AppKit coordinates.
    ///   - spacing: The padding and gap to apply.
    ///   - adjacentEdges: which edges abut another zone, and so take
    ///     half a gap. Pass `nil` to infer it from the zone's position in the
    ///     unit square — correct for a regular tiling, approximate for anything
    ///     with a hole or a stepped edge. `resolveAll` computes real adjacency.
    /// - Returns: The zone's rect in AppKit coordinates, or `.zero` when the
    ///   area or the zone is too small to hold it.
    public static func resolve(_ zone: Zone, in area: CGRect,
                               spacing: ZoneSpacing = .none,
                               adjacentEdges: ZoneEdges? = nil) -> CGRect {
        let padded = area.insetBy(dx: spacing.outerPadding, dy: spacing.outerPadding)

        // A display smaller than its own padding would invert the rect.
        guard padded.width > 0, padded.height > 0 else {
            return .zero
        }

        let raw = CGRect(
            x: padded.minX + zone.rect.minX * padded.width,
            // Flip: the zone's bottom edge (normalized maxY) is the smallest
            // AppKit y it occupies.
            y: padded.maxY - zone.rect.maxY * padded.height,
            width: zone.rect.width * padded.width,
            height: zone.rect.height * padded.height
        )

        let edges = adjacentEdges ?? inferredEdges(for: zone)

        return applyGap(to: raw, edges: edges, gap: spacing.gap)
    }

    /// Resolve every zone, using real adjacency within the layout.
    ///
    /// - Parameters:
    ///   - layout: The layout whose zones to place.
    ///   - area: The display's visibleFrame, in AppKit coordinates.
    ///   - spacing: The padding and gap to apply.
    /// - Returns: One rect per zone, in the layout's order.
    public static func resolveAll(_ layout: ZoneLayout, in area: CGRect,
                                  spacing: ZoneSpacing = .none) -> [CGRect] {
        layout.zones.map {
            resolve($0, in: area, spacing: spacing,
                    adjacentEdges: layout.adjacentEdges(for: $0))
        }
    }

    /// Fallback for a zone resolved without its layout: an edge that is not
    /// on the unit square's boundary is taken to abut another zone.
    ///
    /// - Parameter zone: The zone, in normalized coordinates.
    /// - Returns: The edges presumed to have a neighbour.
    private static func inferredEdges(for zone: Zone) -> ZoneEdges {
        var edges: ZoneEdges = []

        if zone.rect.minX > edgeEpsilon {
            edges.insert(.left)
        }

        if zone.rect.maxX < 1 - edgeEpsilon {
            edges.insert(.right)
        }

        if zone.rect.minY > edgeEpsilon {
            edges.insert(.top)
        }

        if zone.rect.maxY < 1 - edgeEpsilon {
            edges.insert(.bottom)
        }

        return edges
    }

    /// Inset each edge that abuts another zone by half the gap.
    ///
    /// Only internal edges: insetting the outer edges too would double the
    /// padding the user asked for at the display's boundary. The vertical
    /// insets are named for what the *user* sees, which after the Y flip means
    /// the zone's normalized top edge moves the rect's `maxY`.
    ///
    /// - Parameters:
    ///   - rect: The zone's rect before the gap, in AppKit coordinates.
    ///   - edges: The edges that abut another zone.
    ///   - gap: The full space wanted between neighbours.
    /// - Returns: The inset rect, or `.zero` for a zone narrower than the gap.
    private static func applyGap(to rect: CGRect, edges: ZoneEdges, gap: Double) -> CGRect {
        guard gap > 0 else {
            return rect
        }

        let half = gap / 2
        let insetLeft = edges.contains(.left) ? half : 0
        let insetRight = edges.contains(.right) ? half : 0
        let insetAbove = edges.contains(.top) ? half : 0
        let insetBelow = edges.contains(.bottom) ? half : 0

        let result = CGRect(
            x: rect.minX + insetLeft,
            y: rect.minY + insetBelow,
            width: rect.width - insetLeft - insetRight,
            height: rect.height - insetAbove - insetBelow
        )

        // Never hand back an inverted rect for a zone narrower than the gap.
        guard result.width > 0, result.height > 0 else {
            return .zero
        }

        return result
    }
}
