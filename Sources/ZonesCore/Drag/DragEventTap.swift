import CoreGraphics
import Foundation

/// The listen-only session event tap that feeds `DragMonitor`.
///
/// Kept apart from the monitor so the monitor is only the drag state machine,
/// and the Mach port, its run-loop source and the pointer handed to the C
/// callback have one owner that answers for their lifetime.
///
/// `start()` and `stop()` are to be called on the main thread: the tap is
/// serviced by the main run loop, so its callback runs there too.
final class DragEventTap {
    /// Receives every tapped event, on the main run loop.
    var onEvent: ((CGEventType, CGEvent) -> Void)?

    /// Called after the system switched the tap off and it was switched back
    /// on. Events in between were never delivered.
    var onEventsLost: (() -> Void)?

    /// Whether a tap is installed and delivering events.
    var isRunning: Bool { machPort != nil }

    private let eventTypes: [CGEventType]
    private var machPort: CFMachPort?
    private var runLoopSource: CFRunLoopSource?

    /// The reference to `self` that the installed tap carries as its refcon.
    ///
    /// It is a retained one, so the object the C callback reaches through the
    /// raw pointer cannot be freed while a tap that points at it exists. It is
    /// released in `stop()`, and at once in `start()` when no tap could be made.
    private var installedReference: Unmanaged<DragEventTap>?

    /// Makes a tap that is not yet installed.
    ///
    /// - Parameter eventTypes: The kinds of event the tap asks the system for.
    init(eventTypes: [CGEventType]) {
        self.eventTypes = eventTypes
    }

    /// Installs the tap on the main run loop, replacing any earlier one.
    ///
    /// - Returns: `false` when the system refused the tap, which it does when
    ///   the app has not been granted Accessibility access.
    @discardableResult
    func start() -> Bool {
        stop()

        let reference = Unmanaged.passRetained(self)

        guard let port = CGEvent.tapCreate(
            tap: .cgSessionEventTap,
            place: .headInsertEventTap,
            options: .listenOnly,
            eventsOfInterest: eventMask,
            callback: dragEventTapCallback,
            userInfo: reference.toOpaque()
        ) else {
            reference.release()

            return false
        }

        let source = CFMachPortCreateRunLoopSource(kCFAllocatorDefault, port, 0)
        CFRunLoopAddSource(CFRunLoopGetMain(), source, .commonModes)
        CGEvent.tapEnable(tap: port, enable: true)

        machPort = port
        runLoopSource = source
        installedReference = reference

        return true
    }

    /// Removes the tap and gives up the reference it carried. Safe to call
    /// when no tap is installed.
    func stop() {
        if let source = runLoopSource {
            CFRunLoopRemoveSource(CFRunLoopGetMain(), source, .commonModes)
            runLoopSource = nil
        }

        if let port = machPort {
            CGEvent.tapEnable(tap: port, enable: false)
            CFMachPortInvalidate(port)
            machPort = nil
        }

        // Released last: once the port is invalid nothing can call back
        // through the pointer this reference kept alive.
        installedReference?.release()
        installedReference = nil
    }

    /// Routes one callback from the tap.
    ///
    /// The system switches a tap off when its callback is slow or on certain
    /// user input, and says so with an event of its own. The tap is switched
    /// back on and the owner is told that events were lost.
    ///
    /// - Parameters:
    ///   - type: The kind of event, or one of the two "tap disabled" notices.
    ///   - event: The event itself.
    func receive(type: CGEventType, event: CGEvent) {
        guard type == .tapDisabledByTimeout || type == .tapDisabledByUserInput else {
            onEvent?(type, event)

            return
        }

        if let port = machPort {
            CGEvent.tapEnable(tap: port, enable: true)
        }

        // Whatever happened while the tap was off is gone, the button's
        // release included.
        onEventsLost?()
    }

    /// The bit mask the system wants for the event types this tap listens to.
    private var eventMask: CGEventMask {
        eventTypes.reduce(CGEventMask(0)) { $0 | (CGEventMask(1) << CGEventMask($1.rawValue)) }
    }
}

/// The C entry point of the tap. It cannot capture anything, so the tap is
/// found through the refcon that `DragEventTap.start()` handed over.
///
/// The tap only listens, so the event is always passed on untouched.
///
/// - Parameters:
///   - proxy: The tap's proxy, unused.
///   - type: The kind of event.
///   - event: The event.
///   - refcon: The opaque pointer to the `DragEventTap` that owns the tap.
/// - Returns: The event that came in, unretained, as the tap contract asks.
private func dragEventTapCallback(
    proxy: CGEventTapProxy,
    type: CGEventType,
    event: CGEvent,
    refcon: UnsafeMutableRawPointer?
) -> Unmanaged<CGEvent>? {
    if let refcon {
        let tap = Unmanaged<DragEventTap>.fromOpaque(refcon).takeUnretainedValue()
        tap.receive(type: type, event: event)
    }

    return Unmanaged.passUnretained(event)
}
