import SwiftUI

struct HomeView: View {
    @Environment(StoreModel.self) private var store
    @State private var isRefreshingAll = false

    var body: some View {
        @Bindable var store = store

        NavigationStack {
            List {
                Section {
                    NavigationLink { ManagedAppsView() } label: {
                        Label("My apps · \(store.managedApps.count)", systemImage: "app.badge.checkmark")
                    }
                }
                Section {
                    StatusCard(isRefreshing: isRefreshingAll, isWorking: isAnyLoading) {
                        Task { await refreshAll() }
                    }
                    .listRowBackground(Color.clear)
                    .listRowInsets(EdgeInsets())
                }

                if store.allApps.isEmpty {
                    Section {
                        ContentUnavailableView {
                            Label("No sources yet", systemImage: "sparkles.rectangle.stack")
                        } description: {
                            Text("Add a source in Settings → Sources. Everything you add shows up here.")
                        }
                        .listRowBackground(Color.clear)
                    }
                } else {
                    if !store.installedApps.isEmpty {
                        Section("Your apps") {
                            ForEach(store.installedApps) { app in
                                row(for: app)
                            }
                        }
                    }

                    Section(availableSectionTitle) {
                        ForEach(store.availableApps) { app in
                            row(for: app)
                        }
                    }
                }

                if !store.searchText.isEmpty && store.searchResults.isEmpty {
                    Section {
                        ContentUnavailableView.search(text: store.searchText)
                            .listRowBackground(Color.clear)
                    }
                }
            }
            .listStyle(.insetGrouped)
            .scrollContentBackground(.hidden)
            .background { GlassBackdrop().ignoresSafeArea() }
            .navigationTitle("GlassStore")
            .searchable(text: $store.searchText, placement: .navigationBarDrawer, prompt: "Search apps")
            .navigationDestination(for: StoreApp.self) { app in
                AppDetailView(app: app)
            }
            .refreshable {
                await store.refreshAll()
            }
            .toolbar {
                ToolbarItem(placement: .topBarTrailing) {
                    Button {
                        Task { await refreshAll() }
                    } label: {
                        Image(systemName: "arrow.clockwise")
                    }
                    .disabled(store.sources.isEmpty || isRefreshingAll)
                }
            }
            .onAppear { store.checkIntegrations() }
        }
    }

    private var availableSectionTitle: LocalizedStringKey {
        store.installedApps.isEmpty ? "Apps" : "More apps"
    }

    private var isAnyLoading: Bool {
        !store.loadingSourceIDs.isEmpty || !store.refreshingApps.isEmpty
    }

    private func refreshAll() async {
        isRefreshingAll = true
        await store.refreshAll()
        isRefreshingAll = false
    }

    @ViewBuilder
    private func row(for app: StoreApp) -> some View {
        NavigationLink(value: app) {
            AppRow(app: app)
        }
        .swipeActions(edge: .leading, allowsFullSwipe: true) {
            Button {
                Task { await store.refresh(app: app) }
            } label: {
                Label("Refresh", systemImage: "arrow.clockwise")
            }
            .tint(.blue)
        }
        .contextMenu {
            Button("Refresh this app") {
                Task { await store.refresh(app: app) }
            }
        }
    }
}

// MARK: - Status card

private struct StatusCard: View {
    @Environment(StoreModel.self) private var store

    let isRefreshing: Bool
    let isWorking: Bool
    let refresh: () -> Void

    var body: some View {
        VStack(alignment: .leading, spacing: 14) {
            HStack(alignment: .top) {
                VStack(alignment: .leading, spacing: 3) {
                    Text("\(store.installedApps.count) installed")
                        .font(.title3.bold())
                    Text(subtitle)
                        .font(.caption)
                        .foregroundStyle(.secondary)
                        .lineLimit(2)
                }

                Spacer(minLength: 8)

                Button(action: refresh) {
                    if isRefreshing {
                        ProgressView()
                            .controlSize(.small)
                    } else {
                        Label("Refresh all", systemImage: "arrow.clockwise")
                            .font(.caption.weight(.semibold))
                    }
                }
                .prominentActionButton()
                .disabled(store.sources.isEmpty || isWorking)
            }

            HStack(spacing: 10) {
                stat("Updates", value: "\(store.updatesCount)")
                stat("Apps", value: "\(store.allApps.count)")
                stat("Sources", value: "\(store.sources.count)")
            }
        }
        .padding(16)
        .glassSurface(cornerRadius: GlassMetrics.cardRadius)
        .padding(.vertical, 2)
    }

    private var subtitle: String {
        if store.sources.isEmpty { return "No sources added yet." }
        if let last = store.lastRefresh {
            return "Last refresh \(last.formatted(date: .omitted, time: .shortened))"
        }
        return "Pull down or tap refresh to update."
    }

    private func stat(_ title: String, value: String) -> some View {
        VStack(spacing: 2) {
            Text(value)
                .font(.callout.monospacedDigit().weight(.semibold))
            Text(title)
                .font(.caption2)
                .foregroundStyle(.secondary)
        }
        .frame(maxWidth: .infinity)
        .padding(.vertical, 8)
        .background(.primary.opacity(0.06), in: RoundedRectangle(cornerRadius: 14, style: .continuous))
    }
}

// MARK: - Row

private struct AppRow: View {
    @Environment(StoreModel.self) private var store

    let app: StoreApp

    var body: some View {
        HStack(spacing: 12) {
            AppIconView(app: app, size: 46)

            VStack(alignment: .leading, spacing: 3) {
                Text(app.name)
                    .font(.headline)
                    .lineLimit(1)

                HStack(spacing: 6) {
                    badge
                    Text(app.developer)
                        .font(.caption)
                        .foregroundStyle(.secondary)
                        .lineLimit(1)
                }
            }
        }
        .padding(.vertical, 2)
    }

    @ViewBuilder
    private var badge: some View {
        switch store.status(for: app) {
        case .installed:
            chip("Installed", color: .green)
        case .updateAvailable(_, let latest):
            chip("Update \(latest)", color: .orange)
        case .available:
            chip(app.latest?.version ?? "—", color: .secondary)
        }
    }

    private func chip(_ text: String, color: Color) -> some View {
        Text(text)
            .font(.caption2.weight(.semibold))
            .foregroundStyle(color)
            .padding(.horizontal, 6)
            .padding(.vertical, 2)
            .background(color.opacity(0.16), in: Capsule())
    }
}
