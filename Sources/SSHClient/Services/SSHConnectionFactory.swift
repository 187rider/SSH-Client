import Darwin
import Foundation
@preconcurrency import Citadel
import NIOCore
import NIOPosix

enum SSHConnectionError: LocalizedError {
    case jumpHostLoop
    case jumpHostNotFound
    case appLocked

    var errorDescription: String? {
        switch self {
        case .jumpHostLoop: return "Jump host configuration contains a loop."
        case .jumpHostNotFound: return "Configured jump host could not be found."
        case .appLocked: return "SSH Client is locked. Unlock before opening new connections."
        }
    }
}

enum SSHErrorFormatter {
    static func describe(_ error: Error) -> String {
        if let rejected = error as? HostKeyRejectedError {
            return rejected.localizedDescription
        }
        if let keyErr = error as? SSHKeyServiceError {
            return keyErr.localizedDescription
        }
        if let connErr = error as? SSHConnectionError {
            return connErr.localizedDescription
        }
        if let proxyErr = error as? OutboundProxyError {
            return proxyErr.localizedDescription
        }
        if let nioConnErr = error as? NIOConnectionError {
            if let inner = nioConnErr.connectionErrors.last?.error {
                return describe(inner)
            }
            if let dnsErr = nioConnErr.dnsAError ?? nioConnErr.dnsAAAAError {
                return "DNS lookup failed for \(nioConnErr.host): \(dnsErr.localizedDescription)"
            }
            return "Could not connect to \(nioConnErr.host):\(nioConnErr.port) (\(nioConnErr.description))."
        }
        if let sftpErr = error as? SFTPError {
            switch sftpErr {
            case .connectionClosed, .missingResponse, .noResponseTarget, .invalidResponse:
                return "SFTP is not supported or closed by this server (common on BusyBox/Dropbear routers without sftp-server)."
            case .errorStatus(let status):
                return status.message.isEmpty ? "SFTP server returned status \(status.errorCode)." : "SFTP error: \(status.message)"
            case .unsupportedVersion(let ver):
                return "Unsupported SFTP protocol version (\(ver))."
            case .fileHandleInvalid:
                return "Remote file handle became invalid."
            case .unknownMessage, .invalidPayload:
                return "Unexpected SFTP response from server (sftp-server may be missing or incompatible)."
            }
        }
        if let ioErr = error as? IOError {
            switch ioErr.errnoCode {
            case EPERM, EACCES:
                return "Local Network access blocked by macOS (EPERM). Enable SSH Client in System Settings → Privacy & Security → Local Network, then click Reconnect."
            case ECONNREFUSED:
                return "Connection refused by server (port closed or SSH daemon not running)."
            case ECONNRESET, EPIPE:
                return "Connection reset by peer (remote host closed the connection — check username, auth, or router session limits)."
            case EHOSTUNREACH, ENETUNREACH:
                return "Host or network unreachable."
            case ETIMEDOUT:
                return "Connection timed out."
            default:
                return "Network I/O error: \(ioErr.localizedDescription)"
            }
        }
        if let chanErr = error as? ChannelError {
            switch chanErr {
            case .connectTimeout:
                return "Connection timed out. Verify host, port, firewall, or proxy."
            case .eof, .inputClosed, .outputClosed:
                return "Server closed the connection unexpectedly."
            case .ioOnClosedChannel, .alreadyClosed:
                return "Connection was closed."
            default:
                return "Network error: \(chanErr)"
            }
        }
        let raw = String(describing: error)
        if raw.contains("allAuthenticationOptionsFailed") || raw.contains("Authentication") {
            return "Authentication failed. Check your username, password, or SSH key."
        }
        if raw.contains("unsupportedPasswordAuthentication") {
            return "Server rejected password authentication (public key required)."
        }
        if raw.contains("unsupportedPrivateKeyAuthentication") {
            return "Server does not accept this public key authentication method."
        }
        if raw.contains("Disconnected") {
            return "SSH handshake disconnected. Check server port, authentication, or host reachability."
        }
        if raw.contains("CommandFailed") {
            return "Remote command failed on server (check whether the requested tool is installed and this user has permission to run it)."
        }
        return error.localizedDescription
    }
}

