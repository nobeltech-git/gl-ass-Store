import SwiftUI

struct SettingsView: View {
    @EnvironmentObject private var store: StoreModel
    @EnvironmentObject private var flow: InstallFlow

    var body: some View {
        NavigationStack {
            Form {
                Section {
                    NavigationLink { AppleSigningView() } label: {
                        HStack(spacing: 12) {
                            Image("Logo").resizable().frame(width: 58, height: 58).clipShape(Circle())
                            VStack(alignment: .leading) {
                                Text("Apple ID").font(.title3)
                                Text(appleIDValue).font(.caption).foregroundStyle(.secondary)
                            }
                        }
                    }
                }
                Section("Look") {
                    row("Customization", "paintpalette.fill", .pink) { CustomizeView() }
                }
                Section("Installing") {
                    Button { flow.showSetup = true } label: { label("Setup guide", "sparkles", .blue) }.foregroundStyle(.primary)
                    row("Pairing", "link", .green) { PairingView() }
                    row("VPN", "network", .indigo) { VPNView() }
                    row("Local IPA signing", "signature", .orange) { SigningView() }
                    ReminderToggle()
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
                    Text("Apple binds sign-in to a machine identity produced by an anisette server. The other public servers stand in when the default does not answer. A server you host yourself must support anisette v3, and is used alone.")
                }

                Section("About") {
                    NavigationLink("Credits") { CreditsView() }
                    LabeledContent("Version", value: Bundle.main.shortVersion)
                    BetaNote().font(.caption).foregroundStyle(.secondary)
                }
            }
            .glassStoreBackground()
            .navigationTitle("Settings")
        }
    }

    private func row<V: View>(_ title: String, _ icon: String, _ color: Color, @ViewBuilder to: () -> V) -> some View {
        NavigationLink(destination: to) { label(title, icon, color) }
    }

    private func label(_ title: String, _ icon: String, _ color: Color) -> some View {
        Label { Text(title) } icon: {
            Image(systemName: icon).font(.footnote).foregroundColor(.white)
                .frame(width: 29, height: 29).background(color, in: RoundedRectangle(cornerRadius: 7))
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
}

extension Bundle {
    var shortVersion: String {
        let version = infoDictionary?["CFBundleShortVersionString"] as? String ?? "?"
        let build = infoDictionary?["CFBundleVersion"] as? String ?? "?"
        return "\(version) (\(build))"
    }
}
