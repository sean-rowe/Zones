import AppKit
import ApplicationServices
import CoreGraphics
import Foundation

/// The C callback the keyboard event tap calls for every key-down.
///
/// A free function because a `CGEventTapCallBack` is a C function pointer and
/// cannot capture anything; the manager comes back out of `refcon`.
///
/// - Parameters:
///   - proxy: the tap's proxy, unused.
///   - type: the event type, or one of the two "tap disabled" notices.
///   - event: the key event itself.
///   - refcon: the unretained `HotKeyManager` handed over in `start()`.
/// - Returns: the event to pass on, or nil to swallow it.
private func hotKeyTapCallback(proxy: CGEventTapProxy,
                               type: CGEventType,
                               event: CGEvent,
                               refcon: UnsafeMutableRawPointer?) -> Unmanaged<CGEvent>? {
    guard let refcon else { return Unmanaged.passUnretained(event) }

    // Unretained on both sides: the manager owns the tap and invalidates it in
    // `stop()`, which `deinit` calls, so the tap never outlives the pointer.
    let manager = Unmanaged<HotKeyManager>.fromOpaque(refcon).takeUnretainedValue()

    guard manager.shouldSwallow(type: type, event: event) else { return Unmanaged.passUnretained(event) }

    return nil
}

/// Manages global keyboard shortcuts for snapping the focused window:
/// - Move focused window to zone N (⌃⌥⌘1–9, fixed)
/// - Cycle to next / previous zone (⌃⌥⌘→ / ⌃⌥⌘← by default)
/// - Move to matching zone on next display (⌃⌥⌘↑ / ⌃⌥⌘↓ by default)
/// - Open the zone editor (⌃⌥⌘` by default)
///
/// All but the zone numbers are the user's to change, in Settings, and are
/// read from `shortcutsProvider` on every key press.
///
/// A class because the event tap holds it through `Unmanaged` and `deinit`
/// has to tear the tap down.
public final class HotKeyManager {
    /// The window a shortcut acts on, with the display and layout it sits in.
    private struct SnapTarget {
        let window: AXUIElement
        let display: ScreenGeometry
        let layout: ZoneLayout
    }

    /// The zone each number key selects, by virtual key code. The codes are
    /// not in numeric order: 18–21 are 1–4, 23 is 5, 22 is 6, 26 is 7, 28 is 8
    /// and 25 is 9.
    private static let zoneIndexByNumberKeyCode: [UInt16: Int] = [
        18: 0, 19: 1, 20: 2, 21: 3, 23: 4, 22: 5, 26: 6, 28: 7, 25: 8
    ]

    /// The modifiers the zone number shortcuts carry.
    private static let shortcutModifiers: NSEvent.ModifierFlags = [.control, .option, .command]

    /// The modifiers compared against `shortcutModifiers`. Shift is included
    /// so that ⌃⌥⌘⇧1 is not mistaken for ⌃⌥⌘1.
    private static let comparedModifiers: NSEvent.ModifierFlags = [.control, .option, .command, .shift]

    /// Step of a shortcut that moves forward (next zone, next display).
    private static let forward = 1

    /// Step of a shortcut that moves backward (previous zone, previous display).
    private static let backward = -1

    private static let logCategory = "HotKey"

    public var snapper: WindowSnapper = WindowSnapper()

    // Test seams
    public var focusedWindowProvider: () -> AXUIElement? = HotKeyManager.systemFocusedWindow
    /// Seam: the attached displays, primary first.
    public var displaysProvider: () -> [ScreenGeometry] = ScreenGeometry.attached
    public var windowFrameProvider: (AXUIElement) -> CGRect? = { AccessibilityElement($0).frame }
    public var isFullScreenProvider: (AXUIElement) -> Bool = { AccessibilityElement($0).isFullScreen }
    public var layoutProvider: ((DisplayIdentity) -> ZoneLayout?)?

    /// Seam: zone memory updated after each successful keyboard snap.
    public var assignmentStore: ZoneAssignmentStore?

