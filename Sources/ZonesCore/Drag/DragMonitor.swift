import AppKit
import ApplicationServices
import CoreGraphics
import Foundation

/// Where the cursor is right now, for the events that carry no location of
/// their own (a modifier key changing, a secondary click).
public protocol DragMonitorCursorProvider {
    /// The cursor's position in CoreGraphics screen coordinates.
    ///
    /// - Returns: The position, top-left origin.
    func currentMouseLocation() -> CGPoint
}

/// Reads the cursor position from AppKit.
public struct DefaultDragMonitorCursorProvider: DragMonitorCursorProvider {
    /// Makes the provider; it holds no state.
    public init() {}

    /// The cursor's position, converted from AppKit's bottom-left origin.
    ///
    /// - Returns: The position in CoreGraphics screen coordinates.
    public func currentMouseLocation() -> CGPoint {
        CoordinateConverter.appKitToCG(NSEvent.mouseLocation)
    }
}

/// Global monitor for window drags, watching mouse events and modifier keys via CGEventTap.
/// Observes drags and passes all events through to underlying applications.
public final class DragMonitor {
    /// Values with a meaning, named once.
    private enum Constants {
        static let logPrefix = "Drag"

        /// The virtual key code of Escape, which cancels a drag.
        static let escapeKeyCode: Int64 = 53

        /// The keys of the bounds dictionary the window server hands back.
        static let boundsXKey = "X"
        static let boundsYKey = "Y"

        static let defaultTitleBarHeight: CGFloat = 40.0
        static let defaultDragThreshold: CGFloat = 8.0
        static let defaultWindowMoveThreshold: CGFloat = 3.0

        /// Everything a drag is judged by: the left button, the secondary
        /// click that toggles zones, the modifiers, and Escape.
        static let tappedEventTypes: [CGEventType] = [
            .leftMouseDown,
            .leftMouseDragged,
            .leftMouseUp,
            .rightMouseDown,
            .flagsChanged,
            .keyDown
        ]
    }

    public var cursorProvider: DragMonitorCursorProvider = DefaultDragMonitorCursorProvider()
    public var windowProvider: WindowProvider = WindowListProvider()

    /// The user's settings as they stand when an event is judged. A seam, so
    /// the monitor does not have to reach for the shared store itself.
    public var settingsProvider: () -> AppSettings = { Settings.shared.current }

    /// The modifier keys held right now, for a secondary click, whose event
    /// is not passed along with its flags. A seam for tests.
    public var modifierFlagsProvider: () -> CGEventFlags = {
        CGEventSource.flagsState(.combinedSessionState)
    }

    /// How far down from a window's top a drag counts as its title bar (in points).
    public var titleBarHeight: CGFloat = Constants.defaultTitleBarHeight

    /// Minimum cursor movement to consider a gesture a drag.
    public var dragThreshold: CGFloat = Constants.defaultDragThreshold

    /// Movement threshold for windows grabbed outside the title bar.
    public var windowMoveThreshold: CGFloat = Constants.defaultWindowMoveThreshold

    /// Seam for reading window origin from window server.
    public var windowOrigin: (CGWindowID) -> CGPoint? = DragMonitor.windowServerOrigin

    /// Seam for detecting whether a window is in a full-screen Space.
    /// Returns nil when the window's Accessibility element can't be found,
    /// so a later event can try again instead of trusting a guess.
    public var isFullScreenSpace: (WindowInfo) -> Bool? = DragMonitor.accessibilityFullScreenState

    // State
    /// The tap that feeds this monitor. Internal so a test can send it a
    /// "tap disabled" notice the way the system would.
    let eventTap = DragEventTap(eventTypes: Constants.tappedEventTypes)
    private var isDragging = false
    private var isPotentialDrag = false
    private var draggedWindow: WindowInfo?
    private var dragStartPosition: CGPoint = .zero
    private var candidateWindow: WindowInfo?
    private var candidateOrigin: CGPoint = .zero

    /// Whether mouse-down already got a definite full-screen answer for the
    /// candidate, so the drag doesn't repeat the Accessibility lookup.
    private var isCandidateFullScreenChecked = false
    private var isCancelled = false
    private var isSecondaryClickToggled = false

    // Callbacks
    public var onDragStarted: ((WindowInfo, CGPoint) -> Void)?
    public var onDragMoved: ((CGPoint, WindowInfo, _ isActivated: Bool, _ isSpanHeld: Bool) -> Void)?
    public var onDragEnded: ((WindowInfo, CGPoint, _ shouldSnap: Bool, _ isSpanHeld: Bool) -> Void)?
    public var onDragCancelled: (() -> Void)?

    /// Any left-button press, before it is judged as the start of a drag. The
    /// overlay belongs to a drag, so a press is a safe moment to clear it.
    public var onPress: (() -> Void)?