enum SSHConnectionFactory {
    static func connect(
        host: SSHHost,
        passwordOverride: String? = nil,
        allHosts: [SSHHost],
        trustService: HostKeyTrustService
    ) async throws -> SSHClient {
        guard !SecurityLockService.isCurrentlyLocked else {
            throw SSHConnectionError.appLocked
        }
        let (settingsSnapshot, keychainEntries) = await MainActor.run {
            (AppStore.shared.data.settings, AppStore.shared.data.keychainEntries)
        }
        Task { @MainActor in
            SSHTraceLogService.shared.log(.connection, "Connecting to \(host.username)@\(host.host):\(host.port)")
        }
        do {
            let client = try await connectRecursive(
                host: host,
                passwordOverride: passwordOverride,
                allHosts: allHosts,
                keychainEntries: keychainEntries,
                settings: settingsSnapshot,
                trustService: trustService,
                visited: []
            )
            Task { @MainActor in
                SSHTraceLogService.shared.log(.auth, "Authenticated \(host.username)@\(host.host):\(host.port)")
            }
            return client
        } catch {
            Task { @MainActor in
                SSHTraceLogService.shared.log(.error, "Connection failed for \(host.host):\(host.port) — \(SSHErrorFormatter.describe(error))")
            }
            if error is HostKeyRejectedError || error is CancellationError {
                throw error
            }
            let fb = host.fallbackHost.trimmingCharacters(in: .whitespacesAndNewlines)
            guard !fb.isEmpty else { throw error }
            var fallback = host
            fallback.host = fb
            fallback.port = host.fallbackPort > 0 ? host.fallbackPort : host.port
            fallback.fallbackHost = ""
            return try await connectRecursive(
                host: fallback,
                passwordOverride: passwordOverride,
                allHosts: allHosts,
                keychainEntries: keychainEntries,
                settings: settingsSnapshot,
                trustService: trustService,
                visited: []
            )
        }
    }

    private static func connectRecursive(
        host: SSHHost,
        passwordOverride: String?,
        allHosts: [SSHHost],
        keychainEntries: [KeychainEntry],
        settings: TerminalSettings,
        trustService: HostKeyTrustService,
        visited: Set<UUID>
    ) async throws -> SSHClient {
        guard !visited.contains(host.id) else {
            throw SSHConnectionError.jumpHostLoop
        }

        let keychainEntry = host.keychainEntryId.flatMap { id in
            keychainEntries.first(where: { $0.id == id })
        }
        // Load credentials off the main actor so any macOS Keychain prompt finishes cleanly before opening TCP.
        let authBuilders = try await Task.detached(priority: .userInitiated) {
            try SSHKeyService.authenticationMethodBuilders(
                for: host,
                keychainEntry: keychainEntry,
                passwordOverride: passwordOverride
            )
        }.value

        if let jumpId = host.jumpHostId {
            guard let jumpHost = allHosts.first(where: { $0.id == jumpId }) else {
                throw SSHConnectionError.jumpHostNotFound
            }
            var nextVisited = visited
            nextVisited.insert(host.id)
            let parentClient = try await connectRecursive(
                host: jumpHost,
                passwordOverride: nil,
                allHosts: allHosts,
                keychainEntries: keychainEntries,
                settings: settings,
                trustService: trustService,
                visited: nextVisited
            )
            return try await connectWithAuthFallback(authBuilders: authBuilders) { authBuilder in
                try await connectWithTrustRetry(host: host, trustService: trustService) { validator in
                    var sshSettings = SSHClientSettings(
                        host: host.host,
                        port: host.port,
                        authenticationMethod: authBuilder,
                        hostKeyValidator: validator
                    )
                    sshSettings.algorithms = .all
                    sshSettings.connectTimeout = .seconds(Int64(max(5, host.connectTimeoutSeconds)))
                    return try await parentClient.jump(to: sshSettings)
                }
            }
        }

        // Direct connection (optionally routed through HTTP CONNECT or SOCKS5 proxy relay)
        let effectiveProxy: (config: ProxyConfig, password: String?)? = await Task.detached(priority: .userInitiated) {
            if host.proxyConfig.isConfigured {
                return (host.proxyConfig, KeychainService.shared.loadProxyPassword(key: host.id.uuidString))
            } else if !host.skipGlobalProxy && settings.proxyEnabled && settings.globalProxy.isConfigured {
                return (settings.globalProxy, KeychainService.shared.loadProxyPassword(key: "global"))
            } else {
                return nil
            }
        }.value

        if let proxy = effectiveProxy {
            Task { @MainActor in
                SSHTraceLogService.shared.log(.socket, "Routing \(host.host):\(host.port) via \(proxy.config.type.rawValue) \(proxy.config.host):\(proxy.config.port)")
            }
            return try await connectWithAuthFallback(authBuilders: authBuilders) { authBuilder in
                try await connectWithTrustRetry(host: host, trustService: trustService) { validator in
                    let relay = try await OutboundProxyRelay.start(
                        proxy: proxy.config,
                        proxyPassword: proxy.password,
                        targetHost: host.host,
                        targetPort: host.port
                    )
                    do {
                        var sshSettings = SSHClientSettings(
                            host: "127.0.0.1",
                            port: relay.localPort,
                            authenticationMethod: authBuilder,
                            hostKeyValidator: validator
                        )
                        sshSettings.algorithms = .all
                        sshSettings.connectTimeout = .seconds(Int64(max(5, host.connectTimeoutSeconds)))
                        let client = try await SSHClient.connect(to: sshSettings)
                        client.onDisconnect {
                            relay.close()
                        }
                        return client
                    } catch {
                        relay.close()
                        throw error
                    }
                }
            }
        }

        let resolvedHost = await DNSResolverService.resolveHostIfEnabled(host.host, settings: settings)
        Task { @MainActor in
            SSHTraceLogService.shared.log(.socket, "Opening TCP connection to \(resolvedHost):\(host.port)")
        }

        return try await connectWithAuthFallback(authBuilders: authBuilders) { authBuilder in
            try await connectWithTrustRetry(host: host, trustService: trustService) { validator in
                var sshSettings = SSHClientSettings(
                    host: resolvedHost,
                    port: host.port,
                    authenticationMethod: authBuilder,
                    hostKeyValidator: validator
                )
                sshSettings.algorithms = .all
                sshSettings.connectTimeout = .seconds(Int64(max(5, host.connectTimeoutSeconds)))
                return try await SSHClient.connect(to: sshSettings)
            }
        }
    }

