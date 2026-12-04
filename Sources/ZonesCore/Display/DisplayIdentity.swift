import AppKit
import CoreGraphics
import Foundation

/// A durable name for a display.
///
/// **`CGDirectDisplayID` must never be used as a persistence key.** macOS
/// recycles those numbers across reconnects, sleep and reboots, so a layout
/// keyed to one comes back attached to whatever display inherited the number —
/// typically the laptop's, wearing the external monitor's layout.
///
/// `CGDisplayCreateUUIDFromDisplayID` is stable for the physical display, so it
/// is the key. Some virtual displays and a few KVMs return nothing, and for
/// those the geometry acts as a fallback name: weaker, because two identical
/// monitors in the same position are indistinguishable, but enough to keep an
/// assignment for the session rather than losing it outright.
public struct DisplayIdentity: Codable, Equatable, Hashable, Sendable {

    /// How this identity was derived. Worth keeping, because a fallback
    /// identity is not as trustworthy as a UUID one and callers may care.
    public enum Source: String, Codable, Sendable {
        case uuid
        case geometry
    }

    /// The device-description key under which a screen carries its display number.
    private static let screenNumberKey = NSDeviceDescriptionKey("NSScreenNumber")

    /// What a geometry key starts with, so it can never be mistaken for a UUID.
    private static let geometryKeyPrefix = "geometry:"

    public let key: String
    public let source: Source

    /// Names a display.
    ///
    /// - Parameters:
    ///   - key: the display's UUID string, or a geometry key.
    ///   - source: which of the two the key is.
    public init(key: String, source: Source) {
        self.key = key
        self.source = source
    }

    /// Identity for a display ID, preferring its UUID.
    ///
    /// - Parameters:
    ///   - displayID: the display's current, recyclable number.
    ///   - frame: the display's frame, used only when it has no UUID.
    /// - Returns: a UUID identity, or a geometry one as the fallback.
    public static func forDisplay(_ displayID: CGDirectDisplayID,
                                  frame: CGRect) -> DisplayIdentity {
        guard let uuid = CGDisplayCreateUUIDFromDisplayID(displayID) else {
            return DisplayIdentity(key: geometryKey(for: frame), source: .geometry)
        }

        // A "Create" function hands over ownership, so the retained value is
        // taken and ARC releases it.
        let uuidString = CFUUIDCreateString(nil, uuid.takeRetainedValue()) as String

        return DisplayIdentity(key: uuidString, source: .uuid)
    }

    /// Identity for an `NSScreen`.
    ///
    /// - Parameter screen: the screen to name.
    /// - Returns: its UUID identity, or a geometry one when the screen gives
    ///   no display number or the display no UUID.
    public static func forScreen(_ screen: NSScreen) -> DisplayIdentity {
        guard let number = screen.deviceDescription[screenNumberKey] as? NSNumber else {
            return DisplayIdentity(key: geometryKey(for: screen.frame), source: .geometry)
        }

        return forDisplay(CGDirectDisplayID(number.uint32Value), frame: screen.frame)
    }

    /// Position and size as a stable string. Rounded, because a fractional
    /// difference in reported geometry would otherwise produce a new identity
    /// for the same physical display.
    ///
    /// - Parameter frame: the display's frame.
    /// - Returns: a key of the form "geometry:x,y,widthxheight".
    static func geometryKey(for frame: CGRect) -> String {
        let x = Int(frame.origin.x.rounded())
        let y = Int(frame.origin.y.rounded())
        let width = Int(frame.width.rounded())
        let height = Int(frame.height.rounded())

        return "\(geometryKeyPrefix)\(x),\(y),\(width)x\(height)"
    }
}
