import Foundation
import SwiftUI

enum SidebarSection: String, CaseIterable, Identifiable {
    case hosts = "Hosts"
    case keys = "Keys"
    case tunnels = "Tunnels"
    case snippets = "Snippets"
    case tools = "Tools"
    case settings = "Settings"

    var id: String { rawValue }

    var icon: String {
        switch self {
        case .hosts: return "server.rack"
        case .keys: return "key.fill"
        case .tunnels: return "arrow.left.arrow.right.circle.fill"
        case .snippets: return "text.insert"
        case .tools: return "wrench.and.screwdriver.fill"
        case .settings: return "gearshape.fill"
        }
    }
}

@MainActor
final class WorkspaceManager: ObservableObject {
    static let shared = WorkspaceManager()
    private static let railModeDefaultsKey = "com.187rider.ssh-client.lastRailMode"

    @Published var railMode: RailMode = .desktop {
        didSet {
            guard railMode != oldValue else { return }
            Self.persistRailMode(railMode)
        }
    }
    @Published var desktopSessions: [DesktopHostSession] = []
    @Published var activeDesktopSessionId: UUID?

    @Published var isShowingHome: Bool = true
    @Published var selectedSection: SidebarSection = .hosts
    @Published var selectedGroupFilter: UUID? = nil

    @Published var tabs: [WorkspaceTab] = []
    @Published var activeTabId: UUID?
    @Published var focusedSessionId: UUID?
    @Published var sessions: [UUID: TerminalSession] = [:]

    @Published var broadcastEnabled: Bool = false
    @Published var showSnippetsDrawer: Bool = false
    @Published var showSearchBar: Bool = false

    private init() {
        if let savedRaw = UserDefaults.standard.string(forKey: Self.railModeDefaultsKey),
           let restored = RailMode(rawValue: savedRaw) {
            self.railMode = restored
        } else {
            self.railMode = AppStore.shared.data.settings.lastRailMode
        }
    }

    private static func persistRailMode(_ mode: RailMode) {
        UserDefaults.standard.set(mode.rawValue, forKey: railModeDefaultsKey)
        UserDefaults.standard.synchronize()
        if AppStore.shared.data.settings.lastRailMode != mode {
            AppStore.shared.data.settings.lastRailMode = mode
            AppStore.shared.persistNow()
        }
    }

    var activeDesktopSession: DesktopHostSession? {
        if let activeDesktopSessionId, let match = desktopSessions.first(where: { $0.id == activeDesktopSessionId }) {
            return match
        }
        return desktopSessions.first
    }

    var activeTab: WorkspaceTab? {
        guard let activeTabId else { return tabs.first }
        return tabs.first { $0.id == activeTabId }
    }

    var focusedSession: TerminalSession? {
        if let focusedSessionId, let s = sessions[focusedSessionId] {
            return s
        }
        if let firstId = activeDesktopSession?.terminalNode.allSessionIds.first {
            return sessions[firstId]
        }
        if let firstId = activeTab?.terminalSessionIds.first {
            return sessions[firstId]
        }
        return nil
    }

    func isHostConnected(_ hostId: UUID) -> Bool {
        desktopSessions.contains { ds in
            guard ds.host?.id == hostId else { return false }
            return ds.terminalNode.allSessionIds.contains { sessions[$0]?.state == .connected }
        }
    }

    // MARK: - Unified Desktop Session (Terminal + Bottom SFTP + Right Monitor + Docker)

