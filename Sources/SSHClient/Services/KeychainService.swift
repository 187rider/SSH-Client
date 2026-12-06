import Darwin
import Foundation
import Security

final class KeychainService: @unchecked Sendable {
    static let shared = KeychainService()

    private let serviceName = "com.187rider.ssh-client"
    private let legacyServiceName = "com.damdin.sshclient"
    private let lock = NSLock()
    private let legacyFallbackURL: URL

    /// Signing access group (if present in embedded entitlements), enabling Data Protection Keychain + SecAccessControl.
    private let accessGroup: String?
    private let supportsDataProtectionKeychain: Bool
    private let canEnforceUserPresenceACL: Bool

    private init() {
        let appSupport = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask).first
            ?? FileManager.default.homeDirectoryForCurrentUser.appendingPathComponent("Library/Application Support")
        let dir = appSupport.appendingPathComponent("SSHClient", isDirectory: true)
        self.legacyFallbackURL = dir.appendingPathComponent("secrets.json")

        let detectedGroup = Self.detectKeychainAccessGroup()
        self.accessGroup = detectedGroup
        self.supportsDataProtectionKeychain = (detectedGroup != nil)
        self.canEnforceUserPresenceACL = (detectedGroup != nil) && Self.probeUserPresenceACL()
    }

    var isUsingDataProtectionKeychain: Bool {
        supportsDataProtectionKeychain && canEnforceUserPresenceACL
    }

    // MARK: - Legacy Plaintext Vault Migration & Removal

    /// Migrates any secrets previously written to the legacy `secrets.json` file into macOS Keychain.
    /// Only overwrites and deletes `secrets.json` if decoding and *every* Keychain write succeed;
    /// on any error, leaves the file intact and logs the failure so credentials are never lost.
    func migrateAndPurgeLegacyPlaintextVault() {
        lock.lock()
        defer { lock.unlock() }

        let fm = FileManager.default
        guard fm.fileExists(atPath: legacyFallbackURL.path) else { return }

        let dict: [String: String]
        do {
            let data = try Data(contentsOf: legacyFallbackURL)
            if data.isEmpty {
                dict = [:]
            } else {
                dict = try JSONDecoder().decode([String: String].self, from: data)
            }
        } catch {
            logKeychainError("Aborted legacy secrets.json migration (read/decode failed): \(error.localizedDescription)")
            return
        }

        var failedAccounts: [String] = []
        for (account, secret) in dict where !secret.isEmpty {
            if !writeKeychainItemLocked(secret: secret, account: account) {
                failedAccounts.append(account)
            }
        }

        guard failedAccounts.isEmpty else {
            logKeychainError("Aborted legacy secrets.json purge: \(failedAccounts.count) credential(s) failed Keychain migration.")
            return
        }

        // Safely zero-overwrite without following symlinks, then delete.
        Self.zeroOverwriteNoFollow(path: legacyFallbackURL.path)
        do {
            try fm.removeItem(at: legacyFallbackURL)
        } catch {
            logKeychainError("Migrated legacy secrets to Keychain, but failed to delete secrets.json: \(error.localizedDescription)")
        }
    }

    // MARK: - Convenience Keys

    @discardableResult
    func saveHostPassword(_ password: String, for hostId: UUID) -> Bool {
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

    @discardableResult
    func saveHostInlineKey(privateKey: String, publicKey: String, passphrase: String?, for hostId: UUID) -> Bool {
        var ok = true
        if privateKey.isEmpty {
            delete(account: "host-inline-priv-\(hostId.uuidString)")
        } else {
            ok = save(secret: privateKey, account: "host-inline-priv-\(hostId.uuidString)") && ok
        }
        if publicKey.isEmpty {
            delete(account: "host-inline-pub-\(hostId.uuidString)")
        } else {
            ok = save(secret: publicKey, account: "host-inline-pub-\(hostId.uuidString)") && ok
        }
        if let passphrase, !passphrase.isEmpty {
            ok = save(secret: passphrase, account: "host-inline-pass-\(hostId.uuidString)") && ok
        } else {
            delete(account: "host-inline-pass-\(hostId.uuidString)")
        }
        return ok
    }

    func loadHostInlineKey(for hostId: UUID) -> (privateKey: String, publicKey: String, passphrase: String?)? {
        guard let priv = load(account: "host-inline-priv-\(hostId.uuidString)"), !priv.isEmpty else {
            return nil
        }
        let pub = load(account: "host-inline-pub-\(hostId.uuidString)") ?? ""
        let pass = load(account: "host-inline-pass-\(hostId.uuidString)")
        return (priv, pub, pass)
    }

    @discardableResult
    func saveProxyPassword(_ password: String, key: String) -> Bool {
        if password.isEmpty {
            delete(account: "proxy-password-\(key)")
            return true
        } else {
            return save(secret: password, account: "proxy-password-\(key)")
        }
    }

    func loadProxyPassword(key: String) -> String? {
        load(account: "proxy-password-\(key)")
    }

    @discardableResult
    func savePrivateKey(_ pem: String, passphrase: String?, for keyId: UUID) -> Bool {
        var ok = save(secret: pem, account: "ssh-key-\(keyId.uuidString)")
        if let passphrase, !passphrase.isEmpty {
            ok = save(secret: passphrase, account: "ssh-key-pass-\(keyId.uuidString)") && ok
        } else {
            delete(account: "ssh-key-pass-\(keyId.uuidString)")
        }
        return ok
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

    @discardableResult
    func saveKeychainEntrySecrets(
        password: String?,
        privateKey: String?,
        publicKey: String?,
        passphrase: String?,
        for entryId: UUID
    ) -> Bool {
        let id = entryId.uuidString
        var ok = true
        if let password, !password.isEmpty {
            ok = save(secret: password, account: "kc-pass-\(id)") && ok
        } else {
            delete(account: "kc-pass-\(id)")
        }
        if let privateKey, !privateKey.isEmpty {
            ok = save(secret: privateKey, account: "kc-priv-\(id)") && ok
        } else {
            delete(account: "kc-priv-\(id)")
        }
        if let publicKey, !publicKey.isEmpty {
            ok = save(secret: publicKey, account: "kc-pub-\(id)") && ok
        } else {
            delete(account: "kc-pub-\(id)")
        }
        if let passphrase, !passphrase.isEmpty {
            ok = save(secret: passphrase, account: "kc-passphrase-\(id)") && ok
        } else {
            delete(account: "kc-passphrase-\(id)")
        }
        return ok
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

    // MARK: - Core Keychain Storage (No Plaintext Disk Mirror)

    @discardableResult
    func save(secret: String, account: String) -> Bool {
        guard !SecurityLockService.isCurrentlyLocked else {
            logKeychainError("Blocked Keychain write for \(account) while app is locked.")
            return false
        }
        lock.lock()
        defer { lock.unlock() }
        return writeKeychainItemLocked(secret: secret, account: account)
    }

    func load(account: String) -> String? {
        guard !SecurityLockService.isCurrentlyLocked else {
            return nil
        }
        lock.lock()
        defer { lock.unlock() }

        if supportsDataProtectionKeychain {
            if let val = readKeychainItemLocked(account: account, service: serviceName, dataProtection: true) {
                return val
            }
            if let val = readKeychainItemLocked(account: account, service: serviceName, dataProtection: false) {
                return val
            }
            if let legacy = readKeychainItemLocked(account: account, service: legacyServiceName, dataProtection: false) {
                _ = writeKeychainItemLocked(secret: legacy, account: account)
                return legacy
            }
            return nil
        }
        if let val = readKeychainItemLocked(account: account, service: serviceName, dataProtection: false) {
            return val
        }
        if let legacy = readKeychainItemLocked(account: account, service: legacyServiceName, dataProtection: false) {
            _ = writeKeychainItemLocked(secret: legacy, account: account)
            return legacy
        }
        return nil
    }

    func delete(account: String) {
        guard !SecurityLockService.isCurrentlyLocked else { return }
        lock.lock()
        defer { lock.unlock() }

        if supportsDataProtectionKeychain {
            var dpQuery: [String: Any] = [
                kSecClass as String: kSecClassGenericPassword,
                kSecAttrService as String: serviceName,
                kSecAttrAccount as String: account,
                kSecUseDataProtectionKeychain as String: true,
            ]
            if let accessGroup {
                dpQuery[kSecAttrAccessGroup as String] = accessGroup
            }
            SecItemDelete(dpQuery as CFDictionary)
        }

        for svc in [serviceName, legacyServiceName] {
            let legacyQuery: [String: Any] = [
                kSecClass as String: kSecClassGenericPassword,
                kSecAttrService as String: svc,
                kSecAttrAccount as String: account,
            ]
            SecItemDelete(legacyQuery as CFDictionary)
        }
    }

    // MARK: - Internal Helpers

    private func writeKeychainItemLocked(secret: String, account: String) -> Bool {
        let data = Data(secret.utf8)

        if supportsDataProtectionKeychain {
            var cfError: Unmanaged<CFError>?
            guard let acl = SecAccessControlCreateWithFlags(
                kCFAllocatorDefault,
                kSecAttrAccessibleWhenPasscodeSetThisDeviceOnly,
                .userPresence,
                &cfError
            ) else {
                let errText = cfError?.takeRetainedValue().localizedDescription ?? "unknown error"
                logKeychainError("Failed to create SecAccessControl for \(account): \(errText)")
                return false
            }

            var baseQuery: [String: Any] = [
                kSecClass as String: kSecClassGenericPassword,
                kSecAttrService as String: serviceName,
                kSecAttrAccount as String: account,
                kSecUseDataProtectionKeychain as String: true,
            ]
            if let accessGroup {
                baseQuery[kSecAttrAccessGroup as String] = accessGroup
            }
            SecItemDelete(baseQuery as CFDictionary)

            var addQuery = baseQuery
            addQuery[kSecValueData as String] = data
            addQuery[kSecAttrAccessControl as String] = acl

            let status = SecItemAdd(addQuery as CFDictionary, nil)
            if status == errSecSuccess {
                let legacyDel: [String: Any] = [
                    kSecClass as String: kSecClassGenericPassword,
                    kSecAttrService as String: serviceName,
                    kSecAttrAccount as String: account,
                ]
                SecItemDelete(legacyDel as CFDictionary)
                return true
            }
            logKeychainError("Data Protection Keychain save failed for \(account) (OSStatus \(status)).")
            return false
        }

        // Standard macOS Login Keychain path (for non-entitled / ad-hoc local builds).
        let query: [String: Any] = [
            kSecClass as String: kSecClassGenericPassword,
            kSecAttrService as String: serviceName,
            kSecAttrAccount as String: account,
        ]
        SecItemDelete(query as CFDictionary)

        var addQuery = query
        addQuery[kSecValueData as String] = data
        addQuery[kSecAttrAccessible as String] = kSecAttrAccessibleWhenUnlockedThisDeviceOnly
        let status = SecItemAdd(addQuery as CFDictionary, nil)
        if status != errSecSuccess {
            logKeychainError("Keychain save failed for \(account) (OSStatus \(status)).")
            return false
        }
        return true
    }

    private func readKeychainItemLocked(account: String, service: String, dataProtection: Bool) -> String? {
        var query: [String: Any] = [
            kSecClass as String: kSecClassGenericPassword,
            kSecAttrService as String: service,
            kSecAttrAccount as String: account,
            kSecReturnData as String: true,
            kSecMatchLimit as String: kSecMatchLimitOne,
        ]
        if dataProtection {
            query[kSecUseDataProtectionKeychain as String] = true
            if let accessGroup {
                query[kSecAttrAccessGroup as String] = accessGroup
            }
        }
        var result: AnyObject?
        let status = SecItemCopyMatching(query as CFDictionary, &result)
        if status == errSecSuccess, let data = result as? Data, let str = String(data: data, encoding: .utf8) {
            return str
        }
        if status == errSecUserCanceled || status == errSecAuthFailed {
            logKeychainError("Keychain read denied for \(account) (OSStatus \(status)).")
        }
        return nil
    }

    private func logKeychainError(_ message: String) {
        Task { @MainActor in
            SSHTraceLogService.shared.log(.error, message)
        }
    }

    private static func zeroOverwriteNoFollow(path: String) {
        let fd = Darwin.open(path, O_WRONLY | O_NOFOLLOW)
        guard fd >= 0 else { return }
        defer { Darwin.close(fd) }
        var st = stat()
        guard Darwin.fstat(fd, &st) == 0, (st.st_mode & S_IFMT) == S_IFREG, st.st_size > 0 else {
            return
        }
        var remaining = Int(st.st_size)
        let chunk = [UInt8](repeating: 0, count: min(remaining, 4096))
        _ = Darwin.lseek(fd, 0, SEEK_SET)
        chunk.withUnsafeBytes { rawBuf in
            guard let base = rawBuf.baseAddress else { return }
            while remaining > 0 {
                let toWrite = min(remaining, rawBuf.count)
                let written = Darwin.write(fd, base, toWrite)
                if written <= 0 { break }
                remaining -= written
            }
        }
    }

    private static func probeUserPresenceACL() -> Bool {
        var cfError: Unmanaged<CFError>?
        let acl = SecAccessControlCreateWithFlags(
            kCFAllocatorDefault,
            kSecAttrAccessibleWhenPasscodeSetThisDeviceOnly,
            .userPresence,
            &cfError
        )
        _ = cfError?.takeRetainedValue()
        return acl != nil
    }

    private static func detectKeychainAccessGroup() -> String? {
        var code: SecCode?
        guard SecCodeCopySelf([], &code) == errSecSuccess, let secCode = code else {
            return nil
        }
        var staticCode: SecStaticCode?
        guard SecCodeCopyStaticCode(secCode, [], &staticCode) == errSecSuccess, let sCode = staticCode else {
            return nil
        }
        var infoCF: CFDictionary?
        guard SecCodeCopySigningInformation(sCode, SecCSFlags(rawValue: kSecCSSigningInformation), &infoCF) == errSecSuccess,
              let info = infoCF as? [String: Any],
              let entitlements = info[kSecCodeInfoEntitlementsDict as String] as? [String: Any] else {
            return nil
        }
        if let groups = entitlements["keychain-access-groups"] as? [String], let first = groups.first, !first.isEmpty {
            return first
        }
        if let appId = entitlements["com.apple.application-identifier"] as? String, !appId.isEmpty {
            return appId
        }
        return nil
    }
}
