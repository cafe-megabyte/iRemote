// Copyright © 2026 Turing Software, LLC
// SPDX-License-Identifier: Apache-2.0

import Foundation

// The functions libssh2's Apple back end (CLibSSH2/crypto/libssh2_apple.c) calls, declared for C in
// crypto/libssh2_apple.h. They are public so that an optimised build keeps them: Swift does not see
// the C that calls them. Keys travel as opaque pointers that each hold one reference; buffers
// returned are malloc'd and the caller frees them. Functions that check return 0 for valid and -1
// otherwise, as libssh2 does.

// MARK: - Keys

@_cdecl("marionette_ssh2_key_release")
public func keyRelease(_ key: UnsafeMutableRawPointer?) {
    guard let key else { return }
    Unmanaged<AnyObject>.fromOpaque(key).release()
}

@_cdecl("marionette_ssh2_key_kind")
public func keyKind(_ key: UnsafeMutableRawPointer?) -> Int32 {
    SSHKey.borrowed(key)?.kind.rawValue ?? 0
}

@_cdecl("marionette_ssh2_key_public_blob")
public func keyPublicBlob(_ key: UnsafeMutableRawPointer?, _ length: UnsafeMutablePointer<Int>?) -> UnsafeMutablePointer<UInt8>? {
    SSHKey.borrowed(key).flatMap { allocated($0.publicBlob, length) }
}

@_cdecl("marionette_ssh2_rsa_public")
public func rsaPublic(_ e: UnsafePointer<UInt8>?, _ eLength: Int, _ n: UnsafePointer<UInt8>?, _ nLength: Int) -> UnsafeMutableRawPointer? {
    guard let e = bytes(e, eLength), let n = bytes(n, nLength) else { return nil }
    return SSHKey.retained(SSHKey.rsaPublic(exponent: e, modulus: n))
}

@_cdecl("marionette_ssh2_rsa_private")
public func rsaPrivate(
    _ n: UnsafePointer<UInt8>?, _ nLength: Int, _ e: UnsafePointer<UInt8>?, _ eLength: Int,
    _ d: UnsafePointer<UInt8>?, _ dLength: Int, _ p: UnsafePointer<UInt8>?, _ pLength: Int,
    _ q: UnsafePointer<UInt8>?, _ qLength: Int, _ coefficient: UnsafePointer<UInt8>?, _ coefficientLength: Int
) -> UnsafeMutableRawPointer? {
    guard let n = bytes(n, nLength), let e = bytes(e, eLength), let d = bytes(d, dLength),
          let p = bytes(p, pLength), let q = bytes(q, qLength), let c = bytes(coefficient, coefficientLength)
    else { return nil }
    return SSHKey.retained(SSHKey.rsaPrivate(modulus: n, exponent: e, privateExponent: d, p: p, q: q, coefficient: c))
}

@_cdecl("marionette_ssh2_ecdsa_public")
public func ecdsaPublic(_ curve: Int32, _ point: UnsafePointer<UInt8>?, _ length: Int) -> UnsafeMutableRawPointer? {
    guard let curve = Curve(rawValue: curve), let point = bytes(point, length) else { return nil }
    return SSHKey.retained(SSHKey.ecdsaPublic(curve, point: point))
}

@_cdecl("marionette_ssh2_ecdsa_private")
public func ecdsaPrivate(
    _ curve: Int32, _ point: UnsafePointer<UInt8>?, _ pointLength: Int, _ scalar: UnsafePointer<UInt8>?, _ scalarLength: Int
) -> UnsafeMutableRawPointer? {
    guard let curve = Curve(rawValue: curve), let point = bytes(point, pointLength), let scalar = bytes(scalar, scalarLength)
    else { return nil }
    return SSHKey.retained(SSHKey.ecdsaPrivate(curve, scalar: scalar, point: point))
}

@_cdecl("marionette_ssh2_ed25519_public")
public func ed25519Public(_ raw: UnsafePointer<UInt8>?, _ length: Int) -> UnsafeMutableRawPointer? {
    guard let raw = bytes(raw, length) else { return nil }
    return SSHKey.retained(SSHKey.ed25519Public(raw))
}