    /// Seam: resolves a snapped window element to its title-resolved listing so
    /// zone memory can record the assignment.
    public var windowInfoProvider: ((AXUIElement) -> WindowInfo?)?

    /// Restores the workspace a key press is the shortcut of, returning
    /// whether there was one. Asked after the action shortcuts and before
    /// the zone number keys.
    public var workspaceShortcutHandler: ((NSEvent) -> Bool)?

    /// Seam: the user's shortcuts, read on every key press so a change in
    /// Settings takes effect at once.
    public var shortcutsProvider: () -> ZoneShortcuts = { Settings.shared.current.shortcuts }

    /// Seam: the padding and gap zones are resolved with. Injected so the
    /// snapping arithmetic does not reach for the settings store itself.
    public var spacingProvider: () -> ZoneSpacing = { ZoneSpacing(settings: Settings.shared.current) }

    /// Opens the zone editor (⌃⌥⌘`).
    ///
    /// PineOS opens its editor on Super+` and Windows on Win+Shift+`. On a Mac
    /// both of those belong to the system — ⌘` and ⌘⇧` cycle an app's windows,
    /// and ⌥` is the grave-accent dead key — so the grave key joins the rest of
    /// Zones' ⌃⌥⌘ family instead. Nil leaves the key to the frontmost app.
    public var onOpenEditor: (() -> Void)?

    private var eventTap: CFMachPort?
    private var runLoopSource: CFRunLoopSource?
    private var suspensionObserver: NSObjectProtocol?

    /// True while the shortcut recorder is capturing keys, so that the very
    /// combination being recorded is not acted on and swallowed.
    public var isSuspended: Bool = false

    /// Creates a manager that listens for nothing until `start()` is called.
    public init() {}

    /// Tears the tap down, because the tap holds this object unretained and
    /// must not call back into freed memory.
    deinit {
        stop()
    }

    /// Installs the keyboard event tap and begins acting on shortcuts.
    ///
    /// Safe to call again: any earlier tap is removed first. Without
    /// Accessibility trust the tap cannot be created and shortcuts stay off.
    public func start() {
        stop()

        suspensionObserver = NotificationCenter.default.addObserver(
            forName: .hotKeyInterceptionChanged,
            object: nil,
            queue: .main
        ) { [weak self] note in
            self?.updateSuspension(from: note)
        }

        guard let tap = CGEvent.tapCreate(
            tap: .cgSessionEventTap,
            place: .headInsertEventTap,
            options: .defaultTap,
            eventsOfInterest: 1 << CGEventType.keyDown.rawValue,
            callback: hotKeyTapCallback,
            userInfo: Unmanaged.passUnretained(self).toOpaque()
        ) else {
            ZonesLog.error(Self.logCategory, "Could not create hotkey event tap — shortcuts inactive")

            return
        }

        eventTap = tap
        let source = CFMachPortCreateRunLoopSource(kCFAllocatorDefault, tap, 0)
        runLoopSource = source
        CFRunLoopAddSource(CFRunLoopGetMain(), source, .commonModes)
        CGEvent.tapEnable(tap: tap, enable: true)
    }

    /// Removes the event tap and stops listening for the recorder's notices.
    public func stop() {
        if let observer = suspensionObserver {
            NotificationCenter.default.removeObserver(observer)
            suspensionObserver = nil
        }

        if let source = runLoopSource {
            CFRunLoopRemoveSource(CFRunLoopGetMain(), source, .commonModes)
            runLoopSource = nil
        }

        if let tap = eventTap {
            CGEvent.tapEnable(tap: tap, enable: false)
            CFMachPortInvalidate(tap)
            eventTap = nil
        }
    }

