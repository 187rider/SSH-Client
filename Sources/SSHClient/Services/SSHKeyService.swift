import Foundation
@preconcurrency import Citadel
import Crypto
import _CryptoExtras
import NIOCore
@preconcurrency import NIOSSH

enum SSHKeyServiceError: LocalizedError {
    case generationFailed(String)
    case keyNotFound(String)
    case unsupportedKeyFormat(String)
    case invalidPassphraseOrCorruptKey(String)

    var errorDescription: String? {
        switch self {
        case .generationFailed(let msg): return "Key generation failed: \(msg)"
        case .keyNotFound(let msg): return "SSH key not found: \(msg)"
        case .unsupportedKeyFormat(let msg): return "Unsupported SSH key format: \(msg)"
        case .invalidPassphraseOrCorruptKey(let msg): return "Failed to decrypt/parse SSH key: \(msg)"
        }
    }
}

enum SSHKeyService {
    struct GeneratedKeyPair: Sendable {
        let privateKey: String
        let publicKey: String
        let fingerprint: String
    }

    // MARK: - Key Generation (via /usr/bin/ssh-keygen)

    static func generateKeyPair(
        algorithm: SSHKeyAlgorithm,
        comment: String,
        passphrase: String
    ) async throws -> GeneratedKeyPair {
        try await Task.detached(priority: .userInitiated) {
            let tempDir = FileManager.default.temporaryDirectory
                .appendingPathComponent("sshclient-keygen-\(UUID().uuidString)", isDirectory: true)
            try FileManager.default.createDirectory(at: tempDir, withIntermediateDirectories: true, attributes: [.posixPermissions: 0o700])
            defer { try? FileManager.default.removeItem(at: tempDir) }

            let keyPath = tempDir.appendingPathComponent("id_key").path
            var args = ["-q"]
            switch algorithm {
            case .ed25519:
                args += ["-t", "ed25519"]
            case .ecdsaP256:
                args += ["-t", "ecdsa", "-b", "256"]
            case .rsa2048:
                args += ["-t", "rsa", "-b", "2048"]
            case .rsa4096:
                args += ["-t", "rsa", "-b", "4096"]
            }
            args += ["-C", comment, "-N", passphrase, "-f", keyPath]

            let result = try runProcess(executable: "/usr/bin/ssh-keygen", arguments: args)
            guard result.status == 0 else {
                throw SSHKeyServiceError.generationFailed(result.stderr.isEmpty ? "exit \(result.status)" : result.stderr)
            }

            let priv = try String(contentsOfFile: keyPath, encoding: .utf8)
            let pub = try String(contentsOfFile: keyPath + ".pub", encoding: .utf8)
                .trimmingCharacters(in: .whitespacesAndNewlines)
            let fp = try fingerprintForPublicKeyFile(keyPath + ".pub")
            return GeneratedKeyPair(privateKey: priv, publicKey: pub, fingerprint: fp)
        }.value
    }

    // MARK: - Import & Inspect

    static func inspectPrivateKey(
        rawPrivateKey: String,
        passphrase: String?
    ) async throws -> (algorithm: SSHKeyAlgorithm, publicKey: String, fingerprint: String) {
        try await Task.detached(priority: .userInitiated) {
            let tempDir = FileManager.default.temporaryDirectory
                .appendingPathComponent("sshclient-inspect-\(UUID().uuidString)", isDirectory: true)
            try FileManager.default.createDirectory(at: tempDir, withIntermediateDirectories: true, attributes: [.posixPermissions: 0o700])
            defer { try? FileManager.default.removeItem(at: tempDir) }

            let keyPath = tempDir.appendingPathComponent("id_key").path
            let normalized = rawPrivateKey.hasSuffix("\n") ? rawPrivateKey : rawPrivateKey + "\n"
            try normalized.write(toFile: keyPath, atomically: true, encoding: .utf8)
            try FileManager.default.setAttributes([.posixPermissions: 0o600], ofItemAtPath: keyPath)

            let pubRes = try runProcess(
                executable: "/usr/bin/ssh-keygen",
                arguments: ["-y", "-P", passphrase ?? "", "-f", keyPath]
            )
            guard pubRes.status == 0 else {
                throw SSHKeyServiceError.invalidPassphraseOrCorruptKey(pubRes.stderr)
            }
            let pubKey = pubRes.stdout.trimmingCharacters(in: .whitespacesAndNewlines)
            let pubPath = keyPath + ".pub"
            try (pubKey + "\n").write(toFile: pubPath, atomically: true, encoding: .utf8)
            let fp = try fingerprintForPublicKeyFile(pubPath)

            let algo: SSHKeyAlgorithm
            if pubKey.hasPrefix("ssh-ed25519") {
                algo = .ed25519
            } else if pubKey.hasPrefix("ecdsa-sha2-nistp256") {
                algo = .ecdsaP256
            } else if fp.contains("4096") {
                algo = .rsa4096
            } else {
                algo = .rsa2048
            }
            return (algo, pubKey, fp)
        }.value
    }

