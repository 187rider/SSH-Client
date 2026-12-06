import AppKit
@preconcurrency import Citadel
import Foundation
import NIOCore
import SwiftUI

struct RemoteFileEntry: Identifiable, Hashable, Sendable {
    var id: String { fullPath }
    let name: String
    let fullPath: String
    let isDirectory: Bool
    let isSymlink: Bool
    let size: UInt64
    let permissions: UInt32
    let modifiedAt: Date?
    let longname: String

    var permissionsString: String {
        let mode = permissions & 0o7777
        let prefix = isDirectory ? "d" : (isSymlink ? "l" : "-")
        let chars: [Character] = [
            (mode & 0o400) != 0 ? "r" : "-",
            (mode & 0o200) != 0 ? "w" : "-",
            (mode & 0o100) != 0 ? "x" : "-",
            (mode & 0o040) != 0 ? "r" : "-",
            (mode & 0o020) != 0 ? "w" : "-",
            (mode & 0o010) != 0 ? "x" : "-",
            (mode & 0o004) != 0 ? "r" : "-",
            (mode & 0o002) != 0 ? "w" : "-",
            (mode & 0o001) != 0 ? "x" : "-",
        ]
        return prefix + String(chars)
    }

    var octalPermissions: String {
        String(format: "%03o", permissions & 0o777)
    }

    var iconName: String {
        if isDirectory { return "folder.fill" }
        if isSymlink { return "link" }
        let ext = (name as NSString).pathExtension.lowercased()
        switch ext {
        case "swift", "py", "js", "ts", "go", "rs", "c", "cpp", "h", "sh", "zsh":
            return "doc.text.fill"
        case "json", "yaml", "yml", "toml", "xml", "conf", "ini", "env":
            return "gearshape.2.fill"
        case "md", "txt", "log":
            return "doc.plaintext.fill"
        case "zip", "tar", "gz", "bz2", "xz":
            return "doc.zipper"
        case "png", "jpg", "jpeg", "gif", "webp", "svg":
            return "photo.fill"
        default:
            return "doc.fill"
        }
    }

    var iconColor: Color {
        if isDirectory { return .blue }
        if isSymlink { return .teal }
        let ext = (name as NSString).pathExtension.lowercased()
        switch ext {
        case "swift", "py", "js", "ts", "go", "rs", "c", "cpp", "h", "sh", "zsh":
            return .orange
        case "json", "yaml", "yml", "toml", "xml", "conf", "ini", "env":
            return .green
        case "zip", "tar", "gz", "bz2", "xz":
            return .purple
        case "png", "jpg", "jpeg", "gif", "webp", "svg":
            return .cyan
        default:
            return .secondary
        }
    }
}

struct TransferItem: Identifiable, Sendable {
    enum Direction: String { case upload = "Upload", download = "Download" }
    enum Status: Equatable {
        case paused
        case running
        case completed
        case failed(String)
    }

    let id = UUID()
    let name: String
    let direction: Direction
    var progress: Double
    var status: Status
}

enum SFTPViewMode: String, CaseIterable {
    case list = "List"
    case grid = "Grid"
    case tree = "Tree"
}

enum SFTPSortField: String, CaseIterable {
    case name = "Name"
    case size = "Size"
    case modified = "Modified"
}

@MainActor
final class SFTPController: ObservableObject, Identifiable {
    let id = UUID()
    let host: SSHHost
    let passwordOverride: String?

    @Published var isConnecting = false
    @Published var isConnected = false
    @Published var errorMessage: String?

    @Published var currentPath: String = "/"
    @Published var entries: [RemoteFileEntry] = []
    @Published var treeChildren: [String: [RemoteFileEntry]] = [:]
    @Published var transfers: [TransferItem] = []

    @Published var viewMode: SFTPViewMode = .list
    @Published var sortField: SFTPSortField = .name
    @Published var sortAscending: Bool = true
    @Published var showHidden: Bool = false
    @Published var searchQuery: String = ""

    @Published var editingFile: (path: String, content: String)?
    @Published var externalEditTempFile: (remotePath: String, localURL: URL)?

