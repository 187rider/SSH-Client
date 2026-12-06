import Foundation
import NIOCore
import NIOPosix

enum OutboundProxyError: LocalizedError {
    case unsupportedAddress
    case handshakeFailed(String)

    var errorDescription: String? {
        switch self {
        case .unsupportedAddress: return "Invalid proxy host or port."
        case .handshakeFailed(let msg): return "Proxy handshake failed: \(msg)"
        }
    }
}

/// Ephemeral localhost relay that tunnels a single TCP connection (from Citadel) through an HTTP CONNECT or SOCKS5 proxy.
final class OutboundProxyRelay: @unchecked Sendable {
    let localPort: Int
    private let serverChannel: Channel

    private init(localPort: Int, serverChannel: Channel) {
        self.localPort = localPort
        self.serverChannel = serverChannel
    }

    static func start(
        proxy: ProxyConfig,
        proxyPassword: String?,
        targetHost: String,
        targetPort: Int,
        group: EventLoopGroup = MultiThreadedEventLoopGroup.singleton
    ) async throws -> OutboundProxyRelay {
        let proxyHost = proxy.host.trimmingCharacters(in: .whitespacesAndNewlines)
        let cleanTarget = targetHost.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !proxyHost.isEmpty,
              proxy.port > 0, proxy.port <= 65535,
              !cleanTarget.isEmpty,
              targetPort > 0, targetPort <= 65535,
              Self.isSafeHostToken(cleanTarget),
              Self.isSafeHeaderValue(proxy.username),
              Self.isSafeHeaderValue(proxyPassword ?? "") else {
            throw OutboundProxyError.unsupportedAddress
        }

        let bootstrap = ServerBootstrap(group: group)
            .serverChannelOption(.backlog, value: 8)
            .serverChannelOption(.socketOption(.so_reuseaddr), value: 1)
            .childChannelOption(.socketOption(.so_reuseaddr), value: 1)
            .childChannelInitializer { localChannel in
                Self.connectThroughProxy(
                    localChannel: localChannel,
                    proxy: proxy,
                    proxyPassword: proxyPassword,
                    targetHost: targetHost,
                    targetPort: targetPort,
                    group: group
                )
            }

        let serverChannel = try await bootstrap.bind(host: "127.0.0.1", port: 0).get()
        let boundPort = serverChannel.localAddress?.port ?? 0
        return OutboundProxyRelay(localPort: boundPort, serverChannel: serverChannel)
    }

    func close() {
        serverChannel.close(promise: nil)
    }

    private static func isSafeHostToken(_ value: String) -> Bool {
        guard !value.isEmpty, value.count <= 253 else { return false }
        return !value.unicodeScalars.contains { s in
            s.value < 0x21 || s.value == 0x7F || s == " " || s == "\r" || s == "\n"
        }
    }

    private static func isSafeHeaderValue(_ value: String) -> Bool {
        !value.unicodeScalars.contains { $0 == "\r" || $0 == "\n" || $0.value == 0 }
    }

    private static func connectThroughProxy(
        localChannel: Channel,
        proxy: ProxyConfig,
        proxyPassword: String?,
        targetHost: String,
        targetPort: Int,
        group: EventLoopGroup
    ) -> EventLoopFuture<Void> {
        let handshakePromise = localChannel.eventLoop.makePromise(of: Void.self)
        let (localGlue, remoteGlue) = ProxyGlueHandler.matchedPair()

        let clientBootstrap = ClientBootstrap(group: group)
            .channelInitializer { outboundChannel in
                switch proxy.type {
                case .none:
                    return outboundChannel.eventLoop.makeSucceededVoidFuture()
                case .httpConnect:
                    let handler = HTTPConnectClientHandler(
                        targetHost: targetHost,
                        targetPort: targetPort,
                        username: proxy.username,
                        password: proxyPassword ?? "",
                        promise: handshakePromise
                    )
                    return outboundChannel.pipeline.addHandler(handler)
                case .socks5:
                    let handler = SOCKS5ClientHandler(
                        targetHost: targetHost,
                        targetPort: targetPort,
                        username: proxy.username,
                        password: proxyPassword ?? "",
                        promise: handshakePromise
                    )
                    return outboundChannel.pipeline.addHandler(handler)
                }
            }

        return clientBootstrap.connect(host: proxy.host, port: proxy.port).flatMap { outboundChannel in
            handshakePromise.futureResult.flatMap {
                outboundChannel.pipeline.addHandler(remoteGlue).flatMap {
                    localChannel.pipeline.addHandler(localGlue)
                }.map {
                    outboundChannel.closeFuture.whenComplete { _ in
                        localChannel.close(promise: nil)
                    }
                    localChannel.closeFuture.whenComplete { _ in
                        outboundChannel.close(promise: nil)
                    }
                }
            }.flatMapError { err in
                outboundChannel.close(promise: nil)
                localChannel.close(promise: nil)
                return localChannel.eventLoop.makeFailedFuture(err)
            }
        }.flatMapError { err in
            localChannel.close(promise: nil)
            return localChannel.eventLoop.makeFailedFuture(err)
        }
    }
}