    private static func fingerprintForPublicKeyFile(_ pubPath: String) throws -> String {
        let fpRes = try runProcess(executable: "/usr/bin/ssh-keygen", arguments: ["-lf", pubPath])
        guard fpRes.status == 0 else {
            throw SSHKeyServiceError.generationFailed(fpRes.stderr)
        }
        // Output format: "256 SHA256:xxxx comment (ED25519)"
        let parts = fpRes.stdout.trimmingCharacters(in: .whitespacesAndNewlines).split(separator: " ")
        if parts.count >= 2 {
            return String(parts[1])
        }
        return fpRes.stdout.trimmingCharacters(in: .whitespacesAndNewlines)
    }

    // MARK: - Citadel Authentication Method Builder

    static func authenticationMethodBuilders(
        for host: SSHHost,
        keychainEntry: KeychainEntry? = nil,
        passwordOverride: String? = nil
    ) throws -> [@Sendable () -> SSHAuthenticationMethod] {
        if host.useKeychainAccess, let entry = keychainEntry {
            let trimmedUser = entry.username.trimmingCharacters(in: .whitespacesAndNewlines)
            let effectiveUser = trimmedUser.isEmpty ? host.username : trimmedUser
            let secrets = KeychainService.shared.loadKeychainEntrySecrets(for: entry.id)
            switch entry.authKind {
            case .password, .keyboardInteractive:
                let pw = passwordOverride ?? secrets.password ?? ""
                return [{ .passwordBased(username: effectiveUser, password: pw) }]
            case .publicKey:
                guard let priv = secrets.privateKey, !priv.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else {
                    throw SSHKeyServiceError.keyNotFound("Keychain entry '\(entry.name)' has no private key")
                }
                return try authMethodBuilders(username: effectiveUser, privateKeyText: priv, passphrase: secrets.passphrase)
            }
        }

        switch host.authType {
        case .none:
            let user = host.username
            return [{ .custom(NoneAuthDelegate(username: user)) }]

        case .password, .keyboardInteractive:
            let pw = passwordOverride ?? KeychainService.shared.loadHostPassword(for: host.id) ?? ""
            let user = host.username
            return [{ .passwordBased(username: user, password: pw) }]

        case .privateKey(let keyId):
            guard let pair = KeychainService.shared.loadPrivateKey(for: keyId) else {
                throw SSHKeyServiceError.keyNotFound("Vault key missing from Keychain")
            }
            return try authMethodBuilders(username: host.username, privateKeyText: pair.privateKey, passphrase: pair.passphrase)

        case .keyFile(let path):
            let expanded = (path as NSString).expandingTildeInPath
            guard let text = try? String(contentsOfFile: expanded, encoding: .utf8) else {
                throw SSHKeyServiceError.keyNotFound(expanded)
            }
            let pass = passwordOverride ?? KeychainService.shared.loadHostPassword(for: host.id)
            return try authMethodBuilders(username: host.username, privateKeyText: text, passphrase: pass)

        case .inlineKey:
            guard let inline = KeychainService.shared.loadHostInlineKey(for: host.id) else {
                throw SSHKeyServiceError.keyNotFound("Inline SSH private key is empty")
            }
            return try authMethodBuilders(username: host.username, privateKeyText: inline.privateKey, passphrase: inline.passphrase)
        }
    }

