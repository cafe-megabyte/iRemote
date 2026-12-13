// Copyright © 2026 Turing Software, LLC
// SPDX-License-Identifier: Apache-2.0

public import Foundation
import Observation

/// How long bringing the VPN up may take.
public struct VPNTiming: Sendable, Hashable {
    /// How long to wait for the tunnel before giving up on the server.
    public var connecting: Duration = .seconds(30)
    /// How long after starting the system may still report the VPN as disconnected.
    public var settling: Duration = .seconds(3)
    /// How often the status is looked at meanwhile.
    public var polling: Duration = .milliseconds(200)

    public init() {}
}

/// The app's VPN: its settings, and the sessions that need it.
///
/// A session asks for the VPN before it connects and gives it back when it ends. The VPN stops with
/// the last session that needed it, if the app started it; one that was already running is the
/// person's, and is left alone.
@MainActor
@Observable
public final class VPNController {
    /// `nil` until a VPN has been set up.
    public private(set) var configuration: VPNConfiguration?
    /// The VPN stays up when a session ends because the app went to the background.
    public var staysConnectedInBackground: Bool {
        didSet { defaults.set(staysConnectedInBackground, forKey: Self.backgroundKey) }
    }

    @ObservationIgnored private let service: any VPNService
    @ObservationIgnored private let secrets: any SecretStore
    @ObservationIgnored private let clock: any AppClock
    @ObservationIgnored private let defaults: UserDefaults
    @ObservationIgnored private let timing: VPNTiming
    /// The sessions that need the VPN, or are finding out.
    @ObservationIgnored private var sessions: Set<UUID> = []

    private static let configurationKey = "vpn.configuration"
    private static let backgroundKey = "vpn.staysConnectedInBackground"
    private static let startedKey = "vpn.startedByApp"

    public init(service: any VPNService, secrets: any SecretStore, clock: any AppClock, defaults: UserDefaults, timing: VPNTiming = VPNTiming()) {
        self.service = service
        self.secrets = secrets
        self.clock = clock
        self.defaults = defaults
        self.timing = timing
        configuration = defaults.data(forKey: Self.configurationKey).flatMap { try? JSONDecoder().decode(VPNConfiguration.self, from: $0) }
        staysConnectedInBackground = defaults.bool(forKey: Self.backgroundKey)
    }

    /// The running VPN was started by the app. Kept across launches: the system may end the app
    /// while the VPN goes on.
    private var isStartedByApp: Bool {
        get { defaults.bool(forKey: Self.startedKey) }
        set { defaults.set(newValue, forKey: Self.startedKey) }
    }

    // MARK: Settings

    var savedSharedSecret: String { ((try? secrets.secret(for: .vpnSharedSecret)) ?? nil) ?? "" }
    var savedPassword: String { ((try? secrets.secret(for: .vpnPassword)) ?? nil) ?? "" }

