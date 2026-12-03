import Foundation
@preconcurrency import Citadel
import Crypto
import _CryptoExtras
import NIOCore
@preconcurrency import NIOSSH

// MARK: - Wire Encoding Helpers

private func writeSSHPositiveMPInt(_ value: Data, to buffer: inout ByteBuffer) -> Int {
    let trimmed = value.drop(while: { $0 == 0 })
    if trimmed.isEmpty {
        return buffer.writeInteger(UInt32(0))
    }
    let needsLeadingZero = ((trimmed.first ?? 0) & 0x80) != 0
    var written = 0
    if needsLeadingZero {
        written += buffer.writeInteger(UInt32(trimmed.count + 1))
        written += buffer.writeInteger(UInt8(0))
    } else {
        written += buffer.writeInteger(UInt32(trimmed.count))
    }
    written += buffer.writeBytes(trimmed)
    return written
}

private func writeSSHString(_ data: Data, to buffer: inout ByteBuffer) -> Int {
    var written = buffer.writeInteger(UInt32(data.count))
    written += buffer.writeBytes(data)
    return written
}

private func readSSHStringData(from buffer: inout ByteBuffer) -> Data? {
    guard let length = buffer.readInteger(as: UInt32.self),
          let bytes = buffer.readBytes(length: Int(length))
    else {
        return nil
    }
    return Data(bytes)
}

private func stripLeadingZeros(_ data: Data) -> Data {
    let trimmed = Data(data.drop(while: { $0 == 0 }))
    return trimmed.isEmpty ? Data([0]) : trimmed
}

// MARK: - rsa-sha2-256 (RFC 8332)

struct RSASHA256Signature: NIOSSHSignatureProtocol, Sendable {
    static let signaturePrefix = "rsa-sha2-256"

    let rawRepresentation: Data

    init(rawRepresentation: Data) {
        self.rawRepresentation = rawRepresentation
    }

    func write(to buffer: inout ByteBuffer) -> Int {
        writeSSHString(rawRepresentation, to: &buffer)
    }

    static func read(from buffer: inout ByteBuffer) throws -> RSASHA256Signature {
        guard let data = readSSHStringData(from: &buffer) else {
            throw SSHKeyServiceError.unsupportedKeyFormat("Invalid rsa-sha2-256 signature blob")
        }
        return RSASHA256Signature(rawRepresentation: data)
    }
}

struct RSASHA256PublicKey: NIOSSHPublicKeyProtocol, Sendable {
    static let publicKeyPrefix = "rsa-sha2-256"
    static let keyBlobPrefix = "ssh-rsa"

    let backing: _RSA.Signing.PublicKey
    let publicExponent: Data
    let modulus: Data

    init(backing: _RSA.Signing.PublicKey) throws {
        let primitives = try backing.getKeyPrimitives()
        self.backing = backing
        self.publicExponent = primitives.publicExponent
        self.modulus = primitives.modulus
    }

    var rawRepresentation: Data {
        var buffer = ByteBuffer()
        _ = write(to: &buffer)
        return Data(buffer.readableBytesView)
    }

    func isValidSignature<D: DataProtocol>(_ signature: NIOSSHSignatureProtocol, for data: D) -> Bool {
        guard let sig = signature as? RSASHA256Signature else { return false }
        let digest = SHA256.hash(data: data)
        return backing.isValidSignature(.init(rawRepresentation: sig.rawRepresentation), for: digest, padding: .insecurePKCS1v1_5)
    }

    func write(to buffer: inout ByteBuffer) -> Int {
        var written = 0
        written += writeSSHPositiveMPInt(publicExponent, to: &buffer)
        written += writeSSHPositiveMPInt(modulus, to: &buffer)
        return written
    }

    static func read(from buffer: inout ByteBuffer) throws -> RSASHA256PublicKey {
        guard let eData = readSSHStringData(from: &buffer),
              let nData = readSSHStringData(from: &buffer)
        else {
            throw SSHKeyServiceError.unsupportedKeyFormat("Invalid rsa-sha2-256 public key blob")
        }
        let pub = try _RSA.Signing.PublicKey(n: stripLeadingZeros(nData), e: stripLeadingZeros(eData))
        return try RSASHA256PublicKey(backing: pub)
    }
}

struct RSASHA256PrivateKey: NIOSSHPrivateKeyProtocol, Sendable {
    static let keyPrefix = "rsa-sha2-256"

    private let backing: _RSA.Signing.PrivateKey
    private let rsaPublicKey: RSASHA256PublicKey

    init(backing: _RSA.Signing.PrivateKey) throws {
        self.backing = backing
        self.rsaPublicKey = try RSASHA256PublicKey(backing: backing.publicKey)
    }

    var publicKey: NIOSSHPublicKeyProtocol {
        rsaPublicKey
    }

