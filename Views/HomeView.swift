import SwiftUI
import UniformTypeIdentifiers

struct HomeView: View {
    @EnvironmentObject private var store: StoreModel
    @State private var importIPA = false
    @State private var showSetup = false
    @State private var errorText: String?

    var body: some View {
        NavigationStack {
            List {
                Section {
                    Button { add() } label: { Label("Install IPA", systemImage: "plus.circle.fill") }
                    Button { Task { await store.refreshManagedApps() } } label: {
                        Label("Refresh all apps", systemImage: "arrow.clockwise")
                    }
                    .disabled(store.managedApps.isEmpty)
                    Button { run { try await store.refreshGlassStore() } } label: {
                        Label("Refresh GlassStore AI", systemImage: "arrow.triangle.2.circlepath")
                    }
                    if store.installInProgress {
                        ProgressView(store.installationMessage, value: store.installationProgress)
                    }
                }
                .disabled(store.installInProgress)
                Section("My apps") {
                    if store.managedApps.isEmpty { Text("Tap + to install an IPA.").foregroundStyle(.secondary) }
                    ForEach(store.managedApps) { app in
                        HStack {
                            VStack(alignment: .leading) {
                                Text(app.name).font(.headline)
                                Text("\(app.version) · expires \(app.expiresAt.formatted(date: .abbreviated, time: .shortened))")
                                    .font(.caption).foregroundStyle(.secondary)
                            }
                            Spacer()
                            Button("Refresh") { run { try await store.refreshManagedApp(app) } }
                                .buttonStyle(.bordered).disabled(store.installInProgress)
                        }
                    }
                }
            }
            .scrollContentBackground(.hidden)
            .background { GlassBackdrop() }
            .navigationTitle("GlassStore AI")
            .toolbar {
                Button { add() } label: { Image(systemName: "plus") }.disabled(store.installInProgress)
            }
            .sheet(isPresented: $showSetup) {
                NavigationStack { OnDeviceSetupView(onReady: { importIPA = true }) }
            }
            .fileImporter(isPresented: $importIPA, allowedContentTypes: [UTType(filenameExtension: "ipa") ?? .data]) { result in
                run { try await store.installLocalIPA(result.get()) }
            }
            .alert("Install", isPresented: Binding(
                get: { errorText != nil }, set: { if !$0 { errorText = nil } }
            )) { Button("OK", role: .cancel) {} } message: { Text(errorText ?? "") }
        }
    }

    private func add() {
        if store.onDeviceSetupComplete { importIPA = true } else { showSetup = true }
    }

    private func run(_ work: @escaping () async throws -> Void) {
        Task {
            do { try await work() } catch { errorText = error.localizedDescription }
        }
    }
}
