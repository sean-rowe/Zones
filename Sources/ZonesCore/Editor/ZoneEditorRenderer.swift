import AppKit

/// Draws the editor's picture: the dimmed desktop, the tinted zones with
/// their numbers and sizes, the dividers and the help line.
///
/// Everything here follows PineOS's `zone_editor.c`: the same dim, colours,
/// labels and help line. It draws into whatever graphics context is current
/// and holds no editing state, so the canvas stays about input.
struct ZoneEditorRenderer {

    /// The help line along the bottom of the editor.
    static let helpText = "Click to split vertically  |  Shift+click for horizontal  |  "
        + "Drag borders to resize  |  Right-click to merge  |  Enter to apply  |  Escape to cancel"

    /// One colour channel that changes in a straight line across the zones.
    private struct ChannelRamp {
        /// The channel's value where the ramp starts.
        let base: CGFloat
        /// How much the channel changes over the whole ramp; negative to fall.
        let slope: CGFloat

        /// The channel's value part-way along the ramp.
        ///
        /// - Parameter position: "0" at the start of the ramp, "1" at the end.
        /// - Returns: The channel value.
        func value(at position: CGFloat) -> CGFloat {
            base + slope * position
        }
    }

    /// A colour that shifts from blue towards violet from the first zone to
    /// the last, so neighbouring zones can be told apart.
    private struct ZoneTint {
        /// Rises with the zone's position.
        let red: ChannelRamp
        /// Runs the other way: strongest on the first zone.
        let green: ChannelRamp
        /// Falls with the zone's position.
        let blue: ChannelRamp
        /// Fixed opacity.
        let alpha: CGFloat

        /// The tint for one zone.
        ///
        /// - Parameter hue: The zone's position among the zones, "0" to "1".
        /// - Returns: The colour.
        func color(at hue: CGFloat) -> NSColor {
            NSColor(srgbRed: red.value(at: hue), green: green.value(at: 1 - hue),
                    blue: blue.value(at: hue), alpha: alpha)
        }
    }

    /// Colours taken from PineOS's editor.
    private enum Palette {
        /// The wash over the desktop, dark enough for the zones to read against any wallpaper.
        static let dim = NSColor(white: 0, alpha: 0.45)
        static let zoneFill = ZoneTint(red: ChannelRamp(base: 0.15, slope: 0.5),
                                       green: ChannelRamp(base: 0.35, slope: 0.3),
                                       blue: ChannelRamp(base: 0.75, slope: -0.3), alpha: 0.35)
        static let zoneOutline = ZoneTint(red: ChannelRamp(base: 0.3, slope: 0.6),
                                          green: ChannelRamp(base: 0.5, slope: 0.3),
                                          blue: ChannelRamp(base: 0.9, slope: -0.4), alpha: 0.85)
        static let divider = NSColor(white: 1, alpha: 0.6)
        static let zoneNumber = NSColor(white: 1, alpha: 0.7)
        static let secondaryText = NSColor(white: 1, alpha: 0.5)
    }

    /// Sizes taken from PineOS's editor.
    private enum Metrics {
        static let outlineWidth: CGFloat = 2
        static let dividerWidth: CGFloat = 3
        /// How far short of each end a divider line stops.
        static let dividerInset: CGFloat = 4
        static let zoneNumberFontSize: CGFloat = 48
        static let dimensionsFontSize: CGFloat = 16
        static let helpFontSize: CGFloat = 14
        /// Space between a zone's centre line and its dimensions label.
        static let dimensionsOffset: CGFloat = 12
        /// Space between the help line and the bottom of the editor.
        static let helpMargin: CGFloat = 12
        /// The hue a lone zone gets: the middle of the ramp.
        static let singleZoneHue: Double = 0.5
    }

    /// The area being drawn into, in the view's own coordinates.
    let bounds: CGRect

    /// Draw the whole editor.
    ///
    /// - Parameters:
    ///   - tree: The layout being edited, for its dividers.
    ///   - zoneRects: Where each zone's window would land, in view coordinates and reading order.
    func draw(tree: SplitTree, zoneRects: [CGRect]) {
        drawBackdrop()

        for (index, rect) in zoneRects.enumerated() {
            drawZone(rect, number: index + 1, hue: Self.hue(forZone: index, of: zoneRects.count))
        }

        drawDividers(tree, in: SplitTree.unitRect)
        drawHelp()
    }

