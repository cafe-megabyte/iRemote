// Copyright © 2026 Turing Software, LLC
// SPDX-License-Identifier: Apache-2.0

import CryptoKit
import Foundation
import Security
import Testing

@testable import SSH2Crypto

@Suite struct DERTests {
    @Test func readsWhatItWrites() {
        let der = DER.sequence([DER.integer([0x80, 0x01]), DER.integer([0, 0, 5]), DER.element(0x04, Array(repeating: 7, count: 300))])
        var outer = DERReader(der)
        var fields = outer.sequence()
        #expect(fields?.unsignedInteger() == [0x80, 0x01])
        #expect(fields?.smallInteger() == 5)
        #expect(fields?.octetString().map(Array.init) == Array(repeating: 7, count: 300))
        #expect(fields?.isAtEnd == true)
        #expect(outer.isAtEnd)
    }

    @Test func refusesLengthsBeyondTheData() {
        var short = DERReader([0x30, 0x05, 0x02, 0x01])
        #expect(short.sequence() == nil)
        var huge = DERReader([0x30, 0x84, 0xFF, 0xFF, 0xFF, 0xFF, 0x00])
        #expect(huge.sequence() == nil)
        var negative = DERReader([0x02, 0x01, 0x80])
        #expect(negative.unsignedInteger() == nil)
    }

    @Test func randomBytesNeverTrap() {
        var generator = SplitMix64(seed: 11)
        for _ in 0..<2_000 {
            let bytes = (0..<Int.random(in: 0...64, using: &generator)).map { _ in UInt8.random(in: 0...255, using: &generator) }
            var reader = DERReader(bytes)
            if var sequence = reader.sequence() { _ = sequence.unsignedInteger() }
            #expect(throws: PEMKeys.Failure.self) {
                try PEMKeys.key(from: Data("-----BEGIN PRIVATE KEY-----\n\(Data(bytes).base64EncodedString())\n-----END PRIVATE KEY-----\n".utf8), passphrase: nil)
            }
        }
    }
}

@Suite struct KeyTests {
    @Test func ecdsaSignaturesAreSSHMPIntsThatVerify() throws {
        let key = P256.Signing.PrivateKey()
        let ssh = try #require(SSHKey.ecdsaPrivate(.p256, scalar: key.rawRepresentation, point: key.publicKey.x963Representation))
        let message = Data("the exchange hash".utf8)
        let signature = try #require(ssh.ecdsaSignature(ofDigest: Data(SHA256.hash(data: message))))

        var reader = SSHReader(signature)
        let first = reader.string(), second = reader.string()
        let r = try #require(first), s = try #require(second)
        #expect(reader.isAtEnd)
        for number in [r, s] { #expect(number.first.map { $0 & 0x80 == 0 } ?? true) }

        let verifier = try #require(SSHKey.ecdsaPublic(.p256, point: key.publicKey.x963Representation))
        #expect(verifier.isValidECDSASignature(r: r, s: s, for: message))
        #expect(!verifier.isValidECDSASignature(r: r, s: s, for: Data("another".utf8)))
    }

    @Test func aScalarThatDoesNotMatchItsPointIsRefused() {
        let one = P384.Signing.PrivateKey(), other = P384.Signing.PrivateKey()
        #expect(SSHKey.ecdsaPrivate(.p384, scalar: one.rawRepresentation, point: other.publicKey.x963Representation) == nil)
    }

    @Test func rsaFromOpenSSHNumbersSignsAndVerifies() throws {
        let numbers = try RSANumbers.generate(bits: 2048)
        let key = try #require(SSHKey.rsaPrivate(
            modulus: numbers.n, exponent: numbers.e, privateExponent: numbers.d,
            p: numbers.p, q: numbers.q, coefficient: numbers.qInverse
        ))
        let message = Data("signed".utf8)
        let signature = try #require(key.rsaSignature(ofDigest: Data(SHA512.hash(data: message))))
        let publicKey = try #require(SSHKey.rsaPublic(exponent: numbers.e, modulus: numbers.n))
        #expect(publicKey.isValidRSASignature(signature, digestLength: 64, for: message))
        #expect(!publicKey.isValidRSASignature(signature, digestLength: 32, for: message))

