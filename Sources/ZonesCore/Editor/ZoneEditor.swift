import AppKit

/// The zone editor: a full-screen overlay on the display under the pointer.
///
/// A port of PineOS's `zone_editor.c`. The desktop is dimmed, the zones are
/// drawn over it, and a toolbar along the top offers the presets, the gap,
/// Cancel and Apply. Click splits a zone, Shift-click splits it the other
/// way, dividers drag, right-click merges, Return applies, Escape cancels.
public final class ZoneEditor {

    /// The prefix on the editor's log lines.
    private static let logPrefix = "Editor"

    /// The name given to a layout drawn in the editor.
    private static let customLayoutName = "Custom"

    /// Where layouts are read from and saved to.
    private let store: LayoutStore

    /// Where the gap and outer padding are read from, and the gap saved to.
    private let settings: Settings

    /// The overlay window, while the editor is open.
    private(set) var window: ZoneEditorWindow?

    /// The canvas holding the edit in progress.
    private(set) var canvas: ZoneEditorCanvas?

    /// The display being edited.
    private var display: DisplayIdentity?

    /// Called after Apply has saved the layout.
    public var onApply: ((DisplayIdentity, ZoneLayout) -> Void)?

    /// Called whenever the editor closes, applied or not.
    public var onClose: (() -> Void)?

    /// Create an editor.
    ///
    /// - Parameters:
    ///   - store: Where layouts are read from and saved to.
    ///   - settings: Where the gap and outer padding live.
    public init(store: LayoutStore = .shared, settings: Settings = .shared) {
        self.store = store
        self.settings = settings
    }

    /// Whether the editor's window is on screen.
    public var isPresented: Bool { window != nil }

    /// Open on the display under the pointer.
    public func present() {
        let pointer = NSEvent.mouseLocation
        let screenUnderPointer = NSScreen.screens.first { NSMouseInRect(pointer, $0.frame, false) }

        guard let screen = screenUnderPointer ?? NSScreen.main ?? NSScreen.screens.first else { return }

        present(on: screen)
    }

    /// Open on a screen. If the editor is already open it is brought forward
    /// instead, so a second shortcut press cannot discard the edit.
    ///
    /// - Parameter screen: The screen to cover and edit the layout of.
    public func present(on screen: NSScreen) {
        if let window {
            NSApplication.shared.activate(ignoringOtherApps: true)
            window.makeKeyAndOrderFront(nil)

            return
        }

        let identity = DisplayIdentity.forScreen(screen)
        let frame = screen.visibleFrame
        let canvas = makeCanvas(for: identity, size: frame.size)
        let window = ZoneEditorWindow(frame: frame, canvas: canvas)
        self.window = window
        NSApplication.shared.activate(ignoringOtherApps: true)
        window.makeKeyAndOrderFront(nil)
        window.makeFirstResponder(canvas)
        ZonesLog.info(Self.logPrefix, "opened on \(identity.key) — \(canvas.tree.leafCount) zones")
    }

    /// Build the canvas without a window, for tests and offscreen renders.
    ///
    /// The canvas and display become the editor's current ones, so `apply()`
    /// works on them whether or not a window was ever shown.
    ///
    /// - Parameters:
    ///   - identity: The display whose layout is being edited.
    ///   - size: The canvas's size, in points.
    /// - Returns: The canvas, wired to this editor's `apply()` and `cancel()`.
    func makeCanvas(for identity: DisplayIdentity, size: CGSize) -> ZoneEditorCanvas {
        let existing = store.assignedLayout(for: identity)
        let tree = existing.map { SplitTree(zones: $0.zones.map(\.rect)) } ?? .leaf

        let canvas = ZoneEditorCanvas(frame: CGRect(origin: .zero, size: size), tree: tree,
                                      gap: settings.current.zoneGap,
                                      outerPadding: settings.current.outerPadding)

        canvas.onApply = { [weak self] in self?.apply() }
        canvas.onCancel = { [weak self] in self?.cancel() }
        self.display = identity
        self.canvas = canvas

        return canvas
    }

    /// Save the drawn zones to the display and close.
    public func apply() {
        guard let canvas, let display else { return }

        // A store holding a newer version's archive refuses every write. Apply
        // used to carry on regardless: it changed the gap setting and reported
        // a layout that was never saved.
        guard !store.isReadOnlyDueToNewerArchive else {
            ZonesLog.error(Self.logPrefix, "not applied: the saved layouts are from a newer version of Zones")
            close()

            return
        }

        let zones = canvas.tree.zoneRects().enumerated().map { Zone(index: $0.offset, rect: $0.element) }
        let layout = layoutToSave(zones, for: display)
        store.save(layout)
        store.assign(layoutID: layout.id, to: display)
        let gap = canvas.gap
        settings.update { $0.zoneGap = gap }
        ZonesLog.info(Self.logPrefix, "applied \(zones.count) zones, gap \(Int(gap))pt")
        close()
        onApply?(display, layout)
    }

    /// The layout Apply should write for a display.
    ///
    /// - Parameters:
    ///   - zones: The zones drawn in the editor.
    ///   - display: The display being edited.
    /// - Returns: The display's existing custom layout with the new zones, or
    ///   a new custom layout when it has none of its own.
    private func layoutToSave(_ zones: [Zone], for display: DisplayIdentity) -> ZoneLayout {
        // Overwrite the display's own custom layout; never a built-in, which
        // other displays may share.
        if let current = store.assignedLayout(for: display), current.origin == .custom {
            return ZoneLayout(id: current.id, name: current.name, zones: zones, origin: .custom)
        }

        return ZoneLayout(name: Self.customLayoutName, zones: zones, origin: .custom)
    }

    /// Close without saving.
    public func cancel() {
        ZonesLog.info(Self.logPrefix, "cancelled")
        close()
    }

    /// Take the window down, forget the edit and tell the owner.
    private func close() {
        window?.orderOut(nil)
        window = nil
        canvas = nil
        display = nil
        onClose?()
    }
}

/// Borderless, transparent, above everything but the menu bar and Dock.
final class ZoneEditorWindow: NSWindow {

    /// The window's title. Never drawn, since the window is borderless; it
    /// is what accessibility tools and window lists show.
    private static let windowTitle = "Zone Editor"

    /// Create the overlay window around a canvas.
    ///
    /// - Parameters:
    ///   - frame: The screen area to cover, in screen coordinates.
    ///   - canvas: The canvas that becomes the window's content.
    init(frame: CGRect, canvas: ZoneEditorCanvas) {
        super.init(contentRect: frame, styleMask: [.borderless], backing: .buffered, defer: false)
        isOpaque = false
        backgroundColor = .clear
        hasShadow = false
        level = .statusBar
        isReleasedWhenClosed = false
        collectionBehavior = [.moveToActiveSpace, .fullScreenAuxiliary]
        acceptsMouseMovedEvents = true
        title = Self.windowTitle
        canvas.autoresizingMask = [.width, .height]
        contentView = canvas
    }

    /// A borderless window refuses key status by default, and without it
    /// Return, Escape and the gap field would get no keys.
    override var canBecomeKey: Bool { true }

    /// Allowed for the same reason as `canBecomeKey`.
    override var canBecomeMain: Bool { true }
}
