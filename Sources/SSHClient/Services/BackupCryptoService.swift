import CommonCrypto
import Crypto
import Darwin
import Foundation

enum BackupEncryptionMode: UInt8, Sendable {
    case recoveryKey = 0x01
    case passphrase = 0x02
}

enum BackupCryptoError: LocalizedError {
    case appLocked
    case keychainUnavailable
    case passphraseTooShort
    case invalidRecoveryKeyFormat
    case fileTooLarge
    case unrecognizedFormat
    case needsRecoveryKey(expectedKeyIdHex: String)
    case needsPassphrase
    case authenticationFailed
    case keyDerivationFailed

    var errorDescription: String? {
        switch self {
        case .appLocked:
            return "SSH Client is locked. Unlock before creating or restoring encrypted backups."
        case .keychainUnavailable:
            return "Could not save or load the Backup Recovery Key from Keychain."
        case .passphraseTooShort:
            return "Backup passphrase must be at least 8 characters."
        case .invalidRecoveryKeyFormat:
            return "Invalid Recovery Key format. Expected 64 hex characters (dashes optional)."
        case .fileTooLarge:
            return "Backup file exceeds the 20 MB maximum size."
        case .unrecognizedFormat:
            return "Unrecognized or corrupted backup file."
        case .needsRecoveryKey(let id):
            return "This backup was encrypted with a different device's Recovery Key (ID \(id)). Enter that Recovery Key to restore."
        case .needsPassphrase:
            return "This backup is protected by a passphrase."
        case .authenticationFailed:
            return "Decryption failed. The key or passphrase is incorrect, or the backup file was modified."
        case .keyDerivationFailed:
            return "Key derivation failed."
        }
    }
}

/// Envelope encryption for SSHClient backups using AES-256-GCM with AAD-authenticated binary headers.
///
/// Binary layout (zero readable JSON/structure on disk):
/// - [0..<8]   Magic: "SSHCBK1\0" (8 bytes)
/// - [8]       Version: 0x01 (1 byte)
/// - [9]       Mode: 0x01 = Recovery Key (HKDF-SHA256), 0x02 = Passphrase (PBKDF2-HMAC-SHA256)
/// - [10..<14] KDF iterations (UInt32 big-endian; 0 for HKDF, 600_000 for PBKDF2)
/// - [14..<22] Key ID (8 bytes: first 8 bytes of SHA256(recoveryKey || "sshclient-bak-id"), or 0 for passphrase)
/// - [22..<54] Salt (32 random bytes)
/// - [54...]   AES-256-GCM combined box (12-byte nonce + ciphertext + 16-byte tag), with header [0..<54] as AAD.
enum BackupCryptoService {
    private static let magic: [UInt8] = Array("SSHCBK1\0".utf8) // 8 bytes
    private static let formatVersion: UInt8 = 0x01
    private static let headerLength = 54
    private static let pbkdf2Iterations: UInt32 = 600_000
    private static let maxBackupBytes = 20 * 1024 * 1024
    private static let recoveryKeyAccount = "backup-recovery-key-v1"

    struct HeaderInfo: Sendable {
        let mode: BackupEncryptionMode
        let iterations: UInt32
        let keyId: Data
        let salt: Data
        let headerBytes: Data
        let sealedPayload: Data

        var keyIdHex: String {
            keyId.map { String(format: "%02X", $0) }.joined()
        }
    }

    // MARK: - Per-Vault Recovery Key Management (Keychain)

    /// Returns the existing 256-bit Recovery Key from Keychain, or generates and stores a new one.
    static func loadOrCreateRecoveryKey() throws -> Data {
        guard !SecurityLockService.isCurrentlyLocked else {
            throw BackupCryptoError.appLocked
        }
        if let existingHex = KeychainService.shared.load(account: recoveryKeyAccount),
           let data = parseRecoveryKey(existingHex) {
            return data
        }
        var raw = Data(count: 32)
        let status = raw.withUnsafeMutableBytes { buf in
            SecRandomCopyBytes(kSecRandomDefault, 32, buf.baseAddress!)
        }
        guard status == errSecSuccess else {
            throw BackupCryptoError.keyDerivationFailed
        }
        let formatted = formatRecoveryKey(raw)
        guard KeychainService.shared.save(secret: formatted, account: recoveryKeyAccount) else {
            throw BackupCryptoError.keychainUnavailable
        }
        return raw
    }

    static func loadRecoveryKeyFormatted() throws -> String {
        let raw = try loadOrCreateRecoveryKey()
        return formatRecoveryKey(raw)
    }

    static func importRecoveryKey(_ input: String) throws -> String {
        guard !SecurityLockService.isCurrentlyLocked else {
            throw BackupCryptoError.appLocked
        }
        guard let raw = parseRecoveryKey(input) else {
            throw BackupCryptoError.invalidRecoveryKeyFormat
        }
        let formatted = formatRecoveryKey(raw)
        guard KeychainService.shared.save(secret: formatted, account: recoveryKeyAccount) else {
            throw BackupCryptoError.keychainUnavailable
        }
        return formatted
    }

