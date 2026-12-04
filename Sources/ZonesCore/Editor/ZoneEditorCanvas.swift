import AppKit

/// The editor's input surface: it owns the layout being edited and turns
/// mouse and key events into edits. Everything here follows PineOS's
/// `zone_editor.c`: the same mouse and key rules.
///
/// Drawing is `ZoneEditorRenderer`'s and the controls are
/// `ZoneEditorToolbar`'s; the canvas hosts both.
final class ZoneEditorCanvas: NSView {

    /// Border hit radius, in points.
    static let grabRadius: CGFloat = 10

    /// Gap range, as PineOS's spin button.
    static let gapRange: ClosedRange<Double> = 0...64

    /// Space between the toolbar and the top of the editor.
    private static let toolbarTopMargin: CGFloat = 12

    /// The name of the throwaway layout built to resolve the zones being
    /// drawn. Never saved or shown.
    private static let previewLayoutName = "Editing"

    /// Hardware key codes the editor responds to.
    private enum KeyCode {
        static let escape: UInt16 = 53
        static let returnKey: UInt16 = 36
        static let keypadEnter: UInt16 = 76
    }

    /// The layout being edited.
    private(set) var tree: SplitTree {
        didSet {
            needsDisplay = true
        }
    }

    /// The gap between zones, in points. Edited here and saved on Apply.
    private(set) var gap: Double {
        didSet {
            toolbar.showGap(gap)
            needsDisplay = true
        }
    }

    /// The margin around the outside of the zones, in points. Shown but not
    /// editable here.
    let outerPadding: Double

    /// Called when Return or the Apply button asks for the edit to be saved.
    var onApply: (() -> Void)?

    /// Called when Escape or the Cancel button asks for the edit to be dropped.
    var onCancel: (() -> Void)?

    /// The divider the mouse currently holds, between mouse-down and mouse-up.
    private var draggedDivider: SplitTree.Hit?

    /// The controls along the top.
    let toolbar = ZoneEditorToolbar()

    /// Create a canvas showing a layout.
    ///
    /// - Parameters:
    ///   - frame: The canvas's frame; the editor makes it the display's work area.
    ///   - tree: The layout to start editing from.
    ///   - gap: The gap between zones, in points.
    ///   - outerPadding: The margin around the outside of the zones, in points.
    init(frame: CGRect, tree: SplitTree, gap: Double, outerPadding: Double) {
        self.tree = tree
        self.gap = gap
        self.outerPadding = outerPadding
        super.init(frame: frame)
        toolbar.delegate = self
        addSubview(toolbar)
        toolbar.showGap(gap)
    }

    /// The canvas is only ever built in code, so decoding one always fails.
    ///
    /// - Parameter coder: Unused.
    @available(*, unavailable)
    required init?(coder: NSCoder) {
        return nil
    }

    /// Keys must reach the canvas for Return, Escape and the preset digits.
    override var acceptsFirstResponder: Bool { true }

    /// Take the click that also activates the window, so the first click on
    /// the overlay edits instead of only bringing it forward.
    ///
    /// - Parameter event: The activating click.
    /// - Returns: Always `true`.
    override func acceptsFirstMouse(for event: NSEvent?) -> Bool { true }

    /// Keep the toolbar centred along the top.
    override func layout() {
        super.layout()
        let size = toolbar.fittingSize

        toolbar.frame = CGRect(x: (bounds.width - size.width) / 2,
                               y: bounds.height - Self.toolbarTopMargin - size.height,
                               width: size.width, height: size.height)
    }

    // MARK: Geometry

    /// View point → normalized, top-left origin.
    ///
    /// - Parameter point: A point in the view's own coordinates.
    /// - Returns: The same point in the unit square, Y running down.
    func normalized(_ point: CGPoint) -> CGPoint {
        CGPoint(x: point.x / max(bounds.width, 1), y: 1 - point.y / max(bounds.height, 1))
    }

    /// The rects windows will actually snap to, in view coordinates.
    ///
    /// - Returns: One rect per zone, in reading order, with gap and padding applied.
    func resolvedZoneRects() -> [CGRect] {
        let zones = tree.zoneRects().enumerated().map { Zone(index: $0.offset, rect: $0.element) }
        let layout = ZoneLayout(name: Self.previewLayoutName, zones: zones)

        return ZoneResolver.resolveAll(layout, in: bounds,
                                       spacing: ZoneSpacing(outerPadding: outerPadding, gap: gap))
    }

