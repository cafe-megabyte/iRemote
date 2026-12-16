// Copyright © 2026 Turing Software, LLC
// SPDX-License-Identifier: Apache-2.0

import Foundation
import RemoteDesktopCore
import Testing
@testable import iRemoteKit

// MARK: - Profiles

@Suite struct VPNProfileTests {
    private func profile(type: String = "IKEv2", _ settings: [String: Any], key: String? = nil) throws -> Data {
        try data([["PayloadType": "com.apple.vpn.managed", "UserDefinedName": "Home", "VPNType": type, key ?? type: settings]])
    }

    private func data(_ payloads: [[String: Any]]) throws -> Data {
        try PropertyListSerialization.data(fromPropertyList: ["PayloadType": "Configuration", "PayloadContent": payloads], format: .xml, options: 0)
    }

    @Test func anIKEv2ProfileFillsInEverythingItSays() throws {
        let profile = try VPNProfile(data: profile([
            "RemoteAddress": " vpn.example.com ", "RemoteIdentifier": "gate", "LocalIdentifier": "phone",
            "AuthenticationMethod": "SharedSecret", "SharedSecret": "demo", "ExtendedAuthEnabled": 0, "EnablePFS": 1,
            "IKESecurityAssociationParameters": ["EncryptionAlgorithm": "AES-256-GCM", "IntegrityAlgorithm": "SHA2-384", "DiffieHellmanGroup": 20, "LifeTimeInMinutes": 5],
        ]))
        #expect(profile.name == "Home" && profile.configuration.kind == .ikev2)
        #expect(profile.configuration.server == "vpn.example.com")
        #expect(profile.configuration.remoteIdentifier == "gate")
        #expect(profile.configuration.localIdentifier == "phone")
        #expect(profile.sharedSecret == "demo")
        #expect(profile.configuration.usesPerfectForwardSecrecy)
        let security = try #require(profile.configuration.keyExchangeSecurity)
        #expect(security.encryption == .aes256GCM && security.integrity == .sha384 && security.diffieHellmanGroup == 20)
        #expect(security.lifetimeMinutes == 10, "held to the range a profile may ask for")
        #expect(profile.configuration.tunnelSecurity == nil)
    }

    @Test func anIPSecProfileCarriesItsSecretAsData() throws {
        let profile = try VPNProfile(data: profile(type: "IPSec", [
            "RemoteAddress": "192.0.2.1", "AuthenticationMethod": "SharedSecret", "SharedSecret": Data("demo".utf8),
            "LocalIdentifier": "group", "XAuthEnabled": 1, "XAuthName": "dev", "XAuthPassword": "pass",
        ]))
        #expect(profile.configuration.kind == .ipsec)
        #expect(profile.configuration.localIdentifier == "group" && profile.configuration.username == "dev")
        #expect(profile.sharedSecret == "demo" && profile.password == "pass")
    }

