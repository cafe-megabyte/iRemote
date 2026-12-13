// Copyright © 2026 Turing Software, LLC
// SPDX-License-Identifier: Apache-2.0

public import Foundation
import Observation

/// The form for one of the app's VPNs. Nothing is stored until ``save()``.
@MainActor
@Observable
public final class VPNFormModel: Identifiable {
    /// The VPN's own (``VPN/id``).
    public let id: UUID
    public var name: String
    public var configuration: VPNConfiguration
    public var sharedSecret: String
    /// The password of the IPSec account.
    public var password: String
    /// Why the last import or ``save()`` failed.
    public var problem: String?
    public private(set) var isSaving = false
    /// The VPN is an existing one, which can be removed.
    public let isSaved: Bool

    private let controller: VPNController
    private let original: VPN
    private let originalSharedSecret: String
    private let originalPassword: String

    /// The form for `vpn`, or for a new one.
    public init(controller: VPNController, vpn: VPN? = nil) {
        self.controller = controller
        isSaved = vpn != nil
        original = vpn ?? VPN()
        id = original.id
        originalSharedSecret = isSaved ? controller.savedSharedSecret(for: original.id) : ""
        originalPassword = isSaved ? controller.savedPassword(for: original.id) : ""
        name = original.name
        configuration = original.configuration
        sharedSecret = originalSharedSecret
        password = originalPassword
    }

    private var result: VPN {
        VPN(id: id, name: name.trimmingCharacters(in: .whitespacesAndNewlines), configuration: configuration.trimmed)
    }

    public var hasChanges: Bool {
        result != original || sharedSecret != originalSharedSecret || password != originalPassword
    }

    public var canSave: Bool {
        let server = configuration.trimmed.server
        return !server.isEmpty && !server.contains(where: \.isWhitespace) && !sharedSecret.isEmpty && !isSaving
    }

    /// Fills the form from a configuration profile. A secret the profile leaves out is left for the
    /// person to type.
    public func importProfile(at url: URL) {
        let isScoped = url.startAccessingSecurityScopedResource()
        defer { if isScoped { url.stopAccessingSecurityScopedResource() } }
        do {
            let size = try url.resourceValues(forKeys: [.fileSizeKey]).fileSize ?? 0
            guard size <= VPNProfile.maximumSize else { throw VPNProfileError.notAProfile }
            let profile = try VPNProfile(data: Data(contentsOf: url))
            if name.isEmpty { name = profile.name }
            configuration = profile.configuration
            sharedSecret = profile.sharedSecret ?? ""
            password = profile.password ?? ""
            problem = nil
        } catch let error as VPNProfileError {
            problem = error.message
        } catch {
            problem = String(localized: "The file couldn’t be read.", bundle: #bundle)
        }
    }

    /// Stores the VPN and hands it to the system. Returns whether the system took it.
    public func save() async -> Bool {
        guard canSave else { return false }
        isSaving = true
        defer { isSaving = false }
        var result = result
        // What the form does not show for the type is not kept.
        switch result.configuration.kind {
        case .ikev2:
            result.configuration.username = ""
        case .ipsec:
            result.configuration.remoteIdentifier = ""
            result.configuration.keyExchangeSecurity = nil
            result.configuration.tunnelSecurity = nil
            result.configuration.usesPerfectForwardSecrecy = false
        }
        do throws(VPNFailure) {
            try await controller.save(result, sharedSecret: sharedSecret, password: result.configuration.username.isEmpty ? "" : password)
            problem = nil
            return true
        } catch {
            problem = error.message
            return false
        }
    }

    public func remove() async {
        await controller.remove(id)
    }
}
