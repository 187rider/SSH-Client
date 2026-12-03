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
        for id in Array(states.keys) {
            stop(ruleId: id)
        }
    }

    // MARK: - Local Forward (-L)

    nonisolated private func runLocalForward(rule: PortForwardRule, client: SSHClient) async throws {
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
        let group = MultiThreadedEventLoopGroup.singleton
        let ruleId = rule.id

        let bootstrap = ServerBootstrap(group: group)
            .serverChannelOption(.backlog, value: 256)
            .serverChannelOption(.socketOption(.so_reuseaddr), value: 1)
            .childChannelOption(.socketOption(.so_reuseaddr), value: 1)
            .childChannelInitializer { [weak self] localChannel in
                let handler = SOCKS5FrontendHandler { [weak self] dstHost, dstPort in
                    guard let self else {
                        return localChannel.eventLoop.makeFailedFuture(CancellationError())
                    }
                    return self.bridgeLocalChannel(
                        localChannel,
                        sshClient: client,
                        targetHost: dstHost,
                        targetPort: dstPort,
                        ruleId: ruleId
                    )
                }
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
        let ruleId = rule.id
        try await client.runRemotePortForward(
            host: rule.bindHost,
            port: rule.bindPort,
            forwardingTo: rule.targetHost,
            port: rule.targetPort
        ) { _ in
            await MainActor.run {
                self.states[ruleId]?.status = .running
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

// MARK: - SOCKS5 Handshake Handler (RFC 1928)

private final class SOCKS5FrontendHandler: ChannelInboundHandler, RemovableChannelHandler, @unchecked Sendable {
    typealias InboundIn = ByteBuffer
    typealias OutboundOut = ByteBuffer

    private enum State {
        case greeting
        case request
        case connected
    }

    private var state: State = .greeting
    private var buffer = ByteBuffer()
    private let onConnect: @Sendable (String, Int) -> EventLoopFuture<Void>

    init(onConnect: @escaping @Sendable (String, Int) -> EventLoopFuture<Void>) {
        self.onConnect = onConnect
    }

    func channelRead(context: ChannelHandlerContext, data: NIOAny) {
        var incoming = unwrapInboundIn(data)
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
            buffer.moveReaderIndex(forwardBy: 2 + Int(nmethods))
            var reply = context.channel.allocator.buffer(capacity: 2)
            reply.writeBytes([0x05, 0x00]) // NO AUTHENTICATION REQUIRED
            context.writeAndFlush(wrapOutboundOut(reply), promise: nil)
            state = .request
            if buffer.readableBytes > 0 {
                parseRequest(context: context)
            }

        case .request:
            parseRequest(context: context)

        case .connected:
            context.fireChannelRead(NIOAny(buffer))
            buffer.clear()
        }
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