    private var backHistory: [String] = []
    private var forwardHistory: [String] = []
    private var pendingUploads: [UUID: (localURL: URL, directory: String)] = [:]
    private var pendingDownloads: [UUID: (entry: RemoteFileEntry, destination: URL)] = [:]

    nonisolated(unsafe) private var sshClient: SSHClient?
    nonisolated(unsafe) private var sftpClient: SFTPClient?
    private var ownsClient = true
    var onRequestReconnect: (() -> Void)?

    init(host: SSHHost, passwordOverride: String? = nil) {
        self.host = host
        self.passwordOverride = passwordOverride
        self.viewMode = (AppStore.shared.data.settings.sftpListStyle == "Card") ? .grid : .list
    }

    var canGoBack: Bool { !backHistory.isEmpty }
    var canGoForward: Bool { !forwardHistory.isEmpty }

    var displayedEntries: [RemoteFileEntry] {
        let filtered = entries.filter { entry in
            if !showHidden && entry.name.hasPrefix(".") { return false }
            if !searchQuery.isEmpty {
                return entry.name.localizedCaseInsensitiveContains(searchQuery)
            }
            return true
        }
        return filtered.sorted { lhs, rhs in
            if lhs.isDirectory != rhs.isDirectory {
                return lhs.isDirectory
            }
            let cmp: Bool
            switch sortField {
            case .name:
                cmp = lhs.name.localizedStandardCompare(rhs.name) == .orderedAscending
            case .size:
                cmp = lhs.size < rhs.size
            case .modified:
                cmp = (lhs.modifiedAt ?? .distantPast) < (rhs.modifiedAt ?? .distantPast)
            }
            return sortAscending ? cmp : !cmp
        }
    }

    // MARK: - Connection

    func attach(sharedClient: SSHClient) {
        ownsClient = false
        isConnecting = true
        errorMessage = nil
        sshClient = sharedClient
        let host = self.host

        Task.detached { [weak self] in
            guard let self else { return }
            do {
                let sftp = try await sharedClient.openSFTP()
                let initialRaw = host.defaultRemotePath.isEmpty ? "." : host.defaultRemotePath
                let resolved = (try? await sftp.getRealPath(atPath: initialRaw)) ?? "/"
                self.sftpClient = sftp

                await MainActor.run {
                    self.isConnecting = false
                    self.isConnected = true
                    self.currentPath = resolved
                    SSHTraceLogService.shared.log(.sftp, "SFTP opened at \(resolved) on \(host.host)")
                }
                try await self.loadDirectory(at: resolved)
            } catch {
                await MainActor.run {
                    let msg = SSHErrorFormatter.describe(error)
                    self.isConnecting = false
                    self.isConnected = false
                    self.errorMessage = msg
                    SSHTraceLogService.shared.log(.error, "SFTP attach failed: \(msg)")
                }
            }
        }
    }

    func connect() {
        if let onRequestReconnect, !ownsClient {
            onRequestReconnect()
            return
        }
        guard !isConnecting else { return }
        ownsClient = true
        isConnecting = true
        errorMessage = nil
        let allHosts = AppStore.shared.data.hosts
        let trustService = HostKeyTrustService.shared
        let host = self.host
        let pwOverride = self.passwordOverride

        Task.detached { [weak self] in
            guard let self else { return }
            do {
                let client = try await SSHConnectionFactory.connect(
                    host: host,
                    passwordOverride: pwOverride,
                    allHosts: allHosts,
                    trustService: trustService
                )
                let sftp = try await client.openSFTP()
                let initialRaw = host.defaultRemotePath.isEmpty ? "." : host.defaultRemotePath
                let resolved = (try? await sftp.getRealPath(atPath: initialRaw)) ?? "/"
                self.sshClient = client
                self.sftpClient = sftp

                await MainActor.run {
                    self.isConnecting = false
                    self.isConnected = true
                    self.currentPath = resolved
                    SSHTraceLogService.shared.log(.sftp, "SFTP opened at \(resolved) on \(host.host)")
                }
                try await self.loadDirectory(at: resolved)
            } catch {
                await MainActor.run {
                    let msg = SSHErrorFormatter.describe(error)
                    self.isConnecting = false
                    self.isConnected = false
                    self.errorMessage = msg
                    SSHTraceLogService.shared.log(.error, "SFTP attach failed: \(msg)")
                }
            }
        }
    }

