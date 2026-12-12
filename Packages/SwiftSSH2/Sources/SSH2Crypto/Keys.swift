// Copyright © 2026 Turing Software, LLC
// SPDX-License-Identifier: Apache-2.0

import BigInt
import CryptoKit
import Foundation
import Security

// MARK: - Keys

/// The kinds of key libssh2's Apple back end holds; the values are `libssh2_curve_type`'s for ECDSA.
enum KeyKind: Int32 {
    case rsa = 1
    case ecdsaP256 = 2
    case ecdsaP384 = 3
    case ecdsaP521 = 4
    case ed25519 = 5
}

/// One of the NIST curves SSH uses for ECDSA and ECDH.
enum Curve: Int32 {
    case p256 = 2
    case p384 = 3
    case p521 = 4

    /// The length of a coordinate and of a private scalar, in bytes.
    var coordinateLength: Int {
        switch self {
        case .p256: 32
        case .p384: 48
        case .p521: 66
        }
    }

    /// The name SSH gives the curve, after "ecdsa-sha2-".
    var name: String {
        switch self {
        case .p256: "nistp256"
        case .p384: "nistp384"
        case .p521: "nistp521"
        }
    }

    var bits: Int {
        switch self {
        case .p256: 256
        case .p384: 384
        case .p521: 521
        }
    }

    /// Signing a digest; RFC 5656 pairs each curve with one hash.
    var digestSignature: SecKeyAlgorithm {
        switch self {
        case .p256: .ecdsaSignatureDigestX962SHA256
        case .p384: .ecdsaSignatureDigestX962SHA384
        case .p521: .ecdsaSignatureDigestX962SHA512
        }
    }

    /// Whether `point`, uncompressed, is a point of the curve, by asking CryptoKit to take it.
    func isPublicPoint(_ point: Data) -> Bool {
        switch self {
        case .p256: (try? P256.Signing.PublicKey(x963Representation: point)) != nil
        case .p384: (try? P384.Signing.PublicKey(x963Representation: point)) != nil
        case .p521: (try? P521.Signing.PublicKey(x963Representation: point)) != nil
        }
    }

    /// The uncompressed public point of the private scalar `scalar`.
    func publicPoint(ofScalar scalar: Data) -> Data? {
        switch self {
        case .p256: (try? P256.Signing.PrivateKey(rawRepresentation: scalar))?.publicKey.x963Representation
        case .p384: (try? P384.Signing.PrivateKey(rawRepresentation: scalar))?.publicKey.x963Representation
        case .p521: (try? P521.Signing.PrivateKey(rawRepresentation: scalar))?.publicKey.x963Representation
        }
    }

    /// Verifies an ECDSA signature, `r` and `s` each `coordinateLength` bytes, over `message`
    /// hashed with the curve's hash.
    func isValidSignature(_ raw: Data, for message: Data, publicPoint point: Data) -> Bool {
        switch self {
        case .p256:
            guard let key = try? P256.Signing.PublicKey(x963Representation: point),
                  let signature = try? P256.Signing.ECDSASignature(rawRepresentation: raw) else { return false }
            return key.isValidSignature(signature, for: message)
        case .p384:
            guard let key = try? P384.Signing.PublicKey(x963Representation: point),
                  let signature = try? P384.Signing.ECDSASignature(rawRepresentation: raw) else { return false }
            return key.isValidSignature(signature, for: message)
        case .p521:
            guard let key = try? P521.Signing.PublicKey(x963Representation: point),
                  let signature = try? P521.Signing.ECDSASignature(rawRepresentation: raw) else { return false }
            return key.isValidSignature(signature, for: message)
        }
    }

    init?(oid: [UInt8]) {
        switch oid {
        case OID.prime256v1: self = .p256
        case OID.secp384r1: self = .p384
        case OID.secp521r1: self = .p521
        default: return nil
        }
    }

    /// The curve whose field has the prime `prime`, big-endian without leading zeros.
    init?(prime: [UInt8]) {
        switch prime {
        case [0xFF, 0xFF, 0xFF, 0xFF, 0, 0, 0, 1] + [UInt8](repeating: 0, count: 12) + [UInt8](repeating: 0xFF, count: 12):
            self = .p256
        case [UInt8](repeating: 0xFF, count: 31) + [0xFE] + [UInt8](repeating: 0xFF, count: 4)
            + [UInt8](repeating: 0, count: 8) + [UInt8](repeating: 0xFF, count: 4):
            self = .p384
        case [0x01] + [UInt8](repeating: 0xFF, count: 65):
            self = .p521
        default:
            return nil
        }
    }
}