    /// Makes a monitor that watches nothing until `start()`.
    ///
    /// The tap holds the monitor weakly: the monitor owns the tap, and a
    /// strong reference back would keep both alive for good.
    public init() {
        eventTap.onEvent = { [weak self] type, event in
            self?.handleCGEvent(type: type, event: event)
        }

        eventTap.onEventsLost = { [weak self] in
            self?.abandonDragAfterLostEvents()
        }
    }

    /// Stops the tap, which otherwise outlives the monitor: an installed tap
    /// keeps itself alive until it is stopped.
    deinit {
        stop()
    }

    /// Starts watching the session's mouse and key events, dropping any drag
    /// that was being followed. Without Accessibility access the system
    /// refuses the tap, and drag snapping stays off.
    public func start() {
        stop()

        if !eventTap.start() {
            ZonesLog.error(Constants.logPrefix, "Could not create drag event tap — drag snapping inactive")
        }
    }

    /// Stops watching and forgets any drag that was being followed.
    public func stop() {
        eventTap.stop()
        resetDrag()
    }

    // MARK: - Event Dispatch

    /// Hands one tapped event to the handler for its kind.
    ///
    /// - Parameters:
    ///   - type: The kind of event.
    ///   - event: The event, read for its location, modifier flags or key code.
    public func handleCGEvent(type: CGEventType, event: CGEvent) {
        switch type {
        case .leftMouseDown:
            handleMouseDown(at: event.location)

        case .leftMouseDragged:
            handleMouseDragged(at: event.location, flags: event.flags)

        case .leftMouseUp:
            handleMouseUp(at: event.location, flags: event.flags)

        case .rightMouseDown:
            handleRightMouseDown()

        case .flagsChanged:
            handleFlagsChanged(flags: event.flags)

        case .keyDown:
            if event.getIntegerValueField(.keyboardEventKeycode) == Constants.escapeKeyCode {
                handleEscapeKey()
            }

        default:
            break
        }
    }

    // MARK: - Handlers

    /// Judges a left-button press as the possible start of a drag.
    ///
    /// A press in a window's title bar may become a drag straight away. A
    /// press anywhere else only makes the window a candidate, promoted once
    /// the window itself is seen to move, because apps that draw their own
    /// title bars are dragged from places that are not the top strip.
    ///
    /// - Parameter location: Where the press landed, in CoreGraphics screen coordinates.
    public func handleMouseDown(at location: CGPoint) {
        // A press while a drag is still open means its release never arrived.
        abandonDragAfterLostEvents()
        onPress?()
        resetDrag()
        dragStartPosition = location

        guard let clicked = windowProvider.listWindows().first(where: { $0.bounds.contains(location) }) else {
            return
        }

        let isFullScreen = isFullScreenSpace(clicked)

        guard !isDeclined(clicked, isFullScreen: isFullScreen) else {
            return
        }

        if isInTitleBar(location, of: clicked) {
            beginPotentialDrag(of: clicked)
        } else {
            trackCandidate(clicked, isFullScreenKnown: isFullScreen != nil)
        }
    }

    /// Follows the cursor while the left button is down: promotes a candidate
    /// whose window has moved, starts the drag once the cursor has travelled
    /// far enough, and reports each move after that.
    ///
    /// - Parameters:
    ///   - location: The cursor, in CoreGraphics screen coordinates.
    ///   - flags: The modifier keys held with the event.
    public func handleMouseDragged(at location: CGPoint, flags: CGEventFlags) {
        promoteCandidateIfMoved()

        guard isPotentialDrag, let window = draggedWindow else {
            return
        }

        guard beginDragIfPastThreshold(at: location, window: window) else {
            return
        }

        guard !isCancelled else {
            return
        }

        reportMove(to: location, of: window, flags: flags)
    }

    /// Ends the drag on the button's release, reporting where the window was
    /// dropped unless the drag never started or was cancelled.
    ///
    /// - Parameters:
    ///   - location: Where the button was released, in CoreGraphics screen coordinates.
    ///   - flags: The modifier keys held at the release.
    public func handleMouseUp(at location: CGPoint, flags: CGEventFlags) {
        defer {
            resetDrag()
        }

        guard isDragging, !isCancelled, let window = draggedWindow else {
            return
        }

        let settings = settingsProvider()
        let shouldSnap = isZoneActive(flags: flags, settings: settings)
        let isSpanHeld = isHeld(settings.spanModifier, in: flags)
        onDragEnded?(window, location, shouldSnap, isSpanHeld)
    }

