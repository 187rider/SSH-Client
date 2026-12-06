@preconcurrency import Citadel
import Foundation
import NIOCore
import NIOPosix
@preconcurrency import NIOSSH

@MainActor
final class TunnelManager: ObservableObject {
    static let shared = TunnelManager()

    enum TunnelStatus: Equatable {
        case stopped
        case starting
        case running
        case failed(String)
    }

    struct RuntimeState {
        var status: TunnelStatus = .stopped
        var activeConnections: Int = 0
        var sshClient: SSHClient?
        var serverChannel: Channel?
        var task: Task<Void, Never>?
    }

    @Published private(set) var states: [UUID: RuntimeState] = [:]

    private init() {}

    func status(for id: UUID) -> TunnelStatus {
        states[id]?.status ?? .stopped
    }

    func activeConnections(for id: UUID) -> Int {
        states[id]?.activeConnections ?? 0
    }

    func toggle(rule: PortForwardRule, hosts: [SSHHost]) {
        switch status(for: rule.id) {
        case .running, .starting:
            stop(ruleId: rule.id)
        case .stopped, .failed:
            start(rule: rule, hosts: hosts)
        }
    }

    func start(rule: PortForwardRule, hosts: [SSHHost]) {
        guard !SecurityLockService.isCurrentlyLocked else {
            states[rule.id] = RuntimeState(status: .failed("SSH Client is locked."))
            return
        }
        if !Self.isLoopbackBind(rule.bindHost) && !rule.allowNonLoopbackBind {
            states[rule.id] = RuntimeState(
                status: .failed("Non-loopback \(rule.kind.rawValue) bind (\(rule.bindHost)) requires explicit opt-in in the tunnel rule.")
            )
            return
        }
        guard let host = hosts.first(where: { $0.id == rule.hostId }) else {
            states[rule.id] = RuntimeState(status: .failed("Target SSH host not found."))
            return
        }
        stop(ruleId: rule.id)
        states[rule.id] = RuntimeState(status: .starting)

        let trustService = HostKeyTrustService.shared
        let task = Task.detached { [weak self] in
            guard let self else { return }
            do {
                let client = try await SSHConnectionFactory.connect(
                    host: host,
                    allHosts: hosts,
                    trustService: trustService
                )
                await MainActor.run {
                    self.states[rule.id]?.sshClient = client
                }

                switch rule.kind {
                case .local:
                    try await self.runLocalForward(rule: rule, client: client)
                case .dynamicSOCKS5:
                    try await self.runSOCKS5(rule: rule, client: client)
                case .remote:
                    try await self.runRemoteForward(rule: rule, client: client)
                }
            } catch is CancellationError {
                await MainActor.run { self.states[rule.id]?.status = .stopped }
            } catch {
                await MainActor.run {
                    self.states[rule.id]?.status = .failed(error.localizedDescription)
                }
            }
        }
        states[rule.id]?.task = task
    }

    func stop(ruleId: UUID) {
        guard let existing = states[ruleId] else { return }
        existing.task?.cancel()
        let chan = existing.serverChannel
        let client = existing.sshClient
        states[ruleId] = RuntimeState(status: .stopped)
        Task.detached {
            try? await chan?.close()
            try? await client?.close()
        }
    }

    func stopAll() {
        let ruleIds = Array(states.keys)
        for id in ruleIds {
            stop(ruleId: id)
        }
    }

    nonisolated static func isLoopbackBind(_ host: String) -> Bool {
        let trimmed = host.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        return trimmed == "127.0.0.1" || trimmed == "::1" || trimmed == "localhost"
    }