    @Test func whatTheAppCannotUseIsNamed() throws {
        let secret: [String: Any] = ["RemoteAddress": "a", "AuthenticationMethod": "SharedSecret"]
        #expect(throws: VPNProfileError.unsupportedType) { try VPNProfile(data: profile(type: "L2TP", [:], key: "PPP")) }
        #expect(throws: VPNProfileError.unsupportedSignIn) { try VPNProfile(data: profile(["AuthenticationMethod": "Certificate"])) }
        #expect(throws: VPNProfileError.unsupportedSignIn) { try VPNProfile(data: profile(secret.merging(["ExtendedAuthEnabled": true]) { $1 })) }
        #expect(throws: VPNProfileError.unsupportedSecurity) {
            try VPNProfile(data: profile(secret.merging(["ChildSecurityAssociationParameters": ["DiffieHellmanGroup": 2]]) { $1 }))
        }
        #expect(throws: VPNProfileError.noVPN) { try VPNProfile(data: data([["PayloadType": "com.apple.wifi.managed"]])) }
        #expect(throws: VPNProfileError.notAProfile) { try VPNProfile(data: Data("hello".utf8)) }
        let encrypted = try PropertyListSerialization.data(fromPropertyList: ["EncryptedPayloadContent": Data([1])], format: .xml, options: 0)
        #expect(throws: VPNProfileError.encrypted) { try VPNProfile(data: encrypted) }
    }

    @Test func theFirstUsableVPNIsTaken() throws {
        let usable: [String: Any] = ["RemoteAddress": "b", "AuthenticationMethod": "SharedSecret"]
        let both = try data([
            ["PayloadType": "com.apple.vpn.managed", "VPNType": "L2TP"],
            ["PayloadType": "com.apple.vpn.managed", "VPNType": "IKEv2", "IKEv2": usable],
        ])
        let profile = try VPNProfile(data: both)
        #expect(profile.configuration.server == "b" && profile.sharedSecret == nil)
    }

    /// Made with `openssl cms -sign -nodetach` and a throwaway key.
    private static let signed = Data(base64Encoded: """
        MIIDXQYJKoZIhvcNAQcCoIIDTjCCA0oCAQExDTALBglghkgBZQMEAgEwggHvBgkqhkiG9w0BBwGgggHgBIIB3Dw/eG1sIHZlcnNpb249IjEuMCIgZW5jb2Rp
        bmc9IlVURi04Ij8+CjxwbGlzdCB2ZXJzaW9uPSIxLjAiPjxkaWN0PjxrZXk+UGF5bG9hZFR5cGU8L2tleT48c3RyaW5nPkNvbmZpZ3VyYXRpb248L3N0cmlu
        Zz48a2V5PlBheWxvYWRDb250ZW50PC9rZXk+PGFycmF5PjxkaWN0PjxrZXk+UGF5bG9hZFR5cGU8L2tleT48c3RyaW5nPmNvbS5hcHBsZS52cG4ubWFuYWdl
        ZDwvc3RyaW5nPjxrZXk+VlBOVHlwZTwva2V5PjxzdHJpbmc+SUtFdjI8L3N0cmluZz48a2V5PklLRXYyPC9rZXk+PGRpY3Q+PGtleT5SZW1vdGVBZGRyZXNz
        PC9rZXk+PHN0cmluZz52cG4uZXhhbXBsZS5jb208L3N0cmluZz48a2V5PkF1dGhlbnRpY2F0aW9uTWV0aG9kPC9rZXk+PHN0cmluZz5TaGFyZWRTZWNyZXQ8
        L3N0cmluZz48a2V5PlNoYXJlZFNlY3JldDwva2V5PjxzdHJpbmc+ZGVtbzwvc3RyaW5nPjwvZGljdD48L2RpY3Q+PC9hcnJheT48L2RpY3Q+PC9wbGlzdD4K
        MYIBQTCCAT0CAQEwJjAOMQwwCgYDVQQDDANkZXYCFFbaP4EHelgFsbE9Gzfe0Kyr8g6oMAsGCWCGSAFlAwQCAaCBrTAYBgkqhkiG9w0BCQMxCwYJKoZIhvcN
        AQcBMBwGCSqGSIb3DQEJBTEPFw0yNjEyMTMxMTU5MDFaMC8GCSqGSIb3DQEJBDEiBCAbImFyarwTuv4XrLHcKr8n4KtimZmMkVA+zjTt6tGo4TBCBgkqhkiG
        9w0BCQ8xNTAzMAsGCWCGSAFlAwQBKjALBglghkgBZQMEARYwCwYJYIZIAWUDBAECMAoGCCqGSIb3DQMHMAoGCCqGSM49BAMCBEcwRQIhAJ926F5M5kU00klR
        xPlb22MRo7yZrkxUOTBh2HAhm3UUAiAAmTZPbCnRugr3EiuqZHsc9TVdXQtHLuLiatsxqZV2Qw==
        """, options: .ignoreUnknownCharacters)!

    @Test func aSignedProfileIsRead() throws {
        #expect(try VPNProfile(data: Self.signed).configuration.server == "vpn.example.com")
    }

    /// Open lengths, and the contents in pieces that cut the text anywhere.
    @Test func aSignedProfileMayComeInPieces() throws {
        let plain = [UInt8](try profile(["RemoteAddress": "vpn.example.com", "AuthenticationMethod": "SharedSecret"]))
        func open(_ tag: UInt8, _ content: [UInt8]) -> [UInt8] { [tag, 0x80] + content + [0, 0] }
        let pieces = stride(from: 0, to: plain.count, by: 50).flatMap { start -> [UInt8] in
            let piece = plain[start..<min(start + 50, plain.count)]
            return [0x04, UInt8(piece.count)] + piece
        }
        let type: [UInt8] = [0x06, 0x01, 0x2A]
        let message = open(0x30, type + open(0xA0, open(0x30, [0x02, 0x01, 0x01, 0x31, 0x00] + open(0x30, type + open(0xA0, open(0x24, pieces))))))
        #expect(try VPNProfile(data: Data(message)).configuration.server == "vpn.example.com")
    }

    @Test func damagedProfilesAreRefusedNotTrapped() {
        var random = SeededGenerator(state: 7)
        for _ in 0..<3000 {
            var bytes = [UInt8](Self.signed)
            for _ in 0..<Int.random(in: 1...6, using: &random) {
                bytes[Int.random(in: 0..<min(bytes.count, 90), using: &random)] = UInt8.random(in: 0...255, using: &random)
            }
            _ = try? VPNProfile(data: Data(bytes.prefix(Int.random(in: 0...bytes.count, using: &random))))
        }
        _ = SignedMessage.content(of: Data(repeating: 0x30, count: 4096))
        _ = SignedMessage.content(of: Data((0..<2048).flatMap { _ in [0x30, 0x80] as [UInt8] }))
    }
}

