import AppKit
import CoreGraphics
import Foundation

/// Manages overlay windows and hit testing across all connected displays.
public final class ZoneOverlayManager {
    /// Values with a meaning, named once.
    private enum Constants {
        static let logPrefix = "Overlay"

        /// How strong an unhighlighted zone's fill is next to a highlighted
        /// one, so the zone under the cursor stands out from its neighbours.
        static let baseFillOpacityRatio: Double = 0.7

        static let defaultHideCheckDelay: TimeInterval = 0.75
    }

    /// How long a flash stays up when the caller does not say.
    public static let defaultFlashDuration: TimeInterval = 0.6

    public private(set) var overlayWindows: [ZoneOverlayWindow] = []
    public private(set) var activeLayouts: [DisplayIdentity: ZoneLayout] = [:]
    public private(set) var lastHitResult: ZoneHitTestResult?

    public var screensProvider: () -> [NSScreen] = { NSScreen.screens }

    /// Every window the app has. A seam, so the sweep for stray overlays can be
    /// tested against windows of the test's choosing.
    public var appWindowsProvider: () -> [NSWindow] = { NSApp?.windows ?? [] }

    /// The user's settings as they stand when the overlay is drawn or hit
    /// tested. A seam, so the manager does not reach for the shared store.
    public var settingsProvider: () -> AppSettings = { Settings.shared.current }

    /// Whether a timed flash is on screen, which a click should not cut short.
    public var isFlashing: Bool { flashTimer != nil }

    /// The windows on screen right now, as the window server reports them.
    /// A seam, so the check that a hide really took can be tested.
    public var onScreenWindowNumbersProvider: () -> Set<Int> = ZoneOverlayManager.windowServerOnScreenWindowNumbers

    /// How long after a hide the window server is asked whether it took.
    public var hideCheckDelay: TimeInterval = Constants.defaultHideCheckDelay

    private var accumulatedSpanIndices: Set<Int> = []
    private var flashTimer: Timer?

    /// One overlay window per attached display, made once and reused.
    ///
    /// A window used to be made for every show and closed and released on
    /// every hide, often a few milliseconds apart in one pass of the run loop.
    /// AppKit takes a window off screen later, when its transaction commits,
    /// and a window released before then could stay on screen with nothing in
    /// the app left to refer to it. A window that is kept is always reachable,
    /// so the next show or hide puts it right.
    private var pool: [DisplayIdentity: ZoneOverlayWindow] = [:]

    /// Counts hides, so a late check knows whether it is still about the
    /// latest one.
    private var hideGeneration = 0

    /// Makes a manager with nothing on screen and no windows made yet.
    public init() {}

    /// Takes the overlays down and closes the kept windows, which nothing
    /// else would ever reach again.
    deinit {
        hide()

        for window in pool.values {
            window.close()
        }
    }

    /// Shows zone overlays on all displays for the given active layouts.
    ///
    /// - Parameter layouts: The layout assigned to each display. A display
    ///   without one gets no overlay.
    public func show(layouts: [DisplayIdentity: ZoneLayout]) {
        hide()
        ZonesLog.info(Constants.logPrefix, "show on \(layouts.count) display(s)")
        activeLayouts = layouts
        accumulatedSpanIndices = []
        lastHitResult = nil

        let settings = settingsProvider()
        let screens = screensProvider()
        retirePooledWindows(notOn: screens)

        for screen in screens {
            guard let layout = layouts[DisplayIdentity.forScreen(screen)] else {
                continue
            }

            let overlayWindow = pooledWindow(for: screen)
            present(layout, in: overlayWindow, on: screen, settings: settings)
            overlayWindows.append(overlayWindow)
        }
    }

    /// Updates zone highlights given the current cursor position in CG coordinates.
    ///
    /// - Parameters:
    ///   - cgPoint: The cursor, in CoreGraphics screen coordinates.
    ///   - isSpanHeld: Whether the span key is held, so zones the cursor has
    ///     passed through stay highlighted along with the one under it.
    /// - Returns: The zones the cursor selects, or nil when it is over none
    ///   or over a display with no layout.
    @discardableResult
    public func updateHighlight(at cgPoint: CGPoint, isSpanHeld: Bool) -> ZoneHitTestResult? {
        let appKitPoint = CoordinateConverter.cgToAppKit(cgPoint)

        guard let screen = screensProvider().first(where: { $0.frame.contains(appKitPoint) }),
              let layout = activeLayouts[DisplayIdentity.forScreen(screen)] else {
            highlightZones([], onScreenFramed: nil)
            lastHitResult = nil

            return nil
        }

        let hit = ZoneHitTester.hitTest(
            point: cgPoint,
            zones: indexedCGZones(of: layout, on: screen),
            isSpanHeld: isSpanHeld,
            previouslyAccumulated: accumulatedSpanIndices
        )

        lastHitResult = hit
        accumulateSpan(with: hit, isSpanHeld: isSpanHeld)
        highlightZones(hit?.zoneIndices ?? [], onScreenFramed: screen.frame)

        return hit
    }

