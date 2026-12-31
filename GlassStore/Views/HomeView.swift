import SwiftUI
import UIKit
import UniformTypeIdentifiers

struct HomeView: View {
    @EnvironmentObject private var store: StoreModel
    @State private var importIPA = false
    @State private var showSetup = false
    @State private var reading = false
    @State private var checking = false
    @State private var pending: PendingInstall?
    /// Set when the user goes on, so that closing the sheet does not discard the copy.
    @State private var accepted: UUID?
    @State private var selected: InstalledAppRecord?
    @State private var deletingIPA: InstalledAppRecord?
    @State private var errorText: String?

    var body: some View {
        NavigationStack {
            ScrollView {
                LazyVStack(alignment: .leading, spacing: 14) {
                    overview
                    if store.installInProgress { progress }
                    header("My apps")
                    ownCard
                    ForEach(byExpiry) { card(for: $0) }
                    if store.managedApps.isEmpty { empty }
                    otherApps
                }
                .padding(.horizontal, 16)
                .padding(.bottom, 24)
            }
            .background { GlassBackdrop() }
            .navigationTitle("GlassStore")
            .toolbar {
                Button { add() } label: { Image(systemName: "plus") }
                    .disabled(store.installInProgress || reading)
                    .accessibilityLabel("Install IPA")
            }
            .sheet(isPresented: $showSetup) {
                NavigationStack { OnDeviceSetupView(onReady: { importIPA = true }) }
            }
            .sheet(item: $pending) { item in
                InstallOptionsView(pending: item, anotherContainer: InstallRouter.canOpen("livecontainer")) { certificate in
                    accepted = item.id
                    install(item, certificate: certificate)
                }
                .onDisappear { if accepted != item.id { store.discard(item) } }
            }
            .sheet(item: $selected) { app in
                AppDetailView(app: app, onRefresh: { refresh(app) }, onGiveCertificate: { giveCertificate(app) })
            }
            .fileImporter(isPresented: $importIPA, allowedContentTypes: [UTType(filenameExtension: "ipa") ?? .data]) { pick($0) }
            .confirmationDialog("Delete the saved IPA of \(deletingIPA?.name ?? "this app")?",
                                isPresented: Binding(get: { deletingIPA != nil }, set: { if !$0 { deletingIPA = nil } }),
                                titleVisibility: .visible, presenting: deletingIPA) { app in
                Button("Delete IPA", role: .destructive) { run { try store.deleteIPA(of: app) } }
            } message: { app in
                Text(store.canDownloadAgain(app)
                     ? "The app stays installed. Its next refresh downloads the IPA again."
                     : "The app stays installed, but you have to pick its IPA again to refresh it.")
            }
            .alert("GlassStore", isPresented: Binding(
                get: { errorText != nil }, set: { if !$0 { errorText = nil } }
            )) { Button("OK", role: .cancel) {} } message: { Text(errorText ?? "") }
        }
    }

    // MARK: - Sections

    private var byExpiry: [InstalledAppRecord] { store.managedApps.sorted { $0.expiresAt < $1.expiresAt } }

    /// Whatever stops opening first, GlassStore and other tools' apps included.
    private var next: (name: String, date: Date)? {
        var all = store.managedApps.map { (name: $0.name, date: $0.expiresAt) }
            + store.otherSideloadedApps.map { (name: $0.name, date: $0.expiresAt) }
        if let own = CurrentAppProfile.expiration { all.append((name: "GlassStore", date: own)) }
        return all.min { $0.date < $1.date }
    }

    private var overview: some View {
        VStack(alignment: .leading, spacing: 14) {
            if let next {
                TimelineView(.periodic(from: .now, by: 60)) { timeline in
                    let status = RefreshStatus(expiresAt: next.date, now: timeline.date)
                    VStack(alignment: .leading, spacing: 3) {
                        Text("Next to refresh").font(.caption.weight(.semibold)).foregroundStyle(.secondary)
                        Text(next.name).font(.title2.bold()).lineLimit(1)
                        Label(status.remaining, systemImage: status.level.symbol)
                            .font(.subheadline.weight(.medium)).foregroundStyle(status.level.color)
                    }
                    .accessibilityElement(children: .combine)
                }
            }
            HStack(spacing: 10) {
                Button { Task { await store.refreshManagedApps() } } label: {
                    Label("Refresh all", systemImage: "arrow.clockwise").frame(maxWidth: .infinity)
                }
                .prominentActionButton()
                .disabled(store.managedApps.isEmpty)
                Button { add() } label: {
                    Label(reading ? "Reading…" : "Install IPA", systemImage: "plus").frame(maxWidth: .infinity)
                }
                .glassActionButton()
                .disabled(reading)
            }
            .controlSize(.large)
            .disabled(store.installInProgress)
        }
        .padding(18)
        .frame(maxWidth: .infinity, alignment: .leading)
        .glassSurface()
    }

