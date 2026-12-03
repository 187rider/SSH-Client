import Foundation

enum SSHTraceCategory: String, CaseIterable, Sendable {
    case keyExchange = "Key Exchange"
    case auth = "Authentication"
    case connection = "Connection"
    case scp = "SCP"
    case sftp = "SFTP"
    case error = "Error"
    case publicKey = "Public Key"
    case socket = "Socket"
}

struct SSHTraceEntry: Identifiable, Sendable {
    let id = UUID()
    let timestamp: Date
    let category: SSHTraceCategory
    let message: String
}

@MainActor
final class SSHTraceLogService: ObservableObject {
    static let shared = SSHTraceLogService()

    @Published var entries: [SSHTraceEntry] = []

    private init() {}

    func log(_ category: SSHTraceCategory, _ message: String) {
        let settings = AppStore.shared.data.settings
        let enabled: Bool
        switch category {
        case .keyExchange: enabled = settings.traceKeyExchange
        case .auth: enabled = settings.traceAuth
        case .connection: enabled = settings.traceConnection
        case .scp: enabled = settings.traceSCP
        case .sftp: enabled = settings.traceSFTP
        case .error: enabled = settings.traceError
        case .publicKey: enabled = settings.tracePublicKey
        case .socket: enabled = settings.traceSocket
        }
        guard enabled else { return }
        entries.append(SSHTraceEntry(timestamp: Date(), category: category, message: message))
        if entries.count > 500 {
            entries.removeFirst(entries.count - 500)
        }
    }

    func clear() {
        entries.removeAll()
    }
}

struct BackupSnapshotItem: Identifiable, Hashable, Sendable {
    var id: URL { url }
    let url: URL
    let date: Date
    let sizeBytes: Int64
}

enum BackupSnapshotService {
    static func localBackupsDirectory() -> URL {
        let appSupport = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask).first
            ?? FileManager.default.homeDirectoryForCurrentUser.appendingPathComponent("Library/Application Support")
        let dir = appSupport
            .appendingPathComponent("SSHClient", isDirectory: true)
            .appendingPathComponent("Backups", isDirectory: true)
        try? FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        return dir
    }

    @MainActor
    static func createLocalBackup(store: AppStore) throws -> BackupSnapshotItem {
        let dir = localBackupsDirectory()
        let formatter = DateFormatter()
        formatter.dateFormat = "yyyyMMdd-HHmmss"
        let filename = "SSHClient-Backup-\(formatter.string(from: Date())).json"
        let fileURL = dir.appendingPathComponent(filename)
        try store.exportBackup(to: fileURL)

        let attrs = try? FileManager.default.attributesOfItem(atPath: fileURL.path)
        let size = (attrs?[.size] as? NSNumber)?.int64Value ?? 0
        let modDate = (attrs?[.modificationDate] as? Date) ?? Date()
        return BackupSnapshotItem(url: fileURL, date: modDate, sizeBytes: size)
    }

    static func listLocalBackups() -> [BackupSnapshotItem] {
        scanDirectory(localBackupsDirectory()).sorted { $0.date > $1.date }
    }

    static func deleteBackup(_ item: BackupSnapshotItem) {
        try? FileManager.default.removeItem(at: item.url)
    }

    private static func scanDirectory(_ dir: URL) -> [BackupSnapshotItem] {
        guard let urls = try? FileManager.default.contentsOfDirectory(
            at: dir,
            includingPropertiesForKeys: [.fileSizeKey, .contentModificationDateKey, .creationDateKey],
            options: [.skipsHiddenFiles]
        ) else {
            return []
        }

        return urls
            .filter { $0.pathExtension.lowercased() == "json" }
            .map { url in
                let values = try? url.resourceValues(forKeys: [.fileSizeKey, .contentModificationDateKey, .creationDateKey])
                let size = Int64(values?.fileSize ?? 0)
                let date = values?.contentModificationDate ?? values?.creationDate ?? Date.distantPast
                return BackupSnapshotItem(url: url, date: date, sizeBytes: size)
            }
    }
}
