import Foundation
@preconcurrency import Citadel

enum RailMode: String, Codable, CaseIterable, Identifiable, Sendable {
    case desktop = "Desktop"
    case terminal = "Terminal"
    case sftp = "SFTP"
    case docker = "Docker"

    var id: String { rawValue }

    var icon: String {
        switch self {
        case .desktop: return "desktopcomputer"
        case .terminal: return "terminal.fill"
        case .sftp: return "folder.fill"
        case .docker: return "shippingbox.fill"
        }
    }
}

enum SplitAxis: String, Codable, Sendable {
    case horizontal
    case vertical
}

indirect enum SplitNode: Identifiable, Sendable {
    case leaf(id: UUID, sessionId: UUID)
    case split(id: UUID, axis: SplitAxis, first: SplitNode, second: SplitNode)

    var id: UUID {
        switch self {
        case .leaf(let id, _): return id
        case .split(let id, _, _, _): return id
        }
    }

    var allSessionIds: [UUID] {
        switch self {
        case .leaf(_, let sid):
            return [sid]
        case .split(_, _, let first, let second):
            return first.allSessionIds + second.allSessionIds
        }
    }

    func contains(sessionId: UUID) -> Bool {
        switch self {
        case .leaf(_, let sid):
            return sid == sessionId
        case .split(_, _, let first, let second):
            return first.contains(sessionId: sessionId) || second.contains(sessionId: sessionId)
        }
    }

    func splitting(targetSessionId: UUID, newSessionId: UUID, axis: SplitAxis) -> SplitNode {
        switch self {
        case .leaf(let id, let sid):
            if sid == targetSessionId {
                return .split(
                    id: UUID(),
                    axis: axis,
                    first: .leaf(id: id, sessionId: sid),
                    second: .leaf(id: UUID(), sessionId: newSessionId)
                )
            }
            return self
        case .split(let id, let existingAxis, let first, let second):
            return .split(
                id: id,
                axis: existingAxis,
                first: first.splitting(targetSessionId: targetSessionId, newSessionId: newSessionId, axis: axis),
                second: second.splitting(targetSessionId: targetSessionId, newSessionId: newSessionId, axis: axis)
            )
        }
    }

    func removing(sessionId: UUID) -> SplitNode? {
        switch self {
        case .leaf(_, let sid):
            return sid == sessionId ? nil : self
        case .split(let id, let axis, let first, let second):
            let newFirst = first.removing(sessionId: sessionId)
            let newSecond = second.removing(sessionId: sessionId)
            switch (newFirst, newSecond) {
            case (nil, nil):
                return nil
            case (let f?, nil):
                return f
            case (nil, let s?):
                return s
            case (let f?, let s?):
                return .split(id: id, axis: axis, first: f, second: s)
            }
        }
    }
}

enum WorkspaceTabKind {
    case terminal(SplitNode)
    case sftp(SFTPController)
    case monitor(ServerMonitorController)
    case docker(DockerController)
}

@MainActor
final class WorkspaceTab: ObservableObject, Identifiable {
    let id: UUID
    @Published var title: String
    @Published var icon: String
    let host: SSHHost?
    @Published var kind: WorkspaceTabKind

    init(id: UUID = UUID(), title: String, icon: String, host: SSHHost?, kind: WorkspaceTabKind) {
        self.id = id
        self.title = title
        self.icon = icon
        self.host = host
        self.kind = kind
    }

    var terminalSessionIds: [UUID] {
        if case .terminal(let node) = kind {
            return node.allSessionIds
        }
        return []
    }
}

@MainActor
final class DesktopHostSession: ObservableObject, Identifiable {
    let id = UUID()
    @Published var host: SSHHost?
    let isLocal: Bool
    @Published var title: String
    @Published var terminalNode: SplitNode
    let secondaryTerminalId: UUID?
    let sftp: SFTPController?
    let monitor: ServerMonitorController?
    let docker: DockerController?
    nonisolated(unsafe) var sharedClient: SSHClient?
    private var connectTask: Task<Void, Never>?
    private var didStartDocker = false

    init(
        host: SSHHost?,
        isLocal: Bool,
        title: String,
        primarySessionId: UUID,
        secondarySessionId: UUID?,
        sftp: SFTPController?,
        monitor: ServerMonitorController?,
        docker: DockerController?
    ) {
        self.host = host
        self.isLocal = isLocal
        self.title = title
        self.terminalNode = .leaf(id: UUID(), sessionId: primarySessionId)
        self.secondaryTerminalId = secondarySessionId
        self.sftp = sftp
        self.monitor = monitor
        self.docker = docker
    }

    func setConnectTask(_ task: Task<Void, Never>) {
        connectTask?.cancel()
        connectTask = task
    }

    func closeSharedConnection() {
        connectTask?.cancel()
        connectTask = nil
        let client = sharedClient
        sharedClient = nil
        if let client {
            Task { try? await client.close() }
        }
    }

    func startDockerIfNeeded() {
        guard !didStartDocker, let docker else { return }
        didStartDocker = true
        if let sharedClient {
            docker.attach(sharedClient: sharedClient)
        } else {
            docker.connectAndRefresh()
        }
    }
}
