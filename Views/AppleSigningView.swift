import SwiftUI

struct AppleSigningView: View {
    @EnvironmentObject private var store: StoreModel
    @State private var teamID = ""
    @State private var udid = ""
    @State private var isWorking = false
    @State private var errorText: String?

    var body: some View {
        Form {
            Section {
                NavigationLink("Apple ID account") { AppleIDView() }
                Picker("Developer team", selection: $teamID) {
                    Text("Choose a team").tag("")
                    ForEach(store.developerTeams) { team in
                        Text("\(team.name) · \(team.type)").tag(team.teamID)
                    }
                }
                Button("Reload teams") { Task { await loadTeams() } }
            }
            Section {
                TextField("Device UDID", text: $udid)
                    .textInputAutocapitalization(.never)
                    .autocorrectionDisabled()
                    .font(.caption.monospaced())
            } header: {
                Text("Device registration")
            } footer: {
                Text("If device detection is unavailable, copy the hardware UDID from Finder or your device-management tool. The identifier is sent to Apple to register this device.")
            }
            Section {
                LabeledContent("Status", value: store.appleSigningStatus)
                Button(isWorking ? "Working…" : "Set up Apple ID signing") {
                    Task {
                        isWorking = true
                        defer { isWorking = false }
                        do {
                            try store.configureAppleSigning(teamID: teamID, udid: udid)
                            try await store.prepareAppleSigning()
                        } catch { errorText = error.localizedDescription }
                    }
                }
                .disabled(teamID.isEmpty || !AppleSigningService.validUDID(udid.trimmingCharacters(in: .whitespacesAndNewlines)))
            } footer: {
                Text("Setup creates a development certificate and registers your device with Apple. The private key stays in this device’s Keychain. Free-account certificate, app-ID and expiration limits apply. Existing certificates remain active; manage any quota errors in your developer account.")
            }
            Section {
                Text("Choose Apple ID when signing an app or a local IPA. GlassStore registers a team-specific bundle ID and downloads a matching profile. Apps with extensions or special capabilities may need additional provisioning support. Signing exports an IPA; installation uses a compatible installer.")
                    .font(.caption)
                    .foregroundStyle(.secondary)
            }
        }
        .disabled(isWorking)
        .scrollContentBackground(.hidden)
        .background { GlassBackdrop().ignoresSafeArea() }
        .navigationTitle("Apple ID signing")
        .navigationBarTitleDisplayMode(.inline)
        .task {
            udid = store.registrationUDID
            if case .signedIn = store.authState { await loadTeams() }
        }
        .alert("Apple ID signing", isPresented: Binding(
            get: { errorText != nil }, set: { if !$0 { errorText = nil } }
        )) {
            Button("OK", role: .cancel) { errorText = nil }
        } message: { Text(errorText ?? "") }
    }

    private func loadTeams() async {
        isWorking = true
        defer { isWorking = false }
        do {
            try await store.loadSigningTeams()
            teamID = store.signingTeamID
        } catch { errorText = error.localizedDescription }
    }
}
