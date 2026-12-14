import Foundation
import Security
import TypeTraceKit

/// The content-encryption key, kept in the login Keychain and nowhere else.
enum KeychainKey {
    private static let service = "dev.typetrace.content-key"
    private static let account = "default"

    enum KeychainError: Error { case status(OSStatus) }

    static func loadOrCreate() throws -> Data {
        if let existing = try load() { return existing }
        let key = ContentCipher.generateKeyData()
        let add: [String: Any] = [
            kSecClass as String: kSecClassGenericPassword,
            kSecAttrService as String: service,
            kSecAttrAccount as String: account,
            kSecAttrLabel as String: "TypeTrace content key",
            kSecAttrSynchronizable as String: false,
            kSecValueData as String: key,
        ]
        let status = SecItemAdd(add as CFDictionary, nil)
        guard status == errSecSuccess else { throw KeychainError.status(status) }
        return key
    }

    static func load() throws -> Data? {
        let query: [String: Any] = [
            kSecClass as String: kSecClassGenericPassword,
            kSecAttrService as String: service,
            kSecAttrAccount as String: account,
            kSecReturnData as String: true,
            kSecMatchLimit as String: kSecMatchLimitOne,
        ]
        var item: CFTypeRef?
        let status = SecItemCopyMatching(query as CFDictionary, &item)
        if status == errSecItemNotFound { return nil }
        guard status == errSecSuccess, let data = item as? Data else { throw KeychainError.status(status) }
        return data
    }
}