    static func authenticationMethod(
        for host: SSHHost,
        keychainEntry: KeychainEntry? = nil,
        passwordOverride: String? = nil
    ) throws -> SSHAuthenticationMethod {
        let builders = try authenticationMethodBuilders(
            for: host,
            keychainEntry: keychainEntry,
            passwordOverride: passwordOverride
        )
        return builders[0]()
    }

    static func authMethodBuilders(
        username: String,
        privateKeyText: String,
        passphrase: String?
    ) throws -> [@Sendable () -> SSHAuthenticationMethod] {
        let decryptionKey = passphrase.flatMap { $0.isEmpty ? nil : Data($0.utf8) }
        let trimmed = privateKeyText
            .replacingOccurrences(of: "\r\n", with: "\n")
            .trimmingCharacters(in: .whitespacesAndNewlines)

        // 1. Try Citadel's direct OpenSSH Ed25519 parser
        if let ed = try? Curve25519.Signing.PrivateKey(sshEd25519: trimmed, decryptionKey: decryptionKey) {
            Task { @MainActor in
                SSHTraceLogService.shared.log(.publicKey, "Prepared ssh-ed25519 key for \(username)")
            }
            return [{ .ed25519(username: username, privateKey: ed) }]
        }

        // 2. Try direct unencrypted RSA PEM (PKCS#1 or PKCS#8) -> RFC 8332 rsa-sha2-256 / rsa-sha2-512 first, legacy ssh-rsa last
        if let rsaSigningKey = try? _RSA.Signing.PrivateKey(unsafePEMRepresentation: trimmed) {
            Task { @MainActor in
                SSHTraceLogService.shared.log(.publicKey, "Prepared rsa-sha2-256 / rsa-sha2-512 key for \(username)")
            }
            return makeRSAAuthBuilders(
                username: username,
                rsaSigningKey: rsaSigningKey,
                openSSHRSAFallbackText: try? convertPrivateKeyToOpenSSH(trimmed, passphrase: nil),
                decryptionKey: nil
            )
        }

        // 3. Try direct CryptoKit PKCS8 / PEM ECDSA (P-256, P-384, P-521)
        if let p256 = try? P256.Signing.PrivateKey(pemRepresentation: trimmed) {
            return [{ .p256(username: username, privateKey: p256) }]
        }
        if let p384 = try? P384.Signing.PrivateKey(pemRepresentation: trimmed) {
            return [{ .p384(username: username, privateKey: p384) }]
        }
        if let p521 = try? P521.Signing.PrivateKey(pemRepresentation: trimmed) {
            return [{ .p521(username: username, privateKey: p521) }]
        }

        // 4. Convert OpenSSH or encrypted RSA key to unencrypted PEM (or PKCS#8) for RFC 8332 rsa-sha2-256 / rsa-sha2-512
        if let pem = try? convertPrivateKeyToPEM(trimmed, passphrase: passphrase),
           let rsaSigningKey = try? _RSA.Signing.PrivateKey(unsafePEMRepresentation: pem) {
            let legacySource: String?
            if (try? Insecure.RSA.PrivateKey(sshRsa: trimmed, decryptionKey: decryptionKey)) != nil {
                legacySource = trimmed
            } else {
                legacySource = try? convertPrivateKeyToOpenSSH(trimmed, passphrase: passphrase)
            }
            return makeRSAAuthBuilders(
                username: username,
                rsaSigningKey: rsaSigningKey,
                openSSHRSAFallbackText: legacySource,
                decryptionKey: legacySource == trimmed ? decryptionKey : nil
            )
        }

        // 5. Convert classic PEM / PKCS8 / encrypted Ed25519 or RSA to unencrypted OpenSSH format via ssh-keygen -o
        if let openSSH = try? convertPrivateKeyToOpenSSH(trimmed, passphrase: passphrase) {
            if let ed = try? Curve25519.Signing.PrivateKey(sshEd25519: openSSH, decryptionKey: nil) {
                return [{ .ed25519(username: username, privateKey: ed) }]
            }
            if (try? Insecure.RSA.PrivateKey(sshRsa: openSSH, decryptionKey: nil)) != nil {
                return [{
                    let rsa = try! Insecure.RSA.PrivateKey(sshRsa: openSSH, decryptionKey: nil)
                    return .rsa(username: username, privateKey: rsa)
                }]
            }
        }

        // 6. Convert OpenSSH ECDSA/RSA key to unencrypted PKCS8 PEM via ssh-keygen + openssl
        if let pkcs8 = try? convertPrivateKeyToPKCS8(trimmed, passphrase: passphrase) {
            if let rsaSigningKey = try? _RSA.Signing.PrivateKey(unsafePEMRepresentation: pkcs8) {
                return makeRSAAuthBuilders(
                    username: username,
                    rsaSigningKey: rsaSigningKey,
                    openSSHRSAFallbackText: try? convertPrivateKeyToOpenSSH(trimmed, passphrase: passphrase),
                    decryptionKey: nil
                )
            }
            if let p256 = try? P256.Signing.PrivateKey(pemRepresentation: pkcs8) {
                return [{ .p256(username: username, privateKey: p256) }]
            }
            if let p384 = try? P384.Signing.PrivateKey(pemRepresentation: pkcs8) {
                return [{ .p384(username: username, privateKey: p384) }]
            }
            if let p521 = try? P521.Signing.PrivateKey(pemRepresentation: pkcs8) {
                return [{ .p521(username: username, privateKey: p521) }]
            }
        }

        throw SSHKeyServiceError.unsupportedKeyFormat("Unable to parse private key (check algorithm or passphrase)")
    }

