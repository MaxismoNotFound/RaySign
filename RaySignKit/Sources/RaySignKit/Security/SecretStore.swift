import Foundation
import Security

/// Holds private keys and passwords. The app uses the Keychain; tests use memory.
public protocol SecretStore: Sendable {
    func save(_ secret: Data, for account: String) throws
    func read(_ account: String) throws -> Data
    func delete(_ account: String) throws
}

public enum SecretStoreError: LocalizedError, Equatable {
    case notFound
    case failed(OSStatus)

    public var errorDescription: String? {
        switch self {
        case .notFound: "The private key is no longer in the Keychain. Import the certificate again."
        case .failed(let status):
            "The Keychain reported an error: \(SecCopyErrorMessageString(status, nil) as String? ?? "code \(status)")"
        }
    }
}

/// Items stay on this device, are never synced or backed up, and are readable only while it is unlocked.
public struct KeychainSecretStore: SecretStore {
    private let service: String

    public init(service: String = "app.raysign.identity") { self.service = service }

    private func query(_ account: String) -> [CFString: Any] {
        [kSecClass: kSecClassGenericPassword, kSecAttrService: service, kSecAttrAccount: account]
    }

    public func save(_ secret: Data, for account: String) throws {
        try delete(account)
        var item = query(account)
        item[kSecValueData] = secret
        item[kSecAttrAccessible] = kSecAttrAccessibleWhenUnlockedThisDeviceOnly
        let status = SecItemAdd(item as CFDictionary, nil)
        guard status == errSecSuccess else { throw SecretStoreError.failed(status) }
    }

    public func read(_ account: String) throws -> Data {
        var item = query(account)
        item[kSecReturnData] = true
        var result: CFTypeRef?
        let status = SecItemCopyMatching(item as CFDictionary, &result)
        if status == errSecItemNotFound { throw SecretStoreError.notFound }
        guard status == errSecSuccess, let data = result as? Data else { throw SecretStoreError.failed(status) }
        return data
    }

    public func delete(_ account: String) throws {
        let status = SecItemDelete(query(account) as CFDictionary)
        guard status == errSecSuccess || status == errSecItemNotFound else { throw SecretStoreError.failed(status) }
    }
}