        // The public blob is "ssh-rsa", e, n.
        var blob = SSHReader(key.publicBlob)
        #expect(blob.string() == Array("ssh-rsa".utf8))
        #expect(blob.string()?.drop { $0 == 0 }.elementsEqual(numbers.e) == true)
        #expect(blob.string()?.drop { $0 == 0 }.elementsEqual(numbers.n) == true)
    }

    @Test func rsaNumbersThatDoNotBelongTogetherAreRefused() throws {
        let numbers = try RSANumbers.generate(bits: 2048)
        var p = numbers.p
        p[p.count - 1] ^= 2
        #expect(SSHKey.rsaPrivate(modulus: numbers.n, exponent: numbers.e, privateExponent: numbers.d,
                                  p: p, q: numbers.q, coefficient: numbers.qInverse) == nil)
    }

    @Test func ed25519SeedMustMatchItsPublicKey() throws {
        let key = Curve25519.Signing.PrivateKey()
        let ssh = try #require(SSHKey.ed25519Private(seed: key.rawRepresentation, publicKey: key.publicKey.rawRepresentation))
        let signature = try #require(ssh.ed25519Signature(of: Data("m".utf8)))
        #expect(try #require(SSHKey.ed25519Public(key.publicKey.rawRepresentation)).isValidEd25519Signature(signature, for: Data("m".utf8)))
        #expect(SSHKey.ed25519Private(seed: key.rawRepresentation, publicKey: Curve25519.Signing.PrivateKey().publicKey.rawRepresentation) == nil)
    }

    /// RFC 8410 7's form, which OpenSSL writes and macOS's ssh-keygen cannot.
    @Test func ed25519FromPKCS8() throws {
        let key = Curve25519.Signing.PrivateKey()
        let der = DER.sequence([
            DER.integer([0]),
            DER.sequence([DER.element(0x06, OID.ed25519)]),
            DER.element(0x04, DER.element(0x04, Array(key.rawRepresentation))),
        ])
        let pem = "-----BEGIN PRIVATE KEY-----\n\(Data(der).base64EncodedString(options: .lineLength64Characters))\n-----END PRIVATE KEY-----\n"
        let ssh = try PEMKeys.key(from: Data(pem.utf8), passphrase: nil)
        var blob = SSHReader(ssh.publicBlob)
        #expect(blob.string() == Array("ssh-ed25519".utf8))
        #expect(blob.string() == Array(key.publicKey.rawRepresentation))
    }

    @Test func anEncryptedKeyWithoutPassphraseAsksForOne() {
        let pem = "-----BEGIN RSA PRIVATE KEY-----\nProc-Type: 4,ENCRYPTED\nDEK-Info: AES-128-CBC,00112233445566778899AABBCCDDEEFF\n\nAAAAAAAAAAAAAAAAAAAAAA==\n-----END RSA PRIVATE KEY-----\n"
        #expect(throws: PEMKeys.Failure.passphrase) { try PEMKeys.key(from: Data(pem.utf8), passphrase: nil) }
        #expect(throws: PEMKeys.Failure.passphrase) { try PEMKeys.key(from: Data(pem.utf8), passphrase: "wrong") }
    }

    @Test func x25519RefusesTheAllZeroSecret() {
        let pair = X25519.generate()
        #expect(X25519.sharedSecret(privateKey: pair.privateKey, serverKey: Data(count: 32)) == nil)
        let other = X25519.generate()
        #expect(X25519.sharedSecret(privateKey: pair.privateKey, serverKey: other.publicKey)
            == X25519.sharedSecret(privateKey: other.privateKey, serverKey: pair.publicKey))
    }
}

// MARK: - Helpers

/// Reads SSH strings (RFC 4251 5).
struct SSHReader {
    private var bytes: ArraySlice<UInt8>

    init(_ data: Data) {
        bytes = ArraySlice(data)
    }

    var isAtEnd: Bool { bytes.isEmpty }

    mutating func string() -> [UInt8]? {
        guard bytes.count >= 4 else { return nil }
        let length = bytes.prefix(4).reduce(0) { $0 << 8 | Int($1) }
        guard bytes.count - 4 >= length else { return nil }
        let value = Array(bytes.dropFirst(4).prefix(length))
        bytes = bytes.dropFirst(4 + length)
        return value
    }
}

/// An RSA key's numbers, from a key the Security framework makes.
struct RSANumbers {
    var n, e, d, p, q, qInverse: [UInt8]

    struct Failure: Error {}

    static func generate(bits: Int) throws -> RSANumbers {
        let attributes: [CFString: Any] = [kSecAttrKeyType: kSecAttrKeyTypeRSA, kSecAttrKeySizeInBits: bits]
        guard let key = SecKeyCreateRandomKey(attributes as CFDictionary, nil),
              let der = SecKeyCopyExternalRepresentation(key, nil) as Data?
        else { throw Failure() }
        var outer = DERReader(der)
        guard var fields = outer.sequence(), fields.smallInteger() == 0,
              let n = fields.unsignedInteger(), let e = fields.unsignedInteger(), let d = fields.unsignedInteger(),
              let p = fields.unsignedInteger(), let q = fields.unsignedInteger(),
              fields.unsignedInteger() != nil, fields.unsignedInteger() != nil, let qInverse = fields.unsignedInteger()
        else { throw Failure() }
        return RSANumbers(n: n, e: e, d: d, p: p, q: q, qInverse: qInverse)
    }
}

/// A small seeded generator, so random inputs are the same on every run.
struct SplitMix64: RandomNumberGenerator {
    private var state: UInt64

    init(seed: UInt64) {
        state = seed
    }

    mutating func next() -> UInt64 {
        state &+= 0x9E37_79B9_7F4A_7C15
        var z = state
        z = (z ^ (z >> 30)) &* 0xBF58_476D_1CE4_E5B9
        z = (z ^ (z >> 27)) &* 0x94D0_49BB_1331_11EB
        return z ^ (z >> 31)
    }
}
