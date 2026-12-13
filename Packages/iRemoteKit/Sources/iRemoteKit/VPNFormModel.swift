// Copyright © 2026 Turing Software, LLC
// SPDX-License-Identifier: Apache-2.0

public import Foundation
import Observation

/// The form for the app's VPN. Nothing is stored until ``save()``.
@MainActor
@Observable
public final class VPNFormModel: Identifiable {
    public let id = UUID()
    public var configuration: VPNConfiguration
    public var sharedSecret: String
    /// The password of the IPSec account.
    public var password: String
    /// Why the last import or ``save()`` failed.
    public var problem: String?
    public private(set) var isSaving = false
    /// There is a saved VPN, which can be removed.
    public let isSaved: Bool

    private let controller: VPNController
    private let original: VPNConfiguration
    private let originalSharedSecret: String
    private let originalPassword: String

    public init(controller: VPNController) {
        self.controller = controller
        isSaved = controller.configuration != nil
        original = controller.configuration ?? VPNConfiguration()
        originalSharedSecret = controller.savedSharedSecret
        originalPassword = controller.savedPassword
        configuration = original
        sharedSecret = originalSharedSecret
        password = originalPassword
    }

    public var hasChanges: Bool {
        configuration.trimmed != original || sharedSecret != originalSharedSecret || password != originalPassword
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
        var result = configuration.trimmed
        // What the form does not show for the type is not kept.
        switch result.kind {
        case .ikev2:
            result.username = ""
        case .ipsec:
            result.remoteIdentifier = ""
            result.keyExchangeSecurity = nil
            result.tunnelSecurity = nil
            result.usesPerfectForwardSecrecy = false
        }
        do throws(VPNFailure) {
            try await controller.save(result, sharedSecret: sharedSecret, password: result.username.isEmpty ? "" : password)
            problem = nil
            return true
        } catch {
            problem = error.message
            return false
        }
    }

    public func remove() async {
        await controller.remove()
    }
}