/// The same numbers for the same seed (SplitMix64).
private struct SeededGenerator: RandomNumberGenerator {
    var state: UInt64

    mutating func next() -> UInt64 {
        state &+= 0x9E37_79B9_7F4A_7C15
        var z = state
        z = (z ^ (z >> 30)) &* 0xBF58_476D_1CE4_E5B9
        z = (z ^ (z >> 27)) &* 0x94D0_49BB_1331_11EB
        return z ^ (z >> 31)
    }
}

// MARK: - Bringing the VPN up

@MainActor
@Suite struct VPNControllerTests {
    let service = SimulatedVPN(network: "Café")
    let secrets = InMemorySecretStore()
    let defaults = UserDefaults(suiteName: "iRemoteKitTests.\(UUID().uuidString)")!

    private func makeController() -> VPNController {
        var timing = VPNTiming()
        timing.polling = .milliseconds(1)
        timing.settling = .milliseconds(50)
        return VPNController(service: service, secrets: secrets, clock: SystemClock(), defaults: defaults, timing: timing)
    }

    private let home = VPN(name: "Home", configuration: VPNConfiguration(server: "vpn.example.com"))
    private let office = VPN(name: "Office", configuration: VPNConfiguration(kind: .ipsec, server: "office.example.com"))

    /// With two VPNs, of which ``home`` is the one the system has.
    private func configured() async throws -> VPNController {
        let controller = makeController()
        try await controller.save(office, sharedSecret: "demo", password: "")
        try await controller.save(home, sharedSecret: "demo", password: "")
        return controller
    }

    private func use(_ vpn: VPN? = nil, except networks: [String] = ["Home"]) -> ComputerConfiguration.VPNUse {
        var use = ComputerConfiguration.VPNUse()
        use.vpnID = (vpn ?? home).id
        use.directNetworks = networks
        return use
    }

    @Test func awayTheVPNIsStartedAndStoppedWithTheSession() async throws {
        let controller = try await configured()
        let session = UUID()
        var waited = 0
        try await controller.prepare(session, use: use()) { waited += 1 }
        #expect(service.status == .connected && service.starts == 1 && waited == 1)
        controller.release(session)
        #expect(service.stops == 1)
    }

    @Test func onADirectNetworkTheVPNStaysOff() async throws {
        let controller = try await configured()
        service.network = "Home"
        try await controller.prepare(UUID(), use: use()) {}
        #expect(service.starts == 0)
    }

    @Test func withoutWiFiTheVPNIsStarted() async throws {
        let controller = try await configured()
        service.network = nil
        try await controller.prepare(UUID(), use: use()) {}
        #expect(service.starts == 1)
    }

