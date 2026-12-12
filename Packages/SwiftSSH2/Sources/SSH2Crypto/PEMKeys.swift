// Copyright © 2026 Turing Software, LLC
// SPDX-License-Identifier: Apache-2.0

import CommonCrypto
import CryptoKit
import Foundation

/// Private keys in the PEM formats older than OpenSSH's own: PKCS #1 ("RSA PRIVATE KEY"), SEC 1
/// ("EC PRIVATE KEY"), each possibly encrypted the way OpenSSL's traditional format does it, and
/// PKCS #8 ("PRIVATE KEY", "ENCRYPTED PRIVATE KEY" with PBES2).
enum PEMKeys {
    enum Failure: Error {
        /// Not a key this code reads.
        case unreadable
        /// Encrypted, and the passphrase is missing or does not open it.
        case passphrase
    }

    /// Longest key file read, in bytes: an RSA key of 16 384 bits is under 13 KiB as PEM.
    static let maximumLength = 64 * 1024
    /// Most PBKDF2 rounds worked through: OpenSSL writes 2 048, and a file asking for more than this
    /// would hold the connection up for minutes.
    static let maximumIterations = 10_000_000

    static func key(from text: Data, passphrase: String?) throws(Failure) -> SSHKey {
        guard text.count <= maximumLength, let text = String(data: text, encoding: .utf8),
              let armor = Armor(text)
        else { throw .unreadable }

        var der = armor.body
        if armor.headers["Proc-Type"] == "4,ENCRYPTED" {
            guard let passphrase, !passphrase.isEmpty else { throw .passphrase }
            der = try decryptTraditional(der, info: armor.headers["DEK-Info"], passphrase: passphrase)
        }

        let key: SSHKey?
        switch armor.label {
        case "RSA PRIVATE KEY":
            key = SSHKey.rsaPrivate(pkcs1: der)
        case "EC PRIVATE KEY":
            key = ecPrivate(sec1: der, curve: nil)
        case "PRIVATE KEY":
            key = pkcs8(der)
        case "ENCRYPTED PRIVATE KEY":
            guard let passphrase, !passphrase.isEmpty else { throw .passphrase }
            key = pkcs8(try decryptPKCS8(der, passphrase: passphrase))
        default:
            throw .unreadable
        }
        // A wrong passphrase usually fails the padding check; when it does not, the result is
        // nonsense that no parser above accepts.
        guard let key else { throw armor.isEncrypted ? .passphrase : .unreadable }
        return key
    }

    // MARK: Formats

    /// SEC 1's ECPrivateKey (RFC 5915 3); `curve` comes from PKCS #8 when the key leaves it out.
    private static func ecPrivate(sec1 der: some Collection<UInt8>, curve given: Curve?) -> SSHKey? {
        var outer = DERReader(der)
        guard var fields = outer.sequence(), fields.smallInteger() == 1, let scalar = fields.octetString()
        else { return nil }
        var curve = given
        var point: Data?
        if fields.nextTag == 0xA0, var parameters = fields.context(0) {
            guard let named = self.curve(&parameters), given == nil || given == named else { return nil }
            curve = named
        }
        if fields.nextTag == 0xA1, var wrapped = fields.context(1) {
            guard let bits = wrapped.bitString() else { return nil }
            point = Data(bits)
        }
        guard let curve else { return nil }
        return SSHKey.ecdsaPrivate(curve, scalar: scalar, point: point)
    }

    /// PKCS #8's PrivateKeyInfo (RFC 5208 5) around an RSA, EC or Ed25519 (RFC 8410 7) key.
    private static func pkcs8(_ der: some Collection<UInt8>) -> SSHKey? {
        var outer = DERReader(der)
        guard var info = outer.sequence(), let version = info.smallInteger(), version <= 1,
              var algorithm = info.sequence(), let oid = algorithm.objectIdentifier(),
              let inner = info.octetString()
        else { return nil }
        switch oid {
        case OID.rsaEncryption:
            return SSHKey.rsaPrivate(pkcs1: inner)
        case OID.ecPublicKey:
            guard let curve = curve(&algorithm) else { return nil }
            return ecPrivate(sec1: inner, curve: curve)
        case OID.ed25519:
            var wrapped = DERReader(inner)
            guard let seed = wrapped.octetString(), seed.count == 32 else { return nil }
            return SSHKey.ed25519Private(seed: seed, publicKey: nil)
        default:
            return nil
        }
    }