    func disconnect() {
        let sftp = sftpClient
        let client = sshClient
        let shouldCloseClient = ownsClient
        sftpClient = nil
        sshClient = nil
        isConnected = false
        cleanupExternalEditTempDir()
        Task {
            try? await sftp?.close()
            if shouldCloseClient {
                try? await client?.close()
            }
        }
    }

    private func cleanupExternalEditTempDir() {
        if let prev = externalEditTempFile {
            let parent = prev.localURL.deletingLastPathComponent()
            if parent.lastPathComponent.hasPrefix("sshclient-edit-") {
                SSHKeyService.wipeAndRemoveDirectory(parent)
            } else {
                try? FileManager.default.removeItem(at: prev.localURL)
            }
            externalEditTempFile = nil
        }
    }

    // MARK: - Navigation

    func navigate(to path: String, recordHistory: Bool = true) {
        let normalized = normalizePath(path)
        if recordHistory && normalized != currentPath {
            backHistory.append(currentPath)
            forwardHistory.removeAll()
        }
        currentPath = normalized
        Task.detached { [weak self] in
            try? await self?.loadDirectory(at: normalized)
        }
    }

    func goUp() {
        let parent = (currentPath as NSString).deletingLastPathComponent
        navigate(to: parent.isEmpty ? "/" : parent)
    }

    func goBack() {
        guard let prev = backHistory.popLast() else { return }
        forwardHistory.append(currentPath)
        navigate(to: prev, recordHistory: false)
    }

    func goForward() {
        guard let next = forwardHistory.popLast() else { return }
        backHistory.append(currentPath)
        navigate(to: next, recordHistory: false)
    }

    func refresh() {
        let path = currentPath
        treeChildren.removeAll()
        Task.detached { [weak self] in
            try? await self?.loadDirectory(at: path)
        }
    }

    func loadTreeChildren(for path: String) {
        if treeChildren[path] != nil { return }
        Task.detached { [weak self] in
            guard let self, let sftp = self.sftpClient else { return }
            if let items = try? await self.fetchDirectoryEntries(at: path, sftp: sftp) {
                await MainActor.run {
                    self.treeChildren[path] = items
                }
            }
        }
    }

    func filteredSorted(_ source: [RemoteFileEntry]) -> [RemoteFileEntry] {
        let filtered = source.filter { entry in
            if !showHidden && entry.name.hasPrefix(".") { return false }
            if !searchQuery.isEmpty {
                return entry.name.localizedCaseInsensitiveContains(searchQuery)
            }
            return true
        }
        return filtered.sorted { lhs, rhs in
            if lhs.isDirectory != rhs.isDirectory {
                return lhs.isDirectory
            }
            let cmp: Bool
            switch sortField {
            case .name:
                cmp = lhs.name.localizedStandardCompare(rhs.name) == .orderedAscending
            case .size:
                cmp = lhs.size < rhs.size
            case .modified:
                cmp = (lhs.modifiedAt ?? .distantPast) < (rhs.modifiedAt ?? .distantPast)
            }
            return sortAscending ? cmp : !cmp
        }
    }

    nonisolated private func fetchDirectoryEntries(at path: String, sftp: SFTPClient) async throws -> [RemoteFileEntry] {
        let names = try await sftp.listDirectory(atPath: path)
        var parsed: [RemoteFileEntry] = []
        for nameMsg in names {
            for comp in nameMsg.components {
                if comp.filename == "." || comp.filename == ".." { continue }
                let perms = comp.attributes.permissions ?? 0
                let typeBits = perms & 0o170000
                let isDir = typeBits == 0o040000 || comp.longname.hasPrefix("d")
                let isLink = typeBits == 0o120000 || comp.longname.hasPrefix("l")
                let joined = path == "/" ? "/\(comp.filename)" : "\(path)/\(comp.filename)"
                parsed.append(
                    RemoteFileEntry(
                        name: comp.filename,
                        fullPath: joined,
                        isDirectory: isDir,
                        isSymlink: isLink,
                        size: comp.attributes.size ?? 0,
                        permissions: perms,
                        modifiedAt: comp.attributes.accessModificationTime?.modificationTime,
                        longname: comp.longname
                    )
                )
            }
        }
        return parsed
    }

