@preconcurrency import Citadel
import Foundation
import NIOCore

struct DockerContainer: Identifiable, Hashable, Sendable {
    let id: String
    let name: String
    let image: String
    let status: String
    let state: String
    let ports: String

    var isRunning: Bool {
        state.lowercased() == "running"
    }
}

struct DockerImage: Identifiable, Hashable, Sendable {
    var id: String { imageId + ":" + tag }
    let repository: String
    let tag: String
    let imageId: String
    let size: String
    let createdSince: String
}

@MainActor
final class DockerController: ObservableObject, Identifiable {
    let id = UUID()
    let host: SSHHost
    let passwordOverride: String?

    @Published var isLoading = false
    @Published var isConnected = false
    @Published var errorMessage: String?
    @Published var containers: [DockerContainer] = []
    @Published var images: [DockerImage] = []
    @Published var logsText: String?
    @Published var logsTitle: String = ""

    nonisolated(unsafe) private var sshClient: SSHClient?
    private var ownsClient = true

    init(host: SSHHost, passwordOverride: String? = nil) {
        self.host = host
        self.passwordOverride = passwordOverride
    }

    func attach(sharedClient: SSHClient) {
        ownsClient = false
        sshClient = sharedClient
        isConnected = true
        isLoading = true
        errorMessage = nil
        Task.detached { [weak self] in
            await self?.refreshNow()
        }
    }

    func connectAndRefresh() {
        ownsClient = true
        isLoading = true
        errorMessage = nil
        let host = self.host
        let pwOverride = self.passwordOverride
        let allHosts = AppStore.shared.data.hosts
        let trustService = HostKeyTrustService.shared

        Task.detached { [weak self] in
            guard let self else { return }
            do {
                let client = try await SSHConnectionFactory.connect(
                    host: host,
                    passwordOverride: pwOverride,
                    allHosts: allHosts,
                    trustService: trustService
                )
                self.sshClient = client
                await MainActor.run { self.isConnected = true }
                await self.refreshNow()
            } catch {
                await MainActor.run {
                    self.isLoading = false
                    self.errorMessage = SSHErrorFormatter.describe(error)
                }
            }
        }
    }

    func disconnect() {
        let client = sshClient
        let shouldClose = ownsClient
        sshClient = nil
        isConnected = false
        if shouldClose, let client {
            Task { try? await client.close() }
        }
    }

    func refresh() {
        isLoading = true
        Task.detached { [weak self] in
            await self?.refreshNow()
        }
    }

    nonisolated private func refreshNow() async {
        guard !SecurityLockService.isCurrentlyLocked else {
            await MainActor.run { self.isLoading = false }
            return
        }
        guard let client = sshClient else { return }
        let bin = host.containerRuntime.rawValue
        let cmd = """
        if ! command -v \(bin) >/dev/null 2>&1; then
            echo "===ERROR==="
            echo "\(bin.capitalized) is not installed on this server."
            exit 0
        fi
        echo "===CONTAINERS==="
        \(bin) ps -a --format '{{json .}}' 2>&1 || true
        echo "===IMAGES==="
        \(bin) images --format '{{json .}}' 2>&1 || true
        """
        do {
            let buf = try await client.executeCommand(cmd)
            let raw = String(buffer: buf)
            let parsed = Self.parseOutput(raw)
            await MainActor.run {
                self.containers = parsed.containers
                self.images = parsed.images
                self.isLoading = false
                if let err = parsed.error {
                    self.errorMessage = err
                } else {
                    self.errorMessage = nil
                }
            }
        } catch {
            await MainActor.run {
                self.isLoading = false
                self.errorMessage = SSHErrorFormatter.describe(error)
            }
        }
    }

    private static let allowedActions: Set<String> = ["start", "stop", "restart", "rm -f"]

    /// Single centralized builder for container shell commands so no view can interpolate raw container IDs.
    nonisolated static func execCommand(runtime: ContainerRuntime, containerId: String) -> String? {
        guard ShellQuoting.isSafeDockerIdentifier(containerId) else { return nil }
        return "\(runtime.rawValue) exec -it \(ShellQuoting.quote(containerId)) sh"
    }

    func performAction(_ action: String, containerId: String) {
        guard !SecurityLockService.isCurrentlyLocked else {
            errorMessage = "SSH Client is locked."
            return
        }
        guard Self.allowedActions.contains(action),
              ShellQuoting.isSafeDockerIdentifier(containerId) else {
            errorMessage = "Rejected unsafe container action or identifier."
            return
        }
        isLoading = true
        let bin = host.containerRuntime.rawValue
        let quotedId = ShellQuoting.quote(containerId)
        Task.detached { [weak self] in
            guard let self, !SecurityLockService.isCurrentlyLocked, let client = self.sshClient else { return }
            do {
                _ = try await client.executeCommand("\(bin) \(action) \(quotedId)")
                await self.refreshNow()
            } catch {
                await MainActor.run {
                    self.isLoading = false
                    self.errorMessage = SSHErrorFormatter.describe(error)
                }
            }
        }
    }

