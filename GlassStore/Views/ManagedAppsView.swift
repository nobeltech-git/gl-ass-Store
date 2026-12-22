import SwiftUI
import UniformTypeIdentifiers

struct ManagedAppsView: View {
    @Environment(StoreModel.self) private var store
    @State private var importIPA = false
    @State private var showSetup = false
    @State private var errorText: String?

    var body: some View {
        List {
            Section {
                NavigationLink("On-device installation setup") { OnDeviceSetupView() }
                if let expiry = CurrentAppProfile.expiration {
                    LabeledContent("GlassStore expires", value: expiry.formatted(date: .abbreviated, time: .shortened))
                }
                Button("Refresh GlassStore") {
                    Task {
                        do { try await store.refreshGlassStore() }
                        catch { errorText = error.localizedDescription }
                    }
                }
                .disabled(store.installInProgress)
                if store.installInProgress {
                    ProgressView(store.installationMessage, value: store.installationProgress)
                }
                Button("Refresh all apps") { Task { await store.refreshManagedApps() } }
                    .disabled(store.managedApps.isEmpty || store.installInProgress)
            }
            Section {
                if store.managedApps.isEmpty {
                    ContentUnavailableView("No managed apps", systemImage: "app.badge.checkmark",
                        description: Text("Install an app with GlassStore or import an IPA to track its signing expiration here."))
                }
                ForEach(store.managedApps) { app in
                    VStack(alignment: .leading, spacing: 6) {
                        HStack {
                            VStack(alignment: .leading, spacing: 3) {
                                Text(app.name).font(.headline)
                                Text("Version \(app.version)").font(.caption).foregroundStyle(.secondary)
                            }
                            Spacer()
                            Button("Refresh") {
                                Task {
                                    do { try await store.refreshManagedApp(app) }
                                    catch { errorText = error.localizedDescription }
                                }
                            }
                            .buttonStyle(.bordered)
                            .disabled(store.installInProgress)
                        }
                        Text(app.expiresAt > Date() ? "Expires \(app.expiresAt.formatted(date: .abbreviated, time: .shortened))" : "Expired — refresh to renew")
                            .font(.caption)
                            .foregroundStyle(app.expiresAt > Date().addingTimeInterval(24 * 60 * 60) ? Color.secondary : Color.orange)
                    }
                    .padding(.vertical, 4)
                }
            } header: {
                Text("Installed with GlassStore")
            } footer: {
                Text("Refresh re-signs and reinstalls the saved app version. Refresh GlassStore with the same Apple ID used to install it; it may close during the update. Keep the local VPN enabled. iOS schedules background refresh opportunistically, so open GlassStore before expiration if needed.")
            }
        }
        .scrollContentBackground(.hidden)
        .background { GlassBackdrop() }
        .navigationTitle("My apps")
        .toolbar {
            ToolbarItem(placement: .topBarTrailing) {
                Button {
                    if store.onDeviceSetupComplete { importIPA = true } else { showSetup = true }
                } label: { Label("Install IPA", systemImage: "plus") }
                .disabled(store.installInProgress)
            }
        }
        .sheet(isPresented: $showSetup) {
            NavigationStack { OnDeviceSetupView { importIPA = true } }
        }
        .fileImporter(isPresented: $importIPA, allowedContentTypes: [.data, .item]) { result in
            do {
                let url = try result.get()
                Task {
                    do { try await store.installLocalIPA(url) }
                    catch { errorText = error.localizedDescription }
                }
            } catch { errorText = error.localizedDescription }
        }
        .alert("Installation failed", isPresented: Binding(
            get: { errorText != nil }, set: { if !$0 { errorText = nil } }
        )) { Button("OK", role: .cancel) { errorText = nil } } message: { Text(errorText ?? "") }
    }
}
