import SwiftUI

struct AppleSigningView: View {
    @EnvironmentObject private var store: StoreModel
    @State private var email = ""
    @State private var password = ""
    @State private var code = ""
    @State private var teamID = ""
    @State private var udid = ""
    @State private var isWorking = false
    @State private var errorText: String?

    var body: some View {
        Form {
            switch store.authState {
            case .signedOut:
                Section {
                    TextField("Apple ID email", text: $email)
                        .textContentType(.username)
                        .keyboardType(.emailAddress)
                        .textInputAutocapitalization(.never)
                        .autocorrectionDisabled()
                    SecureField("Password", text: $password)
                        .textContentType(.password)
                    Button(isWorking ? "Signing in…" : "Sign in") {
                        Task { await signIn() }
                    }
                    .disabled(isWorking || email.isEmpty || password.isEmpty)
                } header: {
                    Text("1 · Sign in with Apple ID")
                } footer: {
                    Text("Your password is only kept in memory while signing in. Use an Apple ID you can afford to lose.")
                }

            case .awaitingCode(let pendingEmail, let hint):
                Section {
                    Text("Apple sent a verification code for \(pendingEmail).")
                    if let hint {
                        Text(hint).font(.caption).foregroundStyle(.secondary)
                    }
                    TextField("6-digit code", text: $code)
                        .keyboardType(.numberPad)
                        .textContentType(.oneTimeCode)
                    Button(isWorking ? "Verifying…" : "Verify") {
                        Task { await submitCode() }
                    }
                    .disabled(isWorking || code.count < 4)
                    Button("Start over", role: .destructive) {
                        code = ""
                        store.cancelPendingSignIn()
                    }
                } header: {
                    Text("1 · Verification code")
                }

            case .signedIn(let account, _):
                Section {
                    LabeledContent("Account", value: account)
                    Button("Reload teams") { Task { await loadTeams() } }
                    Button("Sign out", role: .destructive) { store.signOut() }
                } header: {
                    Text("1 · Apple ID")
                } footer: {
                    Text("If Apple says the session expired, tap Reload teams first. Sign out only if it keeps failing.")
                }

                Section {
                    Picker("Developer team", selection: $teamID) {
                        Text("Choose a team").tag("")
                        ForEach(store.developerTeams) { team in
                            Text("\(team.name) · \(team.type)").tag(team.teamID)
                        }
                    }
                } header: {
                    Text("2 · Developer team")
                }

                Section {
                    TextField("Device UDID", text: $udid)
                        .textInputAutocapitalization(.never)
                        .autocorrectionDisabled()
                        .font(.caption.monospaced())
                } header: {
                    Text("3 · This iPhone")
                }

                Section {
                    LabeledContent("Status", value: store.appleSigningStatus)
                    Button(isWorking ? "Working…" : "Finish setup") {
                        Task { await finishSetup() }
                    }
                    .disabled(isWorking || teamID.isEmpty || !AppleSigningService.validUDID(udid.trimmingCharacters(in: .whitespacesAndNewlines)))
                } header: {
                    Text("4 · Finish")
                } footer: {
                    Text("Creates a development certificate and registers this iPhone with Apple.")
                }
            }
        }
        .disabled(isWorking)
        .scrollContentBackground(.hidden)
        .background { GlassBackdrop().ignoresSafeArea() }
        .navigationTitle("Apple ID & team")
        .navigationBarTitleDisplayMode(.inline)
        .task {
            udid = store.registrationUDID
            if case .signedIn = store.authState { await loadTeams() }
        }
        .alert("Setup", isPresented: Binding(
            get: { errorText != nil }, set: { if !$0 { errorText = nil } }
        )) {
            Button("OK", role: .cancel) { errorText = nil }
        } message: { Text(errorText ?? "") }
    }

    private func signIn() async {
        isWorking = true
        defer { isWorking = false }
        do {
            try await store.signIn(email: email, password: password)
            password = ""
            await loadTeams()
        } catch { errorText = error.localizedDescription }
    }

    private func submitCode() async {
        isWorking = true
        defer { isWorking = false }
        do {
            try await store.submitCode(code)
            code = ""
            await loadTeams()
        } catch { errorText = error.localizedDescription }
    }

    private func loadTeams() async {
        isWorking = true
        defer { isWorking = false }
        do {
            try await store.loadSigningTeams()
            teamID = store.signingTeamID
        } catch { errorText = error.localizedDescription }
    }

    private func finishSetup() async {
        isWorking = true
        defer { isWorking = false }
        do {
            try store.configureAppleSigning(teamID: teamID, udid: udid.trimmingCharacters(in: .whitespacesAndNewlines))
            try await store.prepareAppleSigning()
        } catch { errorText = error.localizedDescription }
    }
}
