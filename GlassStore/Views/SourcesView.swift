import SwiftUI

struct SourcesView: View {
    @EnvironmentObject private var store: StoreModel
    @EnvironmentObject private var flow: InstallFlow
    @AppStorage(GlassSetting.key) private var glassOn = true
    @State private var search = ""
    /// The source to show alone, or nil for all of them.
    @State private var only: URL?
    @State private var adding = false
    @State private var address = ""
    @State private var managing = false
    @State private var creating = false

    var body: some View {
        NavigationStack {
            ScrollView {
                VStack(alignment: .leading, spacing: 14) {
                    chips
                    if apps.isEmpty { placeholder } else { StoreAppGrid(apps: apps) }
                }
                .padding(.horizontal, 16)
                .padding(.bottom, 24)
            }
            .glassStoreBackground()
            .navigationTitle("Sources")
            .navigationDestination(for: StoreApp.self) { StoreAppView(app: $0) }
            .searchable(text: $search, prompt: "Search apps")
            .refreshable { await store.reloadSources() }
            .toolbar {
                ToolbarItem(placement: .primaryAction) {
                    Menu {
                        Button { adding = true } label: { Label("Add a source", systemImage: "link") }
                        Button { creating = true } label: { Label("My own source", systemImage: "hammer") }
                        Button { managing = true } label: { Label("Manage sources", systemImage: "list.bullet") }
                    } label: { Image(systemName: "plus") }
                    .accessibilityLabel("Add a source")
                }
                .glass(glassOn)
            }
            .alert("Add a source", isPresented: $adding) {
                TextField("https://example.com/apps.json", text: $address)
                    .textInputAutocapitalization(.never).autocorrectionDisabled().keyboardType(.URL)
                Button("Add") { add() }
                Button("Cancel", role: .cancel) { address = "" }
            } message: { Text("Any AltStore or SideStore source works. Only add sources you trust.") }
            .sheet(isPresented: $managing) { ManageSourcesView() }
            .sheet(isPresented: $creating) { OwnSourceView() }
        }
    }

    private var apps: [StoreApp] {
        let query = search.trimmingCharacters(in: .whitespacesAndNewlines)
        // With all sources shown, an app several of them carry is listed once.
        var seen = Set<String>()
        return store.allApps.filter { app in
            if let only, app.sourceURL != only { return false }
            guard query.isEmpty || [app.name, app.developer, app.bundleIdentifier].contains(where: { $0.localizedCaseInsensitiveContains(query) }) else { return false }
            return only != nil || seen.insert(app.bundleIdentifier).inserted
        }
    }

    private var chips: some View {
        ScrollView(.horizontal, showsIndicators: false) {
            HStack(spacing: 8) {
                chip("All", nil)
                ForEach(store.sources) { chip($0.name, $0.url) }
                if store.loadingSources { ProgressView().padding(.leading, 4) }
            }
            .padding(.horizontal, 16)
        }
        .padding(.horizontal, -16)
    }

    private func chip(_ title: String, _ url: URL?) -> some View {
        Button { only = url } label: {
            Text(title).font(.subheadline.weight(.medium)).lineLimit(1)
                .padding(.horizontal, 14).padding(.vertical, 8)
                .foregroundStyle(only == url ? AnyShapeStyle(.white) : AnyShapeStyle(.primary))
                .background(only == url ? AnyShapeStyle(.tint) : AnyShapeStyle(Color(.secondarySystemBackground)), in: Capsule())
        }
        .buttonStyle(.plain)
        .accessibilityAddTraits(only == url ? .isSelected : [])
    }

    private var placeholder: some View {
        Group {
            if !search.isEmpty { Text("No apps match “\(search)”.") }
            else if store.loadingSources { ProgressView("Loading sources…") }
            else { Text("No apps here. Pull down to try again, or tap + to add a source.") }
        }
        .foregroundStyle(.secondary).multilineTextAlignment(.center).frame(maxWidth: .infinity).padding(.top, 60)
    }

    private func add() {
        let input = address
        address = ""
        flow.run { try await store.addSource(input) }
    }
}

// MARK: - Apps

struct StoreAppGrid: View {
    let apps: [StoreApp]

    var body: some View {
        LazyVGrid(columns: [GridItem(.adaptive(minimum: 150), spacing: 12)], spacing: 12) {
            ForEach(apps) { app in
                NavigationLink(value: app) { StoreAppCard(app: app) }.buttonStyle(.plain)
            }
        }
    }
}

private struct StoreAppCard: View {
    let app: StoreApp

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            StoreAppIcon(app: app, size: 60)
            VStack(alignment: .leading, spacing: 2) {
                Text(app.name).font(.headline).lineLimit(1)
                Text(app.subtitle ?? app.developer).font(.caption).foregroundStyle(.secondary)
                    .lineLimit(2, reservesSpace: true)
            }
            StoreInstallButton(app: app).frame(maxWidth: .infinity)
        }
        .padding(14)
        .frame(maxWidth: .infinity, alignment: .leading)
        .glassSurface(cornerRadius: 22)
        .contentShape(Rectangle())
    }
}

struct StoreAppIcon: View {
    let app: StoreApp
    let size: CGFloat

    var body: some View {
        AsyncImage(url: app.iconURL, transaction: Transaction(animation: .easeOut(duration: 0.2))) { phase in
            if let image = phase.image {
                image.resizable().scaledToFill()
            } else {
                AppIcon(image: nil, name: app.name, size: size)
            }
        }
        .frame(width: size, height: size)
        .clipShape(RoundedRectangle(cornerRadius: size * 0.225, style: .continuous))
        .accessibilityHidden(true)
    }
}

