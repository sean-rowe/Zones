import XCTest
@testable import ZonesCore

final class LayoutTemplateSteps {
    /// How far two normalized edges may differ and still count as the same:
    /// generators divide by the zone count, so thirds are not exact.
    private static let tolerance = 0.0001

    private var layout = ZoneLayout(name: "", zones: [])

    func register(in registry: StepRegistry) {
        registry.given("the columns template with (\\d+)") { args in
            self.layout = LayoutTemplate.columns(Int(args[0])!)
        }
        registry.given("the rows template with (\\d+)") { args in
            self.layout = LayoutTemplate.rows(Int(args[0])!)
        }
        registry.given("the grid template with (\\d+) rows and (\\d+) columns") { args in
            self.layout = LayoutTemplate.grid(rows: Int(args[0])!, columns: Int(args[1])!)
        }
        registry.given("the priority grid template with (\\d+)") { args in
            self.layout = LayoutTemplate.priorityGrid(Int(args[0])!)
        }
        registry.given("the focus template with (\\d+)") { args in
            self.layout = LayoutTemplate.focus(Int(args[0])!)
        }

        registry.then("the layout has (\\d+) zones") { args in
            XCTAssertEqual(self.layout.zones.count, Int(args[0])!)
        }
        registry.then("every zone is (\\d+) high") { args in
            let expected = Double(args[0])!
            for zone in self.layout.zones {
                XCTAssertEqual(zone.rect.height, expected, accuracy: 0.0001)
            }
        }
        registry.then("every zone is (\\d+) wide") { args in
            let expected = Double(args[0])!
            for zone in self.layout.zones {
                XCTAssertEqual(zone.rect.width, expected, accuracy: 0.0001)
            }
        }
        registry.then("every zone is the same size") { _ in
            guard let first = self.layout.zones.first else {
                return XCTFail("the layout has no zones")
            }

            for zone in self.layout.zones {
                XCTAssertEqual(zone.rect.width, first.rect.width, accuracy: Self.tolerance,
                               "zone \(zone.index) is not as wide as zone \(first.index)")
                XCTAssertEqual(zone.rect.height, first.rect.height, accuracy: Self.tolerance,
                               "zone \(zone.index) is not as high as zone \(first.index)")
            }
        }
        registry.then("every zone is ([0-9.]+) wide and ([0-9.]+) high") { args in
            let width = Double(args[0])!
            let height = Double(args[1])!

            for zone in self.layout.zones {
                XCTAssertEqual(zone.rect.width, width, accuracy: Self.tolerance, "zone \(zone.index) width")
                XCTAssertEqual(zone.rect.height, height, accuracy: Self.tolerance, "zone \(zone.index) height")
            }
        }
        registry.then("zone (\\d+) is the full height") { args in
            guard let zone = self.layout.zone(at: Int(args[0])!) else {
                return XCTFail("no zone \(args[0])")
            }

            XCTAssertEqual(zone.rect.minY, 0, accuracy: Self.tolerance)
            XCTAssertEqual(zone.rect.height, 1, accuracy: Self.tolerance)
        }
        registry.then("zones (\\d+) and (\\d+) are stacked in one column beside zone (\\d+)") { args in
            guard let upper = self.layout.zone(at: Int(args[0])!),
                  let lower = self.layout.zone(at: Int(args[1])!),
                  let primary = self.layout.zone(at: Int(args[2])!) else {
                return XCTFail("a named zone is missing")
            }

            // One column: the same left edge and width.
            XCTAssertEqual(upper.rect.minX, lower.rect.minX, accuracy: Self.tolerance)
            XCTAssertEqual(upper.rect.width, lower.rect.width, accuracy: Self.tolerance)

            // Stacked: one ends where the other starts, and between them they
            // fill the column's height.
            XCTAssertEqual(upper.rect.maxY, lower.rect.minY, accuracy: Self.tolerance)
            XCTAssertEqual(upper.rect.height + lower.rect.height, 1, accuracy: Self.tolerance)

            // Beside the primary, not under or over it.
            XCTAssertEqual(upper.rect.minX, primary.rect.maxX, accuracy: Self.tolerance)
        }
        registry.then("zone (\\d+) is wider than zone (\\d+)") { args in
            let a = self.layout.zone(at: Int(args[0])!)
            let b = self.layout.zone(at: Int(args[1])!)
            XCTAssertNotNil(a); XCTAssertNotNil(b)
            XCTAssertGreaterThan(a!.rect.width, b!.rect.width)
        }

        registry.then("the zones tile the unit square exactly") { _ in
            // Two independent checks. Coverage alone would accept two zones
            // that overlap while a third is missing, since the areas can still
            // sum to 1.
            XCTAssertEqual(self.layout.coverage, 1.0, accuracy: 0.0001,
                           "zones do not cover the unit square exactly")
            let zones = self.layout.zones
            for i in zones.indices {
                for j in zones.indices where j > i {
                    let overlap = zones[i].rect.intersection(zones[j].rect)
                    let area = overlap.isNull ? 0 : overlap.width * overlap.height
                    XCTAssertEqual(area, 0, accuracy: 0.0001,
                                   "zones \(i) and \(j) overlap")
                }
            }
        }
    }
}