    @discardableResult
    func openDesktopSession(
        for host: SSHHost,
        passwordOverride: String? = nil,
        initialCommand: String? = nil,
        switchToMode: RailMode? = nil
    ) -> DesktopHostSession {
        if let existing = desktopSessions.first(where: { $0.host?.id == host.id }), initialCommand == nil {
            let latest = AppStore.shared.data.hosts.first(where: { $0.id == host.id }) ?? host
            existing.host = latest
            existing.title = latest.displayTitle
            activeDesktopSessionId = existing.id
            focusedSessionId = existing.terminalNode.allSessionIds.first
            if let mode = switchToMode { railMode = mode }
            if railMode == .docker { existing.startDockerIfNeeded() }
            if let primary = existing.terminalNode.allSessionIds.first.flatMap({ sessions[$0] }) {
                switch primary.state {
                case .failed, .disconnected:
                    connectDesktopSharedSession(existing, passwordOverride: passwordOverride)
                default:
                    break
                }
            }
            return existing
        }

        let primary = createSession(
            host: host,
            isLocal: false,
            passwordOverride: passwordOverride,
            initialCommand: initialCommand
        )
        let secondary = createSession(
            host: host,
            isLocal: false,
            passwordOverride: passwordOverride,
            initialCommand: nil
        )
        let sftp = SFTPController(host: host, passwordOverride: passwordOverride)
        let monitor = ServerMonitorController(host: host, passwordOverride: passwordOverride)
        let docker = DockerController(host: host, passwordOverride: passwordOverride)

        let desktop = DesktopHostSession(
            host: host,
            isLocal: false,
            title: host.displayTitle,
            primarySessionId: primary.id,
            secondarySessionId: secondary.id,
            sftp: sftp,
            monitor: monitor,
            docker: docker
        )

        desktopSessions.append(desktop)
        activeDesktopSessionId = desktop.id
        focusedSessionId = primary.id
        if let mode = switchToMode {
            railMode = mode
        }

        primary.onRequestReconnect = { [weak self, weak desktop] in
            guard let self, let desktop else { return }
            self.connectDesktopSharedSession(desktop, passwordOverride: passwordOverride)
        }
        sftp.onRequestReconnect = { [weak self, weak desktop] in
            guard let self, let desktop else { return }
            self.connectDesktopSharedSession(desktop, passwordOverride: passwordOverride)
        }

        connectDesktopSharedSession(desktop, passwordOverride: passwordOverride)
        if railMode == .docker {
            desktop.startDockerIfNeeded()
        }
        return desktop
    }

    private func connectDesktopSharedSession(_ desktop: DesktopHostSession, passwordOverride: String?) {
        guard !SecurityLockService.isCurrentlyLocked else { return }
        guard let oldHost = desktop.host else { return }
        let host = AppStore.shared.data.hosts.first(where: { $0.id == oldHost.id }) ?? oldHost
        desktop.host = host
        desktop.title = host.displayTitle
        let primary = desktop.terminalNode.allSessionIds.first.flatMap { sessions[$0] }
        primary?.markConnecting()
        desktop.sftp?.isConnecting = true
        desktop.sftp?.errorMessage = nil
        desktop.monitor?.isConnecting = true
        desktop.monitor?.errorMessage = nil

        let allHosts = AppStore.shared.data.hosts
        let trustService = HostKeyTrustService.shared

        let task = Task { [weak desktop] in
            guard let desktop else { return }
            do {
                let client = try await SSHConnectionFactory.connect(
                    host: host,
                    passwordOverride: passwordOverride,
                    allHosts: allHosts,
                    trustService: trustService
                )
                if Task.isCancelled {
                    try? await client.close()
                    return
                }
                desktop.sharedClient = client
                AppStore.shared.markConnected(hostId: host.id)
                SoundFeedbackService.play(.success)

                if let primary {
                    primary.attach(sharedClient: client) { [weak desktop] in
                        guard let desktop, desktop.sharedClient === client else { return }
                        desktop.sftp?.attach(sharedClient: client)
                        desktop.monitor?.attach(sharedClient: client)
                    }
                } else {
                    desktop.sftp?.attach(sharedClient: client)
                    desktop.monitor?.attach(sharedClient: client)
                }
            } catch is CancellationError {
                // ignore
            } catch {
                let msg = SSHErrorFormatter.describe(error)
                primary?.markFailed(msg)
                desktop.sftp?.isConnecting = false
                desktop.sftp?.isConnected = false
                desktop.sftp?.errorMessage = msg
                desktop.monitor?.isConnecting = false
                desktop.monitor?.isRunning = false
                desktop.monitor?.errorMessage = msg
                SoundFeedbackService.play(.error)
            }
        }
        desktop.setConnectTask(task)
    }

