import SwiftUI

struct HomeView: View {
    static let moreAppsKey = "showMoreApps"

    @EnvironmentObject private var store: StoreModel
    @EnvironmentObject private var flow: InstallFlow
    @EnvironmentObject private var updates: UpdateChecker
    @AppStorage(GlassSetting.key) private var glassOn = true
    @AppStorage(Self.moreAppsKey) private var showMoreApps = true
    @State private var selected: InstalledAppRecord?
    @State private var deletingIPA: InstalledAppRecord?

    var body: some View {
        NavigationStack {
            ScrollView {
                LazyVStack(alignment: .leading, spacing: 14) {
                    overview
                    header("My apps")
                    ownCard
                    ForEach(byExpiry) { card(for: $0) }
                    if store.managedApps.isEmpty { empty }
                    if showMoreApps { moreApps }
                }
                .padding(.horizontal, 16)
                .padding(.bottom, 24)
            }
            .glassStoreBackground()
            .navigationTitle("GlassStore")
            .navigationDestination(for: StoreApp.self) { StoreAppView(app: $0) }
            .toolbar {
                ToolbarItem(placement: .primaryAction) {
                    Button { flow.importIPA() } label: { Image(systemName: "plus") }
                        .disabled(flow.isBusy)
                        .accessibilityLabel("Install IPA")
                }
                .glass(glassOn)
            }
            .sheet(item: $selected) { app in
                AppDetailView(app: app, onRefresh: { flow.refresh(app) }, onGiveCertificate: { flow.giveCertificate(app) })
            }
            .confirmationDialog("Delete the saved IPA of \(deletingIPA?.name ?? "this app")?",
                                isPresented: Binding(get: { deletingIPA != nil }, set: { if !$0 { deletingIPA = nil } }),
                                titleVisibility: .visible, presenting: deletingIPA) { app in
                Button("Delete IPA", role: .destructive) { flow.run { try store.deleteIPA(of: app) } }
            } message: { app in
                Text(store.canDownloadAgain(app)
                     ? "The app stays installed. Its next refresh downloads the IPA again."
                     : "The app stays installed, but you have to pick its IPA again to refresh it.")
            }
        }
    }

    // MARK: - Sections

    private var byExpiry: [InstalledAppRecord] { store.managedApps.sorted { $0.expiresAt < $1.expiresAt } }

    /// Whatever stops opening first, GlassStore included.
    private var next: (name: String, date: Date)? {
        var all = store.managedApps.map { (name: $0.name, date: $0.expiresAt) }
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
                let install = Button { flow.importIPA() } label: {
                    Label(flow.reading ? "Reading…" : "Install IPA", systemImage: "plus").frame(maxWidth: .infinity)
                }
                if store.managedApps.isEmpty {
                    install.prominentActionButton()
                } else {
                    Button { flow.refreshAll() } label: {
                        Label("Refresh all", systemImage: "arrow.clockwise").frame(maxWidth: .infinity)
                    }
                    .prominentActionButton()
                    install.glassActionButton()
                }
            }
            .controlSize(.large)
            .disabled(flow.isBusy)
        }
        .padding(18)
        .frame(maxWidth: .infinity, alignment: .leading)
        .glassSurface()
    }

    private func header(_ title: String) -> some View {
        Text(title).font(.title3.bold()).padding(.top, 8).accessibilityAddTraits(.isHeader)
    }

    private var ownCard: some View {
        AppCard(name: "GlassStore", detail: "This app · \(Bundle.main.shortVersion)", expiresAt: CurrentAppProfile.expiration) {
            Image("Logo").resizable().frame(width: 54, height: 54).clipShape(Circle()).accessibilityHidden(true)
        } trailing: {
            HStack(spacing: 8) {
                if updates.available != nil {
                    Button("Update") { flow.showUpdate = true }.buttonStyle(.borderedProminent)
                }
                Button("Refresh") { flow.refreshGlassStore() }.buttonStyle(.bordered)
            }
            .buttonBorderShape(.capsule).disabled(flow.isBusy).fixedSize()
        }
    }

    private func card(for app: InstalledAppRecord) -> some View {
        let size = store.savedSize(of: app)
        let saved = size.map { "IPA \($0.formatted(.byteCount(style: .file)))" } ?? "IPA deleted"
        let update = store.update(for: app)
        return AppCard(name: app.name, detail: update?.latest.map { "\(app.version) → \($0.version)" } ?? "\(app.version) · \(saved)", expiresAt: app.expiresAt, signedAt: app.installedAt) {
            ManagedAppIcon(app: app)
        } trailing: {
            HStack(spacing: 8) {
                if let update { Button("Update") { flow.install(update) }.buttonStyle(.borderedProminent) }
                Button("Refresh") { flow.refresh(app) }.buttonStyle(.bordered)
            }
            .buttonBorderShape(.capsule).disabled(flow.isBusy).fixedSize()
        }
        .onTapGesture { selected = app }
        .accessibilityAction(named: "Details") { selected = app }
        .contextMenu {
            Button { flow.refresh(app) } label: { Label("Refresh now", systemImage: "arrow.clockwise") }
                .disabled(flow.isBusy)
            if app.appKind.isContainer {
                Button { flow.giveCertificate(app) } label: { Label("Give certificate", systemImage: "key.fill") }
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
        Text("Tap Install IPA to add your first app, or find one in Sources. Hold an app’s card for more options.")
            .font(.subheadline).foregroundStyle(.secondary)
            .padding(16).frame(maxWidth: .infinity, alignment: .leading).glassSurface()
    }

    /// One app of each source in turn, so that no source fills the list.
    private var suggestions: [StoreApp] {
        // Plain loops: a lazy filter runs more than once, and would then skip what it saw.
        var seen = Set<String>()
        var found: [StoreApp] = []
        for index in 0..<(store.sources.map(\.apps.count).max() ?? 0) {
            for source in store.sources where index < source.apps.count {
                let app = source.apps[index]
                guard app.latest?.isSupported == true, store.status(for: app) == .available, seen.insert(app.bundleIdentifier).inserted else { continue }
                found.append(app)
                if found.count == 6 { return found }
            }
        }
        return found
    }

    @ViewBuilder
    private var moreApps: some View {
        HStack {
            header("More apps")
            Spacer()
            HStack(spacing: 18) {
                Button("Hide") { withAnimation { showMoreApps = false } }
                    .accessibilityHint("Turn it back on in Settings, Customization")
                Button("See all") { flow.tab = .sources }
            }
            .padding(.top, 8)
        }
        if suggestions.isEmpty {
            if store.loadingSources { ProgressView().frame(maxWidth: .infinity).padding() }
            else { Text("Add a source to find apps.").font(.subheadline).foregroundStyle(.secondary) }
        } else {
            StoreAppGrid(apps: suggestions)
        }
    }
}
