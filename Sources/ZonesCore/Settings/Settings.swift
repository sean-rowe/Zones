import Foundation

/// Where settings are read from and written to.
///
/// Abstracted so tests can drive a store without touching the real
/// UserDefaults domain, which is shared with whatever else runs in the suite.
public protocol SettingsStorage: AnyObject {
    /// The bytes stored under a key.
    ///
    /// - Parameter key: The storage key to read.
    /// - Returns: The stored bytes, or nil when nothing is stored there.
    func data(forKey key: String) -> Data?

    /// Store a value under a key, replacing whatever was there.
    ///
    /// The value is `Any?` because that is the member `UserDefaults` already
    /// has; narrowing it here would stop `UserDefaults` conforming as it is.
    ///
    /// - Parameters:
    ///   - value: The value to store, or nil to remove the entry.
    ///   - key: The storage key to write.
    func set(_ value: Any?, forKey key: String)
}

// UserDefaults already has both of these, so conformance needs no members.
// Declaring them again here would be an invalid redeclaration.
extension UserDefaults: SettingsStorage {}

/// Owns the single live `AppSettings` value.
///
/// Tack's pattern: one struct, one singleton, persisted to UserDefaults as
/// JSON, changes broadcast by notification. Keeping the state in a value type
/// and the plumbing here means the settings themselves stay trivially testable.
public final class Settings {
    /// The one store the running app reads and writes.
    public static let shared = Settings()

    /// The defaults key the settings JSON is stored under.
    static let storageKey = "com.pinyridgelabs.Zones.settings"

    /// Tag on every log line this type writes.
    private static let logPrefix = "Zones"

    private let storage: SettingsStorage
    private let notificationCenter: NotificationCenter
    private var value: AppSettings

    /// Load whatever is stored, falling back to defaults.
    ///
    /// - Parameters:
    ///   - storage: Where the settings JSON is kept.
    ///   - notificationCenter: Where changes are broadcast.
    public init(storage: SettingsStorage = UserDefaults.standard,
                notificationCenter: NotificationCenter = .default) {
        self.storage = storage
        self.notificationCenter = notificationCenter
        self.value = Settings.load(from: storage)
    }

    /// The current settings. Assigning persists and broadcasts.
    public var current: AppSettings {
        get {
            value
        }

        set {
            // Normalize before the comparison, so assigning an out-of-range
            // value that normalizes back to the current one is correctly a
            // no-op rather than a spurious broadcast.
            let normalized = newValue.normalized()

            guard normalized != value else {
                return
            }

            value = normalized
            persist()
            notificationCenter.post(name: .settingsDidChange, object: nil)
        }
    }

    /// Mutate in place; persists and broadcasts once, at the end.
    ///
    /// - Parameter mutate: Changes to make to a copy of the current settings.
    public func update(_ mutate: (inout AppSettings) -> Void) {
        var copy = value
        mutate(&copy)
        current = copy
    }

    /// Discard everything and return to defaults.
    public func resetToDefaults() {
        current = AppSettings()
    }

    /// Read the stored settings.
    ///
    /// - Parameter storage: Where the settings JSON is kept.
    /// - Returns: The stored settings, or the defaults when nothing is stored
    ///   or what is stored cannot be read.
    private static func load(from storage: SettingsStorage) -> AppSettings {
        guard let stored = storage.data(forKey: storageKey) else {
            return AppSettings()
        }

        do {
            return try JSONDecoder().decode(AppSettings.self, from: stored)
        } catch {
            // Corrupt stored settings must not stop the app launching. Fall back
            // to defaults and say so; the next write replaces the bad data.
            ZonesLog.error(logPrefix, "settings unreadable, using defaults: \(error)")

            return AppSettings()
        }
    }

    /// Write the current settings to storage.
    private func persist() {
        do {
            storage.set(try JSONEncoder().encode(value), forKey: Settings.storageKey)
        } catch {
            // The only way encoding these plain values fails is a non-finite
            // number, which JSON cannot hold. Carrying on is safe: the new
            // value is still the live one for this run, the last good copy
            // stays in storage, and observers must still hear the change.
            ZonesLog.error(Self.logPrefix, "settings could not be written: \(error)")
        }
    }
}