    nonisolated static func isDestinationAllowed(_ host: String, port: Int, allowPrivate: Bool) -> Bool {
        guard port >= 1 && port <= 65535 else { return false }
        let lower = host.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        guard !lower.isEmpty, lower.count <= 253 else { return false }
        guard !lower.unicodeScalars.contains(where: { $0.value < 0x21 || $0.value == 0x7F }) else {
            return false
        }

        // 1. Parse canonical IPv4 via inet_pton
        var addr4 = in_addr()
        if lower.withCString({ inet_pton(AF_INET, $0, &addr4) == 1 }) {
            let ip = UInt32(bigEndian: addr4.s_addr)
            return isIPv4UInt32Allowed(ip, allowPrivate: allowPrivate)
        }

        // 2. Parse canonical IPv6 via inet_pton (including IPv4-mapped ::ffff:0:0/96!)
        var addr6 = in6_addr()
        if lower.withCString({ inet_pton(AF_INET6, $0, &addr6) == 1 }) {
            let bytes: [UInt8] = withUnsafeBytes(of: &addr6) { Array($0) }
            guard bytes.count == 16 else { return false }
            // Unspecified ::
            if bytes.allSatisfy({ $0 == 0 }) { return false }
            // Multicast ff00::/8
            if bytes[0] == 0xFF { return false }
            // Link-local fe80::/10
            if bytes[0] == 0xFE && (bytes[1] & 0xC0) == 0x80 { return false }
            // IPv4-mapped IPv6 ::ffff:a.b.c.d (also catches full 0000:...:ffff:xxxx:xxxx)
            if bytes[0..<10].allSatisfy({ $0 == 0 }) && bytes[10] == 0xFF && bytes[11] == 0xFF {
                let mappedIPv4 = (UInt32(bytes[12]) << 24)
                    | (UInt32(bytes[13]) << 16)
                    | (UInt32(bytes[14]) << 8)
                    | UInt32(bytes[15])
                return isIPv4UInt32Allowed(mappedIPv4, allowPrivate: allowPrivate)
            }
            // Loopback ::1
            if bytes[0..<15].allSatisfy({ $0 == 0 }) && bytes[15] == 1 {
                return allowPrivate
            }
            // Unique Local fc00::/7
            if (bytes[0] & 0xFE) == 0xFC {
                return allowPrivate
            }
            return true
        }

        // 3. Reject non-canonical IPv4 encodings (single integer, hex 0x..., octal 0177..., short dotted forms)
        if isNonCanonicalNumericIP(lower) {
            return false
        }

        // 4. Always block well-known cloud metadata hostnames
        let metadataHosts: Set<String> = [
            "metadata.google.internal",
            "metadata.goog",
            "metadata",
            "instance-data",
            "metadata.azure.internal",
            "metadata.packet.net",
        ]
        let stripped = lower.hasSuffix(".") ? String(lower.dropLast()) : lower
        if metadataHosts.contains(stripped) {
            return false
        }

        if !allowPrivate {
            if stripped == "localhost"
                || stripped.hasSuffix(".localhost")
                || stripped.hasSuffix(".local")
                || stripped.hasSuffix(".internal") {
                return false
            }
        }
        return true
    }

    nonisolated private static func isIPv4UInt32Allowed(_ ip: UInt32, allowPrivate: Bool) -> Bool {
        let a = Int((ip >> 24) & 0xFF)
        let b = Int((ip >> 16) & 0xFF)
        // Always block 0.0.0.0/8 (unspecified), 169.254.0.0/16 (link-local/cloud metadata), 224.0.0.0/4+ (multicast/reserved)
        if a == 0 || (a == 169 && b == 254) || a >= 224 {
            return false
        }
        if !allowPrivate {
            // Loopback 127/8, RFC1918 10/8, 172.16/12, 192.168/16, CGNAT 100.64/10
            if a == 127
                || a == 10
                || (a == 172 && (16...31).contains(b))
                || (a == 192 && b == 168)
                || (a == 100 && (64...127).contains(b)) {
                return false
            }
        }
        return true
    }

    nonisolated private static func isNonCanonicalNumericIP(_ host: String) -> Bool {
        // Reject integer/hex/octal host literals (e.g. 2130706433, 0x7f000001, 0177.0.0.1, 169.254.43518)
        let labels = host.split(separator: ".", omittingEmptySubsequences: false)
        guard !labels.isEmpty, labels.count <= 4 else { return false }
        let allNumericLike = labels.allSatisfy { label in
            guard !label.isEmpty else { return false }
            if label.hasPrefix("0x") {
                return label.count > 2 && label.dropFirst(2).allSatisfy(\.isHexDigit)
            }
            return label.allSatisfy(\.isNumber)
        }
        return allNumericLike
    }