    nonisolated private func loadDirectory(at path: String) async throws {
        guard !SecurityLockService.isCurrentlyLocked, let sftp = sftpClient else { return }
        do {
            let parsed = try await fetchDirectoryEntries(at: path, sftp: sftp)
            await MainActor.run {
                self.entries = parsed
                self.treeChildren[path] = parsed
                self.errorMessage = nil
            }
        } catch {
            await MainActor.run {
                self.errorMessage = error.localizedDescription
            }
        }
    }

    // MARK: - File Operations

    func createDirectory(name: String) {
        guard !SecurityLockService.isCurrentlyLocked else { return }
        let target = joinPath(currentPath, name)
        Task.detached { [weak self] in
            guard let self, let sftp = self.sftpClient else { return }
            do {
                try await sftp.createDirectory(atPath: target)
                try await self.loadDirectory(at: await MainActor.run { self.currentPath })
            } catch {
                await MainActor.run { self.errorMessage = error.localizedDescription }
            }
        }
    }

    func createEmptyFile(name: String) {
        guard !SecurityLockService.isCurrentlyLocked else { return }
        let target = joinPath(currentPath, name)
        Task.detached { [weak self] in
            guard let self, let sftp = self.sftpClient else { return }
            do {
                try await sftp.withFile(filePath: target, flags: [.write, .create, .truncate]) { _ in }
                try await self.loadDirectory(at: await MainActor.run { self.currentPath })
            } catch {
                await MainActor.run { self.errorMessage = error.localizedDescription }
            }
        }
    }

    func rename(entry: RemoteFileEntry, newName: String) {
        guard !SecurityLockService.isCurrentlyLocked else { return }
        let parent = (entry.fullPath as NSString).deletingLastPathComponent
        let dest = joinPath(parent.isEmpty ? "/" : parent, newName)
        Task.detached { [weak self] in
            guard let self, let sftp = self.sftpClient else { return }
            do {
                try await sftp.rename(at: entry.fullPath, to: dest)
                try await self.loadDirectory(at: await MainActor.run { self.currentPath })
            } catch {
                await MainActor.run { self.errorMessage = error.localizedDescription }
            }
        }
    }

    func chmod(entry: RemoteFileEntry, octal: String) {
        guard !SecurityLockService.isCurrentlyLocked else { return }
        guard let mode = UInt32(octal, radix: 8) else { return }
        Task.detached { [weak self] in
            guard let self, let sftp = self.sftpClient else { return }
            do {
                var attrs = SFTPFileAttributes.none
                attrs.permissions = mode
                try await sftp.setAttributes(at: entry.fullPath, to: attrs)
                try await self.loadDirectory(at: await MainActor.run { self.currentPath })
            } catch {
                await MainActor.run { self.errorMessage = error.localizedDescription }
            }
        }
    }

    func delete(entry: RemoteFileEntry, recursive: Bool = false) {
        guard !SecurityLockService.isCurrentlyLocked else { return }
        let trimmedPath = entry.fullPath.trimmingCharacters(in: .whitespacesAndNewlines)
        let dangerousPaths: Set<String> = ["", "/", ".", "..", "~", "~/"]
        guard !dangerousPaths.contains(trimmedPath) else {
            errorMessage = "Refused to delete protected path '\(trimmedPath)'."
            return
        }
        Task.detached { [weak self] in
            guard let self else { return }
            do {
                if recursive && entry.isDirectory, let client = self.sshClient {
                    let escaped = Self.shellQuote(trimmedPath)
                    _ = try await client.executeCommand("rm -rf -- \(escaped)")
                } else if let sftp = self.sftpClient {
                    if entry.isDirectory {
                        try await sftp.rmdir(at: trimmedPath)
                    } else {
                        try await sftp.remove(at: trimmedPath)
                    }
                }
                try await self.loadDirectory(at: await MainActor.run { self.currentPath })
            } catch {
                await MainActor.run { self.errorMessage = error.localizedDescription }
            }
        }
    }