@_cdecl("marionette_ssh2_ed25519_private")
public func ed25519Private(
    _ seed: UnsafePointer<UInt8>?, _ seedLength: Int, _ publicKey: UnsafePointer<UInt8>?, _ publicLength: Int
) -> UnsafeMutableRawPointer? {
    guard let seed = bytes(seed, seedLength), let publicKey = bytes(publicKey, publicLength) else { return nil }
    return SSHKey.retained(SSHKey.ed25519Private(seed: seed, publicKey: publicKey))
}

/// Reads a PEM private key older than OpenSSH's format. On failure `failure` is 1 for a file that
/// is not such a key, 2 for a missing or wrong passphrase.
@_cdecl("marionette_ssh2_pem_key")
public func pemKey(
    _ text: UnsafePointer<CChar>?, _ length: Int, _ passphrase: UnsafePointer<CChar>?, _ failure: UnsafeMutablePointer<Int32>?
) -> UnsafeMutableRawPointer? {
    guard let text, length >= 0 else {
        failure?.pointee = 1
        return nil
    }
    do {
        let key = try PEMKeys.key(from: Data(bytes: text, count: length), passphrase: passphrase.map { String(cString: $0) })
        return SSHKey.retained(key)
    } catch {
        failure?.pointee = error == .passphrase ? 2 : 1
        return nil
    }
}

// MARK: - Signatures

@_cdecl("marionette_ssh2_rsa_verify")
public func rsaVerify(
    _ key: UnsafeMutableRawPointer?, _ digestLength: Int,
    _ signature: UnsafePointer<UInt8>?, _ signatureLength: Int, _ message: UnsafePointer<UInt8>?, _ messageLength: Int
) -> Int32 {
    guard let key = SSHKey.borrowed(key), let signature = bytes(signature, signatureLength),
          let message = bytes(message, messageLength)
    else { return -1 }
    return key.isValidRSASignature(signature, digestLength: digestLength, for: message) ? 0 : -1
}

@_cdecl("marionette_ssh2_ecdsa_verify")
public func ecdsaVerify(
    _ key: UnsafeMutableRawPointer?, _ r: UnsafePointer<UInt8>?, _ rLength: Int, _ s: UnsafePointer<UInt8>?, _ sLength: Int,
    _ message: UnsafePointer<UInt8>?, _ messageLength: Int
) -> Int32 {
    guard let key = SSHKey.borrowed(key), let r = bytes(r, rLength), let s = bytes(s, sLength),
          let message = bytes(message, messageLength)
    else { return -1 }
    return key.isValidECDSASignature(r: r, s: s, for: message) ? 0 : -1
}

@_cdecl("marionette_ssh2_ed25519_verify")
public func ed25519Verify(
    _ key: UnsafeMutableRawPointer?, _ signature: UnsafePointer<UInt8>?, _ signatureLength: Int,
    _ message: UnsafePointer<UInt8>?, _ messageLength: Int
) -> Int32 {
    guard let key = SSHKey.borrowed(key), let signature = bytes(signature, signatureLength),
          let message = bytes(message, messageLength)
    else { return -1 }
    return key.isValidEd25519Signature(signature, for: message) ? 0 : -1
}

@_cdecl("marionette_ssh2_rsa_sign")
public func rsaSign(
    _ key: UnsafeMutableRawPointer?, _ digest: UnsafePointer<UInt8>?, _ digestLength: Int, _ length: UnsafeMutablePointer<Int>?
) -> UnsafeMutablePointer<UInt8>? {
    guard let key = SSHKey.borrowed(key), let digest = bytes(digest, digestLength),
          let signature = key.rsaSignature(ofDigest: digest)
    else { return nil }
    return allocated(signature, length)
}

