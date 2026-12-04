import AppKit
import CoreGraphics
import Foundation

/// Manages overlay windows and hit testing across all connected displays.
public class ZoneOverlayManager {
    public private(set) var overlayWindows: [ZoneOverlayWindow] = []
    public private(set) var activeLayouts: [DisplayIdentity: ZoneLayout] = [:]
    public private(set) var lastHitResult: ZoneHitTestResult?

    public var screensProvider: () -> [NSScreen] = { NSScreen.screens }

    /// Every window the app has. A seam, so the sweep for stray overlays can be
    /// tested against windows of the test's choosing.
    public var appWindowsProvider: () -> [NSWindow] = { NSApp?.windows ?? [] }

    /// Whether a timed flash is on screen, which a click should not cut short.
    public var isFlashing: Bool { flashTimer != nil }

    /// The windows on screen right now, as the window server reports them.
    /// A seam, so the check that a hide really took can be tested.
    public var onScreenWindowNumbersProvider: () -> Set<Int> = {
        let options: CGWindowListOption = [.optionOnScreenOnly]
        guard let list = CGWindowListCopyWindowInfo(options, kCGNullWindowID) as? [[String: Any]] else {
            return []
        }

        return Set(list.compactMap { $0[kCGWindowNumber as String] as? Int })
    }

    /// How long after a hide the window server is asked whether it took.
    public var hideCheckDelay: TimeInterval = 0.75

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

    public init() {}

    /// Shows zone overlays on all displays for the given active layouts.
    public func show(layouts: [DisplayIdentity: ZoneLayout]) {
        hide()
        ZonesLog.info("Overlay", "show on \(layouts.count) display(s)")
        activeLayouts = layouts
        accumulatedSpanIndices = []
        lastHitResult = nil

        let settings = Settings.shared.current
        let spacing = ZoneSpacing(settings: settings)

        let screens = screensProvider()
        retirePooledWindows(notOn: screens)

        for screen in screens {
            let identity = DisplayIdentity.forScreen(screen)
            guard let layout = layouts[identity] else { continue }

            let overlayWindow = pooledWindow(for: screen)
            overlayWindow.overlayView.baseFillColor = NSColor.windowBackgroundColor.withAlphaComponent(settings.overlayOpacity * 0.7)
            overlayWindow.overlayView.highlightFillColor = NSColor.controlAccentColor.withAlphaComponent(settings.overlayOpacity)

            // Resolve zones in screen's visibleFrame
            let resolvedAppKitRects = ZoneResolver.resolveAll(layout, in: screen.visibleFrame, spacing: spacing)

            // Convert to overlay view coordinates (relative to window content rect, which matches screen.frame)
            let viewModels = resolvedAppKitRects.enumerated().map { (idx, appKitRect) -> OverlayZoneModel in
                // appKitRect is in global AppKit coordinates; convert to screen-relative rect
                let relativeRect = CGRect(
                    x: appKitRect.origin.x - screen.frame.origin.x,
                    y: appKitRect.origin.y - screen.frame.origin.y,
                    width: appKitRect.width,
                    height: appKitRect.height
                )
                return OverlayZoneModel(index: idx, rect: relativeRect, isHighlighted: false)
            }

            overlayWindow.overlayView.zones = viewModels
            overlayWindow.alphaValue = 1
            overlayWindow.orderFrontRegardless()
            overlayWindows.append(overlayWindow)
        }
    }

