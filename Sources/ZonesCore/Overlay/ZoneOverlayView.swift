import AppKit
import CoreGraphics

/// One zone as the overlay view draws it.
public struct OverlayZoneModel: Equatable {
    public let index: Int

    /// Rect in view coordinates (AppKit bottom-left origin).
    public let rect: CGRect
    public let isHighlighted: Bool

    /// Makes the model for one zone.
    ///
    /// - Parameters:
    ///   - index: The zone's position in its layout, from zero.
    ///   - rect: Where to draw it, in view coordinates.
    ///   - isHighlighted: Whether the cursor currently selects it.
    public init(index: Int, rect: CGRect, isHighlighted: Bool) {
        self.index = index
        self.rect = rect
        self.isHighlighted = isHighlighted
    }
}

/// Draws zone rectangles with a macOS-native translucent glass aesthetic:
/// - Continuous rounded squircle corners (14pt radius).
/// - Floating frosted pill badges with SF Pro font (not giant Windows-style numbers).
/// - Hairline accent borders with subtle inner glow.
/// - Trackpad haptic feedback when entering new zones.
public final class ZoneOverlayView: NSView {
    /// The sizes and strengths the overlay is drawn with, in points and alpha.
    private enum Metrics {
        static let cornerRadius: CGFloat = 14.0
        static let baseFillAlpha: CGFloat = 0.25
        static let baseBorderAlpha: CGFloat = 0.4
        static let highlightFillAlpha: CGFloat = 0.35
        static let highlightBorderAlpha: CGFloat = 0.9
        static let baseBorderWidth: CGFloat = 1.0
        static let highlightBorderWidth: CGFloat = 2.0

        static let badgeSize = CGSize(width: 32, height: 24)

        /// How far the badge sits in from the zone's top-left corner.
        static let badgeMargin: CGFloat = 12
        static let badgeCornerRadius: CGFloat = 12
        static let badgeHighlightAlpha: CGFloat = 0.85
        static let badgeBaseAlpha: CGFloat = 0.45
        static let badgeBorderAlpha: CGFloat = 0.3
        static let badgeBorderWidth: CGFloat = 0.5
        static let badgeFontSize: CGFloat = 13
    }

    public var zones: [OverlayZoneModel] = [] {
        didSet {
            guard oldValue != zones else {
                return
            }

            checkHapticFeedback(oldZones: oldValue, newZones: zones)
            needsDisplay = true
        }
    }

    public var cornerRadius: CGFloat = Metrics.cornerRadius
    public var baseFillColor: NSColor = NSColor.windowBackgroundColor.withAlphaComponent(Metrics.baseFillAlpha)
    public var baseBorderColor: NSColor = NSColor.separatorColor.withAlphaComponent(Metrics.baseBorderAlpha)
    public var highlightFillColor: NSColor = NSColor.controlAccentColor.withAlphaComponent(Metrics.highlightFillAlpha)
    public var highlightBorderColor: NSColor = NSColor.controlAccentColor.withAlphaComponent(Metrics.highlightBorderAlpha)

    /// Seam for haptic feedback execution (testable).
    public var hapticPerformer: (() -> Void)? = {
        NSHapticFeedbackManager.defaultPerformer.perform(.alignment, performanceTime: .default)
    }

    /// Zone rects arrive in AppKit's bottom-left coordinates, so the view
    /// keeps AppKit's default orientation and says so.
    public override var isFlipped: Bool { false }

    /// Draws every zone, in the layout's order.
    ///
    /// - Parameter dirtyRect: The part of the view that needs redrawing.
    public override func draw(_ dirtyRect: NSRect) {
        super.draw(dirtyRect)

        for zone in zones {
            drawZone(zone)
        }
    }