    @Test func reconnectingLeavesARunningVPNAlone() async throws {
        let controller = try await configured()
        service.network = nil
        let session = UUID()
        try await controller.prepare(session, use: use()) {}
        let installs = service.installs
        try await controller.prepare(session, use: use()) {}
        #expect(service.installs == installs && service.starts == 1)
    }

    /// iOS names the network only to the app whose VPN configuration is selected, so another VPN
    /// profile in use must not make home look like somewhere else.
    @Test func theConfigurationIsSelectedToLearnTheNetwork() async throws {
        let controller = try await configured()
        await service.uninstall()
        service.tellsNetworkOnlyWhenInstalled = true
        service.network = "Home"
        try await controller.prepare(UUID(), use: use()) {}
        #expect(service.installed != nil && service.starts == 0)
    }

    @Test func aVPNThePersonTurnedOnIsLeftOn() async throws {
        let controller = try await configured()
        service.changeFromOutside(to: .connected)
        let session = UUID()
        try await controller.prepare(session, use: use()) {}
        controller.release(session)
        #expect(service.starts == 0 && service.stops == 0)
    }

    @Test func theVPNLastsAsLongAsAnySessionNeedsIt() async throws {
        let controller = try await configured()
        let (first, second) = (UUID(), UUID())
        try await controller.prepare(first, use: use()) {}
        try await controller.prepare(second, use: use()) {}
        controller.release(first)
        #expect(service.starts == 1 && service.stops == 0)
        controller.release(second)
        #expect(service.stops == 1)
    }

    @Test func backOnADirectNetworkTheVPNIsStoppedBeforeDialling() async throws {
        let controller = try await configured()
        let session = UUID()
        try await controller.prepare(session, use: use()) {}
        service.network = "Home"
        try await controller.prepare(session, use: use()) {}
        #expect(service.stops == 1 && service.status == .disconnected)
    }

    @Test func inTheBackgroundTheVPNStopsUnlessAskedToStay() async throws {
        let controller = try await configured()
        let session = UUID()
        try await controller.prepare(session, use: use()) {}
        controller.staysConnectedInBackground = true
        controller.suspend(session)
        #expect(service.stops == 0)
        controller.staysConnectedInBackground = false
        controller.suspend(session)
        #expect(service.stops == 1)
        // Coming back while it is still closing starts it again.
        try await controller.prepare(session, use: use()) {}
        #expect(service.starts == 2 && service.status == .connected)
    }

    @Test func whatAnEarlierRunLeftRunningIsStopped() async throws {
        let earlier = try await configured()
        try await earlier.prepare(UUID(), use: use()) {}
        let next = makeController()
        #expect(next.vpns == [office, home])
        await next.stopLeftover()
        #expect(service.stops == 1)
        await next.stopLeftover()
        #expect(service.stops == 1)
    }

    @Test func failuresAreReportedAndLeaveNothingRunning() async throws {
        let controller = makeController()
        await #expect(throws: VPNFailure.notConfigured) { try await controller.prepare(UUID(), use: use()) {} }
        try await controller.save(home, sharedSecret: "demo", password: "")
        service.connectFailure = .signInFailed
        await #expect(throws: VPNFailure.signInFailed) { try await controller.prepare(UUID(), use: use()) {} }
        service.connectFailure = nil
        service.readsPerChange = nil
        controller.timing.connecting = .milliseconds(100)
        await #expect(throws: VPNFailure.notResponding) { try await controller.prepare(UUID(), use: use()) {} }
        #expect(service.stops == 1, "a server that never answers is not waited for in the background")
    }

    @Test func aSessionThatEndsWhileTheVPNConnectsStopsIt() async throws {
        let controller = try await configured()
        service.readsPerChange = nil
        let session = UUID()
        let attempt = Task { () -> VPNFailure? in
            do throws(VPNFailure) {
                try await controller.prepare(session, use: use()) {}
                return nil
            } catch {
                return error
            }
        }
        try await waitUntil { service.starts == 1 }
        controller.release(session)
        #expect(await attempt.value == .cancelled)
        #expect(service.stops == 1)
    }

