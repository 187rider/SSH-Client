import Foundation
@preconcurrency import Citadel
import Crypto
import NIOCore
@preconcurrency import NIOSSH

enum HostKeyDecision: Sendable {
    case trustAndSave
    case trustOnce
    case reject
}

struct HostKeyVerificationNeeded: Error, Sendable {
    let hostPort: String
    let keyType: String
    let fingerprint: String
    let previousFingerprint: String?
    let rawPublicKey: String
}

struct PendingHostKeyPrompt: Identifiable, Sendable {
    let id = UUID()
    let hostPort: String
    let keyType: String
    let fingerprint: String
    let previousFingerprint: String?
    let rawPublicKey: String
    let resolve: @Sendable (HostKeyDecision) -> Void
}

@MainActor
final class HostKeyTrustService: ObservableObject {
    static let shared = HostKeyTrustService()

    @Published var pendingPrompt: PendingHostKeyPrompt?

    private var queue: [PendingHostKeyPrompt] = []
    private var sessionTrustedFingerprints: [String: String] = [:]

    private init() {}

    nonisolated static func formatHostPort(host: String, port: Int) -> String {
        let lower = host.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        if lower.contains(":") && !lower.hasPrefix("[") {
            return "[\(lower)]:\(port)"
        }
        return "\(lower):\(port)"
    }

    func trustedFingerprintSnapshot(forHostPort hostPort: String) -> String? {
        if let saved = AppStore.shared.data.knownHosts.first(where: { $0.hostPort == hostPort })?.fingerprint {
            return saved
        }
        return sessionTrustedFingerprints[hostPort]
    }

    func trustedFingerprintSnapshot(for host: String, port: Int) -> String? {
        let canonical = Self.formatHostPort(host: host, port: port)
        if let hit = trustedFingerprintSnapshot(forHostPort: canonical) {
            return hit
        }
        let legacy = "\(host.lowercased()):\(port)"
        if legacy != canonical {
            return trustedFingerprintSnapshot(forHostPort: legacy)
        }
        return nil
    }

    func validator(for host: String, port: Int) -> SSHHostKeyValidator {
        let hostPort = Self.formatHostPort(host: host, port: port)
        let expected = trustedFingerprintSnapshot(for: host, port: port)
        let delegate = SynchronousHostKeyDelegate(hostPort: hostPort, expectedFingerprint: expected)
        return .custom(delegate)
    }

    func requestUserDecision(for needed: HostKeyVerificationNeeded) async -> HostKeyDecision {
        // Re-check in case another concurrent task already prompted & saved it
        if let current = trustedFingerprintSnapshot(forHostPort: needed.hostPort),
           current == needed.fingerprint {
            return .trustOnce
        }

        return await withCheckedContinuation { continuation in
            let prompt = PendingHostKeyPrompt(
                hostPort: needed.hostPort,
                keyType: needed.keyType,
                fingerprint: needed.fingerprint,
                previousFingerprint: needed.previousFingerprint,
                rawPublicKey: needed.rawPublicKey
            ) { [weak self] decision in
                Task { @MainActor in
                    switch decision {
                    case .trustAndSave:
                        AppStore.shared.trustHostKey(
                            KnownHostEntry(
                                hostPort: needed.hostPort,
                                keyType: needed.keyType,
                                fingerprint: needed.fingerprint,
                                rawPublicKey: needed.rawPublicKey
                            )
                        )
                        self?.sessionTrustedFingerprints[needed.hostPort] = needed.fingerprint
                    case .trustOnce:
                        self?.sessionTrustedFingerprints[needed.hostPort] = needed.fingerprint
                    case .reject:
                        break
                    }
                    self?.advanceQueue()
                    continuation.resume(returning: decision)
                }
            }

            if pendingPrompt == nil {
                pendingPrompt = prompt
            } else {
                queue.append(prompt)
            }
        }
    }

    private func advanceQueue() {
        if queue.isEmpty {
            pendingPrompt = nil
        } else {
            pendingPrompt = queue.removeFirst()
        }
    }
}

struct HostKeyRejectedError: LocalizedError {
    var errorDescription: String? { "Host key rejected by user." }
}

private final class SynchronousHostKeyDelegate: NIOSSHClientServerAuthenticationDelegate, @unchecked Sendable {
    let hostPort: String
    let expectedFingerprint: String?

    init(hostPort: String, expectedFingerprint: String?) {
        self.hostPort = hostPort
        self.expectedFingerprint = expectedFingerprint
    }

    func validateHostKey(hostKey: NIOSSHPublicKey, validationCompletePromise: EventLoopPromise<Void>) {
        var buffer = ByteBufferAllocator().buffer(capacity: 128)
        _ = hostKey.write(to: &buffer)
        let rawBytes: [UInt8]
        if let len = buffer.getInteger(at: 0, as: UInt32.self), Int(len) + 4 == buffer.readableBytes {
            buffer.moveReaderIndex(forwardBy: 4)
            rawBytes = buffer.readBytes(length: buffer.readableBytes) ?? []
        } else {
            rawBytes = buffer.readBytes(length: buffer.readableBytes) ?? []
        }

        let digest = SHA256.hash(data: rawBytes)
        let base64FP = Data(digest).base64EncodedString().replacingOccurrences(of: "=", with: "")
        let fingerprint = "SHA256:\(base64FP)"
        let keyType = Self.extractKeyType(from: rawBytes)
        let hp = hostPort
        Task { @MainActor in
            SSHTraceLogService.shared.log(.keyExchange, "Server host key \(keyType) \(fingerprint) for \(hp)")
        }

        if let expectedFingerprint, expectedFingerprint == fingerprint {
            validationCompletePromise.succeed(())
            return
        }

        let rawBase64 = Data(rawBytes).base64EncodedString()
        validationCompletePromise.fail(
            HostKeyVerificationNeeded(
                hostPort: hostPort,
                keyType: keyType,
                fingerprint: fingerprint,
                previousFingerprint: expectedFingerprint,
                rawPublicKey: rawBase64
            )
        )
    }

    private static func extractKeyType(from bytes: [UInt8]) -> String {
        guard bytes.count >= 4 else { return "ssh-key" }
        let len = Int(UInt32(bytes[0]) << 24 | UInt32(bytes[1]) << 16 | UInt32(bytes[2]) << 8 | UInt32(bytes[3]))
        guard len > 0, 4 + len <= bytes.count else { return "ssh-key" }
        return String(bytes: bytes[4..<(4 + len)], encoding: .utf8) ?? "ssh-key"
    }
}
