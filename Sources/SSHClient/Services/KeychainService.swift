import Foundation
import Security

final class KeychainService: @unchecked Sendable {
    static let shared = KeychainService()

    private let serviceName = "com.damdin.sshclient"
    private let lock = NSLock()
    private let fallbackURL: URL

    private init() {
        let appSupport = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask).first
            ?? FileManager.default.homeDirectoryForCurrentUser.appendingPathComponent("Library/Application Support")
        let dir = appSupport.appendingPathComponent("SSHClient", isDirectory: true)
        try? FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        self.fallbackURL = dir.appendingPathComponent("secrets.json")
    }

    // MARK: - Convenience Keys

    func saveHostPassword(_ password: String, for hostId: UUID) {
        save(secret: password, account: "host-password-\(hostId.uuidString)")
    }

    func loadHostPassword(for hostId: UUID) -> String? {
        load(account: "host-password-\(hostId.uuidString)")
    }

    func deleteHostPassword(for hostId: UUID) {
        delete(account: "host-password-\(hostId.uuidString)")
    }

    func deleteAllHostSecrets(for hostId: UUID) {
        delete(account: "host-password-\(hostId.uuidString)")
        delete(account: "proxy-password-\(hostId.uuidString)")
        delete(account: "host-inline-priv-\(hostId.uuidString)")
        delete(account: "host-inline-pub-\(hostId.uuidString)")
        delete(account: "host-inline-pass-\(hostId.uuidString)")
    }

    func saveHostInlineKey(privateKey: String, publicKey: String, passphrase: String?, for hostId: UUID) {
        if privateKey.isEmpty {
            delete(account: "host-inline-priv-\(hostId.uuidString)")
        } else {
            save(secret: privateKey, account: "host-inline-priv-\(hostId.uuidString)")
        }
        if publicKey.isEmpty {
            delete(account: "host-inline-pub-\(hostId.uuidString)")
        } else {
            save(secret: publicKey, account: "host-inline-pub-\(hostId.uuidString)")
        }
        if let passphrase, !passphrase.isEmpty {
            save(secret: passphrase, account: "host-inline-pass-\(hostId.uuidString)")
        } else {
            delete(account: "host-inline-pass-\(hostId.uuidString)")
        }
    }

    func loadHostInlineKey(for hostId: UUID) -> (privateKey: String, publicKey: String, passphrase: String?)? {
        guard let priv = load(account: "host-inline-priv-\(hostId.uuidString)"), !priv.isEmpty else {
            return nil
        }
        let pub = load(account: "host-inline-pub-\(hostId.uuidString)") ?? ""
        let pass = load(account: "host-inline-pass-\(hostId.uuidString)")
        return (priv, pub, pass)
    }

    func saveProxyPassword(_ password: String, key: String) {
        if password.isEmpty {
            delete(account: "proxy-password-\(key)")
        } else {
            save(secret: password, account: "proxy-password-\(key)")
        }
    }

    func loadProxyPassword(key: String) -> String? {
        load(account: "proxy-password-\(key)")
    }

    func savePrivateKey(_ pem: String, passphrase: String?, for keyId: UUID) {
        save(secret: pem, account: "ssh-key-\(keyId.uuidString)")
        if let passphrase, !passphrase.isEmpty {
            save(secret: passphrase, account: "ssh-key-pass-\(keyId.uuidString)")
        } else {
            delete(account: "ssh-key-pass-\(keyId.uuidString)")
        }
    }

    func loadPrivateKey(for keyId: UUID) -> (privateKey: String, passphrase: String?)? {
        guard let pem = load(account: "ssh-key-\(keyId.uuidString)") else { return nil }
        let pass = load(account: "ssh-key-pass-\(keyId.uuidString)")
        return (pem, pass)
    }

    func deletePrivateKey(for keyId: UUID) {
        delete(account: "ssh-key-\(keyId.uuidString)")
        delete(account: "ssh-key-pass-\(keyId.uuidString)")
    }

    // MARK: - Keychain Vault Entry Secrets

    func saveKeychainEntrySecrets(
        password: String?,
        privateKey: String?,
        publicKey: String?,
        passphrase: String?,
        for entryId: UUID
    ) {
        let id = entryId.uuidString
        if let password, !password.isEmpty {
            save(secret: password, account: "kc-pass-\(id)")
        } else {
            delete(account: "kc-pass-\(id)")
        }
        if let privateKey, !privateKey.isEmpty {
            save(secret: privateKey, account: "kc-priv-\(id)")
        } else {
            delete(account: "kc-priv-\(id)")
        }
        if let publicKey, !publicKey.isEmpty {
            save(secret: publicKey, account: "kc-pub-\(id)")
        } else {
            delete(account: "kc-pub-\(id)")
        }
        if let passphrase, !passphrase.isEmpty {
            save(secret: passphrase, account: "kc-passphrase-\(id)")
        } else {
            delete(account: "kc-passphrase-\(id)")
        }
    }

    func loadKeychainEntrySecrets(
        for entryId: UUID
    ) -> (password: String?, privateKey: String?, publicKey: String?, passphrase: String?) {
        let id = entryId.uuidString
        return (
            load(account: "kc-pass-\(id)"),
            load(account: "kc-priv-\(id)"),
            load(account: "kc-pub-\(id)"),
            load(account: "kc-passphrase-\(id)")
        )
    }

    func deleteKeychainEntrySecrets(for entryId: UUID) {
        let id = entryId.uuidString
        delete(account: "kc-pass-\(id)")
        delete(account: "kc-priv-\(id)")
        delete(account: "kc-pub-\(id)")
        delete(account: "kc-passphrase-\(id)")
    }

    // MARK: - Core Storage (0600 local vault mirrored with Keychain)

    func save(secret: String, account: String) {
        lock.lock()
        defer { lock.unlock() }

        // Always persist in the 0600 local secrets vault so ad-hoc rebuilds never lose credentials.
        saveFallback(secret: secret, account: account)

        let data = Data(secret.utf8)
        let query: [String: Any] = [
            kSecClass as String: kSecClassGenericPassword,
            kSecAttrService as String: serviceName,
            kSecAttrAccount as String: account,
        ]
        SecItemDelete(query as CFDictionary)
        var addQuery = query
        addQuery[kSecValueData as String] = data
        _ = SecItemAdd(addQuery as CFDictionary, nil)
    }

    func load(account: String) -> String? {
        lock.lock()
        defer { lock.unlock() }

        if let cached = loadFallback(account: account) {
            return cached
        }

        let query: [String: Any] = [
            kSecClass as String: kSecClassGenericPassword,
            kSecAttrService as String: serviceName,
            kSecAttrAccount as String: account,
            kSecReturnData as String: true,
            kSecMatchLimit as String: kSecMatchLimitOne,
        ]
        var result: AnyObject?
        let status = SecItemCopyMatching(query as CFDictionary, &result)
        if status == errSecSuccess, let data = result as? Data, let str = String(data: data, encoding: .utf8) {
            saveFallback(secret: str, account: account)
            return str
        }
        return nil
    }

    func delete(account: String) {
        lock.lock()
        defer { lock.unlock() }

        let query: [String: Any] = [
            kSecClass as String: kSecClassGenericPassword,
            kSecAttrService as String: serviceName,
            kSecAttrAccount as String: account,
        ]
        SecItemDelete(query as CFDictionary)
        removeFallback(account: account)
    }

    // MARK: - Fallback JSON (chmod 0600)

    private func readFallbackDict() -> [String: String] {
        guard let data = try? Data(contentsOf: fallbackURL),
              let dict = try? JSONDecoder().decode([String: String].self, from: data) else {
            return [:]
        }
        return dict
    }

    private func writeFallbackDict(_ dict: [String: String]) {
        guard let data = try? JSONEncoder().encode(dict) else { return }
        try? data.write(to: fallbackURL, options: .atomic)
        try? FileManager.default.setAttributes([.posixPermissions: 0o600], ofItemAtPath: fallbackURL.path)
    }

    private func saveFallback(secret: String, account: String) {
        var dict = readFallbackDict()
        dict[account] = secret
        writeFallbackDict(dict)
    }

    private func loadFallback(account: String) -> String? {
        readFallbackDict()[account]
    }

    private func removeFallback(account: String) {
        var dict = readFallbackDict()
        if dict.removeValue(forKey: account) != nil {
            writeFallbackDict(dict)
        }
    }
}
