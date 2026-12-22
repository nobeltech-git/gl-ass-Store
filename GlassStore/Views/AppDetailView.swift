import SwiftUI

struct AppDetailView: View {
    let app: StoreApp

    @EnvironmentObject private var store: StoreModel
    @State private var target: InstallTarget = .browser
    @State private var isInstalling = false
    @State private var errorText: String?
    @State private var isSigning = false
    @State private var signedIPA: URL?
    @State private var signingMethod: SigningMethod = .appleID
    @State private var showDeviceSetup = false

    var body: some View {
        List {
            Section {
                VStack(spacing: 10) {
                    AppIconView(app: app, size: 96)
                    Text(app.name)
                        .font(.title3.bold())
                    Text(app.developer)
                        .font(.subheadline)
                        .foregroundStyle(.secondary)
                    Text(statusText)
                        .font(.caption.weight(.medium))
                        .foregroundStyle(.secondary)
                }
                .frame(maxWidth: .infinity)
                .padding(.vertical, 8)
                .listRowBackground(Color.clear)
            }

            if !app.summary.isEmpty {
                Section("About") {
                    Text(app.summary)
                        .font(.callout)
                }
            }

            Section("Install") {
                Picker("Open with", selection: $target) {
                    ForEach(store.availableTargets) { option in
                        Label(option.title, systemImage: option.symbol).tag(option)
                    }
                }

                Text(target.detail)
                    .font(.caption)
                    .foregroundStyle(.secondary)

                Button {
                    Task { await install() }
                } label: {
                    Label(
                        isInstalling ? (target == .glassStore ? store.installationMessage : "Opening…") : "Install \(app.latest.map { "v\($0.version)" } ?? "")",
                        systemImage: "arrow.down.app.fill"
                    )
                    .frame(maxWidth: .infinity)
                }
                .prominentActionButton()
                .disabled(isInstalling || store.installInProgress || app.latest == nil)
                if target == .glassStore, isInstalling {
                    ProgressView(value: store.installationProgress)
                }
            }

            Section {
                Picker("Sign with", selection: $signingMethod) {
                    ForEach(SigningMethod.allCases) { method in
                        Text(method.rawValue).tag(method)
                    }
                }
                .disabled(isSigning)
                Button {
                    Task { await sign() }
                } label: {
                    if isSigning {
                        ProgressView("Downloading and signing…")
                    } else {
                        Label("Sign with \(signingMethod.rawValue)", systemImage: "signature")
                    }
                }
                .disabled(isSigning || app.latest?.downloadURL == nil)

                if let signedIPA {
                    ShareLink(item: signedIPA) {
                        Label("Export signed IPA", systemImage: "square.and.arrow.up")
                    }
                }
                NavigationLink("Signing setup") { SigningView() }
            } header: {
                Text("Local signing")
            } footer: {
                Text("Apple ID signing provisions this app for your selected team and device. An imported certificate uses its saved profile. Export the signed IPA to install with a compatible tool.")
            }

            Section {
                Button {
                    Task { await store.refresh(app: app) }
                } label: {
                    Label("Refresh this app", systemImage: "arrow.clockwise")
                }
                .disabled(store.refreshingApps.contains(app.id))
            } footer: {
                Text("For apps installed with GlassStore, refresh renews signing and reinstalls the saved version. Otherwise it reloads the source listing.")
            }

            Section("Versions") {
                ForEach(app.versions) { version in
                    HStack(spacing: 10) {
                        Text(version.version)
                            .font(.callout.monospacedDigit())
                        Spacer()
                        if let date = version.date {
                            Text(date, format: .dateTime.year().month().day())
                                .font(.caption)
                                .foregroundStyle(.secondary)
                        }
                        if let size = version.sizeDescription {
                            Text(size)
                                .font(.caption2.monospacedDigit())
                                .foregroundStyle(.tertiary)
                        }
                    }
                }
            }

            Section {
                Text(app.bundleIdentifier)
                    .font(.caption2.monospaced())
                    .textSelection(.enabled)
            } footer: {
                Text("Source: \(app.sourceURL.host() ?? app.sourceURL.absoluteString)")
            }
        }
        .scrollContentBackground(.hidden)
        .background { GlassBackdrop().ignoresSafeArea() }
        .navigationTitle(app.name)
        .navigationBarTitleDisplayMode(.inline)
        .onAppear { target = store.availableTargets.first ?? .browser }
        .sheet(isPresented: $showDeviceSetup) {
            NavigationStack { OnDeviceSetupView { Task { await install() } } }
        }
        .alert(
            "App action failed",
            isPresented: Binding(
                get: { errorText != nil },
                set: { if !$0 { errorText = nil } }
            ),
            actions: {
                Button("OK", role: .cancel) { errorText = nil }
            },
            message: {
                Text(errorText ?? "")
            }
        )
    }

    private var statusText: String {
        switch store.status(for: app) {
        case .installed:
            "Installed"
        case .updateAvailable(let installed, let latest):
            "Installed \(installed) · \(latest) available"
        case .available:
            app.latest.map { "Version \($0.version)" } ?? "Not installed"
        }
    }

    private func install() async {
        guard let version = app.latest else { return }
        if target == .glassStore, !store.onDeviceSetupComplete {
            showDeviceSetup = true
            return
        }
        isInstalling = true
        defer { isInstalling = false }

        do {
            try await store.install(app, version: version, using: target)
        } catch {
            errorText = error.localizedDescription
        }
    }

    private func sign() async {
        guard let download = app.latest?.downloadURL else { return }
        isSigning = true
        signedIPA = nil
        defer { isSigning = false }
        do {
            let identity: SigningIdentitySource
            switch signingMethod {
            case .appleID: identity = .appleID(try await store.appleSigningContext())
            case .certificate:
                guard let credentials = SigningCredentialStore.load() else {
                    throw SigningError.message("Open Signing setup and import your certificate and provisioning profile first.")
                }
                identity = .imported(credentials)
            }
            signedIPA = try await IPASigner.shared.sign(downloadURL: download, identity: identity)
        } catch { errorText = error.localizedDescription }
    }
}