    /// The grab radius as a fraction of the view, per axis, because the
    /// tree hit-tests in normalized space.
    private var grab: CGSize {
        CGSize(width: Self.grabRadius / max(bounds.width, 1),
               height: Self.grabRadius / max(bounds.height, 1))
    }

    /// Where an event happened, normalized.
    ///
    /// - Parameter event: A mouse event delivered to this view's window.
    /// - Returns: The event's location in the unit square, Y running down.
    private func normalizedLocation(of event: NSEvent) -> CGPoint {
        normalized(convert(event.locationInWindow, from: nil))
    }

    // MARK: Drawing

    /// Draw the editor.
    ///
    /// - Parameter dirtyRect: Ignored; the whole editor is redrawn, because
    ///   any edit can move every zone.
    override func draw(_ dirtyRect: NSRect) {
        ZoneEditorRenderer(bounds: bounds).draw(tree: tree, zoneRects: resolvedZoneRects())
    }

    // MARK: Mouse

    /// Click splits or grabs; Control-click merges, for mice without a
    /// right button.
    ///
    /// - Parameter event: The mouse-down.
    override func mouseDown(with event: NSEvent) {
        window?.makeFirstResponder(self)
        let point = normalizedLocation(of: event)

        if event.modifierFlags.contains(.control) {
            merge(at: point)
        } else {
            press(at: point, shift: event.modifierFlags.contains(.shift))
        }
    }

    /// Right-click merges the zone under the pointer.
    ///
    /// - Parameter event: The right mouse-down.
    override func rightMouseDown(with event: NSEvent) {
        merge(at: normalizedLocation(of: event))
    }

    /// Move the held divider with the pointer.
    ///
    /// - Parameter event: The drag.
    override func mouseDragged(with event: NSEvent) {
        drag(to: normalizedLocation(of: event))
    }

    /// Let go of the held divider.
    ///
    /// - Parameter event: The mouse-up.
    override func mouseUp(with event: NSEvent) {
        draggedDivider = nil
    }

    /// Grab a divider, or split the zone under the point and grab the new
    /// divider so it can be placed in the same motion.
    ///
    /// - Parameters:
    ///   - point: Where the press landed, normalized.
    ///   - shift: Whether Shift was held, which splits top|bottom instead of left|right.
    func press(at point: CGPoint, shift: Bool) {
        if let hit = tree.divider(at: point, grab: grab) {
            draggedDivider = hit

            return
        }

        if let (newTree, hit) = tree.splitting(at: point, vertical: !shift) {
            tree = newTree
            draggedDivider = hit
        }
    }

    /// Move the held divider, if there is one.
    ///
    /// - Parameter point: Where the pointer is now, normalized.
    func drag(to point: CGPoint) {
        guard let draggedDivider else { return }

        tree = tree.dragging(draggedDivider, to: point)
    }

    /// Merge the zone under a point into its neighbour.
    ///
    /// - Parameter point: Where the click landed, normalized.
    func merge(at point: CGPoint) {
        draggedDivider = nil

        if let merged = tree.merging(at: point) {
            tree = merged
        }
    }

    /// Track the pointer over the whole view, so the cursor can show what a
    /// click would do before the button goes down.
    override func updateTrackingAreas() {
        super.updateTrackingAreas()

        for area in trackingAreas {
            removeTrackingArea(area)
        }

        addTrackingArea(NSTrackingArea(rect: .zero,
                                       options: [.mouseMoved, .activeAlways, .inVisibleRect, .cursorUpdate],
                                       owner: self))
    }

    /// Refresh the cursor as the pointer moves.
    ///
    /// - Parameter event: The move.
    override func mouseMoved(with event: NSEvent) {
        updateCursor(event)
    }

    /// Refresh the cursor when AppKit asks for it.
    ///
    /// - Parameter event: The cursor-update event.
    override func cursorUpdate(with event: NSEvent) {
        updateCursor(event)
    }

