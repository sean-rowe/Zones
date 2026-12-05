import AppKit
import Foundation

public extension Notification.Name {
    /// Posted whenever any setting changes. Subsystems re-read `Settings.shared`
    /// rather than receiving a diff — the settings object is small and this keeps
    /// every observer honest about reading current state.
    static let settingsDidChange = Notification.Name("com.pinyridgelabs.Zones.settingsDidChange")
}

/// Modifier keys Zones can watch during a drag.
///
/// Raw values are stable strings, not `NSEvent.ModifierFlags` raw integers,
/// so a stored settings file survives a change in how AppKit numbers them.
public enum ActivationModifier: String, Codable, CaseIterable, Sendable {
    case shift, control, option, command

    /// The AppKit flag this modifier stands for, which is what a drag's
    /// event actually carries and has to be compared against.
    public var flag: NSEvent.ModifierFlags {
        switch self {
        case .shift:   return .shift
        case .control: return .control
        case .option:  return .option
        case .command: return .command
        }
    }
}

/// Policy for when zones should be displayed during a window drag.
public enum ActivationPolicy: String, Codable, CaseIterable, Sendable {
    /// Only activate zones when the activation modifier is held.
    case holdModifier
    /// Always activate zones whenever any eligible window is being dragged.
    case alwaysWhileDragging
}

/// Every user-facing preference, in one value type.
///
/// Decoding is deliberately tolerant: every property has a default and
/// `init(from:)` falls back to it rather than throwing, so a settings file
/// written by a newer version — or a partially corrupt one — still loads.
public struct AppSettings: Codable, Equatable, Sendable {
    /// The values a fresh install starts with, and the range each bounded
    /// value is held to.
    private enum Limits {
        /// Points between adjacent zones on a fresh install.
        static let defaultZoneGap: Double = 8
        /// Points between the zones and the display edge on a fresh install.
        static let defaultOuterPadding: Double = 8
        /// Overlay fill opacity on a fresh install.
        static let defaultOverlayOpacity: Double = 0.35
        /// A gap or padding below this would overlap zones or push them
        /// off the display.
        static let minimumSpacing: Double = 0
        /// A gap or padding above this leaves little or nothing of a zone:
        /// the spacing is taken out of the display, so a value larger than
        /// a display collapses every zone to no area. Nothing in the app
        /// offers more than the editor's "64", so this ceiling only ever
        /// catches a hand-edited defaults entry.
        static let maximumSpacing: Double = 200
        /// Fully transparent.
        static let minimumOpacity: Double = 0
        /// Fully opaque.
        static let maximumOpacity: Double = 1
    }

    /// Tag on every log line this type writes.
    private static let logPrefix = "Zones"

    /// Held during a drag to summon the zone overlay. Shift matches FancyZones.
    public var activationModifier: ActivationModifier = .shift
    /// Held to select several zones at once and snap to their bounding rect.
    public var spanModifier: ActivationModifier = .control
    /// Whether zones activate only with modifier or always while dragging.
    public var activationPolicy: ActivationPolicy = .holdModifier
    /// Toggle zone snapping on/off during drag via secondary mouse click (FancyZones feature).
    public var enableSecondaryClickToggle: Bool = true
    /// Bundle identifiers of applications excluded from zone snapping.
    public var excludedBundleIdentifiers: [String] = []
    /// Gap between adjacent zones, in points.
    public var zoneGap: Double = Limits.defaultZoneGap
    /// Inset from the display's visible frame, in points.
    public var outerPadding: Double = Limits.defaultOuterPadding
    /// Overlay fill opacity, 0...1.
    public var overlayOpacity: Double = Limits.defaultOverlayOpacity
    /// Snap a window into its remembered zone when its app launches.
    public var snapOnAppLaunch: Bool = false
    /// Restore windows to their zones when a display is reattached.
    public var restoreOnDisplayChange: Bool = true
    /// Briefly flash the zones when the active layout changes.
    public var flashZonesOnLayoutSwitch: Bool = true
    /// The shortcut of each keyboard action the user can change.
    public var shortcuts: ZoneShortcuts = .defaults

    /// Every setting at its default: what a fresh install starts with.
    public init() {}