/// A public or private key of libssh2's Apple back end. C holds it as an opaque pointer that owns
/// one reference (see ``retained(_:)``) and gives it back with `marionette_ssh2_key_release`.
final class SSHKey {
    enum Material {
        /// An RSA key; `key` is the private key when there is one.
        case rsa(key: SecKey, modulus: [UInt8], exponent: [UInt8])
        /// An ECDSA key: its uncompressed public point, and the private key when there is one.
        case ecdsa(Curve, point: Data, privateKey: SecKey?)
        case ed25519Public(Curve25519.Signing.PublicKey)
        case ed25519Private(Curve25519.Signing.PrivateKey)
    }

    let material: Material

    init(_ material: Material) {
        self.material = material
    }

    var kind: KeyKind {
        switch material {
        case .rsa: .rsa
        case .ecdsa(let curve, _, _): KeyKind(rawValue: curve.rawValue)!
        case .ed25519Public, .ed25519Private: .ed25519
        }
    }

    /// The public key in SSH wire format (RFC 4253 6.6, RFC 5656 3.1, RFC 8709 4).
    var publicBlob: Data {
        var blob = Data()
        switch material {
        case .rsa(_, let modulus, let exponent):
            blob.appendSSHString(Data("ssh-rsa".utf8))
            blob.appendSSHMPInt(exponent)
            blob.appendSSHMPInt(modulus)
        case .ecdsa(let curve, let point, _):
            blob.appendSSHString(Data("ecdsa-sha2-\(curve.name)".utf8))
            blob.appendSSHString(Data(curve.name.utf8))
            blob.appendSSHString(point)
        case .ed25519Public(let key):
            blob.appendSSHString(Data("ssh-ed25519".utf8))
            blob.appendSSHString(key.rawRepresentation)
        case .ed25519Private(let key):
            blob.appendSSHString(Data("ssh-ed25519".utf8))
            blob.appendSSHString(key.publicKey.rawRepresentation)
        }
        return blob
    }

    /// Hands a new key to C.
    static func retained(_ key: SSHKey?) -> UnsafeMutableRawPointer? {
        key.map { Unmanaged.passRetained($0).toOpaque() }
    }

    /// The key behind a pointer from C; nil when it is some other object, such as an ``ECDHKey``,
    /// which C keeps in a variable of the same type.
    static func borrowed(_ pointer: UnsafeMutableRawPointer?) -> SSHKey? {
        pointer.flatMap { Unmanaged<AnyObject>.fromOpaque($0).takeUnretainedValue() as? SSHKey }
    }
}

// MARK: - Making keys

extension SSHKey {
    /// RSA moduli accepted, in bits: OpenSSH refuses shorter keys, and longer ones only cost time.
    static let rsaModulusBits = 1024...16384

    static func rsaPublic(exponent: some Collection<UInt8>, modulus: some Collection<UInt8>) -> SSHKey? {
        let n = Array(modulus.drop { $0 == 0 }), e = Array(exponent.drop { $0 == 0 })
        guard rsaModulusBits.contains(BigUInt(Data(n)).bitWidth), !e.isEmpty, e.count <= n.count else { return nil }
        let der = DER.sequence([DER.integer(n), DER.integer(e)])
        guard let key = secKey(der, type: kSecAttrKeyTypeRSA, isPrivate: false) else { return nil }
        return SSHKey(.rsa(key: key, modulus: n, exponent: e))
    }