    // MARK: - Local Forward (-L)

    nonisolated private func runLocalForward(rule: PortForwardRule, client: SSHClient) async throws {
        if !Self.isLoopbackBind(rule.bindHost) && !rule.allowNonLoopbackBind {
            throw NSError(
                domain: "SSHClient.Tunnel",
                code: 1,
                userInfo: [NSLocalizedDescriptionKey: "Non-loopback Local (-L) bind (\(rule.bindHost)) requires explicit opt-in in the tunnel rule."]
            )
        }
        let group = MultiThreadedEventLoopGroup.singleton
        let ruleId = rule.id
        let targetHost = rule.targetHost
        let targetPort = rule.targetPort

        let bootstrap = ServerBootstrap(group: group)
            .serverChannelOption(.backlog, value: 256)
            .serverChannelOption(.socketOption(.so_reuseaddr), value: 1)
            .childChannelOption(.socketOption(.so_reuseaddr), value: 1)
            .childChannelInitializer { [weak self] localChannel in
                self?.bridgeLocalChannel(
                    localChannel,
                    sshClient: client,
                    targetHost: targetHost,
                    targetPort: targetPort,
                    ruleId: ruleId
                ) ?? localChannel.eventLoop.makeFailedFuture(CancellationError())
            }

        let serverChannel = try await bootstrap.bind(host: rule.bindHost, port: rule.bindPort).get()
        await MainActor.run {
            self.states[ruleId]?.serverChannel = serverChannel
            self.states[ruleId]?.status = .running
        }
        try await serverChannel.closeFuture.get()
    }

    // MARK: - Dynamic SOCKS5 (-D)

    nonisolated private func runSOCKS5(rule: PortForwardRule, client: SSHClient) async throws {
        if !Self.isLoopbackBind(rule.bindHost) && !rule.allowNonLoopbackBind {
            throw NSError(
                domain: "SSHClient.Tunnel",
                code: 1,
                userInfo: [NSLocalizedDescriptionKey: "Non-loopback SOCKS5 bind (\(rule.bindHost)) requires explicit opt-in in the tunnel rule."]
            )
        }

        let group = MultiThreadedEventLoopGroup.singleton
        let ruleId = rule.id
        let allowPrivate = rule.allowPrivateDestinations
        let authUser = rule.socksAuthUsername.trimmingCharacters(in: .whitespacesAndNewlines)
        let authPass: String? = authUser.isEmpty
            ? nil
            : KeychainService.shared.load(account: "tunnel-socks-pass-\(rule.id.uuidString)")
        let requiredCredentials: (user: String, pass: String)? = (!authUser.isEmpty && !(authPass ?? "").isEmpty)
            ? (authUser, authPass!)
            : nil

        let bootstrap = ServerBootstrap(group: group)
            .serverChannelOption(.backlog, value: 256)
            .serverChannelOption(.socketOption(.so_reuseaddr), value: 1)
            .childChannelOption(.socketOption(.so_reuseaddr), value: 1)
            .childChannelInitializer { [weak self] localChannel in
                let peerAddr = localChannel.remoteAddress?.ipAddress ?? "unknown"
                let handler = SOCKS5FrontendHandler(
                    credentials: requiredCredentials,
                    destinationFilter: { dstHost, dstPort in
                        Self.isDestinationAllowed(dstHost, port: dstPort, allowPrivate: allowPrivate)
                    },
                    onConnect: { [weak self] dstHost, dstPort in
                        guard let self else {
                            return localChannel.eventLoop.makeFailedFuture(CancellationError())
                        }
                        Task { @MainActor in
                            SSHTraceLogService.shared.log(.connection, "SOCKS5 (-D) \(peerAddr) → \(dstHost):\(dstPort)")
                        }
                        return self.bridgeLocalChannel(
                            localChannel,
                            sshClient: client,
                            targetHost: dstHost,
                            targetPort: dstPort,
                            ruleId: ruleId
                        )
                    }
                )
                return localChannel.pipeline.addHandler(handler)
            }

        let serverChannel = try await bootstrap.bind(host: rule.bindHost, port: rule.bindPort).get()
        await MainActor.run {
            self.states[ruleId]?.serverChannel = serverChannel
            self.states[ruleId]?.status = .running
        }
        try await serverChannel.closeFuture.get()
    }

