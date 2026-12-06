import Foundation
import SwiftUI

@MainActor
final class AppStore: ObservableObject {
    static let shared = AppStore()

    @Published var data: AppData {
        didSet { scheduleSave() }
    }

    private let stateURL: URL
    private var saveWorkItem: DispatchWorkItem?
    var suppressAutoSync = false

    private init() {
        let appSupport = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask).first
            ?? FileManager.default.homeDirectoryForCurrentUser.appendingPathComponent("Library/Application Support")
        let dir = appSupport.appendingPathComponent("SSHClient", isDirectory: true)
        try? FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        self.stateURL = dir.appendingPathComponent("state.json")

        if let raw = try? Data(contentsOf: stateURL),
           let decoded = try? JSONDecoder().decode(AppData.self, from: raw) {
            self.data = decoded
            migrateKeysToKeychainEntriesIfNeeded()
        } else {
            self.data = Self.defaultData()
            persistNow()
        }
    }

    private static func defaultData() -> AppData {
        let prodGroup = HostGroup(name: "Production", icon: "cloud.fill", colorHex: "#5AD89B")
        let devGroup = HostGroup(name: "Development", icon: "hammer.fill", colorHex: "#62A8FF")
        let snippets = [
            CommandSnippet(name: "System Info", command: "uname -a && uptime && df -h", category: "System"),
            CommandSnippet(name: "Top Processes", command: "ps aux --sort=-%cpu | head -n 20", category: "System"),
            CommandSnippet(name: "Listening Ports", command: "ss -tulpn || netstat -tulpn", category: "Network"),
            CommandSnippet(name: "Docker Containers", command: "docker ps -a", category: "Docker"),
            CommandSnippet(name: "Tail Auth Log", command: "sudo tail -n 50 /var/log/auth.log || sudo journalctl -u ssh -n 50", category: "Logs"),
        ]
        return AppData(groups: [prodGroup, devGroup], snippets: snippets)
    }

    // MARK: - Persistence

    private func scheduleSave() {
        saveWorkItem?.cancel()
        let item = DispatchWorkItem { [weak self] in
            self?.persistNow()
        }
        saveWorkItem = item
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.15, execute: item)
    }

    func persistNow() {
        let stdEncoder = JSONEncoder()
        stdEncoder.outputFormatting = [.prettyPrinted]
        guard let encoded = try? stdEncoder.encode(data) else { return }
        try? encoded.write(to: stateURL, options: .atomic)
        if !suppressAutoSync && data.settings.autoSyncEnabled && !data.settings.syncFolderPath.isEmpty {
            SyncService.shared.pushState(data: data, folderPath: data.settings.syncFolderPath)
        }
    }

    // MARK: - Host CRUD

    @discardableResult
    func addHost(_ host: SSHHost, password: String? = nil) -> Bool {
        if let password, !password.isEmpty {
            guard KeychainService.shared.saveHostPassword(password, for: host.id) else {
                return false
            }
        }
        data.hosts.append(host)
        persistNow()
        return true
    }

    @discardableResult
    func updateHost(_ host: SSHHost, password: String? = nil) -> Bool {
        if let password {
            if password.isEmpty {
                KeychainService.shared.deleteHostPassword(for: host.id)
            } else {
                guard KeychainService.shared.saveHostPassword(password, for: host.id) else {
                    return false
                }
            }
        }
        if let idx = data.hosts.firstIndex(where: { $0.id == host.id }) {
            data.hosts[idx] = host
        } else {
            data.hosts.append(host)
        }
        persistNow()
        return true
    }

    func deleteHost(_ host: SSHHost) {
        data.hosts.removeAll { $0.id == host.id }
        data.portForwards.removeAll { $0.hostId == host.id }
        KeychainService.shared.deleteAllHostSecrets(for: host.id)
    }

    func markConnected(hostId: UUID) {
        if let idx = data.hosts.firstIndex(where: { $0.id == hostId }) {
            data.hosts[idx].lastConnectedAt = Date()
        }
    }

    func host(by id: UUID?) -> SSHHost? {
        guard let id else { return nil }
        return data.hosts.first { $0.id == id }
    }

    // MARK: - Groups

    func addGroup(_ group: HostGroup) {
        data.groups.append(group)
    }

    func deleteGroup(_ group: HostGroup) {
        data.groups.removeAll { $0.id == group.id }
        for i in data.hosts.indices where data.hosts[i].groupId == group.id {
            data.hosts[i].groupId = nil
        }
    }

    // MARK: - Keys

    @discardableResult
    func addKey(_ key: SSHKeyItem, privateKey: String, passphrase: String?) -> Bool {
        guard KeychainService.shared.savePrivateKey(privateKey, passphrase: passphrase, for: key.id),
              KeychainService.shared.saveKeychainEntrySecrets(
                password: nil,
                privateKey: privateKey,
                publicKey: key.publicKey,
                passphrase: passphrase,
                for: key.id
              ) else {
            return false
        }
        data.keys.append(key)
        if !data.keychainEntries.contains(where: { $0.id == key.id }) {
            let entry = KeychainEntry(
                id: key.id,
                name: key.name,
                username: "",
                authKind: .publicKey,
                publicKey: key.publicKey,
                fingerprint: key.fingerprint,
                hasPassphrase: key.hasPassphrase,
                createdAt: key.createdAt
            )
            data.keychainEntries.append(entry)
        }
        persistNow()
        return true
    }

    func deleteKey(_ key: SSHKeyItem) {
        data.keys.removeAll { $0.id == key.id }
        KeychainService.shared.deletePrivateKey(for: key.id)
        data.keychainEntries.removeAll { $0.id == key.id }
        for i in data.hosts.indices where data.hosts[i].keychainEntryId == key.id {
            data.hosts[i].keychainEntryId = nil
            data.hosts[i].useKeychainAccess = false
        }
        KeychainService.shared.deleteKeychainEntrySecrets(for: key.id)
        persistNow()
    }

    // MARK: - Keychain Vault Entries

    @discardableResult
    func addKeychainEntry(_ entry: KeychainEntry, password: String?, privateKey: String?, passphrase: String?) -> Bool {
        guard KeychainService.shared.saveKeychainEntrySecrets(
            password: password,
            privateKey: privateKey,
            publicKey: entry.publicKey,
            passphrase: passphrase,
            for: entry.id
        ) else {
            return false
        }
        data.keychainEntries.append(entry)
        persistNow()
        return true
    }

    @discardableResult
    func updateKeychainEntry(_ entry: KeychainEntry, password: String?, privateKey: String?, passphrase: String?) -> Bool {
        guard KeychainService.shared.saveKeychainEntrySecrets(
            password: password,
            privateKey: privateKey,
            publicKey: entry.publicKey,
            passphrase: passphrase,
            for: entry.id
        ) else {
            return false
        }
        if let idx = data.keychainEntries.firstIndex(where: { $0.id == entry.id }) {
            data.keychainEntries[idx] = entry
        } else {
            data.keychainEntries.append(entry)
        }
        persistNow()
        return true
    }

    func deleteKeychainEntry(_ entry: KeychainEntry) {
        data.keychainEntries.removeAll { $0.id == entry.id }
        data.keys.removeAll { $0.id == entry.id }
        for i in data.hosts.indices where data.hosts[i].keychainEntryId == entry.id {
            data.hosts[i].keychainEntryId = nil
            data.hosts[i].useKeychainAccess = false
        }
        KeychainService.shared.deleteKeychainEntrySecrets(for: entry.id)
        KeychainService.shared.deletePrivateKey(for: entry.id)
        persistNow()
    }

    func keychainEntry(by id: UUID?) -> KeychainEntry? {
        guard let id else { return nil }
        return data.keychainEntries.first { $0.id == id }
    }

    private func migrateKeysToKeychainEntriesIfNeeded() {
        var changed = false
        for key in data.keys where !data.keychainEntries.contains(where: { $0.id == key.id }) {
            let entry = KeychainEntry(
                id: key.id,
                name: key.name,
                username: "",
                authKind: .publicKey,
                publicKey: key.publicKey,
                fingerprint: key.fingerprint,
                hasPassphrase: key.hasPassphrase,
                createdAt: key.createdAt
            )
            data.keychainEntries.append(entry)
            if let pair = KeychainService.shared.loadPrivateKey(for: key.id) {
                KeychainService.shared.saveKeychainEntrySecrets(
                    password: nil,
                    privateKey: pair.privateKey,
                    publicKey: key.publicKey,
                    passphrase: pair.passphrase,
                    for: key.id
                )
            }
            changed = true
        }
        if changed {
            persistNow()
        }
    }

    // MARK: - Known Hosts

    func trustHostKey(_ entry: KnownHostEntry) {
        data.knownHosts.removeAll { $0.hostPort == entry.hostPort }
        data.knownHosts.append(entry)
    }

    func removeKnownHost(_ entry: KnownHostEntry) {
        data.knownHosts.removeAll { $0.hostPort == entry.hostPort }
    }

    // MARK: - Backup & Restore (AES-256-GCM Encrypted)

    /// Exports an encrypted `.sshcbak` backup using either the per-vault Keychain Recovery Key
    /// or a user-chosen passphrase (PBKDF2-HMAC-SHA256 600k + AES-256-GCM).
    func exportBackup(to url: URL, passphrase: String? = nil) throws {
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.sortedKeys]
        let plaintext = try encoder.encode(data)
        let encrypted: Data
        if let passphrase, !passphrase.isEmpty {
            encrypted = try BackupCryptoService.encryptWithPassphrase(plaintext, passphrase: passphrase)
        } else {
            encrypted = try BackupCryptoService.encryptWithRecoveryKey(plaintext)
        }
        try BackupCryptoService.writeProtectedBackup(encrypted, to: url)
    }

    /// Restores from an encrypted `.sshcbak` backup (or legacy plaintext `.json` backup).
    /// Throws `.needsRecoveryKey` or `.needsPassphrase` if decryption requires user-supplied credentials.
    func importBackup(from url: URL, secret: String? = nil) throws {
        let raw = try Data(contentsOf: url)
        guard raw.count <= 20 * 1024 * 1024 else {
            throw BackupCryptoError.fileTooLarge
        }
        let jsonData: Data
        if BackupCryptoService.isEncryptedEnvelope(raw) {
            jsonData = try BackupCryptoService.decrypt(raw, overrideSecret: secret)
        } else {
            jsonData = raw
        }
        let decoded = try JSONDecoder().decode(AppData.self, from: jsonData)
        self.data = decoded
        persistNow()
    }

    // MARK: - ~/.ssh/config Importer

    @discardableResult
    func importSSHConfig() -> Int {
        let configURL = FileManager.default.homeDirectoryForCurrentUser.appendingPathComponent(".ssh/config")
        guard let content = try? String(contentsOf: configURL, encoding: .utf8) else { return 0 }

        struct Draft {
            var alias: String
            var hostName: String?
            var user: String?
            var port: Int = 22
            var identityFile: String?
        }

        var drafts: [Draft] = []
        var current: Draft?

        for rawLine in content.components(separatedBy: .newlines) {
            let stripped = rawLine.split(separator: "#", maxSplits: 1, omittingEmptySubsequences: false).first.map(String.init) ?? ""
            let line = stripped.trimmingCharacters(in: .whitespacesAndNewlines)
            if line.isEmpty { continue }

            let parts = line.split(maxSplits: 1, whereSeparator: { $0 == " " || $0 == "\t" || $0 == "=" })
            guard parts.count == 2 else { continue }
            let key = parts[0].lowercased()
            let val = parts[1].trimmingCharacters(in: .whitespacesAndNewlines)

            if key == "host" {
                if let c = current { drafts.append(c) }
                let firstAlias = val.split(separator: " ").first.map(String.init) ?? val
                if firstAlias.contains("*") || firstAlias.contains("?") {
                    current = nil
                } else {
                    current = Draft(alias: firstAlias)
                }
            } else if current != nil {
                switch key {
                case "hostname":
                    current?.hostName = val
                case "user":
                    current?.user = val
                case "port":
                    if let p = Int(val) { current?.port = p }
                case "identityfile":
                    let expanded = (val as NSString).expandingTildeInPath
                    current?.identityFile = expanded
                default:
                    break
                }
            }
        }
        if let c = current { drafts.append(c) }

        var imported = 0
        for d in drafts {
            let targetHost = d.hostName ?? d.alias
            let exists = data.hosts.contains { $0.host == targetHost && $0.port == d.port && $0.username == (d.user ?? NSUserName()) }
            if exists { continue }

            let auth: AuthType = d.identityFile.map { .keyFile($0) } ?? .password
            let host = SSHHost(
                name: d.alias,
                host: targetHost,
                port: d.port,
                username: d.user ?? NSUserName(),
                authType: auth,
                remark: "Imported from ~/.ssh/config"
            )
            data.hosts.append(host)
            imported += 1
        }
        return imported
    }
}
