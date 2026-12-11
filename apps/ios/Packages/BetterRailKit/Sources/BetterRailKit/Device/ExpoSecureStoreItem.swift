import Foundation
import Security

/// A Keychain item exactly as expo-secure-store keeps it (`SecureStoreModule.swift`, 58.0.2), so the native app reads
/// and writes the RN app's items in place: a generic password under service `app:no-auth` (written without
/// authentication), with the key as both account and generic attribute and no explicit access group (the default, first
/// group in the entitlement). Reads fall back to the `app:auth` and plain `app` variants, as expo's do.
public struct ExpoSecureStoreItem: SecureItemStore {
    public var key: String
    /// expo's `keychainService` option; nil is its default, "app"
    public var keychainService: String?

    public init(key: String, keychainService: String? = nil) {
        self.key = key
        self.keychainService = keychainService
    }

    /// The device identity (`identity.ts`)
    public static let deviceIdentity = ExpoSecureStoreItem(key: "device_identity")

    public func read() throws(KeychainError) -> Data? {
        // Expo's order; any failure other than "not found" ends the search
        for authentication in [false, true, nil] as [Bool?] {
            var query = query(requireAuthentication: authentication)
            query[kSecMatchLimit as String] = kSecMatchLimitOne
            query[kSecReturnData as String] = kCFBooleanTrue
            var item: CFTypeRef?
            let status = SecItemCopyMatching(query as CFDictionary, &item)
            switch status {
            case errSecSuccess:
                // expo returns nil for a non-data item and stops
                return item as? Data
            case errSecItemNotFound:
                continue
            default:
                throw Self.error(status)
            }
        }
        return nil
    }

    /// expo's `setItemAsync` with `keychainAccessible: AFTER_FIRST_UNLOCK_THIS_DEVICE_ONLY`: readable after the first
    /// unlock, so a background task can sync; never moved to another device by a backup.
    public func write(_ data: Data) throws(KeychainError) {
        var add = query(requireAuthentication: false)
        add[kSecValueData as String] = data
        add[kSecAttrAccessible as String] = kSecAttrAccessibleAfterFirstUnlockThisDeviceOnly
        let status = SecItemAdd(add as CFDictionary, nil)
        switch status {
        case errSecSuccess:
            // Remove the other aliases so reads find this one
            SecItemDelete(query(requireAuthentication: nil) as CFDictionary)
            SecItemDelete(query(requireAuthentication: true) as CFDictionary)
        case errSecDuplicateItem:
            let update: [String: Any] = [
                kSecValueData as String: data,
                kSecAttrAccessible as String: kSecAttrAccessibleAfterFirstUnlockThisDeviceOnly,
            ]
            let updateStatus = SecItemUpdate(
                query(requireAuthentication: false) as CFDictionary, update as CFDictionary
            )
            guard updateStatus == errSecSuccess else { throw Self.error(updateStatus) }
        default:
            throw Self.error(status)
        }
    }

    /// Deletes all three aliases before reporting a failure, as expo does.
    public func delete() throws(KeychainError) {
        let statuses = [nil, true, false].map { (authentication: Bool?) in
            SecItemDelete(query(requireAuthentication: authentication) as CFDictionary)
        }
        if let failure = statuses.first(where: { $0 != errSecSuccess && $0 != errSecItemNotFound }) {
            throw Self.error(failure)
        }
    }

    private func query(requireAuthentication: Bool?) -> [String: Any] {
        var service = keychainService ?? "app"
        if let requireAuthentication { service += requireAuthentication ? ":auth" : ":no-auth" }
        let encodedKey = Data(key.utf8)
        return [
            kSecClass as String: kSecClassGenericPassword,
            kSecAttrService as String: service,
            kSecAttrGeneric as String: encodedKey,
            kSecAttrAccount as String: encodedKey,
        ]
    }

    private static func error(_ status: OSStatus) -> KeychainError {
        status == errSecInteractionNotAllowed ? .locked : .status(status)
    }
}