    // MARK: - Remote Forward (-R)

    nonisolated private func runRemoteForward(rule: PortForwardRule, client: SSHClient) async throws {
        if !Self.isLoopbackBind(rule.bindHost) && !rule.allowNonLoopbackBind {
            throw NSError(
                domain: "SSHClient.Tunnel",
                code: 1,
                userInfo: [NSLocalizedDescriptionKey: "Non-loopback Remote (-R) bind (\(rule.bindHost)) requires explicit opt-in in the tunnel rule."]
            )
        }
        let ruleId = rule.id
        let localHost = rule.targetHost
        let localPort = rule.targetPort
        let maxConcurrentRemoteConnections = 64

        try await client.withRemotePortForward(
            host: rule.bindHost,
            port: rule.bindPort,
            onOpen: { forward in
                await MainActor.run {
                    self.states[ruleId]?.status = .running
                    SSHTraceLogService.shared.log(
                        .connection,
                        "Remote forward (-R) listening on \(forward.host):\(forward.boundPort) → local \(localHost):\(localPort)"
                    )
                }
            }
        ) { inboundClient in
            let peer = inboundClient.channel.remoteAddress?.description ?? "remote-peer"
            if SecurityLockService.isCurrentlyLocked {
                Task { @MainActor in
                    SSHTraceLogService.shared.log(.connection, "Blocked remote forward (-R) from \(peer): app is locked")
                }
                try? await inboundClient.channel.close()
                return
            }

            let admitted = await MainActor.run { () -> Bool in
                let current = self.states[ruleId]?.activeConnections ?? 0
                guard current < maxConcurrentRemoteConnections else { return false }
                self.states[ruleId]?.activeConnections = current + 1
                SSHTraceLogService.shared.log(.connection, "Remote forward (-R) accepted \(peer) → \(localHost):\(localPort)")
                return true
            }
            guard admitted else {
                try? await inboundClient.channel.close()
                return
            }
            defer {
                Task { @MainActor in
                    if let current = self.states[ruleId]?.activeConnections, current > 0 {
                        self.states[ruleId]?.activeConnections = current - 1
                    }
                }
            }

            let outboundClient = try await ClientBootstrap(group: inboundClient.channel.eventLoop)
                .connect(host: localHost, port: localPort)
                .flatMapThrowing { channel in
                    try NIOAsyncChannel<ByteBuffer, ByteBuffer>(wrappingChannelSynchronously: channel)
                }
                .get()

            try await inboundClient.executeThenClose { inboundA, outboundA in
                try await outboundClient.executeThenClose { inboundB, outboundB in
                    try await withThrowingTaskGroup(of: Void.self) { group in
                        group.addTask {
                            for try await data in inboundA {
                                if SecurityLockService.isCurrentlyLocked { break }
                                try await outboundB.write(data)
                            }
                        }
                        group.addTask {
                            for try await data in inboundB {
                                if SecurityLockService.isCurrentlyLocked { break }
                                try await outboundA.write(data)
                            }
                        }
                        defer { group.cancelAll() }
                        try await group.next()
                    }
                }
            }
        }
    }

    // MARK: - Channel Bridging