    /// Draws one zone: its fill, its border, and its numbered badge.
    ///
    /// - Parameter zone: The zone to draw.
    private func drawZone(_ zone: OverlayZoneModel) {
        let path = NSBezierPath(roundedRect: zone.rect, xRadius: cornerRadius, yRadius: cornerRadius)

        let fill = zone.isHighlighted ? highlightFillColor : baseFillColor
        fill.setFill()
        path.fill()

        let stroke = zone.isHighlighted ? highlightBorderColor : baseBorderColor
        stroke.setStroke()
        path.lineWidth = zone.isHighlighted ? Metrics.highlightBorderWidth : Metrics.baseBorderWidth
        path.stroke()

        // Floating Pill Badge (differentiated from Microsoft's giant centered numbers)
        drawFloatingPillBadge(for: zone)
    }

    /// Draws the zone's number in a small pill near its top-left corner. A
    /// zone too small to hold the badge gets none, rather than one spilling
    /// over its neighbour.
    ///
    /// - Parameter zone: The zone to label.
    private func drawFloatingPillBadge(for zone: OverlayZoneModel) {
        let badgeOrigin = CGPoint(
            x: zone.rect.minX + Metrics.badgeMargin,
            y: zone.rect.maxY - Metrics.badgeSize.height - Metrics.badgeMargin
        )

        guard badgeOrigin.x + Metrics.badgeSize.width <= zone.rect.maxX, badgeOrigin.y >= zone.rect.minY else {
            return
        }

        let badgeRect = CGRect(origin: badgeOrigin, size: Metrics.badgeSize)
        drawPill(in: badgeRect, isHighlighted: zone.isHighlighted)
        drawBadgeNumber(zone.index + 1, centredIn: badgeRect)
    }

    /// Draws the badge's glass pill and its hairline border.
    ///
    /// - Parameters:
    ///   - badgeRect: Where the pill goes.
    ///   - isHighlighted: Whether the zone is selected, which fills the pill
    ///     with the accent colour.
    private func drawPill(in badgeRect: CGRect, isHighlighted: Bool) {
        let pillPath = NSBezierPath(
            roundedRect: badgeRect,
            xRadius: Metrics.badgeCornerRadius,
            yRadius: Metrics.badgeCornerRadius
        )

        let pillFill = isHighlighted
            ? NSColor.controlAccentColor.withAlphaComponent(Metrics.badgeHighlightAlpha)
            : NSColor.black.withAlphaComponent(Metrics.badgeBaseAlpha)

        pillFill.setFill()
        pillPath.fill()

        NSColor.white.withAlphaComponent(Metrics.badgeBorderAlpha).setStroke()
        pillPath.lineWidth = Metrics.badgeBorderWidth
        pillPath.stroke()
    }

    /// Draws the zone's number in the middle of its badge.
    ///
    /// - Parameters:
    ///   - number: The number the user knows the zone by, counted from one.
    ///   - badgeRect: The badge to centre it in.
    private func drawBadgeNumber(_ number: Int, centredIn badgeRect: CGRect) {
        let attributes: [NSAttributedString.Key: Any] = [
            .font: NSFont.systemFont(ofSize: Metrics.badgeFontSize, weight: .semibold),
            .foregroundColor: NSColor.white
        ]

        let label = NSAttributedString(string: "\(number)", attributes: attributes)
        let labelSize = label.size()

        let labelOrigin = CGPoint(
            x: badgeRect.midX - labelSize.width / 2,
            y: badgeRect.midY - labelSize.height / 2
        )

        label.draw(at: labelOrigin)
    }

    /// Taps the trackpad when the set of highlighted zones changes to a new,
    /// non-empty one, so entering a zone can be felt as well as seen. Leaving
    /// every zone is silent.
    ///
    /// - Parameters:
    ///   - oldZones: The zones before the change.
    ///   - newZones: The zones after it.
    private func checkHapticFeedback(oldZones: [OverlayZoneModel], newZones: [OverlayZoneModel]) {
        let oldHighlighted = Set(oldZones.filter { $0.isHighlighted }.map { $0.index })
        let newHighlighted = Set(newZones.filter { $0.isHighlighted }.map { $0.index })

        if !newHighlighted.isEmpty && newHighlighted != oldHighlighted {
            hapticPerformer?()
        }
    }
}