    /// Acts on a key event if it is one of Zones' shortcuts.
    ///
    /// - Parameter event: a key-down event.
    /// - Returns: true when the event was a shortcut and something was done
    ///   with it, so the caller should swallow it; false leaves the key to
    ///   the frontmost app.
    @discardableResult
    public func handleKeyEvent(_ event: NSEvent) -> Bool {
        // The user's own shortcuts first: one they recorded over a zone
        // number key should do what they recorded.
        if let action = shortcutsProvider().action(for: event) {
            return perform(action)
        }

        if let restoreWorkspace = workspaceShortcutHandler, restoreWorkspace(event) {
            return true
        }

        let modifiers = event.modifierFlags.intersection(Self.comparedModifiers)

        guard modifiers == Self.shortcutModifiers,
              let zoneIndex = Self.zoneIndexByNumberKeyCode[event.keyCode] else {
            return false
        }

        return snapFocusedWindow(toZoneIndex: zoneIndex)
    }

    /// Does what a changeable shortcut stands for.
    ///
    /// - Parameter action: The action whose shortcut was pressed.
    /// - Returns: true when something was done, so the key is swallowed.
    private func perform(_ action: ZoneShortcutAction) -> Bool {
        switch action {
        case .openEditor:
            return openEditor()

        case .nextZone:
            return cycleFocusedWindow(direction: Self.forward)

        case .previousZone:
            return cycleFocusedWindow(direction: Self.backward)

        case .nextDisplay:
            return moveFocusedWindowToDisplay(direction: Self.forward)

        case .previousDisplay:
            return moveFocusedWindowToDisplay(direction: Self.backward)
        }
    }

    // MARK: - Snapping Logic

    /// Snaps the focused window into one zone of its display's layout.
    ///
    /// - Parameter index: zero-based index of the zone.
    /// - Returns: false when there is no window to move or no such zone.
    public func snapFocusedWindow(toZoneIndex index: Int) -> Bool {
        guard let target = currentSnapTarget(on: displaysProvider()) else { return false }

        guard let zoneFrame = zoneFrame(at: index, on: target.display, layout: target.layout) else { return false }

        snapper.snap(element: target.window, to: zoneFrame)
        rememberZone(of: target.window, on: target.display, layout: target.layout,
                     zoneIndex: index, snappedRect: zoneFrame)

        return true
    }

    /// Moves the focused window to the next or previous zone, wrapping round.
    ///
    /// - Parameter direction: 1 for the next zone, -1 for the previous one.
    /// - Returns: false when there is no window to move or no zone to move to.
    public func cycleFocusedWindow(direction: Int) -> Bool {
        guard let target = currentSnapTarget(on: displaysProvider()) else { return false }

        let count = target.layout.zones.count

        guard count > 0 else { return false }

        let nextIndex: Int

        if let current = currentZoneIndex(for: target.window, on: target.display, layout: target.layout) {
            nextIndex = (current + direction + count) % count
        } else if direction > 0 {
            nextIndex = 0
        } else {
            nextIndex = count - 1
        }

        guard let zoneFrame = zoneFrame(at: nextIndex, on: target.display, layout: target.layout) else { return false }

        snapper.snap(element: target.window, to: zoneFrame)
        rememberZone(of: target.window, on: target.display, layout: target.layout,
                     zoneIndex: nextIndex, snappedRect: zoneFrame)

        return true
    }

    /// Moves the focused window to the zone with the same index on the next
    /// or previous display.
    ///
    /// - Parameter direction: 1 for the next display, -1 for the previous one.
    /// - Returns: false when there is one display only, or the other display
    ///   has no layout to snap into.
    public func moveFocusedWindowToDisplay(direction: Int) -> Bool {
        // One snapshot of the displays serves the whole move: the Dock or the
        // menu bar can change a display's visible frame between two reads.
        let displays = displaysProvider()

        guard let target = currentSnapTarget(on: displays) else { return false }

        guard displays.count > 1, let currentDisplayIndex = displays.firstIndex(of: target.display) else {
            return false
        }

        let targetDisplay = displays[(currentDisplayIndex + direction + displays.count) % displays.count]

        guard let targetLayout = layoutProvider?(targetDisplay.identity),
              !targetLayout.zones.isEmpty else { return false }

        // A window in no zone goes to the first one.
        let currentIndex = currentZoneIndex(for: target.window, on: target.display, layout: target.layout) ?? 0

        // Clamps to last zone if target layout is shorter
        let clampedIndex = min(currentIndex, targetLayout.zones.count - 1)

        guard let zoneFrame = zoneFrame(at: clampedIndex, on: targetDisplay, layout: targetLayout) else { return false }

        snapper.snap(element: target.window, to: zoneFrame)
        rememberZone(of: target.window, on: targetDisplay, layout: targetLayout,
                     zoneIndex: clampedIndex, snappedRect: zoneFrame)

        return true
    }

