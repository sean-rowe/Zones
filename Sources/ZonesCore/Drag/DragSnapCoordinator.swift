import AppKit
import PinyridgeLicensing

/// Turns a window drag into zones on screen and, on release, a snapped window.
///
/// It listens to the drag monitor, shows and highlights the overlay while the
/// zones are active, snaps the window into the zone under the pointer when the
/// drag ends there, and remembers which zone the window was put in. An expired
/// trial turns all of it off and says why.
public final class DragSnapCoordinator {
    /// The parts a drag is handed between.
    public struct Dependencies {
        public var dragMonitor: DragMonitor
        public var overlayManager: ZoneOverlayManager
        public var snapper: WindowSnapper
        public var assignmentStore: ZoneAssignmentStore
        public var layouts: LayoutStore
        public var trialManager: TrialManager
        public var trialExpiredNotice: TrialExpiredNotice

        /// - Parameters:
        ///   - dragMonitor: Reports window drags.
        ///   - overlayManager: Draws the zones.
        ///   - snapper: Moves a window into a zone.
        ///   - assignmentStore: Remembers which zone a window is in.
        ///   - layouts: Says which layout each display uses.
        ///   - trialManager: Says whether snapping is allowed.
        ///   - trialExpiredNotice: Tells the user why a drag does nothing.
        public init(dragMonitor: DragMonitor,
                    overlayManager: ZoneOverlayManager,
                    snapper: WindowSnapper,
                    assignmentStore: ZoneAssignmentStore,
                    layouts: LayoutStore,
                    trialManager: TrialManager,
                    trialExpiredNotice: TrialExpiredNotice) {
            self.dragMonitor = dragMonitor
            self.overlayManager = overlayManager
            self.snapper = snapper
            self.assignmentStore = assignmentStore
            self.layouts = layouts
            self.trialManager = trialManager
            self.trialExpiredNotice = trialExpiredNotice
        }
    }

    /// Seam: the screens a pointer can be on.
    public var screensProvider: () -> [NSScreen] = { NSScreen.screens }

    private let parts: Dependencies

    /// Gives the layout in use on each attached display.
    private let assignedLayouts: () -> [DisplayIdentity: ZoneLayout]

    /// - Parameters:
    ///   - dependencies: The parts a drag is handed between.
    ///   - assignedLayouts: Gives the layout in use on each attached display.
    public init(dependencies: Dependencies,
                assignedLayouts: @escaping () -> [DisplayIdentity: ZoneLayout]) {
        self.parts = dependencies
        self.assignedLayouts = assignedLayouts
    }

    /// Starts listening to the drag monitor.
    public func attach() {
        let monitor = parts.dragMonitor

        // The overlay is not shown when a drag starts. The first move of the
        // drag follows at once and shows it only if the zones are active;
        // showing it at the start put it up and took it down again within
        // milliseconds on every drag made without the modifier held.
        monitor.onDragStarted = { [weak self] _, _ in
            self?.parts.trialExpiredNotice.dragBegan()
        }

        monitor.onDragMoved = { [weak self] location, _, isActivated, isSpanHeld in
            self?.dragMoved(to: location, isActivated: isActivated, isSpanHeld: isSpanHeld)
        }

        monitor.onDragEnded = { [weak self] window, location, shouldSnap, _ in
            self?.dragEnded(window: window, at: location, shouldSnap: shouldSnap)
        }

        monitor.onDragCancelled = { [weak self] in
            self?.parts.overlayManager.hide()
        }

        monitor.onPress = { [weak self] in
            self?.pressed()
        }
    }

    // MARK: - Drag events

    /// Shows, highlights or hides the overlay as a drag moves.
    ///
    /// - Parameters:
    ///   - location: The pointer, in CG coordinates.
    ///   - isActivated: Whether the user is asking for zones at this moment.
    ///   - isSpanHeld: Whether the key that spans several zones is held.
    func dragMoved(to location: CGPoint, isActivated: Bool, isSpanHeld: Bool) {
        let overlay = parts.overlayManager

        guard parts.trialManager.canSnap else {
            overlay.hide()
            parts.trialExpiredNotice.dragBlocked(isActivated: isActivated, at: location)

            return
        }

        guard isActivated else {
            overlay.hide()

            return
        }

        if overlay.overlayWindows.isEmpty {
            overlay.show(layouts: assignedLayouts())
        }

        overlay.updateHighlight(at: location, isSpanHeld: isSpanHeld)
    }

    /// Snaps the window, or forgets its zone, when a drag ends.
    ///
    /// - Parameters:
    ///   - window: The window that was dragged.
    ///   - location: Where the pointer was released, in CG coordinates.
    ///   - shouldSnap: Whether the zones were active at the release.
    func dragEnded(window: WindowInfo, at location: CGPoint, shouldSnap: Bool) {
        let overlay = parts.overlayManager

        guard parts.trialManager.canSnap else {
            overlay.hide()

            return
        }

        // Zone memory names a window by its title, which the window server
        // withholds without Screen Recording; Accessibility still gives it.
        let named = parts.dragMonitor.windowProvider.resolvingTitle(of: window)

        if shouldSnap, let hit = overlay.lastHitResult {
            parts.snapper.snap(window: named, to: hit.boundingCGFrame)
            rememberZone(of: named, hit: hit, releasedAt: location)
        } else if !shouldSnap {
            parts.assignmentStore.removeAssignment(for: named)
        }

        overlay.hide()
    }

    /// Clears a left-over overlay at any press.
    ///
    /// No drag is under way at a press, so no overlay should be up unless a
    /// flash is showing. Clearing it here means a stuck overlay goes at the
    /// next click, whatever left it there.
    func pressed() {
        guard !parts.overlayManager.isFlashing else {
            return
        }

        parts.overlayManager.hide()
    }

    // MARK: - Zone memory

    /// Records which zone a window was snapped into.
    ///
    /// - Parameters:
    ///   - window: The window that was snapped.
    ///   - hit: The zone or zones it was snapped into.
    ///   - location: Where the pointer was released, in CG coordinates.
    private func rememberZone(of window: WindowInfo, hit: ZoneHitTestResult,
                              releasedAt location: CGPoint) {
        let pointer = CoordinateConverter.cgToAppKit(location)

        guard let screen = screensProvider().first(where: { $0.frame.contains(pointer) }) else {
            return
        }

        let identity = DisplayIdentity.forScreen(screen)

        guard let layout = parts.layouts.assignedLayout(for: identity) else {
            return
        }

        parts.assignmentStore.assign(
            window: window,
            display: identity,
            layoutID: layout.id,
            zoneIndex: hit.primaryIndex ?? 0,
            zoneIndices: Array(hit.zoneIndices),
            snappedRect: hit.boundingCGFrame
        )
    }
}