// MARK: - Bidirectional Proxy Glue

private final class ProxyGlueHandler: ChannelDuplexHandler, @unchecked Sendable {
    typealias InboundIn = NIOAny
    typealias OutboundIn = NIOAny
    typealias OutboundOut = NIOAny

    private var partner: ProxyGlueHandler?
    private var context: ChannelHandlerContext?
    private var pendingRead = false

    private init() {}

    static func matchedPair() -> (ProxyGlueHandler, ProxyGlueHandler) {
        let a = ProxyGlueHandler()
        let b = ProxyGlueHandler()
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

// MARK: - HTTP CONNECT Client Handshake

private final class HTTPConnectClientHandler: ChannelInboundHandler, RemovableChannelHandler, @unchecked Sendable {
    typealias InboundIn = ByteBuffer
    typealias OutboundOut = ByteBuffer

    private let targetHost: String
    private let targetPort: Int
    private let username: String
    private let password: String
    private let promise: EventLoopPromise<Void>
    private var buffer = ByteBuffer()
    private var completed = false

    init(targetHost: String, targetPort: Int, username: String, password: String, promise: EventLoopPromise<Void>) {
        self.targetHost = targetHost
        self.targetPort = targetPort
        self.username = username
        self.password = password
        self.promise = promise
    }

    private static let maxHandshakeBufferBytes = 65_536

    func channelActive(context: ChannelHandlerContext) {
        let hostForHeader = targetHost.contains(":") && !targetHost.hasPrefix("[")
            ? "[\(targetHost)]"
            : targetHost
        var req = "CONNECT \(hostForHeader):\(targetPort) HTTP/1.1\r\nHost: \(hostForHeader):\(targetPort)\r\n"
        if !username.isEmpty {
            let creds = Data("\(username):\(password)".utf8).base64EncodedString()
            req += "Proxy-Authorization: Basic \(creds)\r\n"
        }
        req += "\r\n"
        var out = context.channel.allocator.buffer(capacity: req.utf8.count)
        out.writeString(req)
        context.writeAndFlush(wrapOutboundOut(out), promise: nil)
    }

    func channelRead(context: ChannelHandlerContext, data: NIOAny) {
        var incoming = unwrapInboundIn(data)
        if buffer.readableBytes + incoming.readableBytes > Self.maxHandshakeBufferBytes {
            if !completed {
                completed = true
                promise.fail(OutboundProxyError.handshakeFailed("Proxy response header exceeded maximum size."))
            }
            context.close(promise: nil)
            return
        }
        buffer.writeBuffer(&incoming)
        guard !completed,
              let text = buffer.getString(at: buffer.readerIndex, length: buffer.readableBytes),
              let headerEnd = text.range(of: "\r\n\r\n") else {
            return
        }
        completed = true
        let headerBytes = text[..<headerEnd.upperBound].utf8.count
        buffer.moveReaderIndex(forwardBy: headerBytes)
        let statusLine = text.components(separatedBy: "\r\n").first ?? ""
        if statusLine.contains(" 200") {
            let leftover = buffer
            buffer.clear()
            let channel = context.channel
            channel.pipeline.removeHandler(self).whenComplete { [promise] _ in
                promise.succeed(())
                if leftover.readableBytes > 0 {
                    channel.pipeline.fireChannelRead(leftover)
                }
            }
        } else {
            promise.fail(OutboundProxyError.handshakeFailed(statusLine))
            context.close(promise: nil)
        }
    }

    func errorCaught(context: ChannelHandlerContext, error: Error) {
        if !completed {
            completed = true
            promise.fail(error)
        }
        context.close(promise: nil)
    }
}

// MARK: - SOCKS5 Client Handshake

private final class SOCKS5ClientHandler: ChannelInboundHandler, RemovableChannelHandler, @unchecked Sendable {
    typealias InboundIn = ByteBuffer
    typealias OutboundOut = ByteBuffer

    private enum Step {
        case greeting
        case userPassAuth
        case connect
        case done
    }

    private let targetHost: String
    private let targetPort: Int
    private let username: String
    private let password: String
    private let promise: EventLoopPromise<Void>
    private var step: Step = .greeting
    private var buffer = ByteBuffer()

    init(targetHost: String, targetPort: Int, username: String, password: String, promise: EventLoopPromise<Void>) {
        self.targetHost = targetHost
        self.targetPort = targetPort
        self.username = username
        self.password = password
        self.promise = promise
    }

    func channelActive(context: ChannelHandlerContext) {
        var out = context.channel.allocator.buffer(capacity: 4)
        if username.isEmpty {
            out.writeBytes([0x05, 0x01, 0x00])
        } else {
            out.writeBytes([0x05, 0x02, 0x00, 0x02])
        }
        context.writeAndFlush(wrapOutboundOut(out), promise: nil)
    }

    private static let maxHandshakeBufferBytes = 8_192

    func channelRead(context: ChannelHandlerContext, data: NIOAny) {
        var incoming = unwrapInboundIn(data)
        if buffer.readableBytes + incoming.readableBytes > Self.maxHandshakeBufferBytes {
            failAndClose(context: context, reason: "SOCKS5 proxy handshake exceeded maximum size.")
            return
        }
        buffer.writeBuffer(&incoming)

        switch step {
        case .greeting:
            guard buffer.readableBytes >= 2,
                  let ver = buffer.readInteger(as: UInt8.self),
                  let method = buffer.readInteger(as: UInt8.self),
                  ver == 0x05 else {
                if buffer.readableBytes >= 2 {
                    failAndClose(context: context, reason: "Invalid SOCKS5 greeting reply")
                }
                return
            }
            if method == 0x00 {
                sendConnectRequest(context: context)
            } else if method == 0x02 {
                sendUserPassAuth(context: context)
            } else {
                failAndClose(context: context, reason: "Proxy rejected SOCKS5 auth methods")
            }

        case .userPassAuth:
            guard buffer.readableBytes >= 2,
                  let _ = buffer.readInteger(as: UInt8.self),
                  let status = buffer.readInteger(as: UInt8.self) else {
                return
            }
            if status == 0x00 {
                sendConnectRequest(context: context)
            } else {
                failAndClose(context: context, reason: "SOCKS5 proxy authentication failed")
            }

        case .connect:
            let start = buffer.readerIndex
            guard buffer.readableBytes >= 4,
                  let ver = buffer.getInteger(at: start, as: UInt8.self),
                  let rep = buffer.getInteger(at: start + 1, as: UInt8.self),
                  let atyp = buffer.getInteger(at: start + 3, as: UInt8.self),
                  ver == 0x05 else {
                return
            }
            let totalLen: Int
            switch atyp {
            case 0x01: totalLen = 10
            case 0x03:
                guard buffer.readableBytes >= 5,
                      let dlen = buffer.getInteger(at: start + 4, as: UInt8.self) else { return }
                totalLen = 7 + Int(dlen)
            case 0x04: totalLen = 22
            default:
                failAndClose(context: context, reason: "Unsupported SOCKS5 address type")
                return
            }
            guard buffer.readableBytes >= totalLen else { return }
            buffer.moveReaderIndex(forwardBy: totalLen)
            if rep == 0x00 {
                step = .done
                let leftover = buffer
                buffer.clear()
                let channel = context.channel
                channel.pipeline.removeHandler(self).whenComplete { [promise] _ in
                    promise.succeed(())
                    if leftover.readableBytes > 0 {
                        channel.pipeline.fireChannelRead(leftover)
                    }
                }
            } else {
                failAndClose(context: context, reason: "SOCKS5 CONNECT failed (code \(rep))")
            }

        case .done:
            break
        }
    }

    private func sendUserPassAuth(context: ChannelHandlerContext) {
        step = .userPassAuth
        let uBytes = Array(username.utf8.prefix(255))
        let pBytes = Array(password.utf8.prefix(255))
        var out = context.channel.allocator.buffer(capacity: 3 + uBytes.count + pBytes.count)
        out.writeInteger(UInt8(0x01))
        out.writeInteger(UInt8(uBytes.count))
        out.writeBytes(uBytes)
        out.writeInteger(UInt8(pBytes.count))
        out.writeBytes(pBytes)
        context.writeAndFlush(wrapOutboundOut(out), promise: nil)
    }

    private func sendConnectRequest(context: ChannelHandlerContext) {
        step = .connect
        let hostBytes = Array(targetHost.utf8.prefix(255))
        var out = context.channel.allocator.buffer(capacity: 7 + hostBytes.count)
        out.writeBytes([0x05, 0x01, 0x00, 0x03, UInt8(hostBytes.count)])
        out.writeBytes(hostBytes)
        out.writeInteger(UInt16(targetPort))
        context.writeAndFlush(wrapOutboundOut(out), promise: nil)
    }

    private func failAndClose(context: ChannelHandlerContext, reason: String) {
        step = .done
        promise.fail(OutboundProxyError.handshakeFailed(reason))
        context.close(promise: nil)
    }

    func errorCaught(context: ChannelHandlerContext, error: Error) {
        if step != .done {
            step = .done
            promise.fail(error)
        }
        context.close(promise: nil)
    }
}