    nonisolated private func bridgeLocalChannel(
        _ localChannel: Channel,
        sshClient: SSHClient,
        targetHost: String,
        targetPort: Int,
        ruleId: UUID
    ) -> EventLoopFuture<Void> {
        if SecurityLockService.isCurrentlyLocked {
            localChannel.close(promise: nil)
            return localChannel.eventLoop.makeFailedFuture(SSHConnectionError.appLocked)
        }
        let promise = localChannel.eventLoop.makePromise(of: Void.self)
        let originator = (localChannel.remoteAddress?.ipAddress ?? "127.0.0.1")

        Task.detached { [weak self] in
            do {
                let (localGlue, remoteGlue) = TunnelGlueHandler.matchedPair()
                let settings = SSHChannelType.DirectTCPIP(
                    targetHost: targetHost,
                    targetPort: targetPort,
                    originatorAddress: try SocketAddress(ipAddress: originator, port: 0)
                )
                let remoteChannel = try await sshClient.createDirectTCPIPChannel(using: settings) { channel in
                    channel.pipeline.addHandler(remoteGlue)
                }

                try await localChannel.pipeline.addHandler(localGlue).get()
                await MainActor.run {
                    self?.states[ruleId]?.activeConnections += 1
                }

                remoteChannel.closeFuture.whenComplete { _ in
                    localChannel.close(promise: nil)
                }
                localChannel.closeFuture.whenComplete { [weak self] _ in
                    remoteChannel.close(promise: nil)
                    Task { @MainActor in
                        if let current = self?.states[ruleId]?.activeConnections, current > 0 {
                            self?.states[ruleId]?.activeConnections = current - 1
                        }
                    }
                }
                promise.succeed(())
            } catch {
                localChannel.close(promise: nil)
                promise.fail(error)
            }
        }
        return promise.futureResult
    }
}

// MARK: - Bidirectional NIO Glue Handler

private final class TunnelGlueHandler: ChannelDuplexHandler, @unchecked Sendable {
    typealias InboundIn = NIOAny
    typealias OutboundIn = NIOAny
    typealias OutboundOut = NIOAny

    private var partner: TunnelGlueHandler?
    private var context: ChannelHandlerContext?
    private var pendingRead = false

    private init() {}

    static func matchedPair() -> (TunnelGlueHandler, TunnelGlueHandler) {
        let a = TunnelGlueHandler()
        let b = TunnelGlueHandler()
        a.partner = b
        b.partner = a
        return (a, b)
    }

    func handlerAdded(context: ChannelHandlerContext) {
        self.context = context
        if context.channel.isWritable {
            partner?.partnerBecameWritable()
        }
    }

    func handlerRemoved(context: ChannelHandlerContext) {
        self.context = nil
        self.partner = nil
    }

    func channelRead(context: ChannelHandlerContext, data: NIOAny) {
        partner?.context?.write(data, promise: nil)
    }

    func channelReadComplete(context: ChannelHandlerContext) {
        partner?.context?.flush()
    }

    func channelInactive(context: ChannelHandlerContext) {
        partner?.context?.close(promise: nil)
    }

    func errorCaught(context: ChannelHandlerContext, error: Error) {
        partner?.context?.close(promise: nil)
        context.close(promise: nil)
    }

    func channelWritabilityChanged(context: ChannelHandlerContext) {
        if context.channel.isWritable {
            partner?.partnerBecameWritable()
        }
    }

    func read(context: ChannelHandlerContext) {
        if let partner, partner.context?.channel.isWritable == true {
            context.read()
        } else {
            pendingRead = true
        }
    }

    private func partnerBecameWritable() {
        if pendingRead {
            pendingRead = false
            context?.read()
        }
    }
}

// MARK: - SOCKS5 Handshake Handler (RFC 1928 + RFC 1929 Username/Password Auth)

private final class SOCKS5FrontendHandler: ChannelInboundHandler, RemovableChannelHandler, @unchecked Sendable {
    typealias InboundIn = ByteBuffer
    typealias OutboundOut = ByteBuffer

    private enum State {
        case greeting
        case auth
        case request
        case connected
    }

    private var state: State = .greeting
    private var buffer = ByteBuffer()
    private let credentials: (user: String, pass: String)?
    private let destinationFilter: @Sendable (String, Int) -> Bool
    private let onConnect: @Sendable (String, Int) -> EventLoopFuture<Void>