    /// A curve named by its OID, or given by explicit parameters (RFC 3279 2.3.5), as macOS's
    /// ssh-keygen writes them, and then known by its field's prime. The point check in
    /// ``SSHKey/ecdsaPrivate(_:scalar:point:)`` catches other parameters on a known prime.
    private static func curve(_ reader: inout DERReader) -> Curve? {
        if reader.nextTag == 0x06 {
            return reader.objectIdentifier().flatMap(Curve.init(oid:))
        }
        guard var parameters = reader.sequence(), parameters.smallInteger() == 1,
              var field = parameters.sequence(), field.objectIdentifier() == OID.primeField,
              let prime = field.unsignedInteger()
        else { return nil }
        return Curve(prime: prime)
    }

    // MARK: Encryption

    /// A CBC cipher a key file may name, with its key length in bytes.
    private struct Cipher {
        var algorithm: CCAlgorithm
        var keyLength: Int
        var blockLength: Int

        static let aes128 = Cipher(algorithm: CCAlgorithm(kCCAlgorithmAES), keyLength: 16, blockLength: 16)
        static let aes192 = Cipher(algorithm: CCAlgorithm(kCCAlgorithmAES), keyLength: 24, blockLength: 16)
        static let aes256 = Cipher(algorithm: CCAlgorithm(kCCAlgorithmAES), keyLength: 32, blockLength: 16)
        static let tripleDES = Cipher(algorithm: CCAlgorithm(kCCAlgorithm3DES), keyLength: 24, blockLength: 8)

        func decrypt(_ data: some Collection<UInt8>, key: [UInt8], iv: [UInt8]) -> [UInt8]? {
            let input = Array(data)
            guard key.count == keyLength, iv.count == blockLength, !input.isEmpty, input.count % blockLength == 0
            else { return nil }
            var output = [UInt8](repeating: 0, count: input.count)
            var moved = 0
            let status = CCCrypt(
                CCOperation(kCCDecrypt), algorithm, CCOptions(kCCOptionPKCS7Padding), key, key.count, iv,
                input, input.count, &output, output.count, &moved
            )
            guard status == kCCSuccess else { return nil }
            return Array(output.prefix(moved))
        }
    }

    /// OpenSSL's traditional encryption: "DEK-Info: AES-128-CBC,<IV in hex>", the key derived by
    /// EVP_BytesToKey with MD5, one round, and the IV's first eight bytes as salt.
    private static func decryptTraditional(_ data: [UInt8], info: String?, passphrase: String) throws(Failure) -> [UInt8] {
        let parts = (info ?? "").split(separator: ",")
        guard parts.count == 2, let iv = bytes(hex: parts[1]) else { throw .unreadable }
        let cipher: Cipher
        switch parts[0] {
        case "AES-128-CBC": cipher = .aes128
        case "AES-192-CBC": cipher = .aes192
        case "AES-256-CBC": cipher = .aes256
        case "DES-EDE3-CBC": cipher = .tripleDES
        default: throw .unreadable
        }
        guard iv.count == cipher.blockLength else { throw .unreadable }
        let password = Array(passphrase.utf8), salt = Array(iv.prefix(8))
        var key: [UInt8] = [], block: [UInt8] = []
        while key.count < cipher.keyLength {
            block = md5(block + password + salt)
            key += block
        }
        guard let plain = cipher.decrypt(data, key: Array(key.prefix(cipher.keyLength)), iv: iv) else { throw .passphrase }
        return plain
    }

