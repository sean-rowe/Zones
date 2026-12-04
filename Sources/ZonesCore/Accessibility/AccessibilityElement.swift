import ApplicationServices
import AppKit

/// The Accessibility calls `AccessibilityElement` makes, behind a protocol so
/// tests can answer for an application that is not there.
public protocol AXProvider {
    /// Reads one attribute of an element.
    ///
    /// - Parameters:
    ///   - element: the element asked.
    ///   - attribute: the attribute's name.
    ///   - value: receives the attribute's value on success.
    /// - Returns: the Accessibility status of the request.
    func copyAttributeValue(_ element: AXUIElement, _ attribute: String, _ value: UnsafeMutablePointer<CFTypeRef?>) -> AXError

    /// Writes one attribute of an element.
    ///
    /// - Parameters:
    ///   - element: the element changed.
    ///   - attribute: the attribute's name.
    ///   - value: the value to store.
    /// - Returns: the Accessibility status of the request.
    func setAttributeValue(_ element: AXUIElement, _ attribute: String, _ value: CFTypeRef) -> AXError

    /// Lists the actions an element can perform.
    ///
    /// - Parameters:
    ///   - element: the element asked.
    ///   - names: receives the action names on success.
    /// - Returns: the Accessibility status of the request.
    func copyActionNames(_ element: AXUIElement, _ names: UnsafeMutablePointer<CFArray?>) -> AXError

    /// Has an element perform one of its actions.
    ///
    /// - Parameters:
    ///   - element: the element asked.
    ///   - action: the action's name.
    /// - Returns: the Accessibility status of the request.
    func performAction(_ element: AXUIElement, _ action: String) -> AXError
}

/// The provider that talks to the real Accessibility API.
public struct DefaultAXProvider: AXProvider {
    /// Creates the provider; it holds no state.
    public init() {}

    /// Reads one attribute through `AXUIElementCopyAttributeValue`.
    ///
    /// - Parameters:
    ///   - element: the element asked.
    ///   - attribute: the attribute's name.
    ///   - value: receives the attribute's value on success.
    /// - Returns: the Accessibility status of the request.
    public func copyAttributeValue(_ element: AXUIElement, _ attribute: String, _ value: UnsafeMutablePointer<CFTypeRef?>) -> AXError {
        AXUIElementCopyAttributeValue(element, attribute as CFString, value)
    }

    /// Writes one attribute through `AXUIElementSetAttributeValue`.
    ///
    /// - Parameters:
    ///   - element: the element changed.
    ///   - attribute: the attribute's name.
    ///   - value: the value to store.
    /// - Returns: the Accessibility status of the request.
    public func setAttributeValue(_ element: AXUIElement, _ attribute: String, _ value: CFTypeRef) -> AXError {
        AXUIElementSetAttributeValue(element, attribute as CFString, value)
    }

    /// Lists an element's actions through `AXUIElementCopyActionNames`.
    ///
    /// - Parameters:
    ///   - element: the element asked.
    ///   - names: receives the action names on success.
    /// - Returns: the Accessibility status of the request.
    public func copyActionNames(_ element: AXUIElement, _ names: UnsafeMutablePointer<CFArray?>) -> AXError {
        AXUIElementCopyActionNames(element, names)
    }

    /// Performs an action through `AXUIElementPerformAction`.
    ///
    /// - Parameters:
    ///   - element: the element asked.
    ///   - action: the action's name.
    /// - Returns: the Accessibility status of the request.
    public func performAction(_ element: AXUIElement, _ action: String) -> AXError {
        AXUIElementPerformAction(element, action as CFString)
    }
}

/// Swift wrapper around AXUIElement for convenient window manipulation.
///
/// Reads answer nil and writes answer false when the application refuses or
/// does not reply. Nothing is logged here: an unsupported attribute is the
/// ordinary case for many windows, and the callers that care (the snapper)
/// read the frame back and judge the result themselves.
public struct AccessibilityElement {
    /// Attributes that `ApplicationServices` gives no constant for.
    private enum Attribute {
        static let fullScreen = "AXFullScreen"
    }

    public let element: AXUIElement
    internal var provider: AXProvider = DefaultAXProvider()

    /// The longest any request through this element may block, in seconds.
    public static let messagingTimeout: Float = 1.0

    /// Wraps an element and caps how long a request to it may block, so that
    /// a hung application cannot hang Zones with it.
    ///
    /// - Parameter element: the Accessibility element to wrap.
    public init(_ element: AXUIElement) {
        self.element = element
        AXUIElementSetMessagingTimeout(element, Self.messagingTimeout)
    }

    /// Create an application-level element from a PID
    ///
    /// - Parameter pid: the application's process ID.
    public init(pid: pid_t) {
        self.init(AXUIElementCreateApplication(pid))
    }

    // MARK: - Generic Attribute Access