    init(
        credentials: (user: String, pass: String)? = nil,
        destinationFilter: @escaping @Sendable (String, Int) -> Bool,
        onConnect: @escaping @Sendable (String, Int) -> EventLoopFuture<Void>
    ) {
        self.credentials = credentials
        self.destinationFilter = destinationFilter
        self.onConnect = onConnect
    }

    private static let maxHandshakeBufferBytes = 8_192

    func channelRead(context: ChannelHandlerContext, data: NIOAny) {
        if SecurityLockService.isCurrentlyLocked {
            context.close(promise: nil)
            return
        }
        var incoming = unwrapInboundIn(data)
        if state != .connected && (buffer.readableBytes + incoming.readableBytes > Self.maxHandshakeBufferBytes) {
            context.close(promise: nil)
            return
        }
        buffer.writeBuffer(&incoming)

        switch state {
        case .greeting:
            guard let ver = buffer.getInteger(at: buffer.readerIndex, as: UInt8.self),
                  let nmethods = buffer.getInteger(at: buffer.readerIndex + 1, as: UInt8.self),
                  buffer.readableBytes >= 2 + Int(nmethods) else {
                return
            }
            guard ver == 0x05 else {
                context.close(promise: nil)
                return
            }
            let offeredMethods = buffer.getBytes(at: buffer.readerIndex + 2, length: Int(nmethods)) ?? []
            buffer.moveReaderIndex(forwardBy: 2 + Int(nmethods))

            var reply = context.channel.allocator.buffer(capacity: 2)
            if credentials != nil {
                if offeredMethods.contains(0x02) {
                    reply.writeBytes([0x05, 0x02]) // USERNAME/PASSWORD (RFC 1929)
                    context.writeAndFlush(wrapOutboundOut(reply), promise: nil)
                    state = .auth
                    if buffer.readableBytes > 0 { parseAuth(context: context) }
                } else {
                    reply.writeBytes([0x05, 0xFF]) // NO ACCEPTABLE METHODS
                    context.writeAndFlush(wrapOutboundOut(reply), promise: nil)
                    context.close(promise: nil)
                }
            } else {
                guard offeredMethods.contains(0x00) else {
                    reply.writeBytes([0x05, 0xFF])
                    context.writeAndFlush(wrapOutboundOut(reply), promise: nil)
                    context.close(promise: nil)
                    return
                }
                reply.writeBytes([0x05, 0x00]) // NO AUTHENTICATION REQUIRED
                context.writeAndFlush(wrapOutboundOut(reply), promise: nil)
                state = .request
                if buffer.readableBytes > 0 { parseRequest(context: context) }
            }

        case .auth:
            parseAuth(context: context)

        case .request:
            parseRequest(context: context)

        case .connected:
            context.fireChannelRead(NIOAny(buffer))
            buffer.clear()
        }
    }

    private func parseAuth(context: ChannelHandlerContext) {
        let start = buffer.readerIndex
        guard buffer.readableBytes >= 2,
              let ver = buffer.getInteger(at: start, as: UInt8.self),
              let ulen = buffer.getInteger(at: start + 1, as: UInt8.self),
              buffer.readableBytes >= 3 + Int(ulen),
              let plen = buffer.getInteger(at: start + 2 + Int(ulen), as: UInt8.self),
              buffer.readableBytes >= 3 + Int(ulen) + Int(plen) else {
            return
        }
        guard ver == 0x01,
              let user = buffer.getString(at: start + 2, length: Int(ulen)),
              let pass = buffer.getString(at: start + 3 + Int(ulen), length: Int(plen)) else {
            context.close(promise: nil)
            return
        }
        buffer.moveReaderIndex(forwardBy: 3 + Int(ulen) + Int(plen))

        var reply = context.channel.allocator.buffer(capacity: 2)
        if let expected = credentials, constantTimeEqual(user, expected.user) && constantTimeEqual(pass, expected.pass) {
            reply.writeBytes([0x01, 0x00])
            context.writeAndFlush(wrapOutboundOut(reply), promise: nil)
            state = .request
            if buffer.readableBytes > 0 { parseRequest(context: context) }
        } else {
            reply.writeBytes([0x01, 0x01])
            context.writeAndFlush(wrapOutboundOut(reply), promise: nil)
            context.close(promise: nil)
        }
    }