    private static func connectWithAuthFallback(
        authBuilders: [@Sendable () -> SSHAuthenticationMethod],
        attempt: (@escaping @Sendable () -> SSHAuthenticationMethod) async throws -> SSHClient
    ) async throws -> SSHClient {
        var lastError: Error?
        for (idx, builder) in authBuilders.enumerated() {
            do {
                return try await attempt(builder)
            } catch {
                lastError = error
                let hasNext = idx + 1 < authBuilders.count
                let raw = String(describing: error)
                let isAuthRejection = raw.contains("allAuthenticationOptionsFailed")
                    || raw.contains("unsupportedPrivateKeyAuthentication")
                    || raw.contains("Disconnected")
                    || ((error as? IOError)?.errnoCode == ECONNRESET)
                if hasNext && isAuthRejection {
                    Task { @MainActor in
                        SSHTraceLogService.shared.log(.auth, "Auth offer #\(idx + 1) rejected; trying next fallback")
                    }
                    continue
                }
                throw error
            }
        }
        throw lastError ?? SSHClientError.allAuthenticationOptionsFailed
    }

    private static func connectWithTrustRetry(
        host: SSHHost,
        trustService: HostKeyTrustService,
        attempt: (SSHHostKeyValidator) async throws -> SSHClient
    ) async throws -> SSHClient {
        let initialValidator = await trustService.validator(for: host.host, port: host.port)
        do {
            return try await attemptWithResetRetry {
                try await attempt(initialValidator)
            }
        } catch let needed as HostKeyVerificationNeeded {
            let decision = await trustService.requestUserDecision(for: needed)
            guard decision != .reject else {
                throw HostKeyRejectedError()
            }
            let trustedValidator = await trustService.validator(for: host.host, port: host.port)
            return try await attemptWithResetRetry {
                try await attempt(trustedValidator)
            }
        }
    }

    /// Retries transient initial connection errors (such as ECONNRESET / EPERM / EHOSTUNREACH
    /// wrapped in NIOPosix.NIOConnectionError or NIOCore.IOError), which commonly occur on
    /// first launch right after macOS Keychain or Local Network privacy prompts settle.
    private static func attemptWithResetRetry(
        operation: () async throws -> SSHClient
    ) async throws -> SSHClient {
        let retryDelaysMs: [UInt64] = [350, 750]
        var lastError: Error?
        for attemptIndex in 0...retryDelaysMs.count {
            do {
                return try await operation()
            } catch {
                lastError = error
                guard attemptIndex < retryDelaysMs.count, isTransientConnectError(error) else {
                    throw error
                }
                try? await Task.sleep(for: .milliseconds(retryDelaysMs[attemptIndex]))
            }
        }
        throw lastError ?? SSHClientError.allAuthenticationOptionsFailed
    }

    private static func isTransientConnectError(_ error: Error) -> Bool {
        if let nioConnErr = error as? NIOConnectionError {
            return nioConnErr.connectionErrors.contains { isTransientConnectError($0.error) }
        }
        if let ioErr = error as? IOError {
            switch ioErr.errnoCode {
            case ECONNRESET, EPIPE, EPERM, EHOSTUNREACH, ENETUNREACH, EAGAIN:
                return true
            default:
                return false
            }
        }
        return false
    }
}