    /// PKCS #8's EncryptedPrivateKeyInfo with PBES2 (RFC 8018 6.2): PBKDF2, then a CBC cipher.
    private static func decryptPKCS8(_ der: [UInt8], passphrase: String) throws(Failure) -> [UInt8] {
        var outer = DERReader(der)
        guard var info = outer.sequence(), var algorithm = info.sequence(),
              algorithm.objectIdentifier() == OID.pbes2, var parameters = algorithm.sequence(),
              var derivation = parameters.sequence(), derivation.objectIdentifier() == OID.pbkdf2,
              var pbkdf2 = derivation.sequence(), let salt = pbkdf2.octetString(),
              let iterations = pbkdf2.smallInteger(), (1...maximumIterations).contains(iterations),
              var scheme = parameters.sequence(), let schemeOID = scheme.objectIdentifier(),
              let iv = scheme.octetString(), let encrypted = info.octetString()
        else { throw .unreadable }
        if pbkdf2.nextTag == 0x02 { _ = pbkdf2.smallInteger() }
        var prf = CCPseudoRandomAlgorithm(kCCPRFHmacAlgSHA1)
        if var prfAlgorithm = pbkdf2.sequence() {
            switch prfAlgorithm.objectIdentifier() {
            case OID.hmacWithSHA1: prf = CCPseudoRandomAlgorithm(kCCPRFHmacAlgSHA1)
            case OID.hmacWithSHA256: prf = CCPseudoRandomAlgorithm(kCCPRFHmacAlgSHA256)
            case OID.hmacWithSHA512: prf = CCPseudoRandomAlgorithm(kCCPRFHmacAlgSHA512)
            default: throw .unreadable
            }
        }
        let cipher: Cipher
        switch schemeOID {
        case OID.aes128CBC: cipher = .aes128
        case OID.aes192CBC: cipher = .aes192
        case OID.aes256CBC: cipher = .aes256
        case OID.desEDE3CBC: cipher = .tripleDES
        default: throw .unreadable
        }
        let password = Array(passphrase.utf8), saltBytes = Array(salt)
        var key = [UInt8](repeating: 0, count: cipher.keyLength)
        let status = CCKeyDerivationPBKDF(
            CCPBKDFAlgorithm(kCCPBKDF2), password.map { CChar(bitPattern: $0) }, password.count,
            saltBytes, saltBytes.count, prf, UInt32(iterations), &key, key.count
        )
        guard status == kCCSuccess else { throw .unreadable }
        guard let plain = cipher.decrypt(encrypted, key: key, iv: Array(iv)) else { throw .passphrase }
        return plain
    }

    /// MD5 is what EVP_BytesToKey uses; it derives a key here, it does not vouch for anything.
    private static func md5(_ data: [UInt8]) -> [UInt8] {
        Array(Insecure.MD5.hash(data: data))
    }

    private static func bytes(hex: some StringProtocol) -> [UInt8]? {
        let digits = Array(hex.utf8)
        guard digits.count % 2 == 0 else { return nil }
        var bytes: [UInt8] = []
        for index in stride(from: 0, to: digits.count, by: 2) {
            guard let byte = UInt8(String(decoding: digits[index...index + 1], as: UTF8.self), radix: 16) else { return nil }
            bytes.append(byte)
        }
        return bytes
    }
}

/// A PEM block: its label, its RFC 1421 headers and its decoded body.
private struct Armor {
    var label: String
    var headers: [String: String] = [:]
    var body: [UInt8]

    var isEncrypted: Bool {
        headers["Proc-Type"] == "4,ENCRYPTED" || label == "ENCRYPTED PRIVATE KEY"
    }

    init?(_ text: String) {
        let lines = text.split(whereSeparator: \.isNewline).map { $0.trimmingCharacters(in: .whitespaces) }
        guard let begin = lines.firstIndex(where: { $0.hasPrefix("-----BEGIN ") && $0.hasSuffix("-----") }) else { return nil }
        label = String(lines[begin].dropFirst(11).dropLast(5))
        guard let end = lines[(begin + 1)...].firstIndex(of: "-----END \(label)-----") else { return nil }
        var base64 = ""
        for line in lines[(begin + 1)..<end] where !line.isEmpty {
            if let colon = line.firstIndex(of: ":"), base64.isEmpty {
                headers[String(line[..<colon])] = line[line.index(after: colon)...].trimmingCharacters(in: .whitespaces)
            } else {
                base64 += line
            }
        }
        guard let data = Data(base64Encoded: base64), !data.isEmpty else { return nil }
        body = [UInt8](data)
    }
}
