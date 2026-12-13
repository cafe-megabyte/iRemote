// Copyright © 2026 Turing Software, LLC
// SPDX-License-Identifier: Apache-2.0

public import Foundation
import NetworkExtension

public enum VPNStatus: Sendable, Hashable {
    /// The system has no VPN configuration of this app.
    case notInstalled
    case disconnected
    case connecting
    case connected
    case disconnecting
}

/// Why the VPN did not come up.
public enum VPNFailure: Error, Sendable, Hashable {
    /// The VPN is not set up in the app, not any more, or without its shared secret.
    case notConfigured
    /// Another session is using another VPN, and the system runs only one.
    case otherInUse
    /// The system did not save the configuration: the user declined it, or a restriction forbids it.
    case notAllowed
    /// The system finds the configuration unusable, or the server does.
    case invalidConfiguration
    case signInFailed
    /// The server's name did not resolve, or the server did not answer.
    case notResponding
    case cancelled
    case other(detail: String)
}

/// The system's VPN, as far as an app may use it: one configuration of its own.
@MainActor
public protocol VPNService: AnyObject {
    /// Reads the app's configuration from the system again; the person may have removed it.
    func refresh() async
    /// As of the last ``refresh()`` or ``install(_:sharedSecret:password:)``, and kept up to date
    /// by the system from then on.
    var status: VPNStatus { get }
    /// The name of the Wi-Fi network the device is on. `nil` without Wi-Fi, and also when the
    /// system does not tell: it does so once the app's configuration is the selected one.
    func wiFiName() async -> String?
    /// Saves the configuration and makes it the selected one, in place of any other app's or
    /// profile's. The first time, the system asks the user. The secrets are persistent references
    /// to keychain items.
    func install(_ configuration: VPNConfiguration, sharedSecret: Data, password: Data?) async throws(VPNFailure)
    /// Takes the configuration out of the system's settings.
    func uninstall() async
    /// Begins to connect; ``status`` tells how it goes.
    func start() throws(VPNFailure)
    /// Begins to disconnect.
    func stop()
    /// Why the last connection ended or did not come about, if the system knows.
    func lastFailure() async -> VPNFailure?
}

// MARK: - Live

/// The system's Personal VPN. Needs the entitlement of that name, and for ``wiFiName()`` the one to
/// access Wi-Fi information.
@MainActor
public final class PersonalVPN: VPNService {
    private var manager: NEVPNManager { .shared() }

    public init() {}

    public func refresh() async {
        try? await load()
    }

    public var status: VPNStatus {
        switch manager.connection.status {
        case .invalid: .notInstalled
        case .disconnected: .disconnected
        case .connecting, .reasserting: .connecting
        case .connected: .connected
        case .disconnecting: .disconnecting
        @unknown default: .disconnected
        }
    }

    public func wiFiName() async -> String? {
        #if os(iOS)
        await withCheckedContinuation { continuation in
            NEHotspotNetwork.fetchCurrent { continuation.resume(returning: $0?.ssid) }
        }
        #else
        nil
        #endif
    }

    public func install(_ configuration: VPNConfiguration, sharedSecret: Data, password: Data?) async throws(VPNFailure) {
        do {
            // Saving over a configuration that has not been read fails as stale, and starting one
            // that has not been read back since it was saved fails as invalid.
            try await load()
            manager.protocolConfiguration = configuration.systemProtocol(sharedSecret: sharedSecret, password: password)
            manager.localizedDescription = "iRemote"
            manager.isOnDemandEnabled = false
            manager.isEnabled = true
            try await perform(manager.saveToPreferences)
            try await load()
        } catch {
            throw VPNFailure(error)
        }
    }

    public func uninstall() async {
        try? await perform(manager.removeFromPreferences)
    }

    public func start() throws(VPNFailure) {
        do {
            try manager.connection.startVPNTunnel()
        } catch {
            throw VPNFailure(error)
        }
    }

    public func stop() {
        manager.connection.stopVPNTunnel()
    }

    public func lastFailure() async -> VPNFailure? {
        await withCheckedContinuation { continuation in
            manager.connection.fetchLastDisconnectError { continuation.resume(returning: $0.map { VPNFailure($0) }) }
        }
    }

    private func load() async throws {
        try await perform(manager.loadFromPreferences)
    }

    private func perform(_ call: (@escaping @Sendable ((any Error)?) -> Void) -> Void) async throws {
        try await withCheckedThrowingContinuation { (continuation: CheckedContinuation<Void, any Error>) in
            call { error in
                if let error { continuation.resume(throwing: error) } else { continuation.resume() }
            }
        }
    }
}