    /// Toggles the zones on or off for the rest of the drag, when the user
    /// has that setting on, and reports the change at once so the overlay
    /// follows without waiting for the cursor to move.
    public func handleRightMouseDown() {
        guard isDragging, !isCancelled, settingsProvider().enableSecondaryClickToggle else {
            return
        }

        isSecondaryClickToggled.toggle()

        if let window = draggedWindow {
            reportMove(to: cursorProvider.currentMouseLocation(), of: window, flags: modifierFlagsProvider())
        }
    }

    /// Reports a change of modifier keys during a drag as a move, so pressing
    /// or letting go of the activation key shows or hides the zones without
    /// the cursor having to move.
    ///
    /// - Parameter flags: The modifier keys now held.
    public func handleFlagsChanged(flags: CGEventFlags) {
        guard isDragging, !isCancelled, let window = draggedWindow else {
            return
        }

        reportMove(to: cursorProvider.currentMouseLocation(), of: window, flags: flags)
    }

    /// End a drag whose release was never seen.
    ///
    /// The overlay is shown when a drag starts and hidden only when the drag
    /// ends or is cancelled. A release lost while the tap was switched off left
    /// it on screen for good: the next press quietly reset the drag, after which
    /// Escape no longer applied either, and nothing could take it down.
    public func abandonDragAfterLostEvents() {
        guard isDragging, !isCancelled else {
            return
        }

        isCancelled = true
        ZonesLog.info(Constants.logPrefix, "Drag ended without its release; dismissing the overlay")
        onDragCancelled?()
    }

    /// Cancels the drag in flight. The window carries on moving under the
    /// cursor, but nothing more is reported and the release will not snap it.
    public func handleEscapeKey() {
        guard isDragging, !isCancelled else {
            return
        }

        isCancelled = true
        onDragCancelled?()
    }

    // MARK: - Helpers

    /// A window's top-left corner as the window server has it now.
    ///
    /// - Parameter windowID: The window to look up.
    /// - Returns: The origin in CoreGraphics screen coordinates, or nil when
    ///   the window server no longer lists the window.
    private static func windowServerOrigin(of windowID: CGWindowID) -> CGPoint? {
        guard let list = CGWindowListCopyWindowInfo([.optionIncludingWindow], windowID) as? [[String: Any]],
              let bounds = list.first?[kCGWindowBounds as String] as? [String: CGFloat],
              let originX = bounds[Constants.boundsXKey],
              let originY = bounds[Constants.boundsYKey] else {
            return nil
        }

        return CGPoint(x: originX, y: originY)
    }

    /// Asks the window's application, over Accessibility, whether the window
    /// is in a full-screen Space.
    ///
    /// - Parameter window: The window to ask about.
    /// - Returns: The answer, or nil when the window's Accessibility element
    ///   could not be found.
    private static func accessibilityFullScreenState(of window: WindowInfo) -> Bool? {
        guard let axElement = WindowMatcher().findAXElement(for: window) else {
            return nil
        }

        return AccessibilityElement(axElement).isFullScreen
    }

    /// Whether a pressed window is one Zones leaves alone: a window in a
    /// full-screen Space, which cannot be moved, or one of an app the user
    /// has excluded.
    ///
    /// - Parameters:
    ///   - window: The window under the press.
    ///   - isFullScreen: The full-screen answer for it, nil when unknown.
    /// - Returns: `true` when no drag should be followed for this window.
    private func isDeclined(_ window: WindowInfo, isFullScreen: Bool?) -> Bool {
        if isFullScreen == true {
            ZonesLog.info(
                Constants.logPrefix,
                "Declined drag for window in full-screen Space: \(window.logName)"
            )

            return true
        }

        guard let bundleID = window.bundleIdentifier else {
            return false
        }

        return settingsProvider().excludedBundleIdentifiers.contains(bundleID)
    }

    /// Whether a press landed in the strip along a window's top that counts
    /// as its title bar.
    ///
    /// - Parameters:
    ///   - location: Where the press landed.
    ///   - window: The window under it.
    /// - Returns: `true` when the press is within `titleBarHeight` of the window's top.
    private func isInTitleBar(_ location: CGPoint, of window: WindowInfo) -> Bool {
        let distanceFromTop = location.y - window.bounds.origin.y

        return distanceFromTop >= 0 && distanceFromTop <= titleBarHeight
    }

    /// Remembers a window pressed outside its title bar, and where it was, so
    /// a later drag event can tell whether the window itself has moved.
    ///
    /// - Parameters:
    ///   - window: The pressed window.
    ///   - isFullScreenKnown: Whether the press already got a definite full-screen answer.
    private func trackCandidate(_ window: WindowInfo, isFullScreenKnown: Bool) {
        candidateWindow = window
        isCandidateFullScreenChecked = isFullScreenKnown
        candidateOrigin = windowOrigin(window.windowID) ?? window.bounds.origin
    }

