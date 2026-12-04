import Foundation
import Security

/// One generic-password entry in the login keychain.
///
/// The license activation and the trial anchor are both kept this way, so
/// they survive the app being deleted and installed again.
public struct KeychainItem {
    /// The keychain service every Zones entry is filed under.
    public static let zonesService = "com.pinyridgelabs.Zones"

    public let service: String
    public let account: String

    /// - Parameters:
    ///   - service: The service the entry is filed under.
    ///   - account: The name that tells this entry from the service's others.
    public init(service: String = KeychainItem.zonesService, account: String) {
        self.service = service
        self.account = account
    }

    /// Reads the entry.
    ///
    /// - Returns: The stored bytes, or nil when there is no entry or the
    ///   keychain refused; a refusal other than "not found" is logged.
    public func read() -> Data? {
        var query = baseQuery
        query[kSecReturnData as String] = true
        query[kSecMatchLimit as String] = kSecMatchLimitOne

        var item: CFTypeRef?
        let status = SecItemCopyMatching(query as CFDictionary, &item)

        guard status == errSecSuccess else {
            if status != errSecItemNotFound {
                ZonesLog.error("Keychain", "could not read \(account): status \(status)")
            }

            return nil
        }

        return item as? Data
    }

    /// Replaces the entry, or removes it.
    ///
    /// - Parameter data: The bytes to store, or nil to remove the entry.
    /// - Returns: Whether the keychain ended up holding what was asked for.
    @discardableResult
    public func write(_ data: Data?) -> Bool {
        let deleteStatus = SecItemDelete(baseQuery as CFDictionary)

        guard deleteStatus == errSecSuccess || deleteStatus == errSecItemNotFound else {
            ZonesLog.error("Keychain", "could not clear \(account): status \(deleteStatus)")

            return false
        }

        guard let data else {
            return true
        }

        var attributes = baseQuery
        attributes[kSecValueData as String] = data
        attributes[kSecAttrAccessible as String] = kSecAttrAccessibleAfterFirstUnlock
        let addStatus = SecItemAdd(attributes as CFDictionary, nil)

        guard addStatus == errSecSuccess else {
            ZonesLog.error("Keychain", "could not write \(account): status \(addStatus)")

            return false
        }

        return true
    }

    /// The attributes that pick this entry out.
    private var baseQuery: [String: Any] {
        [
            kSecClass as String: kSecClassGenericPassword,
            kSecAttrService as String: service,
            kSecAttrAccount as String: account,
        ]
    }
}