    /// Briefly flashes the zone overlays on all displays to orient the user.
    ///
    /// - Parameters:
    ///   - layouts: The layout assigned to each display.
    ///   - duration: How long the overlays stay up, in seconds.
    public func flashZones(layouts: [DisplayIdentity: ZoneLayout],
                           duration: TimeInterval = ZoneOverlayManager.defaultFlashDuration) {
        show(layouts: layouts)
        flashTimer?.invalidate()

        flashTimer = Timer.scheduledTimer(withTimeInterval: duration, repeats: false) { [weak self] _ in
            self?.hide()
        }
    }

    /// Takes every overlay off screen. The windows are kept for the next show.
    public func hide() {
        flashTimer?.invalidate()
        flashTimer = nil

        if !overlayWindows.isEmpty {
            ZonesLog.info(Constants.logPrefix, "hide \(overlayWindows.count) window(s)")
        }

        for window in overlayWindows {
            conceal(window)
        }

        overlayWindows.removeAll()
        accumulatedSpanIndices = []
        lastHitResult = nil
        dismissStrays()
        scheduleHideCheck()
    }

    /// Takes overlay windows off screen that are showing but not meant to be.
    ///
    /// The overlay was found on both displays several times over, four
    /// windows deep, long after every show had been matched by a hide. However
    /// a window came to be showing without being held as shown, every hide
    /// looks for it. A window from the pool is kept; any other is closed.
    ///
    /// - Returns: How many stray windows were taken down.
    @discardableResult
    public func dismissStrays() -> Int {
        let shown = Set(overlayWindows.map { ObjectIdentifier($0) })
        let pooled = Set(pool.values.map { ObjectIdentifier($0) })

        let strays = appWindowsProvider().filter {
            $0 is ZoneOverlayWindow && $0.isVisible && !shown.contains(ObjectIdentifier($0))
        }

        for window in strays {
            conceal(window)

            if !pooled.contains(ObjectIdentifier(window)) {
                window.close()
            }
        }

        if !strays.isEmpty {
            ZonesLog.error(Constants.logPrefix, "took down \(strays.count) overlay window(s) left on screen")
        }

        return strays.count
    }

    /// Asks the window server, a moment after a hide, whether the overlays
    /// really left the screen, and takes down any that did not.
    ///
    /// AppKit's own view of a window (`isVisible`) has been wrong before: the
    /// overlay sat on screen while every window the app knew of read as hidden.
    /// The window server is the one that draws, so it is the one to ask.
    ///
    /// - Returns: How many kept windows were still on screen and were taken down.
    @discardableResult
    public func concealOverlaysStillOnScreen() -> Int {
        guard overlayWindows.isEmpty else {
            return 0
        }

        let onScreen = onScreenWindowNumbersProvider()
        let stuck = pool.values.filter { $0.windowNumber > 0 && onScreen.contains($0.windowNumber) }

        for window in stuck {
            // Ordering a window out that AppKit already believes is out does
            // nothing, so bring its state back in step first.
            window.orderFrontRegardless()
            conceal(window)
        }

        if !stuck.isEmpty {
            ZonesLog.error(
                Constants.logPrefix,
                "\(stuck.count) overlay window(s) were still on screen after a hide"
            )
        }

        return stuck.count
    }

    /// The numbers of the windows the window server has on screen.
    ///
    /// - Returns: The window numbers, empty when the window server gives no list.
    private static func windowServerOnScreenWindowNumbers() -> Set<Int> {
        let options: CGWindowListOption = [.optionOnScreenOnly]

        guard let list = CGWindowListCopyWindowInfo(options, kCGNullWindowID) as? [[String: Any]] else {
            return []
        }

        return Set(list.compactMap { $0[kCGWindowNumber as String] as? Int })
    }

    /// A layout's zones as the overlay view draws them: resolved in the
    /// screen's visibleFrame, then made relative to the overlay window, whose
    /// content rect matches `screen.frame`.
    ///
    /// - Parameters:
    ///   - layout: The layout to draw.
    ///   - screen: The display it is drawn on.
    ///   - spacing: The padding and gap from the user's settings.
    /// - Returns: One unhighlighted model per zone, in the layout's order.
    private static func overlayZoneModels(for layout: ZoneLayout, on screen: NSScreen,
                                          spacing: ZoneSpacing) -> [OverlayZoneModel] {
        let resolvedAppKitRects = ZoneResolver.resolveAll(layout, in: screen.visibleFrame, spacing: spacing)
        let screenOrigin = screen.frame.origin

        return resolvedAppKitRects.enumerated().map { index, appKitRect in
            // appKitRect is in global AppKit coordinates; the view wants it
            // relative to the screen.
            let relativeRect = appKitRect.offsetBy(dx: -screenOrigin.x, dy: -screenOrigin.y)

            return OverlayZoneModel(index: index, rect: relativeRect, isHighlighted: false)
        }
    }