    /// Turns the candidate into the dragged window once it has moved, unless
    /// the full-screen answer that was missing at the press now says the
    /// window is in a full-screen Space.
    private func promoteCandidateIfMoved() {
        guard !isPotentialDrag, let candidate = candidateWindow, candidateHasMoved() else {
            return
        }

        if !isCandidateFullScreenChecked, isFullScreenSpace(candidate) == true {
            candidateWindow = nil

            return
        }

        beginPotentialDrag(of: candidate)
    }

    /// Starts the drag the first time the cursor is far enough from where the
    /// button went down, so a click with a slight wobble is not taken for one.
    ///
    /// - Parameters:
    ///   - location: The cursor now.
    ///   - window: The window being dragged.
    /// - Returns: `true` when a drag is under way, whether it began now or earlier.
    private func beginDragIfPastThreshold(at location: CGPoint, window: WindowInfo) -> Bool {
        guard !isDragging else {
            return true
        }

        let horizontalTravel = abs(location.x - dragStartPosition.x)
        let verticalTravel = abs(location.y - dragStartPosition.y)

        guard horizontalTravel >= dragThreshold || verticalTravel >= dragThreshold else {
            return false
        }

        isDragging = true
        onDragStarted?(window, location)

        return true
    }

    /// Tells the listener where the drag is and whether zones and spanning
    /// are in force, judged against the settings as they are now.
    ///
    /// - Parameters:
    ///   - location: The cursor, in CoreGraphics screen coordinates.
    ///   - window: The window being dragged.
    ///   - flags: The modifier keys held.
    private func reportMove(to location: CGPoint, of window: WindowInfo, flags: CGEventFlags) {
        let settings = settingsProvider()
        let isActivated = isZoneActive(flags: flags, settings: settings)
        let isSpanHeld = isHeld(settings.spanModifier, in: flags)
        onDragMoved?(location, window, isActivated, isSpanHeld)
    }

    /// Marks a window as the one a drag would move, pending enough cursor
    /// travel to call it a drag.
    ///
    /// - Parameter window: The window to follow.
    private func beginPotentialDrag(of window: WindowInfo) {
        isPotentialDrag = true
        draggedWindow = window
        candidateWindow = nil
    }

    /// Whether the candidate window is no longer where it was at the press,
    /// which is how a drag from outside the title bar is recognised.
    ///
    /// - Returns: `true` when the window has moved more than `windowMoveThreshold` on either axis.
    private func candidateHasMoved() -> Bool {
        guard let candidate = candidateWindow, let currentOrigin = windowOrigin(candidate.windowID) else {
            return false
        }

        return abs(currentOrigin.x - candidateOrigin.x) > windowMoveThreshold
            || abs(currentOrigin.y - candidateOrigin.y) > windowMoveThreshold
    }

    /// Whether zones are in force for the drag: toggled on by a secondary
    /// click, always on by policy, or on while the activation key is held.
    ///
    /// The full-screen check is made once, when the press becomes a drag
    /// (`handleMouseDown` and the candidate path in `handleMouseDragged`); a
    /// window cannot change Space mid-drag. It used to be repeated here, on
    /// every mouse event: a full Accessibility round trip into the dragged
    /// application — list its windows, read AXFullScreen — at the mouse's
    /// event rate. Apps that move their own windows (Chromium, Electron) answer
    /// those on the same thread that moves the window, so the window stuttered
    /// and anything following it, such as a Tack tab strip, bounced.
    ///
    /// - Parameters:
    ///   - flags: The modifier keys held.
    ///   - settings: The user's settings.
    /// - Returns: `true` when the overlay should show and a release should snap.
    private func isZoneActive(flags: CGEventFlags, settings: AppSettings) -> Bool {
        if isSecondaryClickToggled {
            return true
        }

        switch settings.activationPolicy {
        case .alwaysWhileDragging:
            return true

        case .holdModifier:
            return isHeld(settings.activationModifier, in: flags)
        }
    }

    /// Whether one of the user's chosen modifier keys is among those held.
    ///
    /// - Parameters:
    ///   - modifier: The modifier from the settings.
    ///   - flags: The modifier keys held.
    /// - Returns: `true` when the key is down.
    private func isHeld(_ modifier: ActivationModifier, in flags: CGEventFlags) -> Bool {
        switch modifier {
        case .shift:
            return flags.contains(.maskShift)

        case .control:
            return flags.contains(.maskControl)

        case .option:
            return flags.contains(.maskAlternate)

        case .command:
            return flags.contains(.maskCommand)
        }
    }

    /// Forgets the press, candidate and drag in hand, ready for the next press.
    private func resetDrag() {
        isDragging = false
        isPotentialDrag = false
        draggedWindow = nil
        candidateWindow = nil
        isCandidateFullScreenChecked = false
        isCancelled = false
        isSecondaryClickToggled = false
    }
}