    @Test func removingAVPNForgetsItsSecretsAndLeavesTheOthers() async throws {
        let controller = try await configured()
        await controller.remove(office.id)
        #expect(service.installed == home.configuration, "it was not the one the system has")
        await #expect(throws: VPNFailure.notConfigured) { try await controller.prepare(UUID(), use: use(office)) {} }
        #expect(!secrets.hasSecret(for: .vpnSharedSecret(for: office.id)) && secrets.hasSecret(for: .vpnSharedSecret(for: home.id)))
        await controller.remove(home.id)
        #expect(service.installed == nil && !secrets.hasSecret(for: .vpnSharedSecret(for: home.id)))
        #expect(makeController().vpns.isEmpty)
    }

    // MARK: Several VPNs

    @Test func eachSessionGetsItsOwnVPN() async throws {
        let controller = try await configured()
        let (first, second) = (UUID(), UUID())
        try await controller.prepare(first, use: use(office)) {}
        #expect(service.installed == office.configuration && service.status == .connected)
        controller.release(first)
        // The first is still closing.
        try await controller.prepare(second, use: use(home)) {}
        #expect(service.installed == home.configuration && service.status == .connected && service.starts == 2)
        controller.release(second)
        #expect(service.stops == 2)
    }

    @Test func aVPNInUseIsWaitedForAndNeverCutOff() async throws {
        let controller = try await configured()
        let (first, second) = (UUID(), UUID())
        try await controller.prepare(first, use: use(office)) {}
        let connecting = controller.timing.connecting
        controller.timing.connecting = .milliseconds(20)
        await #expect(throws: VPNFailure.otherInUse) { try await controller.prepare(second, use: use(home)) {} }
        #expect(service.installed == office.configuration && service.stops == 0)
        controller.timing.connecting = connecting
        let attempt = Task { try await controller.prepare(second, use: use(home)) {} }
        try await Task.sleep(for: .milliseconds(20))
        #expect(service.stops == 0)
        controller.release(first)
        try await attempt.value
        #expect(service.installed == home.configuration && service.status == .connected)
        controller.release(second)
        #expect(service.status != .connected, "the app started it")
    }

    @Test func anotherVPNLeftOnGivesWay() async throws {
        let controller = try await configured()
        service.changeFromOutside(to: .connected)
        try await controller.prepare(UUID(), use: use(office)) {}
        #expect(service.stops == 1 && service.starts == 1 && service.installed == office.configuration)
    }

    @Test func savingAVPNLeavesAnotherRunning() async throws {
        let controller = try await configured()
        try await controller.prepare(UUID(), use: use(home)) {}
        var changed = office
        changed.configuration.server = "new.example.com"
        try await controller.save(changed, sharedSecret: "demo", password: "")
        #expect(service.installed == home.configuration && controller.vpns == [changed, home])
    }