    func fetchLogs(for container: DockerContainer) {
        guard !SecurityLockService.isCurrentlyLocked else {
            errorMessage = "SSH Client is locked."
            return
        }
        guard ShellQuoting.isSafeDockerIdentifier(container.id) else {
            errorMessage = "Rejected unsafe container identifier."
            return
        }
        logsTitle = "Logs · \(container.name)"
        logsText = "Loading logs…"
        let bin = host.containerRuntime.rawValue
        let quotedId = ShellQuoting.quote(container.id)
        Task.detached { [weak self] in
            guard !SecurityLockService.isCurrentlyLocked, let client = self?.sshClient else { return }
            do {
                let buf = try await client.executeCommand("\(bin) logs --tail 250 \(quotedId) 2>&1 || true")
                let text = String(buffer: buf)
                await MainActor.run {
                    self?.logsText = text.isEmpty ? "(No log output)" : text
                }
            } catch {
                await MainActor.run {
                    self?.logsText = "Error: \(SSHErrorFormatter.describe(error))"
                }
            }
        }
    }

    func inspectContainer(_ container: DockerContainer) {
        guard !SecurityLockService.isCurrentlyLocked else {
            errorMessage = "SSH Client is locked."
            return
        }
        guard ShellQuoting.isSafeDockerIdentifier(container.id) else {
            errorMessage = "Rejected unsafe container identifier."
            return
        }
        logsTitle = "Inspect · \(container.name)"
        logsText = "Inspecting…"
        let bin = host.containerRuntime.rawValue
        let quotedId = ShellQuoting.quote(container.id)
        Task.detached { [weak self] in
            guard !SecurityLockService.isCurrentlyLocked, let client = self?.sshClient else { return }
            do {
                let buf = try await client.executeCommand("\(bin) inspect \(quotedId) 2>&1 || true")
                let text = String(buffer: buf)
                await MainActor.run {
                    self?.logsText = text
                }
            } catch {
                await MainActor.run {
                    self?.logsText = "Error: \(SSHErrorFormatter.describe(error))"
                }
            }
        }
    }

    nonisolated private static func parseOutput(_ raw: String) -> (containers: [DockerContainer], images: [DockerImage], error: String?) {
        let sections = ServerMonitorController.splitSections(raw)
        if let explicitErr = sections["ERROR"]?.trimmingCharacters(in: .whitespacesAndNewlines), !explicitErr.isEmpty {
            return ([], [], explicitErr)
        }
        var containers: [DockerContainer] = []
        var images: [DockerImage] = []
        var errorLine: String?

        for line in (sections["CONTAINERS"] ?? "").components(separatedBy: .newlines) {
            let trimmed = line.trimmingCharacters(in: .whitespacesAndNewlines)
            if trimmed.isEmpty { continue }
            guard let data = trimmed.data(using: .utf8),
                  let obj = try? JSONSerialization.jsonObject(with: data) as? [String: Any] else {
                if errorLine == nil { errorLine = trimmed }
                continue
            }
            guard let rawId = obj["ID"] as? String,
                  ShellQuoting.isSafeDockerIdentifier(rawId) else {
                continue
            }
            containers.append(
                DockerContainer(
                    id: rawId,
                    name: obj["Names"] as? String ?? "container",
                    image: obj["Image"] as? String ?? "",
                    status: obj["Status"] as? String ?? "",
                    state: obj["State"] as? String ?? "",
                    ports: obj["Ports"] as? String ?? ""
                )
            )
        }

        for line in (sections["IMAGES"] ?? "").components(separatedBy: .newlines) {
            let trimmed = line.trimmingCharacters(in: .whitespacesAndNewlines)
            if trimmed.isEmpty { continue }
            guard let data = trimmed.data(using: .utf8),
                  let obj = try? JSONSerialization.jsonObject(with: data) as? [String: Any] else {
                continue
            }
            images.append(
                DockerImage(
                    repository: obj["Repository"] as? String ?? "<none>",
                    tag: obj["Tag"] as? String ?? "<none>",
                    imageId: obj["ID"] as? String ?? UUID().uuidString,
                    size: obj["Size"] as? String ?? "",
                    createdSince: obj["CreatedSince"] as? String ?? ""
                )
            )
        }

        if containers.isEmpty && images.isEmpty, let err = errorLine {
            let lower = err.lowercased()
            if lower.contains("permission denied") && lower.contains("docker") {
                return ([], [], "\(err) (Add this SSH user to the 'docker' group or connect as root.)")
            }
            return ([], [], err)
        }
        return (containers, images, nil)
    }
}
