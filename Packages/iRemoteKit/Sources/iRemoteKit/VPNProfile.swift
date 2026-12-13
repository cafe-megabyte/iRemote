// Copyright © 2026 Turing Software, LLC
// SPDX-License-Identifier: Apache-2.0

public import Foundation

/// Why a configuration profile cannot fill in the VPN form.
public enum VPNProfileError: Error, Sendable, Hashable {
    case notAProfile
    /// The profile's contents are encrypted for one device.
    case encrypted
    case noVPN
    /// A VPN of a type iOS does not let an app use (L2TP), or one that belongs to another app.
    case unsupportedType
    /// The VPN signs in with a certificate, or with IKEv2 and a user name.
    case unsupportedSignIn
    /// The VPN asks for ciphers iOS no longer offers (DES, SHA-1, small Diffie-Hellman groups).
    case unsupportedSecurity
}

/// The VPN in a configuration profile (`.mobileconfig`), with the secrets the profile carries.
public struct VPNProfile: Sendable, Hashable {
    /// What iOS's settings would call the VPN.
    public var name: String
    public var configuration: VPNConfiguration
    public var sharedSecret: String?
    public var password: String?

    /// The largest profile read, in bytes.
    public static let maximumSize = 1 << 20

    /// Reads the first VPN the app can use. A signed profile is read without checking its
    /// signature: the person sees and saves what it says, as with an unsigned one.
    public init(data: Data) throws(VPNProfileError) {
        guard data.count <= Self.maximumSize else { throw .notAProfile }
        let contents = SignedMessage.content(of: data) ?? data
        guard let profile = (try? PropertyListSerialization.propertyList(from: contents, format: nil)) as? [String: Any] else { throw .notAProfile }
        guard let payloads = profile["PayloadContent"] as? [[String: Any]] else {
            throw profile["EncryptedPayloadContent"] == nil ? .notAProfile : .encrypted
        }
        var problem = VPNProfileError.noVPN
        for payload in payloads where payload["PayloadType"] as? String == "com.apple.vpn.managed" {
            do throws(VPNProfileError) {
                self = try Self(payload: payload)
                return
            } catch {
                if problem == .noVPN { problem = error }
            }
        }
        throw problem
    }

    private init(payload: [String: Any]) throws(VPNProfileError) {
        name = payload["UserDefinedName"] as? String ?? ""
        var configuration = VPNConfiguration()
        let settings: [String: Any]
        switch payload["VPNType"] as? String {
        case "IKEv2":
            settings = payload["IKEv2"] as? [String: Any] ?? [:]
            guard !Self.flag(settings["ExtendedAuthEnabled"]) else { throw .unsupportedSignIn }
            configuration.remoteIdentifier = settings["RemoteIdentifier"] as? String ?? ""
            configuration.keyExchangeSecurity = try Self.security(settings["IKESecurityAssociationParameters"])
            configuration.tunnelSecurity = try Self.security(settings["ChildSecurityAssociationParameters"])
            configuration.usesPerfectForwardSecrecy = Self.flag(settings["EnablePFS"])
        case "IPSec":
            settings = payload["IPSec"] as? [String: Any] ?? [:]
            configuration.kind = .ipsec
            if Self.flag(settings["XAuthEnabled"]) {
                configuration.username = settings["XAuthName"] as? String ?? ""
                password = settings["XAuthPassword"] as? String
            }
        default:
            throw .unsupportedType
        }
        guard settings["AuthenticationMethod"] as? String == "SharedSecret" else { throw .unsupportedSignIn }
        configuration.server = settings["RemoteAddress"] as? String ?? ""
        configuration.localIdentifier = settings["LocalIdentifier"] as? String ?? ""
        // Data in an IPSec payload, text in an IKEv2 one.
        sharedSecret = settings["SharedSecret"] as? String ?? (settings["SharedSecret"] as? Data).flatMap { String(data: $0, encoding: .utf8) }
        self.configuration = configuration.trimmed
    }

    /// Profiles write flags as numbers or as booleans.
    private static func flag(_ value: Any?) -> Bool {
        (value as? NSNumber)?.boolValue ?? false
    }

