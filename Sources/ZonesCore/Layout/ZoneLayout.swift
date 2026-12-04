import CoreGraphics
import Foundation

/// A named, ordered set of zones.
public struct ZoneLayout: Codable, Equatable, Identifiable, Sendable {
    /// What display assignments point at, so renaming or editing a layout
    /// does not detach it from its displays.
    public let id: UUID
    /// The name shown in the menu.
    public var name: String
    /// The zones in shortcut order. Only replaced through `replaceZones(_:)`,
    /// so the indices cannot drift from the array order.
    public private(set) var zones: [Zone]
    /// What generated this layout.
    ///
    /// Provenance, not a live link. Editing a generated layout must not fight
    /// its generator, so nothing regenerates from this — it exists so the
    /// editor can show where a layout came from.
    public var origin: LayoutOrigin

    /// Create a layout, renumbering its zones to match their order.
    ///
    /// - Parameters:
    ///   - id: The layout's identity; a fresh one unless an existing layout is being rebuilt.
    ///   - name: The name shown in the menu.
    ///   - zones: The zones, in shortcut order.
    ///   - origin: What generated the layout.
    public init(id: UUID = UUID(), name: String, zones: [Zone],
                origin: LayoutOrigin = .custom) {
        self.id = id
        self.name = name
        self.origin = origin
        self.zones = ZoneLayout.reindexed(zones)
    }

    /// Zones carry their own index, so it is re-derived from array order on any
    /// change rather than left to drift.
    ///
    /// - Parameter zones: Zones in the order they should be numbered.
    /// - Returns: The same zones with `index` equal to array position.
    static func reindexed(_ zones: [Zone]) -> [Zone] {
        zones.enumerated().map { position, zone in
            var copy = zone
            copy.index = position

            return copy
        }
    }

    /// Whether the layout has no zones, and so nothing to snap to.
    public var isEmpty: Bool { zones.isEmpty }

    /// The zone with a given index.
    ///
    /// - Parameter index: The zone's position in shortcut order.
    /// - Returns: The zone, or `nil` when the index is out of range.
    public func zone(at index: Int) -> Zone? {
        zones.first { $0.index == index }
    }

    /// Clamp an index into range, so "move to zone 9" on a 3-zone layout lands
    /// in the last zone rather than doing nothing.
    ///
    /// - Parameter index: The requested position, in or out of range.
    /// - Returns: The nearest zone, or `nil` when the layout is empty.
    public func zoneClampingIndex(_ index: Int) -> Zone? {
        guard !zones.isEmpty else { return nil }

        return zone(at: min(max(index, 0), zones.count - 1))
    }

    /// Swap in a new set of zones, renumbered to match their order.
    ///
    /// - Parameter newZones: The zones, in shortcut order.
    public mutating func replaceZones(_ newZones: [Zone]) {
        zones = ZoneLayout.reindexed(newZones)
    }

    /// Total area covered, in normalized units. A layout that tiles the display
    /// exactly sums to 1.
    public var coverage: Double {
        zones.reduce(0) { $0 + Double($1.rect.width * $1.rect.height) }
    }

    /// The stored field names. Spelled out because decoding is hand-written.
    private enum CodingKeys: String, CodingKey {
        case id, name, zones, origin
    }

    /// Decoding routes through the memberwise initializer so zones are
    /// reindexed. The synthesized one would restore whatever indices were on
    /// disk, which is how a layout edited by an older version comes back with
    /// indices that no longer match its array order.
    ///
    /// - Parameter decoder: The decoder positioned at a stored layout.
    /// - Throws: `DecodingError` when a field is missing or has the wrong type.
    public init(from decoder: Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)

        self.init(id: try container.decode(UUID.self, forKey: .id),
                  name: try container.decode(String.self, forKey: .name),
                  zones: try container.decode([Zone].self, forKey: .zones),
                  origin: try container.decode(LayoutOrigin.self, forKey: .origin))
    }
}

/// The four edges of a zone.
public struct ZoneEdges: OptionSet, Sendable {
    /// One bit per edge.
    public let rawValue: Int

    /// Create a set of edges from its bits.
    ///
    /// - Parameter rawValue: The bits, as stored by the edge constants below.
    public init(rawValue: Int) { self.rawValue = rawValue }

    /// The edge at the zone's smallest normalized X.
    public static let left = ZoneEdges(rawValue: 1 << 0)
    /// The edge at the zone's largest normalized X.
    public static let right = ZoneEdges(rawValue: 1 << 1)
    /// The zone's visual top — its smallest normalized Y.
    public static let top = ZoneEdges(rawValue: 1 << 2)
    /// The zone's visual bottom — its largest normalized Y.
    public static let bottom = ZoneEdges(rawValue: 1 << 3)

    /// Every edge, for a zone surrounded on all sides.
    public static let all: ZoneEdges = [.left, .right, .top, .bottom]
}

public extension ZoneLayout {
    /// Which of a zone's edges actually touch another zone.
    ///
    /// Gaps belong on shared edges only. Inferring them from position in the
    /// unit square instead — "not at 0, so something must be to the left" —
    /// is right for a regular grid and wrong for any layout with a hole or a
    /// stepped edge, where a zone gets shrunk away from nothing.
    ///
    /// - Parameter zone: The zone whose neighbours are wanted.
    /// - Returns: The edges that have another zone against them.
    func adjacentEdges(for zone: Zone) -> ZoneEdges {
        let epsilon = LayoutEditing.epsilon
        var edges: ZoneEdges = []
        let rect = zone.rect

        for other in zones where other.id != zone.id {
            let otherRect = other.rect

            // Perpendicular overlap, or the two only meet at a corner.
            let verticalOverlap = min(rect.maxY, otherRect.maxY) - max(rect.minY, otherRect.minY)
            let horizontalOverlap = min(rect.maxX, otherRect.maxX) - max(rect.minX, otherRect.minX)

            if verticalOverlap > epsilon {
                if abs(otherRect.maxX - rect.minX) < epsilon {
                    edges.insert(.left)
                }

                if abs(otherRect.minX - rect.maxX) < epsilon {
                    edges.insert(.right)
                }
            }

            if horizontalOverlap > epsilon {
                if abs(otherRect.maxY - rect.minY) < epsilon {
                    edges.insert(.top)
                }

                if abs(otherRect.minY - rect.maxY) < epsilon {
                    edges.insert(.bottom)
                }
            }
        }

        return edges
    }
}

/// Where a layout came from.
public enum LayoutOrigin: Codable, Equatable, Sendable {
    /// Drawn or edited by hand; no generator describes it any more.
    case custom
    /// `LayoutTemplate.columns(_:)`.
    case columns(count: Int)
    /// `LayoutTemplate.rows(_:)`.
    case rows(count: Int)
    /// `LayoutTemplate.grid(rows:columns:)`.
    case grid(rows: Int, columns: Int)
    /// `LayoutTemplate.priorityGrid(_:)`.
    case priorityGrid(count: Int)
    /// `LayoutTemplate.focus(_:)`.
    case focus(count: Int)
}