    /// An RSA private key from the numbers an OpenSSH key file holds, checked to belong together.
    static func rsaPrivate(
        modulus: some Collection<UInt8>, exponent: some Collection<UInt8>, privateExponent: some Collection<UInt8>,
        p: some Collection<UInt8>, q: some Collection<UInt8>, coefficient: some Collection<UInt8>
    ) -> SSHKey? {
        let n = BigUInt(Data(modulus)), e = BigUInt(Data(exponent)), d = BigUInt(Data(privateExponent))
        let bigP = BigUInt(Data(p)), bigQ = BigUInt(Data(q)), qInverse = BigUInt(Data(coefficient))
        guard rsaModulusBits.contains(n.bitWidth), e > 1, d > 1, bigP > 1, bigQ > 1, bigP * bigQ == n,
              (qInverse * bigQ) % bigP == 1
        else { return nil }
        let numbers = [n, e, d, bigP, bigQ, d % (bigP - 1), d % (bigQ - 1), qInverse]
        let der = DER.sequence([DER.integer([0])] + numbers.map { DER.integer([UInt8]($0.serialize())) })
        guard let key = secKey(der, type: kSecAttrKeyTypeRSA, isPrivate: true) else { return nil }
        return SSHKey(.rsa(key: key, modulus: [UInt8](n.serialize()), exponent: [UInt8](e.serialize())))
    }

    /// An RSA private key from PKCS #1 DER (RFC 8017 A.1.2).
    static func rsaPrivate(pkcs1 der: some Collection<UInt8>) -> SSHKey? {
        var outer = DERReader(der)
        guard var fields = outer.sequence(), outer.isAtEnd, fields.smallInteger() == 0,
              let n = fields.unsignedInteger(), let e = fields.unsignedInteger(), let d = fields.unsignedInteger(),
              let p = fields.unsignedInteger(), let q = fields.unsignedInteger(),
              fields.unsignedInteger() != nil, fields.unsignedInteger() != nil,
              let coefficient = fields.unsignedInteger()
        else { return nil }
        return rsaPrivate(modulus: n, exponent: e, privateExponent: d, p: p, q: q, coefficient: coefficient)
    }

    static func ecdsaPublic(_ curve: Curve, point: some Collection<UInt8>) -> SSHKey? {
        let point = Data(point)
        guard curve.isPublicPoint(point) else { return nil }
        return SSHKey(.ecdsa(curve, point: point, privateKey: nil))
    }

    /// An ECDSA private key from its scalar, checked against the public point when one is given.
    static func ecdsaPrivate(_ curve: Curve, scalar: some Collection<UInt8>, point expected: Data?) -> SSHKey? {
        let magnitude = Array(scalar.drop { $0 == 0 })
        guard !magnitude.isEmpty, magnitude.count <= curve.coordinateLength else { return nil }
        let scalar = Data(repeating: 0, count: curve.coordinateLength - magnitude.count) + magnitude
        guard let point = curve.publicPoint(ofScalar: scalar), expected == nil || expected == point,
              let key = secKey(point + scalar, type: kSecAttrKeyTypeECSECPrimeRandom, isPrivate: true)
        else { return nil }
        return SSHKey(.ecdsa(curve, point: point, privateKey: key))
    }

    static func ed25519Public(_ raw: some Collection<UInt8>) -> SSHKey? {
        (try? Curve25519.Signing.PublicKey(rawRepresentation: Data(raw))).map { SSHKey(.ed25519Public($0)) }
    }

    /// An Ed25519 private key from its 32-byte seed, checked against the public key when one is given.
    static func ed25519Private(seed: some Collection<UInt8>, publicKey expected: Data?) -> SSHKey? {
        guard let key = try? Curve25519.Signing.PrivateKey(rawRepresentation: Data(seed)),
              expected == nil || key.publicKey.rawRepresentation == expected
        else { return nil }
        return SSHKey(.ed25519Private(key))
    }

    private static func secKey(_ data: some Collection<UInt8>, type: CFString, isPrivate: Bool) -> SecKey? {
        let attributes: [CFString: Any] = [
            kSecAttrKeyType: type,
            kSecAttrKeyClass: isPrivate ? kSecAttrKeyClassPrivate : kSecAttrKeyClassPublic,
        ]
        return SecKeyCreateWithData(Data(data) as CFData, attributes as CFDictionary, nil)
    }
}

// MARK: - Signatures

extension SSHKey {
    /// The PKCS #1 v1.5 algorithm for a hash given by its digest length, as libssh2 names it.
    private static func rsaAlgorithm(digestLength: Int, message: Bool) -> SecKeyAlgorithm? {
        switch digestLength {
        case 20: message ? .rsaSignatureMessagePKCS1v15SHA1 : .rsaSignatureDigestPKCS1v15SHA1
        case 32: message ? .rsaSignatureMessagePKCS1v15SHA256 : .rsaSignatureDigestPKCS1v15SHA256
        case 64: message ? .rsaSignatureMessagePKCS1v15SHA512 : .rsaSignatureDigestPKCS1v15SHA512
        default: nil
        }
    }

