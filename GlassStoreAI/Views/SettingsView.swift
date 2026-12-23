import SwiftUI

struct SettingsView: View {
    @EnvironmentObject private var store: StoreModel

    var body: some View {
        NavigationStack {
            Form {
                Section {
                    NavigationLink { AppleIDView() } label: {
                        HStack(spacing: 12) {
                            Image("Logo").resizable().frame(width: 58, height: 58).clipShape(Circle())
                            VStack(alignment: .leading) {
                                Text("Apple ID").font(.title3)
                                Text(appleIDValue).font(.caption).foregroundStyle(.secondary)
                            }
                        }
                    }
                }
                Section("Signing") {
                    row("Set up installation", "lock.shield.fill", .blue) { OnDeviceSetupView() }
                    row("Apple ID signing", "person.badge.key.fill", .gray) { AppleSigningView() }
                    row("Pairing record", "link", .green) { PairingView() }
                    row("Local IPA signing", "signature", .orange) { SigningView() }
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
                    Text("Other installers")
                } footer: {
                    Text("These external installers remain available as alternatives to GlassStore’s built-in installation flow.")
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
        }
    }

    private func row<V: View>(_ title: String, _ icon: String, _ color: Color, @ViewBuilder to: () -> V) -> some View {
        NavigationLink(destination: to) {
            Label { Text(title) } icon: {
                Image(systemName: icon).font(.footnote).foregroundColor(.white)
                    .frame(width: 29, height: 29).background(color, in: RoundedRectangle(cornerRadius: 7))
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
