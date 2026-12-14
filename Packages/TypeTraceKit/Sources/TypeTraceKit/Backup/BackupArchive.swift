import CommonCrypto
import CryptoKit
import Foundation

/// The `.typetrace` file: a small clear-text header followed by the payload,
/// compressed and encrypted with a key derived from the user's password.
///
///     "TYPETRACE\n" | header length (UInt32, big endian) | header JSON | AES-256-GCM box
public enum BackupArchive {
    static let magic = Data("TYPETRACE\n".utf8)
    public static let defaultRounds = 600_000

    struct Header: Codable {
        var format = 1
        var kdf = "pbkdf2-sha256"
        var rounds: Int
        var salt: Data
        var compression = "zlib"
    }

    public static func seal(_ payload: BackupPayload, password: String, rounds: Int = defaultRounds) throws -> Data {
        guard !password.isEmpty else { throw BackupError.emptyPassword }
        var salt = Data(count: 16)
        salt.withUnsafeMutableBytes { _ = SecRandomCopyBytes(kSecRandomDefault, 16, $0.baseAddress!) }
        let header = Header(rounds: rounds, salt: salt)
        let headerData = try JSONEncoder().encode(header)
        let json = try JSONEncoder().encode(payload)
        let compressed = try (json as NSData).compressed(using: .zlib) as Data
        let key = try deriveKey(password: password, salt: salt, rounds: rounds)
        // The header is authenticated too, so its parameters cannot be altered.
        guard let box = try AES.GCM.seal(compressed, using: key, authenticating: headerData).combined else {
            throw BackupError.notABackup
        }
        var out = magic
        var length = UInt32(headerData.count).bigEndian
        out.append(Data(bytes: &length, count: 4))
        out.append(headerData)
        out.append(box)
        return out
    }

    public static func open(_ data: Data, password: String) throws -> BackupPayload {
        guard data.count > magic.count + 4, data.prefix(magic.count) == magic else { throw BackupError.notABackup }
        let lengthBytes = data.subdata(in: magic.count..<(magic.count + 4))
        let length = Int(lengthBytes.reduce(UInt32(0)) { ($0 << 8) | UInt32($1) })
        let headerStart = magic.count + 4
        guard length > 0, length < 4096, data.count > headerStart + length else { throw BackupError.notABackup }
        let headerData = data.subdata(in: headerStart..<(headerStart + length))
        guard let header = try? JSONDecoder().decode(Header.self, from: headerData) else { throw BackupError.notABackup }
        guard header.format == 1, header.kdf == "pbkdf2-sha256", header.compression == "zlib",
              header.rounds > 0, header.rounds <= 10_000_000 else {
            throw BackupError.unsupportedFormat(header.format)
        }
        let key = try deriveKey(password: password, salt: header.salt, rounds: header.rounds)
        let compressed: Data
        do {
            let box = try AES.GCM.SealedBox(combined: data.subdata(in: (headerStart + length)..<data.count))
            compressed = try AES.GCM.open(box, using: key, authenticating: headerData)
        } catch {
            throw BackupError.wrongPassword
        }
        let json = try (compressed as NSData).decompressed(using: .zlib) as Data
        return try JSONDecoder().decode(BackupPayload.self, from: json)
    }

    static func deriveKey(password: String, salt: Data, rounds: Int) throws -> SymmetricKey {
        var derived = [UInt8](repeating: 0, count: 32)
        let passwordBytes = Array(password.utf8)
        let status = salt.withUnsafeBytes { saltBytes in
            CCKeyDerivationPBKDF(CCPBKDFAlgorithm(kCCPBKDF2), passwordBytes.map { Int8(bitPattern: $0) }, passwordBytes.count,
                                 saltBytes.bindMemory(to: UInt8.self).baseAddress, salt.count,
                                 CCPseudoRandomAlgorithm(kCCPRFHmacAlgSHA256), UInt32(rounds), &derived, 32)
        }
        guard status == kCCSuccess else { throw BackupError.notABackup }
        return SymmetricKey(data: Data(derived))
    }
}
