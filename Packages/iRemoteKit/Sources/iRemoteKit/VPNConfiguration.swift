// Copyright © 2026 Turing Software, LLC
// SPDX-License-Identifier: Apache-2.0

import Foundation

/// The VPN server the app connects to, apart from its secrets (``SecretKey/vpnSharedSecret`` and
/// ``SecretKey/vpnPassword``). iOS keeps one such configuration per app.
public struct VPNConfiguration: Sendable, Hashable, Codable {
    /// The protocols iOS speaks on an app's behalf. It leaves L2TP to configuration profiles.
    public enum Kind: String, Sendable, Hashable, Codable, CaseIterable {
        case ikev2
        /// IKE version 1, "Cisco IPSec".
        case ipsec
    }

    /// What one security association of IKEv2 uses. Only a configuration profile sets it; without
    /// it, iOS proposes its own defaults. Raw values are those of a profile.
    public struct Security: Sendable, Hashable, Codable {
        public enum Encryption: String, Sendable, Hashable, Codable {
            case aes128 = "AES-128"
            case aes256 = "AES-256"
            case aes128GCM = "AES-128-GCM"
            case aes256GCM = "AES-256-GCM"
            case chaCha20Poly1305 = "ChaCha20Poly1305"
        }

        public enum Integrity: String, Sendable, Hashable, Codable {
            case sha256 = "SHA2-256"
            case sha384 = "SHA2-384"
            case sha512 = "SHA2-512"
        }

        public var encryption = Encryption.aes256
        public var integrity = Integrity.sha256
        public var diffieHellmanGroup = 14
        public var lifetimeMinutes: Int?

        /// The groups iOS 26 still accepts.
        static let diffieHellmanGroups: Set<Int> = [14, 15, 16, 17, 18, 19, 20, 21, 31, 32]

        public init() {}
    }

    public var kind: Kind
    public var server: String
    /// IKEv2: the name the server gives itself. Empty means ``server``.
    public var remoteIdentifier = ""
    /// The name this device gives itself: the local ID of IKEv2, the group name of IPSec.
    public var localIdentifier = ""
    /// IPSec: the account to sign in with beside the shared secret (XAuth). Empty means none.
    public var username = ""
    /// IKEv2: the parameters of the key exchange.
    public var keyExchangeSecurity: Security?
    /// IKEv2: the parameters of the tunnel itself.
    public var tunnelSecurity: Security?
    /// IKEv2: each new tunnel key comes from a key exchange of its own.
    public var usesPerfectForwardSecrecy = false

    public init(kind: Kind = .ikev2, server: String = "") {
        self.kind = kind
        self.server = server
    }

    /// The configuration without stray spaces.
    var trimmed: VPNConfiguration {
        var result = self
        for field in [\VPNConfiguration.server, \.remoteIdentifier, \.localIdentifier, \.username] {
            result[keyPath: field] = self[keyPath: field].trimmingCharacters(in: .whitespacesAndNewlines)
        }
        return result
    }
}
