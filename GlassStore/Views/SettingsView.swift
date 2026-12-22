import SwiftUI

struct SettingsView: View {
    @Environment(StoreModel.self) private var store
    @State private var tunnel = TunnelManager()

    var body: some View {
        @Bindable var store = store

        NavigationStack {
            Form {
                Section {
                    NavigationLink {
                        AppleSigningView()
                    } label: {
                        Label("Apple ID signing", systemImage: "person.badge.key.fill")
                    }
                    NavigationLink {
                        SigningView()
                    } label: {
                        Label("Local IPA signing", systemImage: "signature")
                    }

                    NavigationLink {
                        AppleIDView()
                    } label: {
                        LabeledContent("Apple ID") {
                            Text(appleIDValue)
                                .foregroundStyle(.secondary)
                        }
                    }

                    NavigationLink {
                        PairingView()
                    } label: {
                        LabeledContent("Pairing record") {
                            Text(store.pairingSummary ?? "Not imported")
                                .foregroundStyle(.secondary)
                        }
                    }

                    LabeledContent("Device UDID") {
                        Text(udidValue)
                            .font(.caption2.monospaced())
                            .foregroundStyle(.secondary)
                    }
                } header: {
                    Text("Signing")
                } footer: {
                    Text("Sign with your Apple ID or an imported certificate. Signing keys, sessions and pairing records stay in the Keychain. Apple ID signing requests certificates and profiles directly from Apple.")
                }

                Section {
                    LabeledContent("Status") {
                        Text(tunnel.state.label)
                            .foregroundStyle(tunnel.state.isConnected ? .green : .secondary)
                    }

                    HStack {
                        Button("Start") {
                            Task { await tunnel.start() }
                        }
                        .disabled(tunnel.state.isConnected)

                        Button("Stop") {
                            tunnel.stop()
                        }
                        .disabled(!tunnel.state.isConnected && tunnel.state != .connecting)

                        Spacer()

                        Button("Refresh") {
                            Task { await tunnel.refresh() }
                        }
                    }
                } header: {
                    Text("Local dev tunnel")
                } footer: {
                    Text("The tunnel is a Network Extension (127.0.0.1) used to reach installd. It needs the packet-tunnel-provider entitlement, which a free Apple ID cannot sign — SideStore ships its app with it.")
                }

                Section {
                    TextField("Anisette server", text: $store.anisetteServer)
                        .textInputAutocapitalization(.never)
                        .autocorrectionDisabled()
                        .keyboardType(.URL)

                    Button("Check server") {
                        Task { await store.checkAnisette() }
                    }

                    LabeledContent("Result") {
                        Text(store.anisetteStatus)
                            .font(.caption)
                            .foregroundStyle(.secondary)
                    }
                } header: {
                    Text("Anisette")
                } footer: {
                    Text("Apple binds sign-in to a machine identity produced by an anisette server. Default is the public SideStore instance; you can self-host one.")
                }

                Section {
                    integrationRow("LiveContainer", detail: "Installs unsigned apps", on: store.integrations.liveContainer)
                    integrationRow("SideStore", detail: "Signs with Apple ID", on: store.integrations.sideStore)
                    integrationRow("AltStore", detail: "Signs with Apple ID", on: store.integrations.altStore)

                    Button("Rescan") {
                        store.checkIntegrations()
                    }
                } header: {
                    Text("Install targets")
                } footer: {
                    Text("Install hands the .ipa to one of these via its URL scheme. LiveContainer is the only one that needs no certificate.")
                }

                Section("Store") {
                    NavigationLink {
                        SourcesView()
                    } label: {
                        LabeledContent("Sources", value: "\(store.sources.count)")
                    }

                    LabeledContent("Apps", value: "\(store.allApps.count)")
                    LabeledContent("Updates", value: "\(store.updatesCount)")

                    Button {
                        Task { await store.refreshAll() }
                    } label: {
                        Label("Refresh all sources", systemImage: "arrow.clockwise")
                    }
                }

                Section("About") {
                    NavigationLink("Credits") { CreditsView() }
                    LabeledContent("Version", value: Bundle.main.shortVersion)
                    Text("GlassStore can never ship on the App Store: it reads installed apps through LSApplicationWorkspace.")
                        .font(.caption)
                        .foregroundStyle(.secondary)
                }
            }
            .scrollContentBackground(.hidden)
            .background { GlassBackdrop().ignoresSafeArea() }
            .navigationTitle("Settings")
            .task {
                await tunnel.refresh()
            }
        }
    }

    private var appleIDValue: String {
        switch store.authState {
        case .signedOut:
            "Not signed in"
        case .awaitingCode(let email, _):
            "Waiting for code · \(email)"
        case .signedIn(let account, let team):
            team.map { "\(account) · \($0)" } ?? account
        }
    }

    private var udidValue: String {
        guard let udid = store.deviceUDID else { return "unavailable" }
        return String(udid.prefix(8)) + "…" + String(udid.suffix(4))
    }

    private func integrationRow(_ title: String, detail: String, on: Bool) -> some View {
        HStack {
            VStack(alignment: .leading, spacing: 1) {
                Text(title)
                Text(detail)
                    .font(.caption2)
                    .foregroundStyle(.secondary)
            }
            Spacer()
            Image(systemName: on ? "checkmark.circle.fill" : "circle.dashed")
                .foregroundStyle(on ? .green : .secondary)
        }
    }
}

extension Bundle {
    var shortVersion: String {
        let version = infoDictionary?["CFBundleShortVersionString"] as? String ?? "?"
        let build = infoDictionary?["CFBundleVersion"] as? String ?? "?"
        return "\(version) (\(build))"
    }
}
