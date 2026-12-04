import Foundation
import IOKit

/// The identifier a license seat is tied to on this Mac.
public enum MachineIdentity {
    /// The I/O Registry entry that carries the hardware UUID.
    private static let platformExpertClass = "IOPlatformExpertDevice"

    /// The hardware UUID's property name on that entry.
    private static let platformUUIDKey = "IOPlatformUUID"

    /// Where an identifier made up for a Mac without a hardware UUID is kept.
    static let fallbackDefaultsKey = "ZonesInstallIdentifier"

    /// The identifier for this Mac.
    ///
    /// - Parameter defaults: Where a made-up identifier is remembered.
    /// - Returns: The hardware UUID, or, on a Mac that will not give one, an
    ///   identifier made up once and remembered. It used to be made up afresh
    ///   on every call, so such a Mac took a new seat with every activation.
    public static func identifier(defaults: UserDefaults = .standard) -> String {
        if let hardware = hardwareUUID() {
            return hardware
        }

        return rememberedFallback(in: defaults)
    }

    /// Reads the hardware UUID from the I/O Registry.
    ///
    /// - Returns: The UUID, or nil when the registry has no such entry.
    static func hardwareUUID() -> String? {
        let device = IOServiceGetMatchingService(kIOMainPortDefault,
                                                 IOServiceMatching(platformExpertClass))

        guard device != 0 else {
            return nil
        }

        defer { IOObjectRelease(device) }

        let property = IORegistryEntryCreateCFProperty(device, platformUUIDKey as CFString,
                                                       kCFAllocatorDefault, 0)

        return property?.takeRetainedValue() as? String
    }

    /// The made-up identifier, created on first use.
    ///
    /// - Parameter defaults: Where the identifier is remembered.
    /// - Returns: The same identifier on every call for these defaults.
    static func rememberedFallback(in defaults: UserDefaults) -> String {
        if let remembered = defaults.string(forKey: fallbackDefaultsKey) {
            return remembered
        }

        let created = UUID().uuidString
        defaults.set(created, forKey: fallbackDefaultsKey)

        return created
    }
}
