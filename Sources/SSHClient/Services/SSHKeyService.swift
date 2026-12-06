import Darwin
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
    case appLocked

    var errorDescription: String? {
        switch self {
        case .generationFailed(let msg): return "Key generation failed: \(msg)"
        case .keyNotFound(let msg): return "SSH key not found: \(msg)"
        case .unsupportedKeyFormat(let msg): return "Unsupported SSH key format: \(msg)"
        case .invalidPassphraseOrCorruptKey(let msg): return "Failed to decrypt/parse SSH key: \(msg)"
        case .appLocked: return "SSH Client is locked. Unlock to access SSH credentials."
        }
    }
}

enum SSHKeyService {
    struct GeneratedKeyPair: Sendable {
        let privateKey: String
        let publicKey: String
        let fingerprint: String
    }

    private static let tempPrefixes = [
        "sshclient-keygen-",
        "sshclient-inspect-",
        "sshclient-pem-",
        "sshclient-openssh-",
        "sshclient-conv-",
        "sshclient-edit-",
    ]

    /// Sweeps any leftover temporary key or editor artifacts from a previous crashed/killed run.
    static func cleanupStaleTempArtifacts() {
        let fm = FileManager.default
        let tmp = fm.temporaryDirectory
        guard let items = try? fm.contentsOfDirectory(at: tmp, includingPropertiesForKeys: nil) else {
            return
        }
        for item in items {
            let name = item.lastPathComponent
            if tempPrefixes.contains(where: { name.hasPrefix($0) }) {
                wipeAndRemoveDirectory(item)
            }
        }
    }

    // MARK: - Key Generation (via /usr/bin/ssh-keygen without passphrase on argv)