    /// Keeps the settings and hands them to the system, which asks the user the first time. When
    /// the system refuses them they are kept all the same, and offered to it again on connecting.
    func save(_ configuration: VPNConfiguration, sharedSecret: String, password: String) async throws(VPNFailure) {
        do {
            try secrets.setSecret(sharedSecret, for: .vpnSharedSecret, protection: .standard)
            if password.isEmpty {
                try secrets.removeSecret(for: .vpnPassword)
            } else {
                try secrets.setSecret(password, for: .vpnPassword, protection: .standard)
            }
            defaults.set(try JSONEncoder().encode(configuration), forKey: Self.configurationKey)
        } catch {
            throw .other(detail: String(localized: "The VPN’s secrets couldn’t be saved in the keychain.", bundle: #bundle))
        }
        self.configuration = configuration
        try await install(configuration)
    }

    /// Forgets the VPN and takes it out of the system's settings.
    public func remove() async {
        stopIfStartedByApp()
        configuration = nil
        defaults.removeObject(forKey: Self.configurationKey)
        try? secrets.removeSecret(for: .vpnSharedSecret)
        try? secrets.removeSecret(for: .vpnPassword)
        await service.uninstall()
    }

    /// The name of the Wi-Fi network the device is on, where the system tells it.
    public func currentNetwork() async -> String? {
        await service.wiFiName()
    }

    private func install(_ configuration: VPNConfiguration) async throws(VPNFailure) {
        guard let sharedSecret = (try? secrets.persistentReference(for: .vpnSharedSecret)) ?? nil else { throw .notConfigured }
        let password = (try? secrets.persistentReference(for: .vpnPassword)) ?? nil
        try await service.install(configuration, sharedSecret: sharedSecret, password: password)
    }

    // MARK: Sessions

    /// Brings the VPN up if `use` asks for it where the device is now, and returns once it stands.
    /// `onWaiting` is called when that takes a while. Whatever the outcome, the session gives the
    /// VPN back with ``release(_:)``.
    func prepare(_ session: UUID, use: ComputerConfiguration.VPNUse, onWaiting: () -> Void) async throws(VPNFailure) {
        guard use.isEnabled else {
            release(session)
            return
        }
        guard let configuration else { throw .notConfigured }
        sessions.insert(session)
        await service.refresh()
        try checkStillNeeded(session)
        var isInstalled = false
        if !use.directNetworks.isEmpty {
            var network = await service.wiFiName()
            try checkStillNeeded(session)
            if network == nil, [.notInstalled, .disconnected].contains(service.status) {
                // Either there is no Wi-Fi, or the system does not tell because another VPN
                // configuration is the selected one. While the app's own is in use it is selected,
                // and saving it again could end the connection.
                try await install(configuration)
                isInstalled = true
                network = await service.wiFiName()
                try checkStillNeeded(session)
            }
            if let network, use.directNetworks.contains(network) {
                release(session)
                // The VPN of the way here may still be closing, and take the new connection with it.
                let since = clock.uptime
                while service.status == .disconnecting, clock.uptime - since < timing.settling.seconds, !Task.isCancelled {
                    try? await clock.sleep(for: timing.polling)
                }
                return
            }
        }
        try await connect(session, configuration: configuration, isInstalled: isInstalled, onWaiting: onWaiting)
    }

    private func connect(_ session: UUID, configuration: VPNConfiguration, isInstalled: Bool, onWaiting: () -> Void) async throws(VPNFailure) {
        var startedAt: Double?
        var hasBegunConnecting = false
        let firstLook = clock.uptime
        var isWaiting = false
        while true {
            switch service.status {
            case .connected:
                return
            case .connecting:
                hasBegunConnecting = true
            case .disconnecting:
                break
            case .disconnected, .notInstalled:
                guard let startedAt else {
                    if !isWaiting { onWaiting() }
                    isWaiting = true
                    if !isInstalled { try await install(configuration) }
                    try checkStillNeeded(session)
                    try service.start()
                    isStartedByApp = true
                    startedAt = clock.uptime
                    continue
                }
                if hasBegunConnecting || clock.uptime - startedAt > timing.settling.seconds {
                    isStartedByApp = false
                    throw await service.lastFailure() ?? .notResponding
                }
            }
            if !isWaiting { onWaiting() }
            isWaiting = true
            guard clock.uptime - (startedAt ?? firstLook) < timing.connecting.seconds else {
                stopIfStartedByApp()
                throw .notResponding
            }
            try? await clock.sleep(for: timing.polling)
            try checkStillNeeded(session)
        }
    }

    /// The session may have ended, or begun another attempt, while something was waited for.
    private func checkStillNeeded(_ session: UUID) throws(VPNFailure) {
        guard !Task.isCancelled, sessions.contains(session) else { throw .cancelled }
    }

    /// The session no longer needs the VPN.
    func release(_ session: UUID) {
        guard sessions.remove(session) != nil, sessions.isEmpty else { return }
        stopIfStartedByApp()
    }

    /// The session ended because the app is in the background, and goes on when it returns.
    func suspend(_ session: UUID) {
        if !staysConnectedInBackground { release(session) }
    }

    /// The app is ending, and every session with it.
    public func applicationWillTerminate() {
        sessions.removeAll()
        stopIfStartedByApp()
    }

    /// Stops a VPN an earlier run of the app started and did not live to stop.
    public func stopLeftover() async {
        guard isStartedByApp else { return }
        await service.refresh()
        if sessions.isEmpty { stopIfStartedByApp() }
    }

    private func stopIfStartedByApp() {
        guard isStartedByApp else { return }
        isStartedByApp = false
        service.stop()
    }
}

extension Duration {
    fileprivate var seconds: Double {
        let (seconds, attoseconds) = components
        return Double(seconds) + Double(attoseconds) * 1e-18
    }
}