extension VPNFailure {
    init(_ error: any Error) {
        let error = error as NSError
        switch error.domain {
        case NEVPNErrorDomain:
            switch NEVPNError.Code(rawValue: error.code) {
            case .configurationReadWriteFailed: self = .notAllowed
            case .configurationInvalid, .configurationDisabled, .configurationStale: self = .invalidConfiguration
            default: self = .other(detail: error.localizedDescription)
            }
        case NEVPNConnectionErrorDomain:
            switch NEVPNConnectionError(rawValue: error.code) {
            case .authenticationFailed: self = .signInFailed
            case .configurationFailed, .configurationNotFound, .negotiationFailed: self = .invalidConfiguration
            case .serverAddressResolutionFailed, .serverNotResponding, .serverDead, .noNetworkAvailable: self = .notResponding
            default: self = .other(detail: error.localizedDescription)
            }
        default:
            self = .other(detail: error.localizedDescription)
        }
    }
}

extension VPNConfiguration {
    func systemProtocol(sharedSecret: Data, password: Data?) -> NEVPNProtocol {
        let result: NEVPNProtocolIPSec
        switch kind {
        case .ikev2:
            let ikev2 = NEVPNProtocolIKEv2()
            ikev2.remoteIdentifier = remoteIdentifier.isEmpty ? server : remoteIdentifier
            ikev2.enablePFS = usesPerfectForwardSecrecy
            keyExchangeSecurity?.apply(to: ikev2.ikeSecurityAssociationParameters)
            tunnelSecurity?.apply(to: ikev2.childSecurityAssociationParameters)
            result = ikev2
        case .ipsec:
            result = NEVPNProtocolIPSec()
            result.useExtendedAuthentication = !username.isEmpty
            result.username = username.isEmpty ? nil : username
            result.passwordReference = username.isEmpty ? nil : password
        }
        result.serverAddress = server
        result.localIdentifier = localIdentifier.isEmpty ? nil : localIdentifier
        result.authenticationMethod = .sharedSecret
        result.sharedSecretReference = sharedSecret
        return result
    }
}

extension VPNConfiguration.Security {
    fileprivate func apply(to parameters: NEVPNIKEv2SecurityAssociationParameters) {
        // By raw value where the name is deprecated: a server may still ask for a 128-bit cipher.
        parameters.encryptionAlgorithm = switch encryption {
        case .aes128: NEVPNIKEv2EncryptionAlgorithm(rawValue: 3) ?? .algorithmAES256
        case .aes256: .algorithmAES256
        case .aes128GCM: NEVPNIKEv2EncryptionAlgorithm(rawValue: 5) ?? .algorithmAES256GCM
        case .aes256GCM: .algorithmAES256GCM
        case .chaCha20Poly1305: .algorithmChaCha20Poly1305
        }
        parameters.integrityAlgorithm = switch integrity {
        case .sha256: .SHA256
        case .sha384: .SHA384
        case .sha512: .SHA512
        }
        if let group = NEVPNIKEv2DiffieHellmanGroup(rawValue: diffieHellmanGroup) { parameters.diffieHellmanGroup = group }
        if let lifetimeMinutes { parameters.lifetimeMinutes = Int32(lifetimeMinutes) }
    }
}

// MARK: - Simulated

/// Stands in for the system's VPN in tests and the simulated environment.
@MainActor
public final class SimulatedVPN: VPNService {
    public var network: String?
    /// The system tells the network's name only while the app's configuration is selected.
    public var tellsNetworkOnlyWhenInstalled = false
    /// What saving the configuration fails with.
    public var installFailure: VPNFailure?
    /// What connecting ends in, in place of a connection.
    public var connectFailure: VPNFailure?
    /// How often ``status`` is read before a change it reports is complete. `nil` never completes.
    public var readsPerChange: Int? = 1

    public private(set) var installed: VPNConfiguration?
    public private(set) var installs = 0
    public private(set) var starts = 0
    public private(set) var stops = 0
    private var current = VPNStatus.notInstalled
    private var readsLeft: Int?

    public init(network: String? = nil) {
        self.network = network
    }

    public func refresh() async {}

    public var status: VPNStatus {
        guard current == .connecting || current == .disconnecting, let left = readsLeft else { return current }
        if left > 0 {
            readsLeft = left - 1
        } else {
            current = current == .connecting && connectFailure == nil ? .connected : .disconnected
        }
        return current
    }

    public func wiFiName() async -> String? {
        tellsNetworkOnlyWhenInstalled && installed == nil ? nil : network
    }

    public func install(_ configuration: VPNConfiguration, sharedSecret: Data, password: Data?) async throws(VPNFailure) {
        if let installFailure { throw installFailure }
        installed = configuration
        installs += 1
        if current == .notInstalled { current = .disconnected }
    }

    public func uninstall() async {
        installed = nil
        current = .notInstalled
    }

    public func start() throws(VPNFailure) {
        guard installed != nil else { throw .invalidConfiguration }
        starts += 1
        current = .connecting
        readsLeft = readsPerChange
    }

    public func stop() {
        stops += 1
        guard current == .connecting || current == .connected else { return }
        current = .disconnecting
        readsLeft = readsPerChange
    }

    public func lastFailure() async -> VPNFailure? { connectFailure }

    /// The person turns the VPN on or off in the Settings app, or it drops. For tests.
    public func changeFromOutside(to status: VPNStatus) {
        current = status
    }
}