    @discardableResult
    func openLocalDesktopSession(initialCommand: String? = nil) -> DesktopHostSession {
        let primary = createSession(host: nil, isLocal: true, passwordOverride: nil, initialCommand: initialCommand)
        let desktop = DesktopHostSession(
            host: nil,
            isLocal: true,
            title: "Local Shell",
            primarySessionId: primary.id,
            secondarySessionId: nil,
            sftp: nil,
            monitor: nil,
            docker: nil
        )
        desktopSessions.append(desktop)
        activeDesktopSessionId = desktop.id
        focusedSessionId = primary.id
        primary.start()
        return desktop
    }

    func selectDesktopSession(_ desktop: DesktopHostSession) {
        activeDesktopSessionId = desktop.id
        focusedSessionId = desktop.terminalNode.allSessionIds.first
    }

    func closeDesktopSession(_ desktop: DesktopHostSession) {
        guard let idx = desktopSessions.firstIndex(where: { $0.id == desktop.id }) else { return }
        for sid in desktop.terminalNode.allSessionIds {
            sessions.removeValue(forKey: sid)?.disconnect()
        }
        if let sec = desktop.secondaryTerminalId {
            sessions.removeValue(forKey: sec)?.disconnect()
        }
        desktop.sftp?.disconnect()
        desktop.monitor?.stop()
        desktop.docker?.disconnect()
        desktop.closeSharedConnection()

        desktopSessions.remove(at: idx)
        if activeDesktopSessionId == desktop.id {
            let nextIdx = min(idx, max(0, desktopSessions.count - 1))
            activeDesktopSessionId = desktopSessions.indices.contains(nextIdx) ? desktopSessions[nextIdx].id : nil
            focusedSessionId = activeDesktopSession?.terminalNode.allSessionIds.first
        }
    }

    func closeOtherDesktopSessions(keeping desktop: DesktopHostSession) {
        for other in desktopSessions where other.id != desktop.id {
            for sid in other.terminalNode.allSessionIds {
                sessions.removeValue(forKey: sid)?.disconnect()
            }
            if let sec = other.secondaryTerminalId {
                sessions.removeValue(forKey: sec)?.disconnect()
            }
            other.sftp?.disconnect()
            other.monitor?.stop()
            other.docker?.disconnect()
            other.closeSharedConnection()
        }
        desktopSessions = [desktop]
        activeDesktopSessionId = desktop.id
        focusedSessionId = desktop.terminalNode.allSessionIds.first
    }

    func closeAllDesktopSessions() {
        for ds in desktopSessions {
            for sid in ds.terminalNode.allSessionIds {
                sessions.removeValue(forKey: sid)?.disconnect()
            }
            if let sec = ds.secondaryTerminalId {
                sessions.removeValue(forKey: sec)?.disconnect()
            }
            ds.sftp?.disconnect()
            ds.monitor?.stop()
            ds.docker?.disconnect()
            ds.closeSharedConnection()
        }
        desktopSessions.removeAll()
        activeDesktopSessionId = nil
        focusedSessionId = nil
    }

    func selectDesktopSession(at index: Int) {
        guard index >= 0, index < desktopSessions.count else { return }
        selectDesktopSession(desktopSessions[index])
    }

    // MARK: - Legacy / Direct Open Helpers (routes to Desktop Workspace)

    func showHome(section: SidebarSection? = nil) {
        if let section { selectedSection = section }
        isShowingHome = true
    }

    func selectTab(_ tab: WorkspaceTab) {
        activeTabId = tab.id
        focusedSessionId = tab.terminalSessionIds.first
        isShowingHome = false
    }

    @discardableResult
    func openTerminal(
        for host: SSHHost,
        passwordOverride: String? = nil,
        initialCommand: String? = nil,
        titleOverride: String? = nil
    ) -> DesktopHostSession {
        openDesktopSession(for: host, passwordOverride: passwordOverride, initialCommand: initialCommand)
    }