    static func generateKeyPair(
        algorithm: SSHKeyAlgorithm,
        comment: String,
        passphrase: String
    ) async throws -> GeneratedKeyPair {
        try await Task.detached(priority: .userInitiated) {
            let tempDir = try makeSecureTempDir(prefix: "sshclient-keygen")
            defer { wipeAndRemoveDirectory(tempDir) }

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
            args += ["-C", comment, "-f", keyPath]

            let result: ProcessOutput
            if passphrase.isEmpty {
                args += ["-N", ""]
                result = try runProcess(executable: "/usr/bin/ssh-keygen", arguments: args)
            } else {
                // Supply non-empty passphrase strictly via SSH_ASKPASS (never argv).
                result = try runSSHKeygenWithAskpass(arguments: args, passphrase: passphrase, tempDir: tempDir)
            }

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
            let tempDir = try makeSecureTempDir(prefix: "sshclient-inspect")
            defer { wipeAndRemoveDirectory(tempDir) }

            let keyURL = tempDir.appendingPathComponent("id_key")
            let normalized = rawPrivateKey.hasSuffix("\n") ? rawPrivateKey : rawPrivateKey + "\n"
            try writeSecureFile(Data(normalized.utf8), to: keyURL, mode: 0o600)

            let pubRes: ProcessOutput
            if let pass = passphrase, !pass.isEmpty {
                pubRes = try runSSHKeygenWithAskpass(
                    arguments: ["-y", "-f", keyURL.path],
                    passphrase: pass,
                    tempDir: tempDir
                )
            } else {
                pubRes = try runProcess(
                    executable: "/usr/bin/ssh-keygen",
                    arguments: ["-y", "-P", "", "-f", keyURL.path]
                )
            }
            guard pubRes.status == 0 else {
                throw SSHKeyServiceError.invalidPassphraseOrCorruptKey(pubRes.stderr)
            }

            let pubKey = pubRes.stdout.trimmingCharacters(in: .whitespacesAndNewlines)
            let pubURL = tempDir.appendingPathComponent("id_key.pub")
            try writeSecureFile(Data((pubKey + "\n").utf8), to: pubURL, mode: 0o600)
            let fp = try fingerprintForPublicKeyFile(pubURL.path)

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
        guard !SecurityLockService.isCurrentlyLocked else {
            throw SSHKeyServiceError.appLocked
        }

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

        // 1. Try Citadel's direct OpenSSH Ed25519 parser (in-process, no temp files or child process)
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

        // 4. Convert OpenSSH or encrypted RSA key to unencrypted PEM for RFC 8332 rsa-sha2-256 / rsa-sha2-512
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

        // 5. Convert classic PEM / PKCS8 / encrypted Ed25519 or RSA to unencrypted OpenSSH format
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

        // 6. Convert OpenSSH ECDSA/RSA key to unencrypted PKCS8 PEM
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
        let tempDir = try makeSecureTempDir(prefix: "sshclient-pem")
        defer { wipeAndRemoveDirectory(tempDir) }

        let keyURL = tempDir.appendingPathComponent("id_key")
        let normalized = keyText.hasSuffix("\n") ? keyText : keyText + "\n"
        try writeSecureFile(Data(normalized.utf8), to: keyURL, mode: 0o600)

        let res = try runKeygenReencrypt(
            extraArgs: ["-m", "PEM"],
            keyPath: keyURL.path,
            oldPassphrase: passphrase,
            tempDir: tempDir
        )
        guard res.status == 0 else {
            throw SSHKeyServiceError.invalidPassphraseOrCorruptKey(res.stderr)
        }
        return try String(contentsOf: keyURL, encoding: .utf8)
    }

    private static func convertPrivateKeyToOpenSSH(_ keyText: String, passphrase: String?) throws -> String {
        let tempDir = try makeSecureTempDir(prefix: "sshclient-openssh")
        defer { wipeAndRemoveDirectory(tempDir) }

        let keyURL = tempDir.appendingPathComponent("id_key")
        let normalized = keyText.hasSuffix("\n") ? keyText : keyText + "\n"
        try writeSecureFile(Data(normalized.utf8), to: keyURL, mode: 0o600)

        let res = try runKeygenReencrypt(
            extraArgs: ["-o"],
            keyPath: keyURL.path,
            oldPassphrase: passphrase,
            tempDir: tempDir
        )
        guard res.status == 0 else {
            throw SSHKeyServiceError.invalidPassphraseOrCorruptKey(res.stderr)
        }
        return try String(contentsOf: keyURL, encoding: .utf8)
    }

    private static func convertPrivateKeyToPKCS8(_ keyText: String, passphrase: String?) throws -> String {
        let tempDir = try makeSecureTempDir(prefix: "sshclient-conv")
        defer { wipeAndRemoveDirectory(tempDir) }

        let keyURL = tempDir.appendingPathComponent("id_key")
        let normalized = keyText.hasSuffix("\n") ? keyText : keyText + "\n"
        try writeSecureFile(Data(normalized.utf8), to: keyURL, mode: 0o600)

        _ = try runKeygenReencrypt(
            extraArgs: ["-m", "PEM"],
            keyPath: keyURL.path,
            oldPassphrase: passphrase,
            tempDir: tempDir
        )
        let pkcs8Res = try runProcess(
            executable: "/usr/bin/openssl",
            arguments: ["pkcs8", "-topk8", "-nocrypt", "-in", keyURL.path]
        )
        guard pkcs8Res.status == 0 else {
            throw SSHKeyServiceError.unsupportedKeyFormat(pkcs8Res.stderr)
        }
        return pkcs8Res.stdout
    }

    private static func runKeygenReencrypt(
        extraArgs: [String],
        keyPath: String,
        oldPassphrase: String?,
        tempDir: URL
    ) throws -> ProcessOutput {
        if let pass = oldPassphrase, !pass.isEmpty {
            // Omit -P so the secret passphrase never appears in argv; supply via SSH_ASKPASS.
            let args = ["-p", "-N", ""] + extraArgs + ["-f", keyPath]
            return try runSSHKeygenWithAskpass(arguments: args, passphrase: pass, tempDir: tempDir)
        } else {
            let args = ["-p", "-P", "", "-N", ""] + extraArgs + ["-f", keyPath]
            return try runProcess(executable: "/usr/bin/ssh-keygen", arguments: args)
        }
    }

    // MARK: - Secure Temp Files & Askpass Helper

    static func makeSecureTempDir(prefix: String) throws -> URL {
        let tempDir = FileManager.default.temporaryDirectory
            .appendingPathComponent("\(prefix)-\(UUID().uuidString)", isDirectory: true)
        guard Darwin.mkdir(tempDir.path, 0o700) == 0 else {
            throw NSError(domain: NSPOSIXErrorDomain, code: Int(errno))
        }
        // Enforce exact 0700 regardless of process umask and verify directory ownership & non-symlink.
        _ = Darwin.chmod(tempDir.path, 0o700)
        var st = stat()
        guard Darwin.lstat(tempDir.path, &st) == 0,
              (st.st_mode & S_IFMT) == S_IFDIR,
              st.st_uid == Darwin.getuid() else {
            try? FileManager.default.removeItem(at: tempDir)
            throw NSError(domain: NSPOSIXErrorDomain, code: Int(EPERM))
        }
        return tempDir
    }

    /// Creates a new file with restrictive POSIX permissions *before* any secret bytes are written,
    /// enforcing exact mode via `fchmod` regardless of process umask.
    static func writeSecureFile(_ data: Data, to url: URL, mode: mode_t = 0o600) throws {
        let fd = Darwin.open(url.path, O_WRONLY | O_CREAT | O_EXCL | O_NOFOLLOW, mode)
        guard fd >= 0 else {
            throw NSError(domain: NSPOSIXErrorDomain, code: Int(errno))
        }
        defer { Darwin.close(fd) }
        _ = Darwin.fchmod(fd, mode)

        try data.withUnsafeBytes { rawBuf in
            guard let base = rawBuf.baseAddress else { return }
            var remaining = rawBuf.count
            var offset = 0
            while remaining > 0 {
                let written = Darwin.write(fd, base.advanced(by: offset), remaining)
                if written < 0 {
                    if errno == EINTR { continue }
                    throw NSError(domain: NSPOSIXErrorDomain, code: Int(errno))
                }
                remaining -= written
                offset += written
            }
        }
    }

    /// Recursively wipes regular files inside `dir` without EVER following symlinks,
    /// opening each regular file with `O_NOFOLLOW` + `fstat` verification before zero-overwriting.
    static func wipeAndRemoveDirectory(_ dir: URL) {
        let fm = FileManager.default
        var rootStat = stat()
        guard Darwin.lstat(dir.path, &rootStat) == 0 else { return }

        // If the top-level entry is a symlink, unlink it without following.
        if (rootStat.st_mode & S_IFMT) == S_IFLNK {
            _ = Darwin.unlink(dir.path)
            return
        }

        if (rootStat.st_mode & S_IFMT) == S_IFREG {
            wipeSingleRegularFileNoFollow(path: dir.path)
            _ = Darwin.unlink(dir.path)
            return
        }

        guard (rootStat.st_mode & S_IFMT) == S_IFDIR, rootStat.st_uid == Darwin.getuid() else {
            return
        }

        if let children = try? fm.contentsOfDirectory(at: dir, includingPropertiesForKeys: nil) {
            for child in children {
                var childStat = stat()
                guard Darwin.lstat(child.path, &childStat) == 0 else { continue }
                let ftype = childStat.st_mode & S_IFMT
                if ftype == S_IFLNK {
                    _ = Darwin.unlink(child.path)
                } else if ftype == S_IFDIR {
                    wipeAndRemoveDirectory(child)
                } else if ftype == S_IFREG {
                    wipeSingleRegularFileNoFollow(path: child.path)
                    _ = Darwin.unlink(child.path)
                }
            }
        }
        _ = Darwin.rmdir(dir.path)
        if fm.fileExists(atPath: dir.path) {
            try? fm.removeItem(at: dir)
        }
    }

    private static func wipeSingleRegularFileNoFollow(path: String) {
        let fd = Darwin.open(path, O_WRONLY | O_NOFOLLOW)
        guard fd >= 0 else { return }
        defer { Darwin.close(fd) }

        var st = stat()
        guard Darwin.fstat(fd, &st) == 0,
              (st.st_mode & S_IFMT) == S_IFREG,
              st.st_uid == Darwin.getuid(),
              st.st_size > 0 else {
            return
        }

        var remaining = Int(st.st_size)
        let zeros = [UInt8](repeating: 0, count: min(remaining, 4096))
        _ = Darwin.lseek(fd, 0, SEEK_SET)
        zeros.withUnsafeBytes { rawBuf in
            guard let base = rawBuf.baseAddress else { return }
            while remaining > 0 {
                let toWrite = min(remaining, rawBuf.count)
                let written = Darwin.write(fd, base, toWrite)
                if written <= 0 { break }
                remaining -= written
            }
        }
    }

    /// Runs `/usr/bin/ssh-keygen` with `SSH_ASKPASS` + `SSH_ASKPASS_REQUIRE=force` so the passphrase
    /// is read from a `0600` file inside the `0700` temp directory and never placed in argv.
    private static func runSSHKeygenWithAskpass(
        arguments: [String],
        passphrase: String,
        tempDir: URL
    ) throws -> ProcessOutput {
        let passFile = tempDir.appendingPathComponent("askpass_secret_\(UUID().uuidString)")
        let scriptFile = tempDir.appendingPathComponent("askpass_\(UUID().uuidString).sh")

        try writeSecureFile(Data((passphrase + "\n").utf8), to: passFile, mode: 0o600)
        let script = "#!/bin/sh\nexec /bin/cat \(ShellQuoting.quote(passFile.path))\n"
        try writeSecureFile(Data(script.utf8), to: scriptFile, mode: 0o700)

        var env = ProcessInfo.processInfo.environment
        env["SSH_ASKPASS"] = scriptFile.path
        env["SSH_ASKPASS_REQUIRE"] = "force"
        env["DISPLAY"] = "sshclient:0"

        return try runProcess(
            executable: "/usr/bin/ssh-keygen",
            arguments: arguments,
            environment: env,
            detachStdin: true
        )
    }

    // MARK: - Process Helper

    private struct ProcessOutput {
        let status: Int32
        let stdout: String
        let stderr: String
    }

    private static func runProcess(
        executable: String,
        arguments: [String],
        environment: [String: String]? = nil,
        detachStdin: Bool = false
    ) throws -> ProcessOutput {
        let process = Process()
        process.executableURL = URL(fileURLWithPath: executable)
        process.arguments = arguments
        if let environment {
            process.environment = environment
        }
        if detachStdin {
            process.standardInput = FileHandle.nullDevice
        }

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