    func compress(entry: RemoteFileEntry) {
        guard !SecurityLockService.isCurrentlyLocked else { return }
        Task.detached { [weak self] in
            guard let self, let client = self.sshClient else { return }
            let parent = (entry.fullPath as NSString).deletingLastPathComponent
            let safeEntry = entry.name.hasPrefix("-") ? "./\(entry.name)" : entry.name
            let archiveName = "\(safeEntry).tar.gz"
            let cmd = "cd -- \(Self.shellQuote(parent.isEmpty ? "/" : parent)) && tar -czf \(Self.shellQuote(archiveName)) -- \(Self.shellQuote(safeEntry))"
            do {
                _ = try await client.executeCommand(cmd)
                try await self.loadDirectory(at: await MainActor.run { self.currentPath })
            } catch {
                await MainActor.run { self.errorMessage = error.localizedDescription }
            }
        }
    }

    func decompress(entry: RemoteFileEntry) {
        guard !SecurityLockService.isCurrentlyLocked else { return }
        Task.detached { [weak self] in
            guard let self, let client = self.sshClient else { return }
            let parent = (entry.fullPath as NSString).deletingLastPathComponent
            let safeEntry = entry.name.hasPrefix("-") ? "./\(entry.name)" : entry.name
            let lower = entry.name.lowercased()
            let cmd: String
            if lower.hasSuffix(".zip") {
                cmd = "cd -- \(Self.shellQuote(parent.isEmpty ? "/" : parent)) && unzip -o -- \(Self.shellQuote(safeEntry))"
            } else {
                cmd = "cd -- \(Self.shellQuote(parent.isEmpty ? "/" : parent)) && tar -xf \(Self.shellQuote(safeEntry))"
            }
            do {
                _ = try await client.executeCommand(cmd)
                try await self.loadDirectory(at: await MainActor.run { self.currentPath })
            } catch {
                await MainActor.run { self.errorMessage = error.localizedDescription }
            }
        }
    }

    // MARK: - Text Editing (Inline & External)

    func openInlineEditor(for entry: RemoteFileEntry) {
        guard !SecurityLockService.isCurrentlyLocked else { return }
        Task.detached { [weak self] in
            guard let self, !SecurityLockService.isCurrentlyLocked, let sftp = self.sftpClient else { return }
            do {
                let buf = try await sftp.withFile(filePath: entry.fullPath, flags: .read) { file in
                    try await file.readAll()
                }
                let text = String(buffer: buf)
                await MainActor.run {
                    self.editingFile = (entry.fullPath, text)
                }
            } catch {
                await MainActor.run { self.errorMessage = error.localizedDescription }
            }
        }
    }

    func saveInlineEdit(path: String, content: String) {
        guard !SecurityLockService.isCurrentlyLocked else { return }
        Task.detached { [weak self] in
            guard let self, !SecurityLockService.isCurrentlyLocked, let sftp = self.sftpClient else { return }
            do {
                let data = Data(content.utf8)
                try await self.writeData(data, toRemotePath: path, sftp: sftp)
                try await self.loadDirectory(at: await MainActor.run { self.currentPath })
            } catch {
                await MainActor.run { self.errorMessage = error.localizedDescription }
            }
        }
    }

