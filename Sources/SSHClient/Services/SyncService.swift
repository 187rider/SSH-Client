import Foundation

@MainActor
final class SyncService: ObservableObject {
    static let shared = SyncService()

    @Published var lastSyncStatus: String = "Not synced yet"
    @Published var lastSyncDate: Date?

    private let syncFilename = "SSHClient-Sync.json"

    private init() {}

    static var defaultICloudFolderPath: String? {
        let iCloudRoot = FileManager.default.homeDirectoryForCurrentUser
            .appendingPathComponent("Library/Mobile Documents/com~apple~CloudDocs", isDirectory: true)
        var isDir: ObjCBool = false
        if FileManager.default.fileExists(atPath: iCloudRoot.path, isDirectory: &isDir), isDir.boolValue {
            return iCloudRoot.appendingPathComponent("SSHClient", isDirectory: true).path
        }
        return nil
    }

    func pushState(data: AppData, folderPath: String) {
        let folderURL = URL(fileURLWithPath: folderPath, isDirectory: true)
        do {
            try FileManager.default.createDirectory(at: folderURL, withIntermediateDirectories: true)
            let fileURL = folderURL.appendingPathComponent(syncFilename)
            let encoder = JSONEncoder()
            encoder.outputFormatting = [.prettyPrinted, .sortedKeys]
            let payload = try encoder.encode(data)
            try payload.write(to: fileURL, options: .atomic)
            lastSyncDate = Date()
            lastSyncStatus = "Synced to \(folderURL.lastPathComponent) at \(Date().formatted(date: .omitted, time: .shortened))"
        } catch {
            lastSyncStatus = "Sync error: \(error.localizedDescription)"
        }
    }

    func syncNow(store: AppStore) {
        let folderPath = store.data.settings.syncFolderPath
        guard !folderPath.isEmpty else {
            lastSyncStatus = "Select a sync folder first."
            return
        }
        let folderURL = URL(fileURLWithPath: folderPath, isDirectory: true)
        let fileURL = folderURL.appendingPathComponent(syncFilename)

        if FileManager.default.fileExists(atPath: fileURL.path) {
            do {
                let attrs = try FileManager.default.attributesOfItem(atPath: fileURL.path)
                let size = (attrs[.size] as? NSNumber)?.int64Value ?? 0
                guard size <= 10 * 1024 * 1024 else {
                    lastSyncStatus = "Sync error: file exceeds 10 MB limit."
                    return
                }
                let remoteMod = attrs[.modificationDate] as? Date ?? .distantPast
                if let last = lastSyncDate, remoteMod > last {
                    let raw = try Data(contentsOf: fileURL)
                    let decoded = try JSONDecoder().decode(AppData.self, from: raw)
                    applyPulledStateSafely(decoded, to: store)
                    lastSyncDate = Date()
                    lastSyncStatus = "Pulled newer state from \(folderURL.lastPathComponent)"
                    return
                }
            } catch {
                lastSyncStatus = "Sync read error: \(error.localizedDescription)"
                return
            }
        }
        pushState(data: store.data, folderPath: folderPath)
    }

    func pullFromFolder(store: AppStore) {
        let folderPath = store.data.settings.syncFolderPath
        guard !folderPath.isEmpty else { return }
        let fileURL = URL(fileURLWithPath: folderPath, isDirectory: true).appendingPathComponent(syncFilename)
        do {
            let attrs = try FileManager.default.attributesOfItem(atPath: fileURL.path)
            let size = (attrs[.size] as? NSNumber)?.int64Value ?? 0
            guard size <= 10 * 1024 * 1024 else {
                lastSyncStatus = "Pull failed: sync file exceeds 10 MB limit."
                return
            }
            let raw = try Data(contentsOf: fileURL)
            let decoded = try JSONDecoder().decode(AppData.self, from: raw)
            applyPulledStateSafely(decoded, to: store)
            lastSyncDate = Date()
            lastSyncStatus = "Restored from sync file."
        } catch {
            lastSyncStatus = "Pull failed: \(error.localizedDescription)"
        }
    }

    /// Prevents an untrusted sync file from silently replacing existing pinned SSH host keys.
    private func applyPulledStateSafely(_ incoming: AppData, to store: AppStore) {
        var merged = incoming
        let existingPins = Dictionary(uniqueKeysWithValues: store.data.knownHosts.map { ($0.hostPort, $0) })
        var safeKnownHosts = store.data.knownHosts
        for entry in incoming.knownHosts where existingPins[entry.hostPort] == nil {
            safeKnownHosts.append(entry)
        }
        merged.knownHosts = safeKnownHosts

        store.suppressAutoSync = true
        store.data = merged
        store.persistNow()
        store.suppressAutoSync = false
    }
}
