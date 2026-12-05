import AppKit

public extension Notification.Name {
    /// Posted by a workspace profile store after its profiles change.
    static let workspaceProfilesDidChange = Notification.Name("Zones.workspaceProfilesDidChange")
}

/// Keeps the saved workspace profiles.
///
/// A class because the menu, the Settings window and the hot keys share one
/// store and must see each other's changes.
public final class WorkspaceProfileStore {
    /// The store backed by the app's own defaults.
    public static let shared = WorkspaceProfileStore()

    /// The defaults key the profiles are stored under.
    static let storageKey = "com.pinyridgelabs.Zones.workspaceProfiles"

    /// Where stored profiles that could not be read are set aside, so the
    /// next save does not destroy them.
    static let unreadableStorageKey = "com.pinyridgelabs.Zones.workspaceProfiles.unreadable"

    private static let logCategory = "Workspace"

    private let storage: SettingsStorage

    /// Where changes are announced.
    public let notificationCenter: NotificationCenter

    /// The profiles, in the order they were saved.
    public private(set) var profiles: [WorkspaceProfile]

    /// Opens a store and reads what was saved before.
    ///
    /// - Parameters:
    ///   - storage: Where the profiles live; the app's defaults unless a test
    ///     supplies its own.
    ///   - notificationCenter: Where changes are announced.
    public init(storage: SettingsStorage = UserDefaults.standard,
                notificationCenter: NotificationCenter = .default) {
        self.storage = storage
        self.notificationCenter = notificationCenter
        self.profiles = Self.load(from: storage)
    }

    /// Looks a profile up.
    ///
    /// - Parameter id: The profile's identity.
    /// - Returns: The profile, or nil when it has been deleted.
    public func profile(id: UUID) -> WorkspaceProfile? {
        profiles.first { $0.id == id }
    }

    /// The profile a key press is the shortcut of.
    ///
    /// - Parameter event: A key-down event.
    /// - Returns: The profile, or nil when the press is none of their shortcuts.
    public func profile(forShortcut event: NSEvent) -> WorkspaceProfile? {
        profiles.first { $0.shortcut != .empty && $0.shortcut.matches(event) }
    }

    /// Adds a profile, or replaces the one with its identity.
    ///
    /// - Parameter profile: The profile to keep.
    public func save(_ profile: WorkspaceProfile) {
        if let index = profiles.firstIndex(where: { $0.id == profile.id }) {
            profiles[index] = profile
        } else {
            profiles.append(profile)
        }

        persist()
    }

    /// Clears a chord from every profile that has it, except one, so one
    /// chord restores one workspace.
    ///
    /// - Parameters:
    ///   - combo: The chord; `.empty` clears nothing.
    ///   - keeper: The profile allowed to keep it, if any.
    public func releaseShortcut(_ combo: KeyCombo, keeping keeper: UUID? = nil) {
        guard !combo.isEmpty, profiles.contains(where: { $0.id != keeper && $0.shortcut == combo }) else {
            return
        }

        for index in profiles.indices where profiles[index].id != keeper && profiles[index].shortcut == combo {
            profiles[index].shortcut = .empty
        }

        persist()
    }

    /// Forgets a profile.
    ///
    /// - Parameter id: The profile's identity.
    public func delete(id: UUID) {
        profiles.removeAll { $0.id == id }
        persist()
    }

    /// Reads the stored profiles.
    ///
    /// Profiles that cannot be decoded are copied aside and the store starts
    /// empty, so Zones still runs and the next save cannot overwrite them.
    ///
    /// - Parameter storage: Where the profiles live.
    /// - Returns: The profiles, or none when nothing usable is stored.
    private static func load(from storage: SettingsStorage) -> [WorkspaceProfile] {
        guard let stored = storage.data(forKey: storageKey) else {
            return []
        }

        do {
            return try JSONDecoder().decode([WorkspaceProfile].self, from: stored)
        } catch {
            ZonesLog.error(logCategory, "Workspace profiles could not be read and were set aside: \(error)")
            storage.set(stored as Any?, forKey: unreadableStorageKey)

            return []
        }
    }

    /// Writes the profiles and announces the change.
    private func persist() {
        do {
            storage.set(try JSONEncoder().encode(profiles) as Any?, forKey: Self.storageKey)
        } catch {
            // Encoding fails only for a non-finite number, which no profile
            // field holds. Nothing is written, so the stored profiles stay as
            // they were and the next change tries again.
            ZonesLog.error(Self.logCategory, "Workspace profiles could not be written: \(error)")
        }

        notificationCenter.post(name: .workspaceProfilesDidChange, object: self)
    }
}