    func openInExternalEditor(for entry: RemoteFileEntry) {
        guard !SecurityLockService.isCurrentlyLocked else { return }
        cleanupExternalEditTempDir()
        Task.detached { [weak self] in
            guard let self, !SecurityLockService.isCurrentlyLocked, let sftp = self.sftpClient else { return }
            do {
                let buf = try await sftp.withFile(filePath: entry.fullPath, flags: .read) { file in
                    try await file.readAll()
                }
                let tempDir = try SSHKeyService.makeSecureTempDir(prefix: "sshclient-edit")
                let safeName = URL(fileURLWithPath: entry.name).lastPathComponent
                let tempURL = tempDir.appendingPathComponent(safeName.isEmpty ? "file" : safeName)
                try SSHKeyService.writeSecureFile(Data(buf.readableBytesView), to: tempURL, mode: 0o600)
                await MainActor.run {
                    self.externalEditTempFile = (entry.fullPath, tempURL)
                    let editorPath = AppStore.shared.data.settings.externalEditorPath.trimmingCharacters(in: .whitespacesAndNewlines)
                    if !editorPath.isEmpty, FileManager.default.fileExists(atPath: editorPath) {
                        NSWorkspace.shared.open(
                            [tempURL],
                            withApplicationAt: URL(fileURLWithPath: editorPath),
                            configuration: NSWorkspace.OpenConfiguration()
                        )
                    } else {
                        NSWorkspace.shared.open(tempURL)
                    }
                }
            } catch {
                await MainActor.run { self.errorMessage = error.localizedDescription }
            }
        }
    }

    func uploadExternalEditedFile() {
        guard !SecurityLockService.isCurrentlyLocked, let item = externalEditTempFile else { return }
        Task.detached { [weak self] in
            guard let self, !SecurityLockService.isCurrentlyLocked, let sftp = self.sftpClient else { return }
            do {
                let data = try Data(contentsOf: item.localURL)
                try await self.writeData(data, toRemotePath: item.remotePath, sftp: sftp)
                try await self.loadDirectory(at: await MainActor.run { self.currentPath })
            } catch {
                await MainActor.run { self.errorMessage = error.localizedDescription }
            }
        }
    }

    // MARK: - Upload / Download

    func uploadFiles(urls: [URL]) {
        guard !SecurityLockService.isCurrentlyLocked else { return }
        let autoStart = AppStore.shared.data.settings.sftpAutoStartTransfers
        for url in urls {
            if autoStart {
                uploadSingleFile(localURL: url, toDirectory: currentPath, existingTransferId: nil)
            } else {
                let item = TransferItem(name: url.lastPathComponent, direction: .upload, progress: 0, status: .paused)
                transfers.insert(item, at: 0)
                pendingUploads[item.id] = (url, currentPath)
            }
        }
    }

    func startTransfer(id: UUID) {
        guard !SecurityLockService.isCurrentlyLocked else { return }
        if let pending = pendingUploads.removeValue(forKey: id) {
            uploadSingleFile(localURL: pending.localURL, toDirectory: pending.directory, existingTransferId: id)
        } else if let pending = pendingDownloads.removeValue(forKey: id) {
            executeDownload(entry: pending.entry, to: pending.destination, existingTransferId: id)
        }
    }

    func startAllPendingTransfers() {
        let ids = transfers.filter { $0.status == .paused }.map(\.id)
        for id in ids {
            startTransfer(id: id)
        }
    }

    private func uploadSingleFile(localURL: URL, toDirectory dir: String, existingTransferId: UUID?) {
        let fileName = localURL.lastPathComponent
        let remotePath = joinPath(dir, fileName)
        let transferId: UUID
        if let existingTransferId {
            transferId = existingTransferId
            updateTransfer(id: transferId, progress: 0, status: .running)
        } else {
            let transfer = TransferItem(name: fileName, direction: .upload, progress: 0, status: .running)
            transfers.insert(transfer, at: 0)
            transferId = transfer.id
        }
        SSHTraceLogService.shared.log(.sftp, "Uploading \(fileName) → \(remotePath)")

        Task.detached { [weak self] in
            guard let self, let sftp = self.sftpClient else { return }
            do {
                let access = localURL.startAccessingSecurityScopedResource()
                defer { if access { localURL.stopAccessingSecurityScopedResource() } }
                let data = try Data(contentsOf: localURL)
                let total = max(1, data.count)
                let chunkSize = 65_536

                try await sftp.withFile(filePath: remotePath, flags: [.write, .create, .truncate]) { file in
                    var offset = 0
                    while offset < data.count {
                        let end = min(data.count, offset + chunkSize)
                        let chunk = data.subdata(in: offset..<end)
                        var buf = ByteBufferAllocator().buffer(capacity: chunk.count)
                        buf.writeBytes(chunk)
                        try await file.write(buf, at: UInt64(offset))
                        offset = end
                        let prog = Double(offset) / Double(total)
                        await MainActor.run {
                            self.updateTransfer(id: transferId, progress: prog, status: .running)
                        }
                    }
                }
                await MainActor.run {
                    self.updateTransfer(id: transferId, progress: 1.0, status: .completed)
                    SSHTraceLogService.shared.log(.sftp, "Uploaded \(remotePath)")
                }
                try await self.loadDirectory(at: await MainActor.run { self.currentPath })
            } catch {
                await MainActor.run {
                    self.updateTransfer(id: transferId, progress: 0, status: .failed(error.localizedDescription))
                    SSHTraceLogService.shared.log(.error, "Upload failed (\(remotePath)): \(error.localizedDescription)")
                }
            }
        }
    }

