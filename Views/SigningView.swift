import SwiftUI
import UniformTypeIdentifiers

struct SigningView: View {
    @EnvironmentObject private var store: StoreModel
    private enum ImportKind { case certificate, profile, ipa }

    @State private var importKind: ImportKind = .certificate
    @State private var showImporter = false
    @State private var certificate: Data?
    @State private var profile: Data?
    @State private var certificateName = ""
    @State private var profileName = ""
    @State private var password = ""
    @State private var savedName: String?
    @State private var errorText: String?
    @State private var isSigning = false
    @State private var isSaving = false
    @State private var signedIPA: URL?
    @State private var method: SigningMethod = .appleID

    var body: some View {
        Form {
            Section {
                Picker("Sign with", selection: $method) {
                    ForEach(SigningMethod.allCases) { method in
                        Text(method.rawValue).tag(method)
                    }
                }
                .disabled(isSigning || isSaving)
            }
            if method == .appleID {
                Section {
                    NavigationLink("Set up Apple ID signing") { AppleSigningView() }
                    Text(store.appleSigningStatus).foregroundStyle(.secondary)
                } footer: {
                    Text("Uses the selected team and registered device to create an app-specific provisioning profile. Your Apple ID password is not stored.")
                }
            } else {
            Section {
                LabeledContent("Saved identity", value: savedName ?? "Not configured")
                Button("Import .p12 certificate") { choose(.certificate) }
                if !certificateName.isEmpty {
                    Text(certificateName).font(.caption).foregroundStyle(.secondary)
                }
                SecureField("Certificate password (may be empty)", text: $password)
                    .textContentType(.password)
                Button("Import .mobileprovision profile") { choose(.profile) }
                if !profileName.isEmpty {
                    Text(profileName).font(.caption).foregroundStyle(.secondary)
                }
                Button(isSaving ? "Validating identity…" : "Save signing identity") { save() }
                    .disabled(certificate == nil || profile == nil)
                if savedName != nil {
                    Button("Remove signing identity", role: .destructive) {
                        SigningCredentialStore.clear()
                        savedName = nil
                    }
                }
            } header: {
                Text("Certificate and profile")
            } footer: {
                Text("Use your own Apple signing certificate, including its private key, and a matching provisioning profile. Both files and the password stay in this device’s Keychain. No signing server is used.")
            }
            .disabled(isSigning || isSaving)
            }

            Section {
                Button {
                    choose(.ipa)
                } label: {
                    Label("Choose IPA to sign", systemImage: "signature")
                }
                .disabled((method == .certificate && savedName == nil) || isSigning || isSaving)
                if isSigning {
                    ProgressView("Signing IPA…")
                }
                if let signedIPA {
                    ShareLink(item: signedIPA) {
                        Label("Export signed IPA", systemImage: "square.and.arrow.up")
                    }
                }
            } header: {
                Text("Sign and export")
            } footer: {
                Text("You can also sign downloads from an app’s detail page. Signing produces an IPA to export; it does not install it. Your profile must support the app’s bundle ID and target device. Apps containing extensions need separate profiles and are not supported by this signer yet.")
            }
        }
        .scrollContentBackground(.hidden)
        .background { GlassBackdrop().ignoresSafeArea() }
        .navigationTitle("Local signing")
        .navigationBarTitleDisplayMode(.inline)
        .onAppear { savedName = SigningCredentialStore.load()?.name }
        .fileImporter(isPresented: $showImporter, allowedContentTypes: [.data, .item]) { result in
            do {
                let url = try result.get()
                switch importKind {
                case .certificate:
                    certificate = try SigningCredentialStore.readFile(url)
                    certificateName = url.lastPathComponent
                case .profile:
                    profile = try SigningCredentialStore.readFile(url)
                    profileName = url.lastPathComponent
                case .ipa:
                    isSigning = true
                    signedIPA = nil
                    Task {
                        defer { isSigning = false }
                        do {
                            let identity: SigningIdentitySource
                            switch method {
                            case .appleID: identity = .appleID(try await store.appleSigningContext())
                            case .certificate:
                                guard let credentials = SigningCredentialStore.load() else {
                                    throw SigningError.message("Save a signing identity first.")
                                }
                                identity = .imported(credentials)
                            }
                            signedIPA = try await IPASigner.shared.sign(localURL: url, identity: identity)
                        } catch { errorText = error.localizedDescription }
                    }
                }
            } catch { errorText = error.localizedDescription }
        }
        .alert("Signing error", isPresented: Binding(
            get: { errorText != nil }, set: { if !$0 { errorText = nil } }
        )) {
            Button("OK", role: .cancel) { errorText = nil }
        } message: { Text(errorText ?? "") }
        .interactiveDismissDisabled(isSigning || isSaving)
    }

    private func choose(_ kind: ImportKind) {
        importKind = kind
        showImporter = true
    }

    private func save() {
        guard let certificate, let profile else { return }
        let credentials = SigningCredentials(certificate: certificate, profile: profile,
                                             password: password, name: certificateName)
        isSaving = true
        Task {
            defer { isSaving = false }
            do {
                try await IPASigner.shared.saveCredentials(credentials)
                savedName = credentials.name
                self.certificate = nil
                self.profile = nil
                certificateName = ""
                profileName = ""
                password = ""
            } catch { errorText = error.localizedDescription }
        }
    }
}