/// Installs the newest version this iPhone can run.
private struct StoreInstallButton: View {
    @EnvironmentObject private var store: StoreModel
    @EnvironmentObject private var flow: InstallFlow
    let app: StoreApp

    var body: some View {
        let supported = app.latest?.isSupported == true
        Button { flow.install(app) } label: {
            Text(supported ? title : "Needs iOS \(app.latest?.minimumOS ?? "")").font(.subheadline.weight(.semibold)).frame(maxWidth: .infinity)
        }
        .buttonStyle(.bordered).buttonBorderShape(.capsule).disabled(!supported || flow.isBusy)
    }

    private var title: String {
        switch store.status(for: app) {
        case .available: "Install"
        case .installed: "Reinstall"
        case .updateAvailable: "Update"
        }
    }
}

struct StoreAppView: View {
    @EnvironmentObject private var flow: InstallFlow
    let app: StoreApp

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 18) {
                HStack(spacing: 16) {
                    StoreAppIcon(app: app, size: 88)
                    VStack(alignment: .leading, spacing: 4) {
                        Text(app.name).font(.title2.bold())
                        Text(app.developer).font(.subheadline).foregroundStyle(.secondary)
                        Text("From \(app.sourceName)").font(.caption).foregroundStyle(.secondary)
                    }
                }
                StoreInstallButton(app: app).controlSize(.large)
                if !app.screenshots.isEmpty { screenshots }
                if !app.summary.isEmpty { section("About", app.summary) }
                if let notes = app.latest?.notes, !notes.isEmpty { section("What’s new", notes) }
                versions
            }
            .padding(16)
        }
        .glassStoreBackground()
        .navigationTitle(app.name)
        .navigationBarTitleDisplayMode(.inline)
    }

    private var screenshots: some View {
        ScrollView(.horizontal, showsIndicators: false) {
            HStack(spacing: 12) {
                ForEach(app.screenshots, id: \.self) { url in
                    AsyncImage(url: url) { image in image.resizable().scaledToFit() } placeholder: {
                        Color(.secondarySystemBackground).frame(width: 150)
                    }
                    .frame(height: 320).clipShape(RoundedRectangle(cornerRadius: 16, style: .continuous))
                }
            }
            .padding(.horizontal, 16)
        }
        .padding(.horizontal, -16)
        .accessibilityHidden(true)
    }

    private func section(_ title: String, _ text: String) -> some View {
        VStack(alignment: .leading, spacing: 6) {
            Text(title).font(.headline)
            Text(text).font(.subheadline).textSelection(.enabled)
        }
        .padding(16).frame(maxWidth: .infinity, alignment: .leading).glassSurface()
    }

    private var versions: some View {
        VStack(alignment: .leading, spacing: 12) {
            Text("Versions").font(.headline)
            ForEach(app.versions.prefix(10)) { version in
                HStack {
                    VStack(alignment: .leading, spacing: 2) {
                        Text(version.version).font(.subheadline.weight(.medium)).lineLimit(1)
                        Text([version.date?.formatted(date: .abbreviated, time: .omitted), version.sizeDescription,
                              version.minimumOS.map { "iOS \($0)+" }].compactMap { $0 }.joined(separator: " · "))
                            .font(.caption).foregroundStyle(.secondary)
                    }
                    Spacer()
                    Button("Install") { flow.install(app, version: version) }
                        .buttonStyle(.bordered).buttonBorderShape(.capsule).disabled(!version.isSupported || flow.isBusy)
                }
            }
        }
        .padding(16).frame(maxWidth: .infinity, alignment: .leading).glassSurface()
    }
}

// MARK: - The list of sources

private struct ManageSourcesView: View {
    @EnvironmentObject private var store: StoreModel
    @EnvironmentObject private var flow: InstallFlow
    @Environment(\.dismiss) private var dismiss

    var body: some View {
        NavigationStack {
            List {
                Section {
                    ForEach(store.sourceURLs, id: \.self) { url in row(url) }
                        .onDelete { offsets in offsets.map { store.sourceURLs[$0] }.forEach(store.removeSource) }
                } footer: { Text("Swipe a source to the left to remove it. Apps you installed from it stay.") }
                let removed = DefaultSources.all.filter { item in !store.sourceURLs.contains { $0.absoluteString == item.url } }
                if !removed.isEmpty {
                    Section("Suggested") {
                        ForEach(removed, id: \.url) { item in
                            HStack {
                                Text(item.name)
                                Spacer()
                                Button("Add") { Task { try? await store.addSource(item.url) } }
                            }
                        }
                    }
                }
            }
            .glassStoreBackground()
            .navigationTitle("Manage sources")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar { ToolbarItem(placement: .confirmationAction) { Button("Done") { dismiss() } } }
        }
    }

    private func row(_ url: URL) -> some View {
        HStack {
            VStack(alignment: .leading, spacing: 2) {
                Text(store.sources.first { $0.url == url }?.name ?? DefaultSources.name(for: url) ?? url.host ?? "Source")
                Text(url.absoluteString).font(.caption).foregroundStyle(.secondary).lineLimit(1)
                if let error = store.sourceErrors[url] { Text(error).font(.caption).foregroundStyle(.red) }
            }
            Spacer()
            ShareLink(item: url) { Image(systemName: "square.and.arrow.up") }.buttonStyle(.borderless)
        }
    }
}
