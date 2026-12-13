// Copyright © 2026 Turing Software, LLC
// SPDX-License-Identifier: GPL-3.0-or-later

import SwiftUI
import UniformTypeIdentifiers
import iRemoteKit

/// Sets up one of the app's VPNs, by hand or from a configuration profile.
struct VPNFormView: View {
    @Bindable var model: VPNFormModel
    @State private var choosesProfile = false
    @State private var confirmsDiscard = false
    @State private var confirmsRemoval = false
    @Environment(\.dismiss) private var dismiss

    var body: some View {
        NavigationStack {
            Form {
                Section {
                    Button("Import Profile…", systemImage: "square.and.arrow.down") { choosesProfile = true }
                        .accessibilityIdentifier("import-vpn-profile")
                        .fileImporter(
                            isPresented: $choosesProfile,
                            allowedContentTypes: [UTType(filenameExtension: "mobileconfig") ?? .item]
                        ) { result in
                            if case .success(let url) = result { model.importProfile(at: url) }
                        }
                }
                server
                signIn
                if model.isSaved {
                    Section {
                        Button("Remove VPN", role: .destructive) { confirmsRemoval = true }
                            .accessibilityIdentifier("remove-vpn")
                            .confirmationDialog("Remove the VPN?", isPresented: $confirmsRemoval, titleVisibility: .visible) {
                                Button("Remove VPN", role: .destructive) {
                                    Task {
                                        await model.remove()
                                        dismiss()
                                    }
                                }
                            }
                    }
                }
            }
            .navigationTitle("VPN")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("Cancel", role: .cancel) {
                        if model.hasChanges { confirmsDiscard = true } else { dismiss() }
                    }
                    .confirmationDialog("Discard your changes?", isPresented: $confirmsDiscard, titleVisibility: .visible) {
                        Button("Discard Changes", role: .destructive) { dismiss() }
                        Button("Keep Editing", role: .cancel) {}
                    }
                }
                ToolbarItem(placement: .confirmationAction) {
                    if model.isSaving {
                        ProgressView()
                    } else {
                        Button("Save") {
                            Task { if await model.save() { dismiss() } }
                        }
                        .disabled(!model.canSave)
                    }
                }
            }
            .alert("VPN", item: $model.problem) { _ in
                Button("OK", role: .cancel) {}
            } message: { problem in
                Text(problem)
            }
        }
        .interactiveDismissDisabled(model.hasChanges || model.isSaving)
    }

    private var server: some View {
        Section {
            Picker("Type", selection: $model.configuration.kind) {
                ForEach(VPNConfiguration.Kind.allCases, id: \.self) { kind in
                    Text(kind.title).tag(kind)
                }
            }
            .accessibilityIdentifier("vpn-type")
            FieldRow("Name") {
                TextField("Name", text: $model.name, prompt: Text("Same as Server"))
                    .accessibilityIdentifier("vpn-name")
            }
            FieldRow("Server") {
                TextField("Server", text: $model.configuration.server, prompt: Text("Host name or IP Address"))
                    .textContentType(.URL)
                    .keyboardType(.URL)
                    .plainTyping()
                    .accessibilityIdentifier("vpn-server")
            }
            if model.configuration.kind == .ikev2 {
                FieldRow("Remote ID") {
                    TextField("Remote ID", text: $model.configuration.remoteIdentifier, prompt: Text("Same as Server"))
                        .plainTyping()
                        .accessibilityIdentifier("vpn-remote-id")
                }
                FieldRow("Local ID") {
                    TextField("Local ID", text: $model.configuration.localIdentifier, prompt: Text("Optional"))
                        .plainTyping()
                        .accessibilityIdentifier("vpn-local-id")
                }
            }
        }
    }

    private var signIn: some View {
        Section {
            if model.configuration.kind == .ipsec {
                FieldRow("Group Name") {
                    TextField("Group Name", text: $model.configuration.localIdentifier, prompt: Text("Optional"))
                        .plainTyping()
                        .accessibilityIdentifier("vpn-group")
                }
            }
            FieldRow("Shared Secret") {
                SecureField("Shared Secret", text: $model.sharedSecret, prompt: Text("Required"))
                    .accessibilityIdentifier("vpn-shared-secret")
            }
            if model.configuration.kind == .ipsec {
                FieldRow("User Name") {
                    TextField("User Name", text: $model.configuration.username, prompt: Text("Optional"))
                        .textContentType(.username)
                        .plainTyping()
                        .accessibilityIdentifier("vpn-username")
                }
                FieldRow("Password") {
                    SecureField("Password", text: $model.password, prompt: Text("Optional"))
                        .textContentType(.password)
                        .accessibilityIdentifier("vpn-password")
                }
                .disabled(model.configuration.username.isEmpty)
            }
        } header: {
            Text("Sign In")
        }
    }
}

extension View {
    /// For names and addresses, which are typed as they are.
    fileprivate func plainTyping() -> some View {
        textInputAutocapitalization(.never).autocorrectionDisabled()
    }
}