    /// Checks an RSA signature over `message` hashed with the hash whose digest is `digestLength`
    /// bytes long.
    func isValidRSASignature(_ signature: Data, digestLength: Int, for message: Data) -> Bool {
        guard case .rsa(let key, let modulus, _) = material,
              let algorithm = Self.rsaAlgorithm(digestLength: digestLength, message: true),
              let publicKey = SecKeyCopyPublicKey(key)
        else { return false }
        // Some servers drop the signature's leading zero bytes (RFC 8332 3 asks for the full length).
        let significant = signature.drop { $0 == 0 }
        guard significant.count <= modulus.count else { return false }
        let padded = Data(repeating: 0, count: modulus.count - significant.count) + significant
        return SecKeyVerifySignature(publicKey, algorithm, message as CFData, padded as CFData, nil)
    }

    /// Signs a SHA-1, SHA-256 or SHA-512 digest with an RSA private key.
    func rsaSignature(ofDigest digest: Data) -> Data? {
        guard case .rsa(let key, _, _) = material,
              let algorithm = Self.rsaAlgorithm(digestLength: digest.count, message: false)
        else { return nil }
        return SecKeyCreateSignature(key, algorithm, digest as CFData, nil) as Data?
    }

    /// Checks an ECDSA signature given as SSH's two mpints' magnitudes.
    func isValidECDSASignature(r: some Collection<UInt8>, s: some Collection<UInt8>, for message: Data) -> Bool {
        guard case .ecdsa(let curve, let point, _) = material,
              let r = Self.fixedWidth(r, curve.coordinateLength), let s = Self.fixedWidth(s, curve.coordinateLength)
        else { return false }
        return curve.isValidSignature(r + s, for: message, publicPoint: point)
    }

    /// Signs a digest with an ECDSA private key; the result is r and s as SSH mpints (RFC 5656 3.1.2).
    func ecdsaSignature(ofDigest digest: Data) -> Data? {
        guard case .ecdsa(let curve, _, let privateKey?) = material,
              let der = SecKeyCreateSignature(privateKey, curve.digestSignature, digest as CFData, nil) as Data?
        else { return nil }
        var outer = DERReader(der)
        guard var numbers = outer.sequence(), let r = numbers.unsignedInteger(), let s = numbers.unsignedInteger(),
              numbers.isAtEnd
        else { return nil }
        var signature = Data()
        signature.appendSSHMPInt(r)
        signature.appendSSHMPInt(s)
        return signature
    }

    func isValidEd25519Signature(_ signature: Data, for message: Data) -> Bool {
        switch material {
        case .ed25519Public(let key): key.isValidSignature(signature, for: message)
        case .ed25519Private(let key): key.publicKey.isValidSignature(signature, for: message)
        default: false
        }
    }

    func ed25519Signature(of message: Data) -> Data? {
        guard case .ed25519Private(let key) = material else { return nil }
        return try? key.signature(for: message)
    }

    /// A magnitude left-padded to `width` bytes, or nil when it does not fit.
    private static func fixedWidth(_ magnitude: some Collection<UInt8>, _ width: Int) -> Data? {
        let significant = Array(magnitude.drop { $0 == 0 })
        guard significant.count <= width else { return nil }
        return Data(repeating: 0, count: width - significant.count) + significant
    }
}

// MARK: - SSH wire format

extension Data {
    mutating func appendSSHString(_ bytes: some Collection<UInt8>) {
        let count = UInt32(bytes.count)
        append(contentsOf: [UInt8(count >> 24), UInt8(count >> 16 & 0xFF), UInt8(count >> 8 & 0xFF), UInt8(count & 0xFF)])
        append(contentsOf: bytes)
    }

    /// Appends a non-negative mpint (RFC 4251 5) from its big-endian magnitude.
    mutating func appendSSHMPInt(_ magnitude: some Collection<UInt8>) {
        var bytes = Array(magnitude.drop { $0 == 0 })
        if let first = bytes.first, first & 0x80 != 0 { bytes.insert(0, at: 0) }
        appendSSHString(bytes)
    }
}
