import CryptoKit
import Foundation

/// Encrypts typed text with AES-256-GCM. The key is supplied by the caller
/// (the app keeps it in the Keychain); it is never written to the database.
public struct ContentCipher: Sendable {
    public enum CipherError: Error { case malformed }

    private let key: SymmetricKey

    public init(keyData: Data) {
        key = SymmetricKey(data: keyData)
    }

    public static func generateKeyData() -> Data {
        SymmetricKey(size: .bits256).withUnsafeBytes { Data($0) }
    }

    public func seal(_ text: String) throws -> Data {
        guard let combined = try AES.GCM.seal(Data(text.utf8), using: key).combined else {
            throw CipherError.malformed
        }
        return combined
    }

    public func open(_ data: Data) throws -> String {
        let plain = try AES.GCM.open(AES.GCM.SealedBox(combined: data), using: key)
        return String(decoding: plain, as: UTF8.self)
    }
}
