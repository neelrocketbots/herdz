import CryptoKit
import Foundation
import Security

/// One SSH key per account, in the Keychain, readable after first unlock on this device only.
public enum KeyStore {
    static let service = "dev.herdie.ssh-key"

    public static func loadOrCreate(account: String = "default") throws -> SSHKey {
        if let existing = try load(account: account) { return existing }
        let key: SSHKey
        if SecureEnclave.isAvailable {
            var error: Unmanaged<CFError>?
            guard let access = SecAccessControlCreateWithFlags(
                nil, kSecAttrAccessibleAfterFirstUnlockThisDeviceOnly, .privateKeyUsage, &error
            ) else { throw error!.takeRetainedValue() as Error }
            key = .secureEnclave(try SecureEnclave.P256.Signing.PrivateKey(accessControl: access))
        } else {
            key = .p256(P256.Signing.PrivateKey())   // Simulator: no Secure Enclave
        }
        try save(key, account: account)
        return key
    }

    public static func load(account: String = "default") throws -> SSHKey? {
        var query = baseQuery(account)
        query[kSecReturnData as String] = true
        query[kSecMatchLimit as String] = kSecMatchLimitOne
        var item: CFTypeRef?
        let status = SecItemCopyMatching(query as CFDictionary, &item)
        if status == errSecItemNotFound { return nil }
        guard status == errSecSuccess, let data = item as? Data else { throw KeyStoreError.keychain(status) }
        return try SSHKey(storageData: data)
    }

    public static func save(_ key: SSHKey, account: String = "default") throws {
        delete(account: account)
        var query = baseQuery(account)
        query[kSecValueData as String] = key.storageData
        query[kSecAttrAccessible as String] = kSecAttrAccessibleAfterFirstUnlockThisDeviceOnly
        let status = SecItemAdd(query as CFDictionary, nil)
        guard status == errSecSuccess else { throw KeyStoreError.keychain(status) }
    }

    public static func delete(account: String = "default") {
        SecItemDelete(baseQuery(account) as CFDictionary)
    }

    private static func baseQuery(_ account: String) -> [String: Any] {
        [
            kSecClass as String: kSecClassGenericPassword,
            kSecAttrService as String: service,
            kSecAttrAccount as String: account,
            kSecUseDataProtectionKeychain as String: true,
        ]
    }
}

public enum KeyStoreError: Error, Equatable { case keychain(OSStatus) }