    /// Updates zone highlights given the current cursor position in CG coordinates.
    @discardableResult
    public func updateHighlight(at cgPoint: CGPoint, isSpanHeld: Bool) -> ZoneHitTestResult? {
        let appKitPoint = CoordinateConverter.cgToAppKit(cgPoint)
        guard let screen = screensProvider().first(where: { $0.frame.contains(appKitPoint) }) else {
            clearHighlight()
            lastHitResult = nil
            return nil
        }
        let identity = DisplayIdentity.forScreen(screen)
        guard let layout = activeLayouts[identity] else {
            clearHighlight()
            lastHitResult = nil
            return nil
        }

        let spacing = ZoneSpacing(settings: Settings.shared.current)
        let resolvedAppKitRects = ZoneResolver.resolveAll(layout, in: screen.visibleFrame, spacing: spacing)

        // Convert resolved AppKit rects to CG screen rects for hit testing
        let cgZones: [(index: Int, rect: CGRect)] = resolvedAppKitRects.enumerated().map { idx, rect in
            (index: idx, rect: CoordinateConverter.appKitToCG(rect))
        }

        let hit = ZoneHitTester.hitTest(
            point: cgPoint,
            zones: cgZones,
            isSpanHeld: isSpanHeld,
            previouslyAccumulated: accumulatedSpanIndices
        )

        lastHitResult = hit

        if let hit = hit {
            if isSpanHeld {
                accumulatedSpanIndices.formUnion(hit.zoneIndices)
            } else {
                accumulatedSpanIndices = []
            }
            applyHighlight(screen: screen, highlightedIndices: hit.zoneIndices)
        } else {
            if !isSpanHeld {
                accumulatedSpanIndices = []
            }
            clearHighlight()
        }

        return hit
    }

    /// Briefly flashes the zone overlays on all displays to orient the user.
    public func flashZones(layouts: [DisplayIdentity: ZoneLayout], duration: TimeInterval = 0.6) {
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
            ZonesLog.info("Overlay", "hide \(overlayWindows.count) window(s)")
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
            ZonesLog.error("Overlay", "took down \(strays.count) overlay window(s) left on screen")
        }

        return strays.count
    }

    /// Asks the window server, a moment after a hide, whether the overlays
    /// really left the screen, and takes down any that did not.
    ///
    /// AppKit's own view of a window (`isVisible`) has been wrong before: the
    /// overlay sat on screen while every window the app knew of read as hidden.
    /// The window server is the one that draws, so it is the one to ask.
    @discardableResult
    public func concealOverlaysStillOnScreen() -> Int {
        guard overlayWindows.isEmpty else { return 0 }

        let onScreen = onScreenWindowNumbersProvider()
        let stuck = pool.values.filter { $0.windowNumber > 0 && onScreen.contains($0.windowNumber) }

        for window in stuck {
            // Ordering a window out that AppKit already believes is out does
            // nothing, so bring its state back in step first.
            window.orderFrontRegardless()
            conceal(window)
        }

        if !stuck.isEmpty {
            ZonesLog.error("Overlay", "\(stuck.count) overlay window(s) were still on screen after a hide")
        }

        return stuck.count
    }

    /// Makes one window draw nothing and leave the screen.
    ///
    /// Clearing the zones and the alpha means that even a window the window
    /// server fails to order out has nothing left to show.
    private func conceal(_ window: NSWindow) {
        (window as? ZoneOverlayWindow)?.overlayView.zones = []
        window.alphaValue = 0
        window.orderOut(nil)
    }

    /// Queues the window-server check for the hide that just happened.
    private func scheduleHideCheck() {
        guard !pool.isEmpty else { return }

        hideGeneration += 1
        let generation = hideGeneration
        DispatchQueue.main.asyncAfter(deadline: .now() + hideCheckDelay) { [weak self] in
            guard let self, self.hideGeneration == generation else { return }

            self.concealOverlaysStillOnScreen()
        }
    }

    /// The kept window for a screen, made on first use and moved to the
    /// screen's current frame.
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
    private func retirePooledWindows(notOn screens: [NSScreen]) {
        let attached = Set(screens.map { DisplayIdentity.forScreen($0) })

        for (identity, window) in pool where !attached.contains(identity) {
            conceal(window)
            window.close()
            pool[identity] = nil
        }
    }

    private func applyHighlight(screen: NSScreen, highlightedIndices: Set<Int>) {
        for window in overlayWindows {
            let isThisScreen = (window.frame == screen.frame)
            let updated = window.overlayView.zones.map { zone in
                let highlighted = isThisScreen && highlightedIndices.contains(zone.index)
                return OverlayZoneModel(index: zone.index, rect: zone.rect, isHighlighted: highlighted)
            }
            window.overlayView.zones = updated
        }
    }

    private func clearHighlight() {
        for window in overlayWindows {
            let updated = window.overlayView.zones.map {
                OverlayZoneModel(index: $0.index, rect: $0.rect, isHighlighted: false)
            }
            window.overlayView.zones = updated
        }
    }

    deinit {
        hide()

        for window in pool.values {
            window.close()
        }
    }
}
