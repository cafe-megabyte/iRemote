// Copyright © 2026 Turing Software, LLC
// SPDX-License-Identifier: Apache-2.0

import CryptoKit
import Foundation

/// The client's half of an ECDH key exchange (RFC 5656 4). C holds it as an opaque pointer, like
/// ``SSHKey``, and gives it back with `marionette_ssh2_key_release`.
final class ECDHKey {
    private enum Secret {
        case p256(P256.KeyAgreement.PrivateKey)
        case p384(P384.KeyAgreement.PrivateKey)
        case p521(P521.KeyAgreement.PrivateKey)
    }

    private let secret: Secret

    init(_ curve: Curve) {
        switch curve {
        case .p256: secret = .p256(P256.KeyAgreement.PrivateKey())
        case .p384: secret = .p384(P384.KeyAgreement.PrivateKey())
        case .p521: secret = .p521(P521.KeyAgreement.PrivateKey())
        }
    }

    /// The uncompressed public point sent to the server.
    var publicPoint: Data {
        switch secret {
        case .p256(let key): key.publicKey.x963Representation
        case .p384(let key): key.publicKey.x963Representation
        case .p521(let key): key.publicKey.x963Representation
        }
    }

    /// The shared secret's x coordinate; nil when the server's point is not on the curve.
    func sharedSecret(with point: Data) -> Data? {
        let shared: SharedSecret?
        switch secret {
        case .p256(let key): shared = (try? P256.KeyAgreement.PublicKey(x963Representation: point)).flatMap { try? key.sharedSecretFromKeyAgreement(with: $0) }
        case .p384(let key): shared = (try? P384.KeyAgreement.PublicKey(x963Representation: point)).flatMap { try? key.sharedSecretFromKeyAgreement(with: $0) }
        case .p521(let key): shared = (try? P521.KeyAgreement.PublicKey(x963Representation: point)).flatMap { try? key.sharedSecretFromKeyAgreement(with: $0) }
        }
        return shared?.withUnsafeBytes { Data($0) }
    }
}

enum X25519 {
    /// A new key pair, each half 32 bytes.
    static func generate() -> (privateKey: Data, publicKey: Data) {
        let key = Curve25519.KeyAgreement.PrivateKey()
        return (key.rawRepresentation, key.publicKey.rawRepresentation)
    }

    /// The shared secret; nil for a malformed key, and for an all-zero result, which a server's
    /// low-order point forces and RFC 8731 3 requires refusing.
    static func sharedSecret(privateKey: Data, serverKey: Data) -> Data? {
        guard let key = try? Curve25519.KeyAgreement.PrivateKey(rawRepresentation: privateKey),
              let peer = try? Curve25519.KeyAgreement.PublicKey(rawRepresentation: serverKey),
              let shared = try? key.sharedSecretFromKeyAgreement(with: peer)
        else { return nil }
        let bytes = shared.withUnsafeBytes { Data($0) }
        return bytes.contains { $0 != 0 } ? bytes : nil
    }
}