    /// Where a zone sits on the colour ramp.
    ///
    /// - Parameters:
    ///   - index: The zone's position in reading order, from "0".
    ///   - count: How many zones there are.
    /// - Returns: "0" for the first zone up to "1" for the last; the middle when there is only one.
    static func hue(forZone index: Int, of count: Int) -> Double {
        count > 1 ? Double(index) / Double(count - 1) : Metrics.singleZoneHue
    }

    /// Clear whatever was there, then dim the desktop showing through.
    private func drawBackdrop() {
        NSColor.clear.set()
        bounds.fill(using: .copy)
        Palette.dim.set()
        bounds.fill(using: .sourceOver)
    }

    /// Draw one zone: tinted fill, outline, its number and its size.
    ///
    /// - Parameters:
    ///   - rect: Where the zone's window would land, in view coordinates.
    ///   - number: The zone's number as the keyboard shortcuts count it.
    ///   - hue: The zone's place on the colour ramp, "0" to "1".
    private func drawZone(_ rect: CGRect, number: Int, hue: Double) {
        Palette.zoneFill.color(at: hue).setFill()
        rect.fill(using: .sourceOver)
        let outline = NSBezierPath(rect: rect)
        outline.lineWidth = Metrics.outlineWidth
        Palette.zoneOutline.color(at: hue).setStroke()
        outline.stroke()

        let label = Self.text("\(number)", size: Metrics.zoneNumberFontSize, color: Palette.zoneNumber)
        label.draw(at: CGPoint(x: rect.midX - label.size().width / 2, y: rect.midY))

        let dimensions = Self.text("\(Int(rect.width.rounded()))pt × \(Int(rect.height.rounded()))pt",
                                   size: Metrics.dimensionsFontSize, color: Palette.secondaryText)
        let dimensionsSize = dimensions.size()

        dimensions.draw(at: CGPoint(x: rect.midX - dimensionsSize.width / 2,
                                    y: rect.midY - Metrics.dimensionsOffset - dimensionsSize.height))
    }

    /// White lines on every divider, 4pt short of each end.
    ///
    /// - Parameters:
    ///   - node: The node whose divider, and whose children's dividers, to draw.
    ///   - rect: The normalized rect the node occupies.
    private func drawDividers(_ node: SplitTree, in rect: CGRect) {
        guard case let .split(vertical, ratio, first, second) = node else { return }

        let inset = Metrics.dividerInset
        let width = bounds.width, height = bounds.height
        let path = NSBezierPath()
        path.lineWidth = Metrics.dividerWidth

        // Normalized Y runs down and the view's Y runs up, hence the flips.
        if vertical {
            let x = (rect.minX + rect.width * ratio) * width
            path.move(to: CGPoint(x: x, y: height - rect.minY * height - inset))
            path.line(to: CGPoint(x: x, y: height - rect.maxY * height + inset))
        } else {
            let y = height - (rect.minY + rect.height * ratio) * height
            path.move(to: CGPoint(x: rect.minX * width + inset, y: y))
            path.line(to: CGPoint(x: rect.maxX * width - inset, y: y))
        }

        Palette.divider.setStroke()
        path.stroke()
        let (firstRect, secondRect) = SplitTree.divide(rect, vertical: vertical, ratio: ratio)
        drawDividers(first, in: firstRect)
        drawDividers(second, in: secondRect)
    }

    /// Draw the help line, centred along the bottom.
    private func drawHelp() {
        let help = Self.text(Self.helpText, size: Metrics.helpFontSize, color: Palette.secondaryText)
        help.draw(at: CGPoint(x: (bounds.width - help.size().width) / 2, y: Metrics.helpMargin))
    }

    /// A string in the system font, ready to measure and draw.
    ///
    /// - Parameters:
    ///   - string: The text.
    ///   - size: The font size, in points.
    ///   - color: The text colour.
    /// - Returns: The attributed string.
    private static func text(_ string: String, size: CGFloat, color: NSColor) -> NSAttributedString {
        NSAttributedString(string: string, attributes: [
            .font: NSFont.systemFont(ofSize: size),
            .foregroundColor: color,
        ])
    }
}