    // MARK: - Event Tap

    /// Decides what the event tap does with one event.
    ///
    /// The system switches a tap off when its callback is slow or the user
    /// input it sees looks suspicious, and tells the tap so through the same
    /// callback. Left alone, every shortcut would be dead until relaunch, so
    /// the tap is switched straight back on.
    ///
    /// - Parameters:
    ///   - type: the event type, or one of the two "tap disabled" notices.
    ///   - event: the key event.
    /// - Returns: true only when the event was a Zones shortcut that was
    ///   acted on; everything else must reach the frontmost app.
    fileprivate func shouldSwallow(type: CGEventType, event: CGEvent) -> Bool {
        if type == .tapDisabledByTimeout || type == .tapDisabledByUserInput {
            reenableTap()

            return false
        }

        guard type == .keyDown, !isSuspended, let keyEvent = NSEvent(cgEvent: event) else { return false }

        return handleKeyEvent(keyEvent)
    }

    /// Switches the tap back on after the system disabled it.
    private func reenableTap() {
        guard let tap = eventTap else { return }

        CGEvent.tapEnable(tap: tap, enable: true)
    }

    /// Takes the suspended flag from the shortcut recorder's notification.
    ///
    /// - Parameter note: a `.hotKeyInterceptionChanged` notification. One
    ///   without the flag resumes shortcuts, so a malformed post cannot leave
    ///   them off for good.
    private func updateSuspension(from note: Notification) {
        isSuspended = note.userInfo?[ShortcutRecorderView.suspendedUserInfoKey] as? Bool ?? false
    }

    // MARK: - Helpers

    /// Runs the editor callback, if there is one.
    ///
    /// - Returns: false when nothing opens the editor, so that the grave key
    ///   is not swallowed for no effect.
    private func openEditor() -> Bool {
        guard let onOpenEditor else { return false }

        onOpenEditor()

        return true
    }

    /// The focused window of the frontmost application, asked of the
    /// Accessibility API.
    ///
    /// - Returns: nil when no app is frontmost, the app has no focused window
    ///   or it does not answer.
    private static func systemFocusedWindow() -> AXUIElement? {
        guard let frontApp = NSWorkspace.shared.frontmostApplication else { return nil }

        let appElement = AXUIElementCreateApplication(frontApp.processIdentifier)
        var windowRef: CFTypeRef?
        let status = AXUIElementCopyAttributeValue(appElement, kAXFocusedWindowAttribute as CFString, &windowRef)

        guard status == .success,
              let window = windowRef,
              CFGetTypeID(window) == AXUIElementGetTypeID() else { return nil }

        // A Core Foundation type cannot be cast conditionally; the type-ID
        // check above is what makes this downcast safe.
        return unsafeDowncast(window, to: AXUIElement.self)
    }

    /// Works out which window a shortcut applies to and where it is.
    ///
    /// - Parameter displays: The attached displays, read once by the caller.
    /// - Returns: nil when there is no focused window, it is full screen (a
    ///   full-screen window lives in its own Space and must not be resized),
    ///   or its display has no layout.
    private func currentSnapTarget(on displays: [ScreenGeometry]) -> SnapTarget? {
        guard let window = focusedWindowProvider(), !isFullScreenProvider(window) else { return nil }

        guard let frame = windowFrameProvider(window) else { return nil }

        let centerInAppKit = CoordinateConverter.cgToAppKit(CGPoint(x: frame.midX, y: frame.midY))

        // A window whose centre is on no display falls back to the first one.
        guard let display = displays.first(where: { $0.frame.contains(centerInAppKit) }) ?? displays.first else {
            return nil
        }

        guard let layout = layoutProvider?(display.identity) else { return nil }

        return SnapTarget(window: window, display: display, layout: layout)
    }

