// Copyright © 2026 Turing Software, LLC
// SPDX-License-Identifier: GPL-3.0-or-later

import SwiftUI
import UIKit
import iRemoteKit

/// App-wide settings: the connection at launch, input, the clipboard, looking for computers nearby,
/// the VPNs, and the licences of what it is built from.
struct SettingsView: View {
    let environment: AppEnvironment
    @Environment(\.dismiss) private var dismiss

    @State private var preferences = SessionPreferences()
    @State private var vpnForm: VPNFormModel?

    private var version: String {
        let info = Bundle.main.infoDictionary
        let short = info?["CFBundleShortVersionString"] as? String ?? "–"
        let build = info?["CFBundleVersion"] as? String ?? "–"
        return "\(short) (\(build))"
    }

    var body: some View {
        NavigationStack {
            List {
                Section {
                    Picker("Connect at Launch", selection: Binding(
                        get: { environment.library.launchComputer?.id },
                        set: { environment.library.setLaunchComputer($0) }
                    )) {
                        Text("None").tag(UUID?.none)
                        ForEach(environment.library.records) { record in
                            Text(record.configuration.displayName).tag(Optional(record.id))
                        }
                    }
                    .disabled(environment.library.isEmpty)
                    .accessibilityIdentifier("launch-computer")
                }
                Section {
                    Picker("Default Input", selection: $preferences.defaultInputPanel) {
                        ForEach(InputPanel.shown, id: \.self) { panel in
                            Text(panel.title).tag(panel)
                        }
                    }
                    .accessibilityIdentifier("default-input-panel")
                    Toggle("Natural Scrolling", isOn: $preferences.naturalScrolling)
                        .accessibilityIdentifier("natural-scrolling")
                    VStack(alignment: .leading) {
                        // The slider says its own name; this one is for the eye.
                        Text("Trackpad Speed").accessibilityHidden(true)
                        Slider(value: $preferences.pointerSpeed, in: SessionPreferences.pointerSpeedRange, step: 0.25) {
                            Text("Trackpad Speed")
                        } minimumValueLabel: {
                            Image(systemName: "tortoise").accessibilityLabel("Slow")
                        } maximumValueLabel: {
                            Image(systemName: "hare").accessibilityLabel("Fast")
                        }
                        .accessibilityValue(preferences.pointerSpeed.formatted(.percent))
                    }
                    Picker("Secondary Display Position", selection: $preferences.secondaryDisplayEdge) {
                        ForEach(DisplayEdge.allCases, id: \.self) { edge in
                            Text(edge.title).tag(edge)
                        }
                    }
                    .accessibilityIdentifier("secondary-display-edge")
                } header: {
                    Text("Input")
                }
                Section {
                    Picker("Clipboard Sharing", selection: $preferences.clipboardMode) {
                        ForEach(ClipboardMode.allCases, id: \.self) { mode in
                            Text(mode.title).tag(mode)
                        }
                    }
                    .pickerStyle(.inline)
                    .labelsHidden()
                    .accessibilityIdentifier("clipboard-mode")
                } header: {
                    Text("Clipboard Sharing")
                }
                Section {
                    Toggle("Computers on This Network", isOn: Binding(
                        get: { environment.library.isDiscoveryEnabled },
                        set: { environment.library.setDiscoveryEnabled($0) }
                    ))
                    .accessibilityIdentifier("computers-on-this-network")
                }
                vpn
                Section("About") {
                    LabeledContent("Version", value: version)
                    NavigationLink {
                        LicencesView()
                    } label: {
                        Label("Licences", systemImage: "doc.text")
                    }
                }
            }
            .navigationTitle("Settings")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .confirmationAction) {
                    Button("Done") { dismiss() }
                }
            }
            .sheet(item: $vpnForm) { VPNFormView(model: $0) }
            .onAppear { preferences = SessionPreferences(defaults: environment.defaults) }
            .onChange(of: preferences) { _, new in
                // Only the input settings are this screen's; the rest is written by sessions.
                var stored = SessionPreferences(defaults: environment.defaults)
                stored.defaultInputPanel = new.defaultInputPanel
                stored.naturalScrolling = new.naturalScrolling
                stored.pointerSpeed = new.pointerSpeed
                stored.secondaryDisplayEdge = new.secondaryDisplayEdge
                stored.clipboardMode = new.clipboardMode
                stored.save(to: environment.defaults)
            }
        }
    }

    private var vpn: some View {
        @Bindable var vpn = environment.vpn
        return Section {
            ForEach(vpn.vpns) { item in
                Button { vpnForm = VPNFormModel(controller: vpn, vpn: item) } label: {
                    LabeledContent(item.displayName, value: item.configuration.kind.title)
                }
                .tint(.primary)
                .accessibilityIdentifier("vpn-\(item.displayName)")
            }
            Button("Add VPN", systemImage: "plus") { vpnForm = VPNFormModel(controller: vpn) }
                .accessibilityIdentifier("add-vpn")
            Toggle("Stay Connected in Background", isOn: $vpn.staysConnectedInBackground)
                .disabled(vpn.vpns.isEmpty)
                .accessibilityIdentifier("vpn-in-background")
        } header: {
            Text("VPN")
        } footer: {
            Text("If iOS quits iRemote in the background, the VPN stays on.")
        }
    }
}

/// The notices of the third-party work iRemote includes, as shipped in the app bundle.
struct LicencesView: View {
    private var notice: String {
        guard let url = Bundle.main.url(forResource: "NOTICE", withExtension: nil), let text = try? String(contentsOf: url, encoding: .utf8) else {
            return ""
        }
        return text
    }

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 12) {
                Text("iRemote is free software under the GNU General Public License, version 3 or later. It comes with no warranty.")
                Text(notice)
                    .font(.footnote.monospaced())
                    .textSelection(.enabled)
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            .padding()
        }
        .navigationTitle("Licences")
        .navigationBarTitleDisplayMode(.inline)
    }
}