    /// Show what a click here would do: an arrow over the toolbar, a resize
    /// cursor over a divider, a crosshair where it would split.
    ///
    /// - Parameter event: The event carrying the pointer's location.
    private func updateCursor(_ event: NSEvent) {
        let local = convert(event.locationInWindow, from: nil)

        guard !toolbar.frame.contains(local) else {
            NSCursor.arrow.set()

            return
        }

        guard let hit = tree.divider(at: normalized(local), grab: grab),
              case let .split(vertical, _, _, _)? = tree.node(at: hit.path) else {
            NSCursor.crosshair.set()

            return
        }

        let cursor = vertical ? NSCursor.resizeLeftRight : NSCursor.resizeUpDown
        cursor.set()
    }

    // MARK: Keyboard

    /// Route a key press to the editor's own keys, and anything else up the
    /// responder chain.
    ///
    /// - Parameter event: The key-down.
    override func keyDown(with event: NSEvent) {
        if !handleKey(keyCode: event.keyCode, characters: event.charactersIgnoringModifiers ?? "") {
            super.keyDown(with: event)
        }
    }

    /// Escape cancels, Return applies, 1–4 load a preset.
    ///
    /// - Parameters:
    ///   - keyCode: The hardware key code.
    ///   - characters: The characters the key produces without modifiers.
    /// - Returns: `true` when the key was one of the editor's own.
    @discardableResult
    func handleKey(keyCode: UInt16, characters: String) -> Bool {
        switch keyCode {
        case KeyCode.escape:
            onCancel?()

            return true
        case KeyCode.returnKey, KeyCode.keypadEnter:
            onApply?()

            return true
        default:
            break
        }

        // Presets are numbered from 1 on the keyboard and from 0 in the enum.
        if let digit = Int(characters), let preset = SplitTree.Preset(rawValue: digit - 1) {
            load(preset)

            return true
        }

        return false
    }

    // MARK: Edits from the toolbar and keyboard

    /// Replace the layout being edited with a preset.
    ///
    /// - Parameter preset: The preset to load.
    func load(_ preset: SplitTree.Preset) {
        draggedDivider = nil
        tree = SplitTree(preset: preset)
    }

    /// Change the gap, held within PineOS's range.
    ///
    /// - Parameter value: The requested gap, in points; anything a text field can produce.
    func setGap(_ value: Double) {
        // "nan" parses as a Double; converting it to Int for the field would trap.
        guard !value.isNaN else {
            toolbar.showGap(gap)

            return
        }

        gap = min(max(value, Self.gapRange.lowerBound), Self.gapRange.upperBound)
    }
}

extension ZoneEditorCanvas: ZoneEditorToolbarDelegate {

    /// Load the preset whose button was clicked.
    ///
    /// - Parameters:
    ///   - toolbar: The canvas's toolbar.
    ///   - preset: The preset to load.
    func toolbar(_ toolbar: ZoneEditorToolbar, didChoose preset: SplitTree.Preset) {
        load(preset)
    }

    /// Nudge the gap by a stepper's click.
    ///
    /// - Parameters:
    ///   - toolbar: The canvas's toolbar.
    ///   - delta: The change to make, in points.
    func toolbar(_ toolbar: ZoneEditorToolbar, didStepGapBy delta: Double) {
        setGap(gap + delta)
    }

    /// Take a typed gap, then hand the keyboard back to the canvas so
    /// Return and Escape work again without another click.
    ///
    /// - Parameters:
    ///   - toolbar: The canvas's toolbar.
    ///   - text: What was typed. Text that is not a number leaves the gap as it was.
    func toolbar(_ toolbar: ZoneEditorToolbar, didCommitGapText text: String) {
        setGap(Double(text) ?? gap)
        window?.makeFirstResponder(self)
    }

    /// Pass Cancel on to the editor.
    ///
    /// - Parameter toolbar: The canvas's toolbar.
    func toolbarDidCancel(_ toolbar: ZoneEditorToolbar) {
        onCancel?()
    }

    /// Pass Apply on to the editor.
    ///
    /// - Parameter toolbar: The canvas's toolbar.
    func toolbarDidApply(_ toolbar: ZoneEditorToolbar) {
        onApply?()
    }
}