    /// The zone the window's centre currently lies in.
    ///
    /// - Parameters:
    ///   - window: the window to locate.
    ///   - display: the display whose zones are tested.
    ///   - layout: the layout on that display.
    /// - Returns: the zone's index, or nil when the centre is in no zone.
    private func currentZoneIndex(for window: AXUIElement, on display: ScreenGeometry, layout: ZoneLayout) -> Int? {
        guard let frame = windowFrameProvider(window) else { return nil }

        let center = CGPoint(x: frame.midX, y: frame.midY)
        let zones = zoneFrames(on: display, layout: layout).enumerated().map { (index: $0, rect: $1) }

        return ZoneHitTester.hitTest(point: center, zones: zones)?.primaryIndex
    }

    /// The frame of one zone, in CG screen coordinates.
    ///
    /// - Parameters:
    ///   - index: zero-based index of the zone.
    ///   - display: the display the layout is resolved on.
    ///   - layout: the layout holding the zone.
    /// - Returns: nil when the layout has no zone at that index.
    private func zoneFrame(at index: Int, on display: ScreenGeometry, layout: ZoneLayout) -> CGRect? {
        let frames = zoneFrames(on: display, layout: layout)

        guard frames.indices.contains(index) else { return nil }

        return frames[index]
    }

    /// Looks up a window element's title-resolved listing by its Core Graphics
    /// window ID.
    ///
    /// - Parameters:
    ///   - element: The Accessibility element of the snapped window.
    ///   - windowProvider: Supplies open windows with resolved titles.
    ///   - windowID: Reads the Core Graphics window ID of an element.
    /// - Returns: The matching window listing, or nil when unknown or unlisted.
    static func resolveWindowInfo(
        for element: AXUIElement,
        using windowProvider: WindowProvider,
        windowID: (AXUIElement) -> CGWindowID? = { WindowMatcher().cgWindowID(for: $0) }
    ) -> WindowInfo? {
        guard let id = windowID(element) else {
            return nil
        }

        return windowProvider.listWindowsResolvingTitles().first { $0.windowID == id }
    }

    /// Records which zone a keyboard-snapped window was placed in.
    ///
    /// - Parameters:
    ///   - element: The snapped window's Accessibility element.
    ///   - display: The display the zone belongs to.
    ///   - layout: The layout holding the zone.
    ///   - zoneIndex: Zero-based index of the zone.
    ///   - snappedRect: The zone frame in CG screen coordinates.
    private func rememberZone(of element: AXUIElement,
                              on display: ScreenGeometry,
                              layout: ZoneLayout,
                              zoneIndex: Int,
                              snappedRect: CGRect) {
        guard let assignmentStore, let window = windowInfoProvider?(element) else {
            return
        }

        assignmentStore.assign(
            window: window,
            display: display.identity,
            layoutID: layout.id,
            zoneIndex: zoneIndex,
            zoneIndices: [zoneIndex],
            snappedRect: snappedRect
        )
    }

    /// Every zone of a layout resolved on a display, in CG screen coordinates.
    ///
    /// - Parameters:
    ///   - display: the display whose visible frame the zones divide.
    ///   - layout: the layout to resolve.
    /// - Returns: one frame per zone, in the layout's order.
    private func zoneFrames(on display: ScreenGeometry, layout: ZoneLayout) -> [CGRect] {
        ZoneResolver.resolveAll(layout, in: display.visibleFrame, spacing: spacingProvider())
            .map { CoordinateConverter.appKitToCG($0) }
    }
}