    @discardableResult
    func openLocalTerminal(initialCommand: String? = nil) -> DesktopHostSession {
        openLocalDesktopSession(initialCommand: initialCommand)
    }

    @discardableResult
    func openSFTP(for host: SSHHost, passwordOverride: String? = nil) -> DesktopHostSession {
        openDesktopSession(for: host, passwordOverride: passwordOverride, switchToMode: .sftp)
    }

    @discardableResult
    func openMonitor(for host: SSHHost, passwordOverride: String? = nil) -> DesktopHostSession {
        openDesktopSession(for: host, passwordOverride: passwordOverride, switchToMode: .desktop)
    }

    @discardableResult
    func openDocker(for host: SSHHost, passwordOverride: String? = nil) -> DesktopHostSession {
        let ds = openDesktopSession(for: host, passwordOverride: passwordOverride, switchToMode: .docker)
        ds.startDockerIfNeeded()
        return ds
    }

    // MARK: - Split Panes

    func splitFocusedPane(axis: SplitAxis) {
        guard !SecurityLockService.isCurrentlyLocked else { return }
        guard let ds = activeDesktopSession else { return }
        let targetId = focusedSessionId ?? ds.terminalNode.allSessionIds.first
        guard let targetId else { return }
        let targetSession = sessions[targetId]

        let newSession = createSession(
            host: targetSession?.host ?? ds.host,
            isLocal: targetSession?.isLocal ?? ds.isLocal,
            passwordOverride: targetSession?.passwordOverride,
            initialCommand: nil
        )
        ds.terminalNode = ds.terminalNode.splitting(targetSessionId: targetId, newSessionId: newSession.id, axis: axis)
        focusedSessionId = newSession.id
        newSession.start()
    }

    func closePane(sessionId: UUID, in desktopId: UUID) {
        guard let ds = desktopSessions.first(where: { $0.id == desktopId }) else { return }
        if ds.terminalNode.allSessionIds.count <= 1 {
            closeDesktopSession(ds)
            return
        }
        sessions.removeValue(forKey: sessionId)?.disconnect()
        if let remaining = ds.terminalNode.removing(sessionId: sessionId) {
            ds.terminalNode = remaining
            if focusedSessionId == sessionId {
                focusedSessionId = remaining.allSessionIds.first
            }
        }
    }

    func closeTab(_ tab: WorkspaceTab) {}
    func closeAllTabs() { closeAllDesktopSessions() }
    func selectTab(at index: Int) { selectDesktopSession(at: index) }

    // MARK: - Settings & Snippets

    func applySettingsToAllSessions(_ settings: TerminalSettings) {
        for session in sessions.values {
            session.applySettings(settings)
        }
    }

    func runSnippet(_ snippet: CommandSnippet) {
        let payload = snippet.autoExecute ? (snippet.command + "\n") : snippet.command
        if broadcastEnabled {
            broadcastBytes(Array(payload.utf8))
        } else {
            focusedSession?.sendText(payload)
        }
    }

    // MARK: - Private Helpers

    private func createSession(
        host: SSHHost?,
        isLocal: Bool,
        passwordOverride: String?,
        initialCommand: String?
    ) -> TerminalSession {
        let settings = AppStore.shared.data.settings
        let session = TerminalSession(
            host: host,
            isLocal: isLocal,
            passwordOverride: passwordOverride,
            initialCommand: initialCommand,
            settings: settings
        )
        session.onUserInput = { [weak self, weak session] bytes in
            guard let self, let session else { return }
            if self.broadcastEnabled {
                self.broadcastBytes(bytes)
            } else {
                session.sendBytes(bytes)
            }
        }
        sessions[session.id] = session
        return session
    }

    private func broadcastBytes(_ bytes: [UInt8]) {
        guard let ds = activeDesktopSession else { return }
        for sid in ds.terminalNode.allSessionIds {
            sessions[sid]?.sendBytes(bytes)
        }
    }
}
