
import SwiftUI

struct AppleIDView: View {
    @EnvironmentObject private var store: StoreModel

    @State private var email = ""
    @State private var password = ""
    @State private var code = ""
    @State private var isWorking = false
    @State private var errorText: String?

    var body: some View {
        Form {
            Section {
                Image("Logo").resizable().scaledToFit().frame(height: 120).frame(maxWidth: .infinity)
                Text("First turn on LocalDevVPN, then sign in.").font(.footnote)
            }
            Section {
                VStack(spacing: 10) {
                    Image("GlassStoreLogo")
                        .resizable()
                        .scaledToFit()
                        .frame(maxWidth: 220, maxHeight: 180)
                        .accessibilityLabel("GlassStore logo")

                    Text("GlassStore")
                        .font(.title2.bold())

                    Text("Sign in with your Apple ID")
                        .font(.subheadline)
                        .foregroundStyle(.secondary)
                }
                .frame(maxWidth: .infinity)
                .padding(.vertical, 12)
                .listRowBackground(Color.clear)
            }

            switch store.authState {
            case .signedIn(let account, let team):
                Section {
                    LabeledContent("Account", value: account)

                    if let team {
                        LabeledContent("Team", value: team)
                    }
                } footer: {
                    Text("Session is in the Keychain. It is used to request a development certificate and to register this device.")
                }

                Section {
                    NavigationLink("Apple ID signing") {
                        AppleSigningView()
                    }

                    Button("Sign out", role: .destructive) {
                        store.signOut()
                    }
                }

            case .awaitingCode(let pendingEmail, let hint):
                Section {
                    Text("Apple sent a verification code for \(pendingEmail).")

                    if let hint {
                        Text(hint)
                            .font(.caption)
                            .foregroundStyle(.secondary)
                    }
                }

                Section {
                    TextField("6-digit code", text: $code)
                        .keyboardType(.numberPad)
                        .textContentType(.oneTimeCode)

                    Button(isWorking ? "Verifying…" : "Verify") {
                        Task {
                            await submitCode()
                        }
                    }
                    .disabled(isWorking || code.count < 4)
                }

                Section {
                    Button("Start over") {
                        code = ""
                        store.cancelPendingSignIn()
                    }
                }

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
                        Task {
                            await signIn()
                        }
                    }
                    .disabled(
                        isWorking ||
                        email.isEmpty ||
                        password.isEmpty
                    )
                } header: {
                    Text("Apple ID")
                } footer: {
                    Text("Sign-in talks directly to Apple's Grand Slam service (gsa.apple.com) with anisette headers. Your password is only kept in memory while signing in. Use an Apple ID you can afford to lose - sideloading can get accounts flagged.")
                }
            }
        }
        .scrollContentBackground(.hidden)
        .background {
            GlassBackdrop().ignoresSafeArea()
        }
        .navigationTitle("Apple ID")
        .navigationBarTitleDisplayMode(.inline)
        .alert(
            "Sign-in failed",
            isPresented: Binding(
                get: { errorText != nil },
                set: {
                    if !$0 {
                        errorText = nil
                    }
                }
            ),
            actions: {
                Button("OK", role: .cancel) {
                    errorText = nil
                }
            },
            message: {
                Text(errorText ?? "")
            }
        )
    }

    private func signIn() async {
        isWorking = true
        defer { isWorking = false }

        do {
            try await store.signIn(
                email: email,
                password: password
            )
            password = ""
        } catch {
            errorText = error.localizedDescription
        }
    }

    private func submitCode() async {
        isWorking = true
        defer { isWorking = false }

        do {
            try await store.submitCode(code)
            code = ""
        } catch {
            errorText = error.localizedDescription
        }
    }
}
