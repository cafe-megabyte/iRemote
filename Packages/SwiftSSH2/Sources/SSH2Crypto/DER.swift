// Copyright © 2026 Turing Software, LLC
// SPDX-License-Identifier: Apache-2.0

import Foundation

// MARK: - Reading

/// Reads the DER that key files are made of: definite lengths only, every length checked against
/// what is left, nothing trusted.
struct DERReader {
    private var bytes: ArraySlice<UInt8>

    init(_ bytes: some Collection<UInt8>) {
        self.bytes = ArraySlice(bytes)
    }

    var isAtEnd: Bool { bytes.isEmpty }

    var nextTag: UInt8? { bytes.first }

    /// The content of the next element, which must have `tag`.
    mutating func read(_ tag: UInt8) -> ArraySlice<UInt8>? {
        var rest = bytes
        guard rest.popFirst() == tag, let first = rest.popFirst() else { return nil }
        var length = 0
        if first < 0x80 {
            length = Int(first)
        } else {
            let count = Int(first & 0x7F)
            // Four length bytes reach 4 GiB, far beyond any key.
            guard (1...4).contains(count), rest.count >= count else { return nil }
            for _ in 0..<count { length = length << 8 | Int(rest.removeFirst()) }
        }
        guard length <= rest.count else { return nil }
        let content = rest.prefix(length)
        bytes = rest.dropFirst(length)
        return content
    }

    mutating func sequence() -> DERReader? {
        read(0x30).map(DERReader.init)
    }

    /// An explicitly tagged element, `[number]`.
    mutating func context(_ number: UInt8) -> DERReader? {
        read(0xA0 | number).map(DERReader.init)
    }

    /// A non-negative INTEGER's magnitude, big-endian, without leading zeros.
    mutating func unsignedInteger() -> [UInt8]? {
        guard let content = read(0x02), let first = content.first, first & 0x80 == 0 else { return nil }
        return Array(content.drop { $0 == 0 })
    }

    /// A small non-negative INTEGER, such as a version or an iteration count.
    mutating func smallInteger() -> Int? {
        guard let magnitude = unsignedInteger(), magnitude.count <= 4 else { return nil }
        return magnitude.reduce(0) { $0 << 8 | Int($1) }
    }

    mutating func octetString() -> ArraySlice<UInt8>? {
        read(0x04)
    }

    /// A BIT STRING's bytes; only whole bytes are accepted.
    mutating func bitString() -> ArraySlice<UInt8>? {
        guard let content = read(0x03), content.first == 0 else { return nil }
        return content.dropFirst()
    }

    /// An OBJECT IDENTIFIER's encoded bytes, to compare with ``OID``.
    mutating func objectIdentifier() -> [UInt8]? {
        read(0x06).map(Array.init)
    }
}

/// The object identifiers key files use, as their encoded bytes.
enum OID {
    static let rsaEncryption: [UInt8] = [0x2A, 0x86, 0x48, 0x86, 0xF7, 0x0D, 0x01, 0x01, 0x01]
    static let ecPublicKey: [UInt8] = [0x2A, 0x86, 0x48, 0xCE, 0x3D, 0x02, 0x01]
    static let primeField: [UInt8] = [0x2A, 0x86, 0x48, 0xCE, 0x3D, 0x01, 0x01]
    static let ed25519: [UInt8] = [0x2B, 0x65, 0x70]
    static let prime256v1: [UInt8] = [0x2A, 0x86, 0x48, 0xCE, 0x3D, 0x03, 0x01, 0x07]
    static let secp384r1: [UInt8] = [0x2B, 0x81, 0x04, 0x00, 0x22]
    static let secp521r1: [UInt8] = [0x2B, 0x81, 0x04, 0x00, 0x23]
    static let pbes2: [UInt8] = [0x2A, 0x86, 0x48, 0x86, 0xF7, 0x0D, 0x01, 0x05, 0x0D]
    static let pbkdf2: [UInt8] = [0x2A, 0x86, 0x48, 0x86, 0xF7, 0x0D, 0x01, 0x05, 0x0C]
    static let hmacWithSHA1: [UInt8] = [0x2A, 0x86, 0x48, 0x86, 0xF7, 0x0D, 0x02, 0x07]
    static let hmacWithSHA256: [UInt8] = [0x2A, 0x86, 0x48, 0x86, 0xF7, 0x0D, 0x02, 0x09]
    static let hmacWithSHA512: [UInt8] = [0x2A, 0x86, 0x48, 0x86, 0xF7, 0x0D, 0x02, 0x0B]
    static let aes128CBC: [UInt8] = [0x60, 0x86, 0x48, 0x01, 0x65, 0x03, 0x04, 0x01, 0x02]
    static let aes192CBC: [UInt8] = [0x60, 0x86, 0x48, 0x01, 0x65, 0x03, 0x04, 0x01, 0x16]
    static let aes256CBC: [UInt8] = [0x60, 0x86, 0x48, 0x01, 0x65, 0x03, 0x04, 0x01, 0x2A]
    static let desEDE3CBC: [UInt8] = [0x2A, 0x86, 0x48, 0x86, 0xF7, 0x0D, 0x03, 0x07]
}

// MARK: - Writing

/// Writes the little DER this code hands to the Security framework.
enum DER {
    static func element(_ tag: UInt8, _ content: [UInt8]) -> [UInt8] {
        var length: [UInt8] = []
        if content.count < 0x80 {
            length = [UInt8(content.count)]
        } else {
            var count = content.count
            while count > 0 {
                length.insert(UInt8(count & 0xFF), at: 0)
                count >>= 8
            }
            length.insert(0x80 | UInt8(length.count), at: 0)
        }
        return [tag] + length + content
    }

    static func sequence(_ elements: [[UInt8]]) -> [UInt8] {
        element(0x30, elements.flatMap { $0 })
    }

    /// An INTEGER from an unsigned big-endian magnitude.
    static func integer(_ magnitude: some Collection<UInt8>) -> [UInt8] {
        var content = Array(magnitude.drop { $0 == 0 })
        if content.isEmpty || content[0] & 0x80 != 0 { content.insert(0, at: 0) }
        return element(0x02, content)
    }
}