    static func authMethod(
        username: String,
        privateKeyText: String,
        passphrase: String?
    ) throws -> SSHAuthenticationMethod {
        let builders = try authMethodBuilders(username: username, privateKeyText: privateKeyText, passphrase: passphrase)
        return builders[0]()
    }

    private static func makeRSAAuthBuilders(
        username: String,
        rsaSigningKey: _RSA.Signing.PrivateKey,
        openSSHRSAFallbackText: String?,
        decryptionKey: Data?
    ) -> [@Sendable () -> SSHAuthenticationMethod] {
        var builders: [@Sendable () -> SSHAuthenticationMethod] = []
        if let sha256Key = try? RSASHA256PrivateKey(backing: rsaSigningKey) {
            builders.append {
                .custom(SingleKeyPublicKeyAuthDelegate(username: username, privateKey: NIOSSHPrivateKey(custom: sha256Key)))
            }
        }
        if let sha512Key = try? RSASHA512PrivateKey(backing: rsaSigningKey) {
            builders.append {
                .custom(SingleKeyPublicKeyAuthDelegate(username: username, privateKey: NIOSSHPrivateKey(custom: sha512Key)))
            }
        }
        if let openSSHRSAFallbackText,
           (try? Insecure.RSA.PrivateKey(sshRsa: openSSHRSAFallbackText, decryptionKey: decryptionKey)) != nil {
            builders.append {
                let legacy = try! Insecure.RSA.PrivateKey(sshRsa: openSSHRSAFallbackText, decryptionKey: decryptionKey)
                return .rsa(username: username, privateKey: legacy)
            }
        }
        return builders
    }