    static func currentRecoveryKeyIdHex() -> String? {
        guard !SecurityLockService.isCurrentlyLocked,
              let hex = KeychainService.shared.load(account: recoveryKeyAccount),
              let raw = parseRecoveryKey(hex) else {
            return nil
        }
        return keyIdentifier(for: raw).map { String(format: "%02X", $0) }.joined()
    }

    static func formatRecoveryKey(_ raw: Data) -> String {
        let hex = raw.map { String(format: "%02X", $0) }.joined()
        var groups: [String] = []
        var idx = hex.startIndex
        while idx < hex.endIndex {
            let end = hex.index(idx, offsetBy: 8, limitedBy: hex.endIndex) ?? hex.endIndex
            groups.append(String(hex[idx..<end]))
            idx = end
        }
        return groups.joined(separator: "-")
    }

    static func parseRecoveryKey(_ text: String) -> Data? {
        let cleaned = text
            .trimmingCharacters(in: .whitespacesAndNewlines)
            .replacingOccurrences(of: "-", with: "")
            .replacingOccurrences(of: " ", with: "")
        guard cleaned.count == 64 else { return nil }
        var out = Data()
        out.reserveCapacity(32)
        var idx = cleaned.startIndex
        while idx < cleaned.endIndex {
            let next = cleaned.index(idx, offsetBy: 2)
            guard let byte = UInt8(cleaned[idx..<next], radix: 16) else { return nil }
            out.append(byte)
            idx = next
        }
        return out.count == 32 ? out : nil
    }

    // MARK: - Encrypt

    static func encryptWithRecoveryKey(_ plaintext: Data) throws -> Data {
        let recoveryKey = try loadOrCreateRecoveryKey()
        let salt = try randomBytes(count: 32)
        let keyId = keyIdentifier(for: recoveryKey)
        let fileKey = deriveHKDFKey(recoveryKey: recoveryKey, salt: salt)
        return try buildEnvelope(
            plaintext: plaintext,
            mode: .recoveryKey,
            iterations: 0,
            keyId: keyId,
            salt: salt,
            symmetricKey: fileKey
        )
    }

    static func encryptWithPassphrase(_ plaintext: Data, passphrase: String) throws -> Data {
        guard passphrase.count >= 8 else {
            throw BackupCryptoError.passphraseTooShort
        }
        let salt = try randomBytes(count: 32)
        let derived = try derivePBKDF2Key(passphrase: passphrase, salt: salt, iterations: pbkdf2Iterations)
        return try buildEnvelope(
            plaintext: plaintext,
            mode: .passphrase,
            iterations: pbkdf2Iterations,
            keyId: Data(repeating: 0, count: 8),
            salt: salt,
            symmetricKey: derived
        )
    }

    // MARK: - Inspect & Decrypt

    static func isEncryptedEnvelope(_ data: Data) -> Bool {
        data.count >= headerLength && Array(data.prefix(8)) == magic
    }

    static func inspectEnvelope(_ data: Data) throws -> HeaderInfo {
        guard data.count <= maxBackupBytes else {
            throw BackupCryptoError.fileTooLarge
        }
        guard data.count >= headerLength + 28,
              Array(data.prefix(8)) == magic,
              data[8] == formatVersion,
              let mode = BackupEncryptionMode(rawValue: data[9]) else {
            throw BackupCryptoError.unrecognizedFormat
        }
        let iter: UInt32 = (UInt32(data[10]) << 24)
            | (UInt32(data[11]) << 16)
            | (UInt32(data[12]) << 8)
            | UInt32(data[13])
        let keyId = Data(data[14..<22])
        let salt = Data(data[22..<54])
        let headerBytes = Data(data[0..<headerLength])
        let sealed = Data(data[headerLength...])
        return HeaderInfo(
            mode: mode,
            iterations: iter,
            keyId: keyId,
            salt: salt,
            headerBytes: headerBytes,
            sealedPayload: sealed
        )
    }