    /// Reads an attribute and bridges it to a Swift type.
    ///
    /// Not for Core Foundation types such as `AXValue`: a cast to one of
    /// those cannot be checked and succeeds whatever the value really is.
    ///
    /// - Parameter attribute: the attribute's name.
    /// - Returns: the value, or nil when the request failed or the value is
    ///   of another type.
    public func getAttribute<T>(_ attribute: String) -> T? {
        rawAttribute(attribute) as? T
    }

    /// Writes an attribute.
    ///
    /// - Parameters:
    ///   - attribute: the attribute's name.
    ///   - value: the value to store.
    /// - Returns: true when the application accepted the value.
    @discardableResult
    public func setAttribute(_ attribute: String, value: CFTypeRef) -> Bool {
        provider.setAttributeValue(element, attribute, value) == .success
    }

    /// Has the element perform one of its actions.
    ///
    /// - Parameter action: the action's name.
    /// - Returns: true when the application performed it.
    @discardableResult
    public func performAction(_ action: String) -> Bool {
        provider.performAction(element, action) == .success
    }

    // MARK: - Convenience Properties

    /// The element's top-left corner, in CG screen coordinates.
    public var position: CGPoint? {
        get {
            guard let value = axValueAttribute(kAXPositionAttribute) else { return nil }

            var point = CGPoint.zero

            guard AXValueGetValue(value, .cgPoint, &point) else { return nil }

            return point
        }
        nonmutating set {
            guard var point = newValue, let value = AXValueCreate(.cgPoint, &point) else { return }

            setAttribute(kAXPositionAttribute, value: value)
        }
    }

    /// The element's size, in points.
    public var size: CGSize? {
        get {
            sizeAttribute(kAXSizeAttribute)
        }
        nonmutating set {
            guard var size = newValue, let value = AXValueCreate(.cgSize, &size) else { return }

            setAttribute(kAXSizeAttribute, value: value)
        }
    }

    /// The element's frame in CG screen coordinates, when it reports both a
    /// position and a size.
    public var frame: CGRect? {
        guard let position, let size else { return nil }

        return CGRect(origin: position, size: size)
    }

    /// Whether the window is in native full screen. A window that does not
    /// say is taken not to be.
    public var isFullScreen: Bool {
        getAttribute(Attribute.fullScreen) ?? false
    }

    /// The window's title.
    public var title: String? {
        getAttribute(kAXTitleAttribute)
    }

    /// The windows of an application element.
    public var windows: [AccessibilityElement]? {
        guard let windowRefs = rawAttribute(kAXWindowsAttribute) as? [CFTypeRef] else { return nil }

        return windowRefs
            .filter { CFGetTypeID($0) == AXUIElementGetTypeID() }
            .map { AccessibilityElement(unsafeDowncast($0, to: AXUIElement.self)) }
    }

    /// Brings the window to the front of its application's windows.
    ///
    /// - Returns: true when the application performed the action.
    @discardableResult
    public func raise() -> Bool {
        performAction(kAXRaiseAction)
    }

    /// Set frame using the size-position-size dance (handles macOS display constraints)
    ///
    /// - Parameter frame: the frame to take, in CG screen coordinates.
    public func setFrame(_ frame: CGRect) {
        size = frame.size
        position = frame.origin
        size = frame.size
        position = frame.origin
    }

    // MARK: - Checked Reads

    /// Reads an attribute without interpreting it.
    ///
    /// - Parameter attribute: the attribute's name.
    /// - Returns: the value, or nil when the request did not succeed.
    private func rawAttribute(_ attribute: String) -> CFTypeRef? {
        var value: CFTypeRef?

        guard provider.copyAttributeValue(element, attribute, &value) == .success else { return nil }

        return value
    }

    /// Reads an attribute that should hold an `AXValue`.
    ///
    /// The type ID is checked because a Swift cast to a Core Foundation type
    /// always succeeds, and `AXValueGetValue` on something that is not an
    /// `AXValue` — a number, say — reads memory that is not there.
    ///
    /// - Parameter attribute: the attribute's name.
    /// - Returns: the value, or nil when the request failed or the attribute
    ///   holds something else.
    private func axValueAttribute(_ attribute: String) -> AXValue? {
        guard let value = rawAttribute(attribute), CFGetTypeID(value) == AXValueGetTypeID() else { return nil }

        return unsafeDowncast(value, to: AXValue.self)
    }

    /// Reads an attribute that should hold a size.
    ///
    /// - Parameter attribute: the attribute's name.
    /// - Returns: the size, or nil when the attribute is missing or is not a size.
    private func sizeAttribute(_ attribute: String) -> CGSize? {
        guard let value = axValueAttribute(attribute) else { return nil }

        var size = CGSize.zero

        guard AXValueGetValue(value, .cgSize, &size) else { return nil }

        return size
    }
}
