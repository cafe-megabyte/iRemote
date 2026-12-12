// Copyright © 2026 Turing Software, LLC
// SPDX-License-Identifier: Apache-2.0

import Foundation
@testable import SwiftSSH2
import SwiftSSH2TestSupport
import Testing

/// The cryptography under libssh2, one method at a time. Each case starts an OpenSSH server that
/// offers a single method of a kind, so the session has to use it, then logs in and moves data
/// both ways.
@Suite struct MethodTests {
    /// Logs in with the key `name` and checks that a command's input and output come through.
    private func exercise(_ server: LocalSSHServer, key name: String = "ed25519", passphrase: String? = nil) async throws {
        try await exercise(server, key: try #require(server.keys[name]), passphrase: passphrase)
    }

    private func exercise(_ server: LocalSSHServer, key: Data, passphrase: String? = nil) async throws {
        let session = try await server.connect()
        try await session.authenticate(username: server.username, with: .privateKey(key, passphrase: passphrase))
        // Long enough to span several packets each way.
        let sent = String(repeating: "0123456789", count: 2_000)
        let echoed = try await session.run("printf %s \(sent) | wc -c; head -c 100000 /dev/zero | wc -c")
        #expect(String(decoding: echoed.standardOutput, as: UTF8.self).split(separator: "\n").map { $0.trimmingCharacters(in: .whitespaces) }
            == ["20000", "100000"])
        let received = try await session.run("head -c 100000 /dev/zero")
        #expect(received.standardOutput == Data(count: 100_000))
        await session.disconnect()
    }

    @Test(arguments: [
        "curve25519-sha256",
        "ecdh-sha2-nistp256", "ecdh-sha2-nistp384", "ecdh-sha2-nistp521",
        "diffie-hellman-group14-sha1", "diffie-hellman-group14-sha256",
        "diffie-hellman-group16-sha512", "diffie-hellman-group18-sha512",
        "diffie-hellman-group-exchange-sha1", "diffie-hellman-group-exchange-sha256",
    ])
    func keyExchange(_ method: String) async throws {
        try await exercise(try LocalSSHServer(settings: ["KexAlgorithms \(method)"]))
    }

    @Test(arguments: [
        "chacha20-poly1305@openssh.com",
        "aes128-ctr", "aes192-ctr", "aes256-ctr",
        "aes128-cbc", "aes192-cbc", "aes256-cbc",
        "3des-cbc",
    ])
    func cipher(_ method: String) async throws {
        try await exercise(try LocalSSHServer(settings: ["Ciphers \(method)"]))
    }

    @Test(arguments: [
        "hmac-sha2-256", "hmac-sha2-512", "hmac-sha1", "hmac-sha1-96", "hmac-md5", "hmac-md5-96",
        "hmac-sha2-256-etm@openssh.com", "hmac-sha2-512-etm@openssh.com", "hmac-sha1-etm@openssh.com",
    ])
    func mac(_ method: String) async throws {
        // A cipher with a MAC of its own, so the MAC is used.
        try await exercise(try LocalSSHServer(settings: ["Ciphers aes128-ctr", "MACs \(method)"]))
    }

    @Test(arguments: [
        (["-t", "rsa", "-b", "2048"], "rsa-sha2-512"),
        (["-t", "rsa", "-b", "2048"], "rsa-sha2-256"),
        (["-t", "rsa", "-b", "2048"], "ssh-rsa"),
        (["-t", "ecdsa", "-b", "256"], "ecdsa-sha2-nistp256"),
        (["-t", "ecdsa", "-b", "384"], "ecdsa-sha2-nistp384"),
        (["-t", "ecdsa", "-b", "521"], "ecdsa-sha2-nistp521"),
    ])
    func hostKey(_ key: [String], _ algorithm: String) async throws {
        let server = try LocalSSHServer(hostKey: key, settings: ["HostKeyAlgorithms \(algorithm)"])
        let session = try await server.connect()
        #expect(session.hostKey?.algorithm == algorithm)
        #expect(session.hostKey?.fingerprint == server.hostFingerprint)
        await session.disconnect()
        try await exercise(server)
    }

    @Test(arguments: ["rsa-sha2-512", "rsa-sha2-256", "ssh-rsa"])
    func rsaSignature(_ algorithm: String) async throws {
        try await exercise(try LocalSSHServer(settings: ["PubkeyAcceptedAlgorithms \(algorithm)"]), key: "rsa")
    }

    @Test(arguments: ["384", "521"])
    func ecdsaKey(_ bits: String) async throws {
        let server = try LocalSSHServer()
        let path = server.directory.appending(path: "ecdsa-\(bits)").path
        try runTool("/usr/bin/ssh-keygen", ["-q", "-t", "ecdsa", "-b", bits, "-N", "", "-f", path])
        try server.authorize(try String(contentsOfFile: path + ".pub", encoding: .utf8).trimmingCharacters(in: .newlines))
        try await exercise(server, key: try Data(contentsOf: URL(fileURLWithPath: path)))
    }

    /// Keys in the PEM formats older than OpenSSH's own, as `ssh-keygen -m` writes them: PKCS #1
    /// and SEC 1 ("PEM"), PKCS #8, each plain and encrypted. macOS's ssh-keygen writes ECDSA keys
    /// with the curve's parameters spelt out rather than named.
    @Test(arguments: ["rsa", "ecdsa"], ["PEM", "PKCS8"])
    func legacyKeyFormat(_ name: String, _ format: String) async throws {
        let server = try LocalSSHServer()
        for passphrase in ["", "open sesame"] {
            let path = server.directory.appending(path: "\(name)-\(format)-\(passphrase.isEmpty ? "plain" : "encrypted")").path
            try #require(server.keys[name]).write(to: URL(fileURLWithPath: path))
            // ssh-keygen leaves a key alone that others can read.
            try FileManager.default.setAttributes([.posixPermissions: 0o600], ofItemAtPath: path)
            try runTool("/usr/bin/ssh-keygen", ["-q", "-p", "-f", path, "-m", format, "-P", "", "-N", passphrase])
            let key = try Data(contentsOf: URL(fileURLWithPath: path))
            #expect(!String(decoding: key, as: UTF8.self).contains("OPENSSH PRIVATE KEY"))
            try await exercise(server, key: key, passphrase: passphrase.isEmpty ? nil : passphrase)

            if !passphrase.isEmpty {
                let session = try await server.connect()
                await #expect(throws: SSHError.self) {
                    try await session.authenticate(username: server.username, with: .privateKey(key, passphrase: "not it"))
                }
                await session.disconnect()
            }
        }
    }
}