    func signature<D: DataProtocol>(for data: D) throws -> NIOSSHSignatureProtocol {
        let digest = SHA256.hash(data: data)
        let sig = try backing.signature(for: digest, padding: .insecurePKCS1v1_5)
        return RSASHA256Signature(rawRepresentation: sig.rawRepresentation)
    }
}

// MARK: - rsa-sha2-512 (RFC 8332)

struct RSASHA512Signature: NIOSSHSignatureProtocol, Sendable {
    static let signaturePrefix = "rsa-sha2-512"

    let rawRepresentation: Data

    init(rawRepresentation: Data) {
        self.rawRepresentation = rawRepresentation
    }

    func write(to buffer: inout ByteBuffer) -> Int {
        writeSSHString(rawRepresentation, to: &buffer)
    }

    static func read(from buffer: inout ByteBuffer) throws -> RSASHA512Signature {
        guard let data = readSSHStringData(from: &buffer) else {
            throw SSHKeyServiceError.unsupportedKeyFormat("Invalid rsa-sha2-512 signature blob")
        }
        return RSASHA512Signature(rawRepresentation: data)
    }
}

struct RSASHA512PublicKey: NIOSSHPublicKeyProtocol, Sendable {
    static let publicKeyPrefix = "rsa-sha2-512"
    static let keyBlobPrefix = "ssh-rsa"

    let backing: _RSA.Signing.PublicKey
    let publicExponent: Data
    let modulus: Data

    init(backing: _RSA.Signing.PublicKey) throws {
        let primitives = try backing.getKeyPrimitives()
        self.backing = backing
        self.publicExponent = primitives.publicExponent
        self.modulus = primitives.modulus
    }

    var rawRepresentation: Data {
        var buffer = ByteBuffer()
        _ = write(to: &buffer)
        return Data(buffer.readableBytesView)
    }

    func isValidSignature<D: DataProtocol>(_ signature: NIOSSHSignatureProtocol, for data: D) -> Bool {
        guard let sig = signature as? RSASHA512Signature else { return false }
        let digest = SHA512.hash(data: data)
        return backing.isValidSignature(.init(rawRepresentation: sig.rawRepresentation), for: digest, padding: .insecurePKCS1v1_5)
    }

    func write(to buffer: inout ByteBuffer) -> Int {
        var written = 0
        written += writeSSHPositiveMPInt(publicExponent, to: &buffer)
        written += writeSSHPositiveMPInt(modulus, to: &buffer)
        return written
    }

    static func read(from buffer: inout ByteBuffer) throws -> RSASHA512PublicKey {
        guard let eData = readSSHStringData(from: &buffer),
              let nData = readSSHStringData(from: &buffer)
        else {
            throw SSHKeyServiceError.unsupportedKeyFormat("Invalid rsa-sha2-512 public key blob")
        }
        let pub = try _RSA.Signing.PublicKey(n: stripLeadingZeros(nData), e: stripLeadingZeros(eData))
        return try RSASHA512PublicKey(backing: pub)
    }
}

struct RSASHA512PrivateKey: NIOSSHPrivateKeyProtocol, Sendable {
    static let keyPrefix = "rsa-sha2-512"

    private let backing: _RSA.Signing.PrivateKey
    private let rsaPublicKey: RSASHA512PublicKey

    init(backing: _RSA.Signing.PrivateKey) throws {
        self.backing = backing
        self.rsaPublicKey = try RSASHA512PublicKey(backing: backing.publicKey)
    }

    var publicKey: NIOSSHPublicKeyProtocol {
        rsaPublicKey
    }

    func signature<D: DataProtocol>(for data: D) throws -> NIOSSHSignatureProtocol {
        let digest = SHA512.hash(data: data)
        let sig = try backing.signature(for: digest, padding: .insecurePKCS1v1_5)
        return RSASHA512Signature(rawRepresentation: sig.rawRepresentation)
    }
}

// MARK: - Single-Attempt Public Key Auth Delegate

final class SingleKeyPublicKeyAuthDelegate: NIOSSHClientUserAuthenticationDelegate, @unchecked Sendable {
    private let username: String
    private let privateKey: NIOSSHPrivateKey
    private var attempted = false

    init(username: String, privateKey: NIOSSHPrivateKey) {
        self.username = username
        self.privateKey = privateKey
    }

    func nextAuthenticationType(
        availableMethods: NIOSSHAvailableUserAuthenticationMethods,
        nextChallengePromise: EventLoopPromise<NIOSSHUserAuthenticationOffer?>
    ) {
        if attempted {
            nextChallengePromise.fail(SSHClientError.allAuthenticationOptionsFailed)
            return
        }
        guard availableMethods.contains(.publicKey) else {
            nextChallengePromise.fail(SSHClientError.unsupportedPrivateKeyAuthentication)
            return
        }
        attempted = true
        nextChallengePromise.succeed(
            NIOSSHUserAuthenticationOffer(
                username: username,
                serviceName: "ssh-connection",
                offer: .privateKey(.init(privateKey: privateKey))
            )
        )
    }
}