    private func constantTimeEqual(_ a: String, _ b: String) -> Bool {
        let ab = Array(a.utf8)
        let bb = Array(b.utf8)
        guard ab.count == bb.count else { return false }
        var diff: UInt8 = 0
        for i in 0..<ab.count { diff |= ab[i] ^ bb[i] }
        return diff == 0
    }

    private func parseRequest(context: ChannelHandlerContext) {
        let start = buffer.readerIndex
        guard buffer.readableBytes >= 4,
              let ver = buffer.getInteger(at: start, as: UInt8.self),
              let cmd = buffer.getInteger(at: start + 1, as: UInt8.self),
              let atyp = buffer.getInteger(at: start + 3, as: UInt8.self),
              ver == 0x05, cmd == 0x01 else {
            if buffer.readableBytes >= 4 {
                sendReply(context: context, code: 0x07)
                context.close(promise: nil)
            }
            return
        }

        let headerLen: Int
        let host: String
        switch atyp {
        case 0x01: // IPv4
            guard buffer.readableBytes >= 10 else { return }
            let bytes = buffer.getBytes(at: start + 4, length: 4) ?? []
            host = bytes.map(String.init).joined(separator: ".")
            headerLen = 8
        case 0x03: // Domain
            guard buffer.readableBytes >= 5,
                  let domainLen = buffer.getInteger(at: start + 4, as: UInt8.self),
                  buffer.readableBytes >= 7 + Int(domainLen) else { return }
            host = buffer.getString(at: start + 5, length: Int(domainLen)) ?? ""
            headerLen = 5 + Int(domainLen)
        case 0x04: // IPv6
            guard buffer.readableBytes >= 22 else { return }
            let bytes = buffer.getBytes(at: start + 4, length: 16) ?? []
            let groups = stride(from: 0, to: 16, by: 2).map {
                String(format: "%02x%02x", bytes[$0], bytes[$0 + 1])
            }
            host = groups.joined(separator: ":")
            headerLen = 20
        default:
            sendReply(context: context, code: 0x08)
            context.close(promise: nil)
            return
        }

        guard let port = buffer.getInteger(at: start + headerLen, as: UInt16.self) else { return }
        buffer.moveReaderIndex(forwardBy: headerLen + 2)

        guard destinationFilter(host, Int(port)) else {
            sendReply(context: context, code: 0x02) // Connection not allowed by ruleset
            context.close(promise: nil)
            return
        }
        state = .connected

        let channel = context.channel
        let boundSelf = NIOLoopBound(self, eventLoop: channel.eventLoop)
        onConnect(host, Int(port)).whenComplete { result in
            channel.eventLoop.execute {
                let handler = boundSelf.value
                switch result {
                case .success:
                    var reply = channel.allocator.buffer(capacity: 10)
                    reply.writeBytes([0x05, 0x00, 0x00, 0x01, 0, 0, 0, 0, 0, 0])
                    channel.writeAndFlush(reply, promise: nil)
                    let leftover = handler.buffer
                    handler.buffer.clear()
                    channel.pipeline.removeHandler(handler).whenComplete { _ in
                        if leftover.readableBytes > 0 {
                            channel.pipeline.fireChannelRead(leftover)
                        }
                    }
                case .failure:
                    var reply = channel.allocator.buffer(capacity: 10)
                    reply.writeBytes([0x05, 0x05, 0x00, 0x01, 0, 0, 0, 0, 0, 0])
                    channel.writeAndFlush(reply, promise: nil)
                    channel.close(promise: nil)
                }
            }
        }
    }

    private func sendReply(context: ChannelHandlerContext, code: UInt8) {
        var reply = context.channel.allocator.buffer(capacity: 10)
        reply.writeBytes([0x05, code, 0x00, 0x01, 0, 0, 0, 0, 0, 0])
        context.writeAndFlush(wrapOutboundOut(reply), promise: nil)
    }
}
