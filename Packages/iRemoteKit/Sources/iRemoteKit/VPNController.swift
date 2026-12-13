// Copyright © 2026 Turing Software, LLC
// SPDX-License-Identifier: Apache-2.0

public import Foundation
import Observation

/// How long bringing a VPN up may take.
public struct VPNTiming: Sendable, Hashable {
    /// How long to wait for the tunnel before giving up on the server, and for another VPN to be
    /// given back.
    public var connecting: Duration = .seconds(30)
    /// How long after starting the system may still report the VPN as disconnected.
    public var settling: Duration = .seconds(3)
    /// How often the status is looked at meanwhile.
    public var polling: Duration = .milliseconds(200)

    public init() {}
}

/// The app's VPNs: their settings, and the sessions that need them.
///
/// The system has room for one VPN of the app, so it is given the one a session needs. A session
/// asks for its VPN before it connects and gives it back when it ends. The VPN stops with the last
/// session that needed it, if the app started it; one that was already running is the person's, and
/// is left alone unless a session needs another.
@MainActor
@Observable
public final class VPNController {
    /// In the order they were added.
    public private(set) var vpns: [VPN]
    /// The VPN stays up when a session ends because the app went to the background.
    public var staysConnectedInBackground: Bool {
        didSet { defaults.set(staysConnectedInBackground, forKey: Self.backgroundKey) }
    }

    @ObservationIgnored private let service: any VPNService
    @ObservationIgnored private let secrets: any SecretStore
    @ObservationIgnored private let clock: any AppClock
    @ObservationIgnored private let defaults: UserDefaults
    @ObservationIgnored var timing: VPNTiming
    /// The sessions that need a VPN, or are finding out.
    @ObservationIgnored private var sessions: Set<UUID> = []
    /// Which VPN the sessions that need one need. All the same: the rest wait.
    @ObservationIgnored private var needs: [UUID: UUID] = [:]

    private static let vpnsKey = "vpn.list"
    private static let installedKey = "vpn.installed"
    /// Where the versions that had only one VPN kept it.
    private static let onlyVPNKey = "vpn.configuration"
    private static let backgroundKey = "vpn.staysConnectedInBackground"
    private static let startedKey = "vpn.startedByApp"

    public init(service: any VPNService, secrets: any SecretStore, clock: any AppClock, defaults: UserDefaults, timing: VPNTiming = VPNTiming()) {
        self.service = service
        self.secrets = secrets
        self.clock = clock
        self.defaults = defaults
        self.timing = timing
        vpns = defaults.data(forKey: Self.vpnsKey).flatMap { try? JSONDecoder().decode([VPN].self, from: $0) } ?? []
        staysConnectedInBackground = defaults.bool(forKey: Self.backgroundKey)
        if let data = defaults.data(forKey: Self.onlyVPNKey), let only = try? JSONDecoder().decode(VPNConfiguration.self, from: data) {
            vpns.append(VPN(id: VPN.onlyID, configuration: only))
            installedID = VPN.onlyID
            if (try? storeVPNs()) != nil { defaults.removeObject(forKey: Self.onlyVPNKey) }
        }
    }

    public func vpn(_ id: UUID?) -> VPN? {
        vpns.first { $0.id == id }
    }

    /// The VPN the system was last given. Kept across launches, like the system keeps it.
    private var installedID: UUID? {
        get { defaults.string(forKey: Self.installedKey).flatMap(UUID.init(uuidString:)) }
        set { defaults.set(newValue?.uuidString, forKey: Self.installedKey) }
    }

    /// The running VPN was started by the app. Kept across launches: the system may end the app
    /// while the VPN goes on.
    private var isStartedByApp: Bool {
        get { defaults.bool(forKey: Self.startedKey) }
        set { defaults.set(newValue, forKey: Self.startedKey) }
    }

    // MARK: Settings

    func savedSharedSecret(for vpn: UUID) -> String { ((try? secrets.secret(for: .vpnSharedSecret(for: vpn))) ?? nil) ?? "" }
    func savedPassword(for vpn: UUID) -> String { ((try? secrets.secret(for: .vpnPassword(for: vpn))) ?? nil) ?? "" }