    private static func security(_ value: Any?) throws(VPNProfileError) -> VPNConfiguration.Security? {
        guard let settings = value as? [String: Any] else { return nil }
        var security = VPNConfiguration.Security()
        if let name = settings["EncryptionAlgorithm"] as? String {
            guard let encryption = VPNConfiguration.Security.Encryption(rawValue: name) else { throw .unsupportedSecurity }
            security.encryption = encryption
        }
        if let name = settings["IntegrityAlgorithm"] as? String {
            guard let integrity = VPNConfiguration.Security.Integrity(rawValue: name) else { throw .unsupportedSecurity }
            security.integrity = integrity
        }
        if let group = settings["DiffieHellmanGroup"] as? Int {
            guard VPNConfiguration.Security.diffieHellmanGroups.contains(group) else { throw .unsupportedSecurity }
            security.diffieHellmanGroup = group
        }
        // The range a profile may ask for.
        security.lifetimeMinutes = (settings["LifeTimeInMinutes"] as? Int).map { min(max($0, 10), 1440) }
        return security
    }
}

// MARK: - Signed profiles

/// Takes the contents out of a CMS signed message (RFC 5652), which a signed profile is. iOS has no
/// API for it.
enum SignedMessage {
    /// The signed contents; `nil` when `data` is not a signed message.
    static func content(of data: Data) -> Data? {
        let reader = BERReader(bytes: [UInt8](data))
        // ContentInfo { type, [0] SignedData { version, digests, EncapsulatedContentInfo { type, [0] OCTET STRING }, … } }
        guard let message = reader.element(at: 0, limit: reader.bytes.count), message.tag == 0x30,
              let body = reader.children(of: message).dropFirst().first, body.tag == 0xA0,
              let signed = reader.children(of: body).first, signed.tag == 0x30,
              let encapsulated = reader.children(of: signed).dropFirst(2).first, encapsulated.tag == 0x30,
              let wrapper = reader.children(of: encapsulated).dropFirst().first, wrapper.tag == 0xA0,
              let octets = reader.children(of: wrapper).first
        else { return nil }
        return reader.octets(of: octets, depth: 0).map { Data($0) }
    }
}

/// Reads ASN.1 in its basic encoding: lengths may be left open, and strings may come in pieces.
private struct BERReader {
    struct Element {
        var tag: UInt8
        var content: Range<Int>
        var end: Int
    }

    let bytes: [UInt8]
    private static let maximumDepth = 16

    init(bytes: [UInt8]) {
        self.bytes = bytes
    }

    func element(at offset: Int, limit: Int, depth: Int = 0) -> Element? {
        guard depth < Self.maximumDepth, limit - offset >= 2 else { return nil }
        let (tag, first) = (bytes[offset], bytes[offset + 1])
        // A tag number of 31 or more takes further bytes; nothing read here has one.
        guard tag & 0x1F != 0x1F else { return nil }
        var start = offset + 2
        if first == 0x80 {
            // An open length: the content runs to a pair of zeros.
            guard tag & 0x20 != 0 else { return nil }
            var cursor = start
            while limit - cursor >= 2 {
                if bytes[cursor] == 0, bytes[cursor + 1] == 0 { return Element(tag: tag, content: start..<cursor, end: cursor + 2) }
                guard let child = element(at: cursor, limit: limit, depth: depth + 1) else { return nil }
                cursor = child.end
            }
            return nil
        }
        var length = Int(first)
        if first > 0x80 {
            let count = Int(first & 0x7F)
            guard count <= 4, limit - start >= count else { return nil }
            length = bytes[start..<start + count].reduce(0) { $0 << 8 | Int($1) }
            start += count
        }
        guard length <= limit - start else { return nil }
        return Element(tag: tag, content: start..<start + length, end: start + length)
    }

    func children(of parent: Element) -> [Element] {
        var children: [Element] = []
        var cursor = parent.content.lowerBound
        while cursor < parent.content.upperBound, let child = element(at: cursor, limit: parent.content.upperBound) {
            children.append(child)
            cursor = child.end
        }
        return children
    }

    /// The bytes of an OCTET STRING, joined when it comes in pieces.
    func octets(of element: Element, depth: Int) -> [UInt8]? {
        switch element.tag {
        case 0x04:
            return Array(bytes[element.content])
        case 0x24 where depth < Self.maximumDepth:
            var joined: [UInt8] = []
            for piece in children(of: element) {
                guard let part = octets(of: piece, depth: depth + 1) else { return nil }
                joined += part
            }
            return joined
        default:
            return nil
        }
    }
}