    /// Decrypts an encrypted backup envelope.
    /// - For `.recoveryKey`: tries `overrideSecret` if supplied, otherwise tries this Mac's Keychain Recovery Key.
    /// - For `.passphrase`: requires `overrideSecret` (the passphrase).
    static func decrypt(_ data: Data, overrideSecret: String? = nil) throws -> Data {
        let info = try inspectEnvelope(data)

        switch info.mode {
        case .recoveryKey:
            let keyBytes: Data
            if let supplied = overrideSecret, !supplied.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
                guard let parsed = parseRecoveryKey(supplied) else {
                    throw BackupCryptoError.invalidRecoveryKeyFormat
                }
                keyBytes = parsed
            } else {
                guard !SecurityLockService.isCurrentlyLocked else {
                    throw BackupCryptoError.appLocked
                }
                if let storedHex = KeychainService.shared.load(account: recoveryKeyAccount),
                   let storedRaw = parseRecoveryKey(storedHex),
                   keyIdentifier(for: storedRaw) == info.keyId {
                    keyBytes = storedRaw
                } else {
                    throw BackupCryptoError.needsRecoveryKey(expectedKeyIdHex: info.keyIdHex)
                }
            }
            let fileKey = deriveHKDFKey(recoveryKey: keyBytes, salt: info.salt)
            return try openSealed(info: info, symmetricKey: fileKey)

        case .passphrase:
            guard let pass = overrideSecret, !pass.isEmpty else {
                throw BackupCryptoError.needsPassphrase
            }
            guard info.iterations >= 100_000 && info.iterations <= 5_000_000 else {
                throw BackupCryptoError.unrecognizedFormat
            }
            let fileKey = try derivePBKDF2Key(passphrase: pass, salt: info.salt, iterations: info.iterations)
            return try openSealed(info: info, symmetricKey: fileKey)
        }
    }

    /// Writes encrypted backup bytes atomically with `0600` permissions (no world-readable window).
    static func writeProtectedBackup(_ data: Data, to url: URL) throws {
        let dir = url.deletingLastPathComponent()
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true, attributes: [.posixPermissions: 0o700])
        let tmp = dir.appendingPathComponent(".sshcbak-\(UUID().uuidString).tmp")
        try SSHKeyService.writeSecureFile(data, to: tmp, mode: 0o600)
        if Darwin.rename(tmp.path, url.path) != 0 {
            let err = errno
            _ = Darwin.unlink(tmp.path)
            throw NSError(domain: NSPOSIXErrorDomain, code: Int(err))
        }
        _ = Darwin.chmod(url.path, 0o600)
    }

    // MARK: - Crypto Primitives

    private static func buildEnvelope(
        plaintext: Data,
        mode: BackupEncryptionMode,
        iterations: UInt32,
        keyId: Data,
        salt: Data,
        symmetricKey: SymmetricKey
    ) throws -> Data {
        var header = Data()
        header.reserveCapacity(headerLength)
        header.append(contentsOf: magic)
        header.append(formatVersion)
        header.append(mode.rawValue)
        var iterBE = iterations.bigEndian
        withUnsafeBytes(of: &iterBE) { header.append(contentsOf: $0) }
        header.append(keyId.prefix(8))
        header.append(salt.prefix(32))

        let sealed = try AES.GCM.seal(plaintext, using: symmetricKey, authenticating: header)
        guard let combined = sealed.combined else {
            throw BackupCryptoError.keyDerivationFailed
        }
        var out = Data(capacity: header.count + combined.count)
        out.append(header)
        out.append(combined)
        return out
    }

    private static func openSealed(info: HeaderInfo, symmetricKey: SymmetricKey) throws -> Data {
        do {
            let box = try AES.GCM.SealedBox(combined: info.sealedPayload)
            return try AES.GCM.open(box, using: symmetricKey, authenticating: info.headerBytes)
        } catch {
            throw BackupCryptoError.authenticationFailed
        }
    }

    private static func keyIdentifier(for recoveryKey: Data) -> Data {
        var input = Data(recoveryKey)
        input.append(contentsOf: "sshclient-bak-id".utf8)
        let digest = SHA256.hash(data: input)
        return Data(digest.prefix(8))
    }

    private static func deriveHKDFKey(recoveryKey: Data, salt: Data) -> SymmetricKey {
        HKDF<SHA256>.deriveKey(
            inputKeyMaterial: SymmetricKey(data: recoveryKey),
            salt: salt,
            info: Data("SSHClient-Backup-v1".utf8),
            outputByteCount: 32
        )
    }

    private static func derivePBKDF2Key(passphrase: String, salt: Data, iterations: UInt32) throws -> SymmetricKey {
        let passBytes = Array(passphrase.utf8)
        var derived = [UInt8](repeating: 0, count: 32)
        let status: Int32 = salt.withUnsafeBytes { saltBuf in
            guard let saltBase = saltBuf.bindMemory(to: UInt8.self).baseAddress else {
                return Int32(kCCParamError)
            }
            return passBytes.withUnsafeBufferPointer { passBuf in
                CCKeyDerivationPBKDF(
                    CCPBKDFAlgorithm(kCCPBKDF2),
                    passBuf.baseAddress.map { UnsafeRawPointer($0).assumingMemoryBound(to: Int8.self) },
                    passBytes.count,
                    saltBase,
                    salt.count,
                    CCPseudoRandomAlgorithm(kCCPRFHmacAlgSHA256),
                    iterations,
                    &derived,
                    derived.count
                )
            }
        }
        guard status == kCCSuccess else {
            throw BackupCryptoError.keyDerivationFailed
        }
        return SymmetricKey(data: derived)
    }

    private static func randomBytes(count: Int) throws -> Data {
        var data = Data(count: count)
        let status = data.withUnsafeMutableBytes { buf in
            SecRandomCopyBytes(kSecRandomDefault, count, buf.baseAddress!)
        }
        guard status == errSecSuccess else {
            throw BackupCryptoError.keyDerivationFailed
        }
        return data
    }
}