    func download(entry: RemoteFileEntry, to localURL: URL) {
        guard !SecurityLockService.isCurrentlyLocked else { return }
        if AppStore.shared.data.settings.sftpAutoStartTransfers {
            executeDownload(entry: entry, to: localURL, existingTransferId: nil)
        } else {
            let item = TransferItem(name: entry.name, direction: .download, progress: 0, status: .paused)
            transfers.insert(item, at: 0)
            pendingDownloads[item.id] = (entry, localURL)
        }
    }

    private func executeDownload(entry: RemoteFileEntry, to localURL: URL, existingTransferId: UUID?) {
        let transferId: UUID
        if let existingTransferId {
            transferId = existingTransferId
            updateTransfer(id: transferId, progress: 0, status: .running)
        } else {
            let transfer = TransferItem(name: entry.name, direction: .download, progress: 0, status: .running)
            transfers.insert(transfer, at: 0)
            transferId = transfer.id
        }
        SSHTraceLogService.shared.log(.sftp, "Downloading \(entry.fullPath)")

        Task.detached { [weak self] in
            guard let self, let sftp = self.sftpClient else { return }
            do {
                let access = localURL.startAccessingSecurityScopedResource()
                defer { if access { localURL.stopAccessingSecurityScopedResource() } }

                let buf = try await sftp.withFile(filePath: entry.fullPath, flags: .read) { file in
                    try await file.readAll()
                }
                try Data(buf.readableBytesView).write(to: localURL, options: .atomic)
                await MainActor.run {
                    self.updateTransfer(id: transferId, progress: 1.0, status: .completed)
                    SSHTraceLogService.shared.log(.sftp, "Downloaded \(entry.fullPath)")
                }
            } catch {
                await MainActor.run {
                    self.updateTransfer(id: transferId, progress: 0, status: .failed(error.localizedDescription))
                    SSHTraceLogService.shared.log(.error, "Download failed (\(entry.fullPath)): \(error.localizedDescription)")
                }
            }
        }
    }

    private func updateTransfer(id: UUID, progress: Double, status: TransferItem.Status) {
        if let idx = transfers.firstIndex(where: { $0.id == id }) {
            transfers[idx].progress = progress
            transfers[idx].status = status
        }
    }

    nonisolated private func writeData(_ data: Data, toRemotePath path: String, sftp: SFTPClient) async throws {
        let chunkSize = 65_536
        try await sftp.withFile(filePath: path, flags: [.write, .create, .truncate]) { file in
            if data.isEmpty { return }
            var offset = 0
            while offset < data.count {
                let end = min(data.count, offset + chunkSize)
                var buf = ByteBufferAllocator().buffer(capacity: end - offset)
                buf.writeBytes(data[offset..<end])
                try await file.write(buf, at: UInt64(offset))
                offset = end
            }
        }
    }

    // MARK: - Path Helpers

    private func joinPath(_ base: String, _ component: String) -> String {
        if base == "/" { return "/\(component)" }
        return base.hasSuffix("/") ? base + component : "\(base)/\(component)"
    }

    private func normalizePath(_ path: String) -> String {
        let p = (path as NSString).standardizingPath
        return p.isEmpty ? "/" : p
    }

    nonisolated private static func shellQuote(_ value: String) -> String {
        ShellQuoting.quote(value)
    }
}