@_cdecl("marionette_ssh2_ecdsa_sign")
public func ecdsaSign(
    _ key: UnsafeMutableRawPointer?, _ digest: UnsafePointer<UInt8>?, _ digestLength: Int, _ length: UnsafeMutablePointer<Int>?
) -> UnsafeMutablePointer<UInt8>? {
    guard let key = SSHKey.borrowed(key), let digest = bytes(digest, digestLength),
          let signature = key.ecdsaSignature(ofDigest: digest)
    else { return nil }
    return allocated(signature, length)
}

@_cdecl("marionette_ssh2_ed25519_sign")
public func ed25519Sign(
    _ key: UnsafeMutableRawPointer?, _ message: UnsafePointer<UInt8>?, _ messageLength: Int, _ length: UnsafeMutablePointer<Int>?
) -> UnsafeMutablePointer<UInt8>? {
    guard let key = SSHKey.borrowed(key), let message = bytes(message, messageLength),
          let signature = key.ed25519Signature(of: message)
    else { return nil }
    return allocated(signature, length)
}

// MARK: - Key exchange

/// A new ECDH key; its public point, at most 133 bytes, goes to `point`.
@_cdecl("marionette_ssh2_ecdh_new")
public func ecdhNew(_ curve: Int32, _ point: UnsafeMutablePointer<UInt8>?, _ pointLength: UnsafeMutablePointer<Int>?) -> UnsafeMutableRawPointer? {
    guard let curve = Curve(rawValue: curve), let point, let pointLength else { return nil }
    let key = ECDHKey(curve)
    let bytes = key.publicPoint
    bytes.copyBytes(to: point, count: bytes.count)
    pointLength.pointee = bytes.count
    return Unmanaged.passRetained(key).toOpaque()
}

/// The shared secret, at most 66 bytes, to `shared`.
@_cdecl("marionette_ssh2_ecdh_shared")
public func ecdhShared(
    _ key: UnsafeMutableRawPointer?, _ point: UnsafePointer<UInt8>?, _ pointLength: Int,
    _ shared: UnsafeMutablePointer<UInt8>?, _ sharedLength: UnsafeMutablePointer<Int>?
) -> Int32 {
    guard let key, let point = bytes(point, pointLength), let shared, let sharedLength,
          let ecdh = Unmanaged<AnyObject>.fromOpaque(key).takeUnretainedValue() as? ECDHKey,
          let secret = ecdh.sharedSecret(with: point)
    else { return -1 }
    secret.copyBytes(to: shared, count: secret.count)
    sharedLength.pointee = secret.count
    return 0
}

@_cdecl("marionette_ssh2_x25519_new")
public func x25519New(_ privateKey: UnsafeMutablePointer<UInt8>?, _ publicKey: UnsafeMutablePointer<UInt8>?) -> Int32 {
    guard let privateKey, let publicKey else { return -1 }
    let pair = X25519.generate()
    pair.privateKey.copyBytes(to: privateKey, count: 32)
    pair.publicKey.copyBytes(to: publicKey, count: 32)
    return 0
}

@_cdecl("marionette_ssh2_x25519_shared")
public func x25519Shared(
    _ privateKey: UnsafePointer<UInt8>?, _ serverKey: UnsafePointer<UInt8>?, _ shared: UnsafeMutablePointer<UInt8>?
) -> Int32 {
    guard let privateKey = bytes(privateKey, 32), let serverKey = bytes(serverKey, 32), let shared,
          let secret = X25519.sharedSecret(privateKey: privateKey, serverKey: serverKey)
    else { return -1 }
    secret.copyBytes(to: shared, count: 32)
    return 0
}

// MARK: - Helpers

private func bytes(_ pointer: UnsafePointer<UInt8>?, _ length: Int) -> Data? {
    guard length >= 0 else { return nil }
    guard length > 0 else { return Data() }
    return pointer.map { Data(bytes: $0, count: length) }
}

private func allocated(_ data: Data, _ length: UnsafeMutablePointer<Int>?) -> UnsafeMutablePointer<UInt8>? {
    guard let length, let buffer = malloc(max(data.count, 1))?.assumingMemoryBound(to: UInt8.self) else { return nil }
    data.copyBytes(to: buffer, count: data.count)
    length.pointee = data.count
    return buffer
}