    private static func convertPrivateKeyToPEM(_ keyText: String, passphrase: String?) throws -> String {
        let tempDir = FileManager.default.temporaryDirectory
            .appendingPathComponent("sshclient-pem-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: tempDir, withIntermediateDirectories: true, attributes: [.posixPermissions: 0o700])
        defer { try? FileManager.default.removeItem(at: tempDir) }

        let keyPath = tempDir.appendingPathComponent("id_key").path
        let normalized = keyText.hasSuffix("\n") ? keyText : keyText + "\n"
        try normalized.write(toFile: keyPath, atomically: true, encoding: .utf8)
        try FileManager.default.setAttributes([.posixPermissions: 0o600], ofItemAtPath: keyPath)

        let res = try runProcess(
            executable: "/usr/bin/ssh-keygen",
            arguments: ["-p", "-P", passphrase ?? "", "-N", "", "-m", "PEM", "-f", keyPath]
        )
        guard res.status == 0 else {
            throw SSHKeyServiceError.invalidPassphraseOrCorruptKey(res.stderr)
        }
        return try String(contentsOfFile: keyPath, encoding: .utf8)
    }

    private static func convertPrivateKeyToOpenSSH(_ keyText: String, passphrase: String?) throws -> String {
        let tempDir = FileManager.default.temporaryDirectory
            .appendingPathComponent("sshclient-openssh-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: tempDir, withIntermediateDirectories: true, attributes: [.posixPermissions: 0o700])
        defer { try? FileManager.default.removeItem(at: tempDir) }

        let keyPath = tempDir.appendingPathComponent("id_key").path
        let normalized = keyText.hasSuffix("\n") ? keyText : keyText + "\n"
        try normalized.write(toFile: keyPath, atomically: true, encoding: .utf8)
        try FileManager.default.setAttributes([.posixPermissions: 0o600], ofItemAtPath: keyPath)

        let res = try runProcess(
            executable: "/usr/bin/ssh-keygen",
            arguments: ["-p", "-P", passphrase ?? "", "-N", "", "-o", "-f", keyPath]
        )
        guard res.status == 0 else {
            throw SSHKeyServiceError.invalidPassphraseOrCorruptKey(res.stderr)
        }
        return try String(contentsOfFile: keyPath, encoding: .utf8)
    }

    private static func convertPrivateKeyToPKCS8(_ keyText: String, passphrase: String?) throws -> String {
        let tempDir = FileManager.default.temporaryDirectory
            .appendingPathComponent("sshclient-conv-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: tempDir, withIntermediateDirectories: true, attributes: [.posixPermissions: 0o700])
        defer { try? FileManager.default.removeItem(at: tempDir) }

        let keyPath = tempDir.appendingPathComponent("id_key").path
        let normalized = keyText.hasSuffix("\n") ? keyText : keyText + "\n"
        try normalized.write(toFile: keyPath, atomically: true, encoding: .utf8)
        try FileManager.default.setAttributes([.posixPermissions: 0o600], ofItemAtPath: keyPath)

        // Strip passphrase & convert to classic PEM via ssh-keygen -p
        _ = try runProcess(
            executable: "/usr/bin/ssh-keygen",
            arguments: ["-p", "-P", passphrase ?? "", "-N", "", "-m", "PEM", "-f", keyPath]
        )
        let pkcs8Res = try runProcess(
            executable: "/usr/bin/openssl",
            arguments: ["pkcs8", "-topk8", "-nocrypt", "-in", keyPath]
        )
        guard pkcs8Res.status == 0 else {
            throw SSHKeyServiceError.unsupportedKeyFormat(pkcs8Res.stderr)
        }
        return pkcs8Res.stdout
    }

    // MARK: - Process Helper

    private struct ProcessOutput {
        let status: Int32
        let stdout: String
        let stderr: String
    }

    private static func runProcess(executable: String, arguments: [String]) throws -> ProcessOutput {
        let process = Process()
        process.executableURL = URL(fileURLWithPath: executable)
        process.arguments = arguments

        let outPipe = Pipe()
        let errPipe = Pipe()
        process.standardOutput = outPipe
        process.standardError = errPipe

        try process.run()
        process.waitUntilExit()

        let outData = outPipe.fileHandleForReading.readDataToEndOfFile()
        let errData = errPipe.fileHandleForReading.readDataToEndOfFile()
        return ProcessOutput(
            status: process.terminationStatus,
            stdout: String(data: outData, encoding: .utf8) ?? "",
            stderr: String(data: errData, encoding: .utf8) ?? ""
        )
    }
}

private final class NoneAuthDelegate: NIOSSHClientUserAuthenticationDelegate, @unchecked Sendable {
    private let username: String
    private var attempted = false

    init(username: String) {
        self.username = username
    }

    func nextAuthenticationType(
        availableMethods: NIOSSHAvailableUserAuthenticationMethods,
        nextChallengePromise: EventLoopPromise<NIOSSHUserAuthenticationOffer?>
    ) {
        if attempted {
            nextChallengePromise.succeed(nil)
            return
        }
        attempted = true
        nextChallengePromise.succeed(NIOSSHUserAuthenticationOffer(username: username, serviceName: "", offer: .none))
    }
}