    /// Versions with only one VPN gave it no name, and filed its secret as "vpn".
    @Test func theOnlyVPNOfEarlierVersionsIsKept() async throws {
        defaults.set(try JSONEncoder().encode(home.configuration), forKey: "vpn.configuration")
        try secrets.setSecret("old", for: SecretKey(appWide: .vpnSharedSecret, name: "vpn"), protection: .standard)
        let computer = try JSONDecoder().decode(ComputerConfiguration.VPNUse.self, from: Data(#"{"isEnabled":true,"directNetworks":["Home"]}"#.utf8))
        #expect(computer.directNetworks == ["Home"])
        let unused = try JSONDecoder().decode(ComputerConfiguration.VPNUse.self, from: Data(#"{"isEnabled":false,"directNetworks":["Home"]}"#.utf8))
        #expect(!unused.isEnabled)
        for controller in [makeController(), makeController()] {
            let vpn = try #require(controller.vpn(computer.vpnID))
            #expect(controller.vpns.count == 1 && vpn.displayName == "vpn.example.com")
            #expect(controller.savedSharedSecret(for: vpn.id) == "old")
            let session = UUID()
            try await controller.prepare(session, use: computer) {}
            #expect(service.installed == home.configuration)
            controller.release(session)
        }
        #expect(try JSONDecoder().decode(ComputerConfiguration.VPNUse.self, from: JSONEncoder().encode(computer)) == computer)
    }

    // MARK: The form

    @Test func theFormSavesOnlyWhatItsTypeUses() async throws {
        let controller = makeController()
        let form = VPNFormModel(controller: controller)
        #expect(!form.canSave && !form.hasChanges && !form.isSaved)
        form.configuration.kind = .ikev2
        form.configuration.server = " vpn.example.com "
        form.configuration.username = "dev"
        form.password = "pass"
        #expect(!form.canSave, "no shared secret")
        form.sharedSecret = "demo"
        #expect(await form.save())
        let vpn = try #require(controller.vpn(form.id))
        #expect(vpn.configuration == VPNConfiguration(server: "vpn.example.com") && vpn.displayName == "vpn.example.com")
        #expect(!secrets.hasSecret(for: .vpnPassword(for: vpn.id)))
        let again = VPNFormModel(controller: controller, vpn: vpn)
        #expect(!again.hasChanges && again.isSaved && again.sharedSecret == "demo")
        again.name = " Home "
        #expect(again.hasChanges)
        #expect(await again.save())
        #expect(controller.vpns.map(\.name) == ["Home"])
    }

    @Test func whatIOSRefusesToSaveIsKeptForAnotherTry() async throws {
        let controller = makeController()
        service.installFailure = .notAllowed
        let form = VPNFormModel(controller: controller)
        form.configuration.server = "vpn.example.com"
        form.sharedSecret = "demo"
        #expect(await !form.save())
        #expect(form.problem != nil && controller.vpns.count == 1)
    }
}

// MARK: - Sessions

@MainActor
@Suite struct VPNSessionTests {
    private static let vpnID = UUID()

    private func model(_ fixture: Fixture, service: SimulatedVPN, configured: Bool = true) async throws -> (SessionModel, VPNController) {
        var timing = VPNTiming()
        timing.polling = .milliseconds(1)
        timing.settling = .milliseconds(50)
        let vpn = VPNController(service: service, secrets: fixture.secrets, clock: SystemClock(), defaults: fixture.defaults, timing: timing)
        if configured { try await vpn.save(VPN(id: Self.vpnID, configuration: VPNConfiguration(server: "vpn.example.com")), sharedSecret: "demo", password: "") }
        var dependencies = SessionModel.Dependencies(
            ladder: fixture.ladder, secrets: fixture.secrets, pasteboard: fixture.pasteboard, clock: SystemClock(),
            repository: fixture.repository, defaults: fixture.defaults
        )
        dependencies.mutesAudio = true
        dependencies.vpn = vpn
        let model = SessionModel(computer: fixture.computer, dependencies: dependencies)
        model.windowScreenChanged(showsHDR: false)
        return (model, vpn)
    }

    private func fixture() throws -> Fixture {
        var fixture = try Fixture()
        fixture.computer.vpn.vpnID = Self.vpnID
        return fixture
    }

    @Test func theComputerIsDialledOnlyOnceTheVPNStands() async throws {
        let (fixture, service) = (try fixture(), SimulatedVPN())
        service.readsPerChange = nil
        let (model, _) = try await model(fixture, service: service)
        model.start()
        try await waitUntil { model.phase == .connecting(.connectingVPN) }
        #expect(fixture.backend.attempts == 0)
        service.changeFromOutside(to: .connected)
        try await waitUntil { model.phase == .connected }
        #expect(service.stops == 0)
        model.disconnect()
        try await waitUntil { service.stops == 1 }
    }

    @Test func cancellingWhileTheVPNConnectsStopsIt() async throws {
        let (fixture, service) = (try fixture(), SimulatedVPN())
        service.readsPerChange = nil
        let (model, _) = try await model(fixture, service: service)
        model.start()
        try await waitUntil { service.starts == 1 }
        model.disconnect()
        #expect(model.phase == .closed && service.stops == 1)
        #expect(fixture.backend.attempts == 0)
    }

    @Test func aFailedVPNCanBeLeftOut() async throws {
        let (fixture, service) = (try fixture(), SimulatedVPN())
        let (model, _) = try await model(fixture, service: service, configured: false)
        model.start()
        try await waitUntil { if case .failed(.vpnFailed) = model.phase { true } else { false } }
        guard case .failed(let failure) = model.phase else { return }
        #expect(failure.recoveryActions.contains(.connectWithoutVPN))
        model.perform(.connectWithoutVPN)
        try await waitUntil { model.phase == .connected }
        #expect(service.starts == 0)
        model.disconnect()
    }

    @Test func theVPNGoesWithTheBackgroundedSessionAndComesBack() async throws {
        let (fixture, service) = (try fixture(), SimulatedVPN())
        let (model, _) = try await model(fixture, service: service)
        model.start()
        try await waitUntil { model.phase == .connected }
        model.sceneDidEnterBackground()
        #expect(service.stops == 0, "a short absence changes nothing")
        await model.backgroundTimeExpired()
        #expect(service.stops == 1)
        model.sceneWillEnterForeground()
        try await waitUntil { model.phase == .connected }
        #expect(service.starts == 2)
        model.disconnect()
    }

    @Test func aFirstConnectionHeldInTheBackgroundGoesOnOnReturn() async throws {
        let (fixture, service) = (try fixture(), SimulatedVPN())
        service.readsPerChange = nil
        let (model, _) = try await model(fixture, service: service)
        model.start()
        try await waitUntil { service.starts == 1 }
        model.sceneDidEnterBackground()
        await model.backgroundTimeExpired()
        #expect(service.stops == 1)
        service.readsPerChange = 1
        model.sceneWillEnterForeground()
        service.changeFromOutside(to: .disconnected)
        try await waitUntil { model.phase == .connected }
        model.disconnect()
    }
}

// MARK: - Settings around it

/// Serialised: simulated environments keep their settings, the chosen computer among them, in one place.
@MainActor
@Suite(.serialized) struct VPNAndLaunchSettingsTests {
    private func environment(_ scenario: String = "vpn") async -> AppEnvironment {
        await AppEnvironment.make(arguments: ["iRemote", "-iRemoteUITestMode", "-iRemoteScenario", scenario], pasteboard: InMemoryPasteboard())
    }

    @Test func computersSavedBeforeThereWasAVPNStillDecode() throws {
        var object = try #require(try JSONSerialization.jsonObject(with: JSONEncoder().encode(ComputerConfiguration(host: "a"))) as? [String: Any])
        #expect(object["vpnUse"] == nil, "the default is stored as none")
        object["vpnUse"] = nil
        let decoded = try JSONDecoder().decode(ComputerConfiguration.self, from: JSONSerialization.data(withJSONObject: object))
        #expect(!decoded.vpn.isEnabled && decoded.vpn.directNetworks.isEmpty)
    }

    @Test func theEditorOffersTheNetworkTheDeviceIsOnOnce() async throws {
        let environment = await environment()
        let editor = try #require(environment.library.editor(for: SeedData.studioMacID))
        #expect(!editor.canAddCurrentNetwork)
        await editor.findCurrentNetwork()
        #expect(editor.canAddCurrentNetwork)
        editor.addCurrentNetwork()
        #expect(editor.configuration.vpn.directNetworks == ["Home", "Café"] && !editor.canAddCurrentNetwork)
        editor.configuration.vpn.directNetworks += ["", "Home"]
        #expect(editor.resolved().vpn.directNetworks == ["Home", "Café"])
    }

    @Test func theEditorFollowsWhatItsVPNFormDid() async throws {
        let environment = await environment()
        let editor = try #require(environment.library.editor(for: SeedData.studioMacID))
        #expect(editor.chosenVPN?.name == "Home")
        let form = VPNFormModel(controller: environment.vpn)
        editor.vpnFormClosed(form.id)
        #expect(editor.chosenVPN?.name == "Home", "the form was cancelled")
        (form.name, form.configuration.server, form.sharedSecret) = ("New", "new.example.com", "demo")
        #expect(await form.save())
        editor.vpnFormClosed(form.id)
        #expect(editor.chosenVPN?.name == "New")
        await form.remove()
        editor.vpnFormClosed(form.id)
        #expect(!editor.configuration.vpn.isEnabled)
        let home = try #require(environment.repository.record(id: SeedData.studioMacID)?.configuration.vpn.vpnID)
        await environment.vpn.remove(home)
        let later = try #require(environment.library.editor(for: SeedData.studioMacID))
        #expect(!later.configuration.vpn.isEnabled && later.configuration.vpn.directNetworks == ["Home"])
    }

    @Test func theVPNScenariosConnectAndFail() async throws {
        let good = await environment()
        let session = good.sessions.open(good.autoConnectComputer)
        try await waitUntil { session.phase == .connected }
        session.disconnect()
        let bad = await environment("vpn-failed")
        let failing = bad.sessions.open(bad.autoConnectComputer)
        try await waitUntil { failing.phase == .failed(.timedOut(phase: .connectingVPN)) }
        failing.disconnect()
    }

    @Test func theChosenComputerIsConnectedToAtLaunch() async {
        let environment = await environment("hp")
        environment.connectAtLaunch(isDeclined: false)
        #expect(environment.sessions.sessions.isEmpty, "none is chosen at first")
        environment.library.setLaunchComputer(SeedData.macMiniID)
        environment.connectAtLaunch(isDeclined: true)
        #expect(environment.sessions.sessions.isEmpty)
        environment.connectAtLaunch(isDeclined: false)
        #expect(environment.sessions.presented?.computer.id == SeedData.macMiniID)
        environment.sessions.presented?.disconnect()
    }

    @Test func theChosenComputerIsConnectedToOnReturn() async throws {
        let environment = await environment("hp")
        environment.connectOnReturn(isDeclined: false)
        #expect(environment.sessions.sessions.isEmpty, "none is chosen at first")
        environment.library.setLaunchComputer(SeedData.macMiniID)
        environment.connectAtLaunch(isDeclined: false)
        let first = try #require(environment.sessions.presented)
        try await waitUntil { first.phase == .connected }
        environment.connectOnReturn(isDeclined: false)
        #expect(environment.sessions.presented === first && first.phase == .connected, "an open session stays as it is")
        first.disconnect()
        #expect(environment.sessions.sessions.isEmpty)
        environment.connectOnReturn(isDeclined: true)
        #expect(environment.sessions.sessions.isEmpty)
        environment.connectOnReturn(isDeclined: false)
        let second = try #require(environment.sessions.presented)
        #expect(second !== first && second.computer.id == SeedData.macMiniID)
        try await waitUntil { second.phase == .connected }
        second.disconnect()
    }

    @Test func returningLeavesASessionWithAnotherComputerAlone() async throws {
        let environment = await environment("hp")
        environment.library.setLaunchComputer(SeedData.macMiniID)
        let other = environment.sessions.open(environment.autoConnectComputer)
        #expect(other.computer.id != SeedData.macMiniID)
        environment.connectOnReturn(isDeclined: false)
        #expect(environment.sessions.sessions.count == 1 && environment.sessions.presented === other)
        other.disconnect()
    }

    @Test(arguments: [("unreachable", true), ("local-network-denied", false)])
    func returningRetriesAFailureThatMayHavePassed(scenario: String, retries: Bool) async throws {
        let environment = await environment(scenario)
        environment.library.setLaunchComputer(environment.autoConnectComputer.id)
        environment.connectAtLaunch(isDeclined: false)
        let session = try #require(environment.sessions.presented)
        func hasFailed() -> Bool { if case .failed = session.phase { true } else { false } }
        try await waitUntil { hasFailed() }
        environment.connectOnReturn(isDeclined: false)
        #expect(session.phase.isConnecting == retries && hasFailed() != retries)
        session.disconnect()
    }

    @Test func theChoiceIsKeptAndGoesWithItsComputer() async {
        let environment = await environment("hp")
        environment.library.setLaunchComputer(SeedData.macMiniID)
        func relaunched() -> LibraryModel {
            LibraryModel(repository: environment.repository, secrets: environment.secrets, discovery: environment.discovery, clock: environment.clock, defaults: environment.defaults)
        }
        #expect(relaunched().launchComputer?.id == SeedData.macMiniID)
        environment.library.delete(SeedData.macMiniID)
        #expect(environment.library.launchComputer == nil && relaunched().launchComputer == nil)
    }
}