    /// Keeps a new or changed VPN and hands it to the system, which asks the user the first time.
    /// When the system refuses it, it is kept all the same, and offered again on connecting.
    func save(_ vpn: VPN, sharedSecret: String, password: String) async throws(VPNFailure) {
        let before = vpns
        do {
            try secrets.setSecret(sharedSecret, for: .vpnSharedSecret(for: vpn.id), protection: .standard)
            if password.isEmpty {
                try secrets.removeSecret(for: .vpnPassword(for: vpn.id))
            } else {
                try secrets.setSecret(password, for: .vpnPassword(for: vpn.id), protection: .standard)
            }
            if let index = vpns.firstIndex(where: { $0.id == vpn.id }) { vpns[index] = vpn } else { vpns.append(vpn) }
            try storeVPNs()
        } catch {
            vpns = before
            throw .other(detail: String(localized: "The VPN’s secrets couldn’t be saved in the keychain.", bundle: #bundle))
        }
        await service.refresh()
        // Another VPN that is running would end; this one is installed when a session needs it.
        if installedID != vpn.id, [.connecting, .connected].contains(service.status) { return }
        try await install(vpn)
    }

    /// Forgets a VPN, and takes it out of the system's settings if it is the one there.
    public func remove(_ id: UUID) async {
        vpns.removeAll { $0.id == id }
        try? storeVPNs()
        try? secrets.removeSecret(for: .vpnSharedSecret(for: id))
        try? secrets.removeSecret(for: .vpnPassword(for: id))
        guard installedID == id else { return }
        stopIfStartedByApp()
        installedID = nil
        await service.uninstall()
    }

    private func storeVPNs() throws {
        defaults.set(try JSONEncoder().encode(vpns), forKey: Self.vpnsKey)
    }

    /// The name of the Wi-Fi network the device is on, where the system tells it.
    public func currentNetwork() async -> String? {
        await service.wiFiName()
    }

    private func install(_ vpn: VPN) async throws(VPNFailure) {
        guard let sharedSecret = (try? secrets.persistentReference(for: .vpnSharedSecret(for: vpn.id))) ?? nil else { throw .notConfigured }
        let password = (try? secrets.persistentReference(for: .vpnPassword(for: vpn.id))) ?? nil
        try await service.install(vpn.configuration, sharedSecret: sharedSecret, password: password)
        installedID = vpn.id
    }

    // MARK: Sessions

    /// Brings the VPN up if `use` asks for one where the device is now, and returns once it stands.
    /// `onWaiting` is called when that takes a while. Whatever the outcome, the session gives the
    /// VPN back with ``release(_:)``.
    func prepare(_ session: UUID, use: ComputerConfiguration.VPNUse, onWaiting: () -> Void) async throws(VPNFailure) {
        guard use.isEnabled else {
            release(session)
            return
        }
        guard let vpn = vpn(use.vpnID) else { throw .notConfigured }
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
                try await install(vpn)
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
        try await waitForTurn(session, vpn: vpn, onWaiting: onWaiting)
        try await connect(session, vpn: vpn, isInstalled: isInstalled, onWaiting: onWaiting)
    }

    /// Waits until no session needs another VPN. One that was just disconnected still does, until
    /// its goodbyes are said.
    private func waitForTurn(_ session: UUID, vpn: VPN, onWaiting: () -> Void) async throws(VPNFailure) {
        let since = clock.uptime
        var isWaiting = false
        while needs.contains(where: { $0.key != session && $0.value != vpn.id }) {
            if !isWaiting { onWaiting() }
            isWaiting = true
            guard clock.uptime - since < timing.connecting.seconds else { throw .otherInUse }
            try? await clock.sleep(for: timing.polling)
            try checkStillNeeded(session)
        }
        needs[session] = vpn.id
    }

    private func connect(_ session: UUID, vpn: VPN, isInstalled: Bool, onWaiting: () -> Void) async throws(VPNFailure) {
        // Told to wait for another VPN, the system may have been given that one since.
        let isInstalled = isInstalled && installedID == vpn.id
        var startedAt: Double?
        var hasBegunConnecting = false
        var hasStoppedOther = false
        let firstLook = clock.uptime
        var isWaiting = false
        while true {
            switch service.status {
            case .connected where installedID == vpn.id:
                return
            case .connecting where installedID == vpn.id:
                hasBegunConnecting = true
            case .connected, .connecting:
                // No session needs the VPN that is running: the app or the person left it on.
                if !hasStoppedOther {
                    isStartedByApp = false
                    service.stop()
                }
                hasStoppedOther = true
            case .disconnecting:
                break
            case .disconnected, .notInstalled:
                guard let startedAt else {
                    if !isWaiting { onWaiting() }
                    isWaiting = true
                    if !isInstalled { try await install(vpn) }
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

    /// The session no longer needs a VPN.
    func release(_ session: UUID) {
        needs[session] = nil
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
        needs.removeAll()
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