    private var progress: some View {
        ProgressView(value: store.installationProgress) { Text(store.installationMessage).font(.subheadline) }
            .padding(16)
            .glassSurface()
    }

    private func header(_ title: String) -> some View {
        Text(title).font(.title3.bold()).padding(.top, 8).accessibilityAddTraits(.isHeader)
    }

    private var ownCard: some View {
        AppCard(name: "GlassStore", detail: "This app · \(Bundle.main.shortVersion)", expiresAt: CurrentAppProfile.expiration) {
            Image("Logo").resizable().frame(width: 54, height: 54).clipShape(Circle()).accessibilityHidden(true)
        } trailing: {
            Button("Refresh") { run { try await store.refreshGlassStore() } }
                .buttonStyle(.bordered).buttonBorderShape(.capsule).disabled(store.installInProgress)
        }
    }

    private func card(for app: InstalledAppRecord) -> some View {
        let size = store.savedSize(of: app)
        let saved = size.map { "IPA \($0.formatted(.byteCount(style: .file)))" } ?? "IPA deleted"
        return AppCard(name: app.name, detail: "\(app.version) · \(saved)", expiresAt: app.expiresAt, signedAt: app.installedAt) {
            ManagedAppIcon(app: app)
        } trailing: {
            Button("Refresh") { refresh(app) }
                .buttonStyle(.bordered).buttonBorderShape(.capsule).disabled(store.installInProgress)
        }
        .onTapGesture { selected = app }
        .accessibilityAction(named: "Details") { selected = app }
        .contextMenu {
            Button { refresh(app) } label: { Label("Refresh now", systemImage: "arrow.clockwise") }
                .disabled(store.installInProgress)
            if app.appKind.isContainer {
                Button { giveCertificate(app) } label: { Label("Give certificate", systemImage: "key.fill") }
            }
            Button { selected = app } label: { Label("Details", systemImage: "info.circle") }
            Section(saved) {
                if let ipa = store.savedIPA(of: app) {
                    ShareLink(item: ipa, preview: SharePreview(ipa.name)) { Label("Share IPA", systemImage: "square.and.arrow.up") }
                    Button(role: .destructive) { deletingIPA = app } label: { Label("Delete saved IPA", systemImage: "trash") }
                        .disabled(store.installInProgress)
                }
            }
        }
    }

    private var empty: some View {
        Text("Tap Install IPA to add your first app. Hold an app’s card for more options.")
            .font(.subheadline).foregroundStyle(.secondary)
            .padding(16).frame(maxWidth: .infinity, alignment: .leading).glassSurface()
    }

    @ViewBuilder
    private var otherApps: some View {
        HStack {
            header("Installed by other tools")
            Spacer()
            Button { check() } label: {
                if checking { ProgressView() } else { Text("Check") }
            }
            .disabled(checking || store.installInProgress || !store.onDeviceSetupComplete)
            .padding(.top, 8)
        }
        ForEach(store.otherSideloadedApps) { app in
            AppCard(name: app.name, detail: app.version.isEmpty ? app.bundleID : "\(app.version) · \(app.bundleID)", expiresAt: app.expiresAt) {
                AppIcon(image: nil, name: app.name)
            } trailing: { EmptyView() }
        }
        Text(otherAppsNote).font(.footnote).foregroundStyle(.secondary)
    }

    private var otherAppsNote: String {
        guard let checked = store.sideloadedCheckedAt else {
            return "Check reads when SideStore and other sideloaded apps on this iPhone expire. It needs LocalDevVPN on."
        }
        let when = "Checked \(checked.formatted(date: .abbreviated, time: .shortened))."
        return store.otherSideloadedApps.isEmpty
            ? "\(when) No other sideloaded apps found."
            : "\(when) Refresh these in the app that installed them, or install their IPA here to refresh them from GlassStore."
    }

    // MARK: - Actions

    private func add() {
        if store.onDeviceSetupComplete { importIPA = true } else { showSetup = true }
    }

    private func pick(_ result: Result<URL, Error>) {
        reading = true
        run {
            defer { reading = false }
            let item = try await store.prepareInstall(result.get())
            if item.package.canUseCertificate {
                pending = item
            } else {
                install(item, certificate: false)
            }
        }
    }

    private func install(_ item: PendingInstall, certificate: Bool) {
        run {
            try await store.install(item, embedCertificate: certificate)
            if certificate, item.package.kind.isContainer { try await store.giveCertificate(to: item.package.name) }
        }
    }

    private func refresh(_ app: InstalledAppRecord) { run { try await store.refreshManagedApp(app) } }
    private func giveCertificate(_ app: InstalledAppRecord) { run { try await store.giveCertificate(to: app.name) } }

    private func check() {
        checking = true
        run {
            defer { checking = false }
            try await store.checkSideloadedApps()
        }
    }

    private func run(_ work: @escaping @MainActor () async throws -> Void) {
        Task {
            do { try await work() } catch { errorText = error.localizedDescription }
        }
    }
}