    /// Fills one display's window with a layout's zones, in the user's
    /// colours, and brings it on screen.
    ///
    /// - Parameters:
    ///   - layout: The layout to draw.
    ///   - overlayWindow: The display's kept window.
    ///   - screen: The display.
    ///   - settings: The user's settings, for opacity and spacing.
    private func present(_ layout: ZoneLayout, in overlayWindow: ZoneOverlayWindow,
                         on screen: NSScreen, settings: AppSettings) {
        let overlayView = overlayWindow.overlayView
        let baseOpacity = settings.overlayOpacity * Constants.baseFillOpacityRatio
        overlayView.baseFillColor = NSColor.windowBackgroundColor.withAlphaComponent(baseOpacity)
        overlayView.highlightFillColor = NSColor.controlAccentColor.withAlphaComponent(settings.overlayOpacity)

        overlayView.zones = Self.overlayZoneModels(
            for: layout,
            on: screen,
            spacing: ZoneSpacing(settings: settings)
        )

        overlayWindow.alphaValue = 1
        overlayWindow.orderFrontRegardless()
    }

    /// A layout's zones in CoreGraphics screen coordinates, which is what
    /// the cursor is hit tested in.
    ///
    /// - Parameters:
    ///   - layout: The layout on the display under the cursor.
    ///   - screen: That display.
    /// - Returns: Each zone's index and rect.
    private func indexedCGZones(of layout: ZoneLayout, on screen: NSScreen) -> [(index: Int, rect: CGRect)] {
        let spacing = ZoneSpacing(settings: settingsProvider())
        let resolvedAppKitRects = ZoneResolver.resolveAll(layout, in: screen.visibleFrame, spacing: spacing)

        return resolvedAppKitRects.enumerated().map { index, rect in
            (index: index, rect: CoordinateConverter.appKitToCG(rect))
        }
    }

    /// Keeps the zones a spanning drag has passed through, and forgets them
    /// as soon as the span key is let go.
    ///
    /// - Parameters:
    ///   - hit: The latest hit test, nil when the cursor is over no zone.
    ///   - isSpanHeld: Whether the span key is held.
    private func accumulateSpan(with hit: ZoneHitTestResult?, isSpanHeld: Bool) {
        guard isSpanHeld else {
            accumulatedSpanIndices = []

            return
        }

        if let hit {
            accumulatedSpanIndices.formUnion(hit.zoneIndices)
        }
    }

    /// Makes one window draw nothing and leave the screen.
    ///
    /// Clearing the zones and the alpha means that even a window the window
    /// server fails to order out has nothing left to show.
    ///
    /// - Parameter window: The window to take down.
    private func conceal(_ window: NSWindow) {
        (window as? ZoneOverlayWindow)?.overlayView.zones = []
        window.alphaValue = 0
        window.orderOut(nil)
    }

    /// Queues the window-server check for the hide that just happened.
    private func scheduleHideCheck() {
        guard !pool.isEmpty else {
            return
        }

        hideGeneration += 1
        let generation = hideGeneration

        DispatchQueue.main.asyncAfter(deadline: .now() + hideCheckDelay) { [weak self] in
            self?.runHideCheck(for: generation)
        }
    }

    /// Runs a queued window-server check, unless another hide has happened
    /// since and queued a later one.
    ///
    /// - Parameter generation: The hide the check was queued for.
    private func runHideCheck(for generation: Int) {
        guard hideGeneration == generation else {
            return
        }

        concealOverlaysStillOnScreen()
    }

    /// The kept window for a screen, made on first use and moved to the
    /// screen's current frame.
    ///
    /// - Parameter screen: The display the window covers.
    /// - Returns: The display's one overlay window.
    private func pooledWindow(for screen: NSScreen) -> ZoneOverlayWindow {
        let identity = DisplayIdentity.forScreen(screen)

        if let window = pool[identity] {
            window.setFrame(screen.frame, display: false)
            window.overlayView.frame = NSRect(origin: .zero, size: screen.frame.size)

            return window
        }

        let window = ZoneOverlayWindow(screen: screen)
        pool[identity] = window

        return window
    }

    /// Closes the kept windows of displays that are no longer attached.
    ///
    /// - Parameter screens: The displays attached now.
    private func retirePooledWindows(notOn screens: [NSScreen]) {
        let attached = Set(screens.map { DisplayIdentity.forScreen($0) })

        for (identity, window) in pool where !attached.contains(identity) {
            conceal(window)
            window.close()
            pool[identity] = nil
        }
    }

    /// Redraws every shown overlay with the given zones highlighted on one
    /// display and none highlighted on the others.
    ///
    /// - Parameters:
    ///   - highlightedIndices: The zones to highlight; empty clears the highlight.
    ///   - frame: The frame of the display under the cursor, which is how its
    ///     window is told from the rest. Nil when the cursor is over no display.
    private func highlightZones(_ highlightedIndices: Set<Int>, onScreenFramed frame: NSRect?) {
        for window in overlayWindows {
            let isUnderCursor = window.frame == frame

            window.overlayView.zones = window.overlayView.zones.map { zone in
                OverlayZoneModel(
                    index: zone.index,
                    rect: zone.rect,
                    isHighlighted: isUnderCursor && highlightedIndices.contains(zone.index)
                )
            }
        }
    }
}
