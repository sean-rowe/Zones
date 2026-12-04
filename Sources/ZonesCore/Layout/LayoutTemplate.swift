import CoreGraphics
import Foundation

/// Generators for the built-in layouts.
///
/// Every generator tiles the unit square exactly: the zones sum to an area of 1
/// and none overlap. Gaps between zones are a *rendering* concern applied at
/// resolve time from settings, not baked into the model — otherwise changing
/// the gap would mean regenerating every layout the user owns.
public enum LayoutTemplate {

    /// Share of the display the priority grid gives its primary zone. More
    /// than half, so the primary is clearly the main one, while leaving the
    /// stack wide enough to read.
    private static let priorityPrimaryWidth = 0.6

    /// Share of the display each of the focus layout's side columns takes.
    private static let focusSideWidth = 0.2

    /// Fewest zones the focus layout needs: a centre and one on each side.
    private static let minimumFocusCount = 3

    /// Zone counts of the layouts offered on a fresh install.
    private enum BuiltInCount {
        /// Two columns: the plain side-by-side split.
        static let halves = 2
        /// Three columns.
        static let thirds = 3
        /// Rows and columns of the built-in grid.
        static let gridSide = 2
        /// Zones in the built-in priority grid: the primary and a stack of two.
        static let priorityGrid = 3
        /// Zones in the built-in focus layout: the centre and one each side.
        static let focus = 3
    }

    /// `count` equal full-height columns.
    ///
    /// - Parameter count: How many columns; values below 1 are treated as 1.
    /// - Returns: The layout.
    public static func columns(_ count: Int) -> ZoneLayout {
        let count = max(1, count)
        let width = 1.0 / Double(count)
        let zones = (0..<count).map { column in
            Zone(index: column, rect: CGRect(x: Double(column) * width, y: 0, width: width, height: 1))
        }

        return ZoneLayout(name: count == 1 ? "Single" : "\(count) Columns",
                          zones: zones, origin: .columns(count: count))
    }

    /// `count` equal full-width rows.
    ///
    /// - Parameter count: How many rows; values below 1 are treated as 1.
    /// - Returns: The layout.
    public static func rows(_ count: Int) -> ZoneLayout {
        let count = max(1, count)
        let height = 1.0 / Double(count)
        let zones = (0..<count).map { row in
            Zone(index: row, rect: CGRect(x: 0, y: Double(row) * height, width: 1, height: height))
        }

        return ZoneLayout(name: count == 1 ? "Single" : "\(count) Rows",
                          zones: zones, origin: .rows(count: count))
    }

    /// A regular grid, filled left to right then top to bottom.
    ///
    /// - Parameters:
    ///   - rows: How many rows; values below 1 are treated as 1.
    ///   - columns: How many columns; values below 1 are treated as 1.
    /// - Returns: The layout.
    public static func grid(rows: Int, columns: Int) -> ZoneLayout {
        let rows = max(1, rows)
        let columns = max(1, columns)
        let width = 1.0 / Double(columns)
        let height = 1.0 / Double(rows)
        var zones: [Zone] = []

        for row in 0..<rows {
            for column in 0..<columns {
                zones.append(Zone(index: zones.count,
                                  rect: CGRect(x: Double(column) * width,
                                               y: Double(row) * height,
                                               width: width, height: height)))
            }
        }

        return ZoneLayout(name: "\(columns)×\(rows) Grid", zones: zones,
                          origin: .grid(rows: rows, columns: columns))
    }

    /// A wide primary zone with the remaining zones stacked beside it.
    ///
    /// The shape people actually work in: one thing being read or written, the
    /// rest visible alongside. With a count of 1 it degenerates to a single
    /// full zone rather than producing an empty stack.
    ///
    /// - Parameter count: Total zones including the primary; values below 1
    ///   are treated as 1.
    /// - Returns: The layout.
    public static func priorityGrid(_ count: Int) -> ZoneLayout {
        let count = max(1, count)

        guard count > 1 else {
            return ZoneLayout(name: "Priority Grid", zones: [Zone.full],
                              origin: .priorityGrid(count: 1))
        }

        let primary = Zone(index: 0, rect: CGRect(x: 0, y: 0, width: priorityPrimaryWidth, height: 1))
        let stack = stackedZones(count: count - 1, x: priorityPrimaryWidth,
                                 width: 1 - priorityPrimaryWidth, firstIndex: 1)

        return ZoneLayout(name: "Priority Grid", zones: [primary] + stack,
                          origin: .priorityGrid(count: count))
    }

    /// A large centre zone flanked by equal side columns.
    ///
    /// For wide displays, where a full-width window is unreadable. Counts below
    /// 3 fall back to the equivalent column layout, since there is nothing to
    /// flank the centre with.
    ///
    /// - Parameter count: Total zones including the centre; values below 1
    ///   are treated as 1.
    /// - Returns: The layout.
    public static func focus(_ count: Int) -> ZoneLayout {
        let count = max(1, count)

        guard count >= minimumFocusCount else {
            var layout = columns(count)
            layout.origin = .focus(count: count)
            layout.name = "Focus"

            return layout
        }

        let sideCount = count - 1
        let leftCount = sideCount / 2
        let rightCount = sideCount - leftCount
        let centreWidth = 1 - (focusSideWidth * 2)

        // Centre first, so it is zone 1 under the keyboard shortcuts.
        let centre = Zone(index: 0, rect: CGRect(x: focusSideWidth, y: 0, width: centreWidth, height: 1))
        let left = stackedZones(count: leftCount, x: 0, width: focusSideWidth, firstIndex: 1)
        let right = stackedZones(count: rightCount, x: focusSideWidth + centreWidth,
                                 width: focusSideWidth, firstIndex: 1 + leftCount)

        return ZoneLayout(name: "Focus", zones: [centre] + left + right, origin: .focus(count: count))
    }

    /// A full-height column cut into equal zones, top to bottom.
    ///
    /// - Parameters:
    ///   - count: How many zones; none are produced for a count below 1.
    ///   - x: The column's normalized left edge.
    ///   - width: The column's normalized width.
    ///   - firstIndex: The index given to the top zone; the rest count up from it.
    /// - Returns: The zones, top first.
    private static func stackedZones(count: Int, x: Double, width: Double, firstIndex: Int) -> [Zone] {
        guard count > 0 else { return [] }

        let height = 1.0 / Double(count)

        return (0..<count).map { row in
            Zone(index: firstIndex + row,
                 rect: CGRect(x: x, y: Double(row) * height, width: width, height: height))
        }
    }

    /// The layouts offered on a fresh install.
    public static var builtIns: [ZoneLayout] {
        [
            columns(BuiltInCount.halves),
            columns(BuiltInCount.thirds),
            grid(rows: BuiltInCount.gridSide, columns: BuiltInCount.gridSide),
            priorityGrid(BuiltInCount.priorityGrid),
            focus(BuiltInCount.focus),
        ]
    }
}