    /// Bring every bounded value into range.
    ///
    /// Run on every decode and every assignment, so neither a hand-edited
    /// defaults entry nor a caller can put a negative gap, a gap wider than
    /// a display or an opacity outside "0"..."1" in front of the geometry
    /// and drawing code.
    ///
    /// - Returns: A copy with each bounded value clamped to its range.
    public func normalized() -> AppSettings {
        var copy = self
        copy.zoneGap = min(Limits.maximumSpacing, max(Limits.minimumSpacing, zoneGap))
        copy.outerPadding = min(Limits.maximumSpacing, max(Limits.minimumSpacing, outerPadding))
        copy.overlayOpacity = min(Limits.maximumOpacity, max(Limits.minimumOpacity, overlayOpacity))

        return copy
    }

    /// The stored name of each setting. Raw values are the property names,
    /// so the JSON reads the same as the struct.
    private enum CodingKeys: String, CodingKey {
        case activationModifier, spanModifier, activationPolicy
        case enableSecondaryClickToggle, excludedBundleIdentifiers
        case zoneGap, outerPadding
        case overlayOpacity, snapOnAppLaunch, restoreOnDisplayChange
        case flashZonesOnLayoutSwitch
        case shortcuts
    }

    /// Decode tolerantly: a missing or unreadable setting takes its default
    /// instead of failing the whole load, and the result is normalized.
    ///
    /// - Parameter decoder: The decoder holding the stored settings.
    /// - Throws: Nothing in practice; `throws` is what `Decodable` requires.
    public init(from decoder: Decoder) throws {
        let defaults = AppSettings()

        guard let container = try? decoder.container(keyedBy: CodingKeys.self) else {
            ZonesLog.error(Self.logPrefix, "stored settings are not a keyed object, using defaults")
            self = defaults

            return
        }

        activationModifier = Self.setting(.activationModifier, in: container, fallback: defaults.activationModifier)
        spanModifier = Self.setting(.spanModifier, in: container, fallback: defaults.spanModifier)
        activationPolicy = Self.setting(.activationPolicy, in: container, fallback: defaults.activationPolicy)
        enableSecondaryClickToggle = Self.setting(.enableSecondaryClickToggle, in: container,
                                                  fallback: defaults.enableSecondaryClickToggle)
        excludedBundleIdentifiers = Self.setting(.excludedBundleIdentifiers, in: container,
                                                 fallback: defaults.excludedBundleIdentifiers)
        zoneGap = Self.setting(.zoneGap, in: container, fallback: defaults.zoneGap)
        outerPadding = Self.setting(.outerPadding, in: container, fallback: defaults.outerPadding)
        overlayOpacity = Self.setting(.overlayOpacity, in: container, fallback: defaults.overlayOpacity)
        snapOnAppLaunch = Self.setting(.snapOnAppLaunch, in: container, fallback: defaults.snapOnAppLaunch)
        restoreOnDisplayChange = Self.setting(.restoreOnDisplayChange, in: container,
                                              fallback: defaults.restoreOnDisplayChange)
        flashZonesOnLayoutSwitch = Self.setting(.flashZonesOnLayoutSwitch, in: container,
                                                fallback: defaults.flashZonesOnLayoutSwitch)
        shortcuts = Self.setting(.shortcuts, in: container, fallback: defaults.shortcuts)

        self = normalized()
    }

    /// Read one setting, falling back to its default.
    ///
    /// A key that is simply absent is normal (an older file, or a newer
    /// setting) and falls back silently. A key that is present but will not
    /// decode means the stored value is wrong, so that is logged: otherwise a
    /// preference quietly reverting to its default leaves no trace of why.
    ///
    /// - Parameters:
    ///   - key: The setting to read.
    ///   - container: The stored settings.
    ///   - fallback: The value to use when the setting is absent or unreadable.
    /// - Returns: The stored value, or `fallback`.
    private static func setting<Value: Decodable>(_ key: CodingKeys,
                                                  in container: KeyedDecodingContainer<CodingKeys>,
                                                  fallback: Value) -> Value {
        guard container.contains(key) else {
            return fallback
        }

        do {
            return try container.decode(Value.self, forKey: key)
        } catch {
            ZonesLog.error(logPrefix, "stored setting '\(key.stringValue)' is unreadable, using its default: \(error)")

            return fallback
        }
    }
}
