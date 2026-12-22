import SwiftUI

struct AppDetailView: View {
    let app: StoreApp

    @Environment(StoreModel.self) private var store
    @State private var target: InstallTarget = .browser
    @State private var isInstalling = false
    @State private var errorText: String?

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
                        isInstalling ? "Opening…" : "Install \(app.latest.map { "v\($0.version)" } ?? "")",
                        systemImage: "arrow.down.app.fill"
                    )
                    .frame(maxWidth: .infinity)
                }
                .prominentActionButton()
                .disabled(isInstalling || app.latest == nil)
            }

            Section {
                Button {
                    Task { await store.refresh(app: app) }
                } label: {
                    Label("Refresh this app", systemImage: "arrow.clockwise")
                }
                .disabled(store.refreshingApps.contains(app.id))
            } footer: {
                Text("Refreshes only the source this app came from.")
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
        .alert(
            "Install failed",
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
        isInstalling = true
        defer { isInstalling = false }

        do {
            try await store.install(app, version: version, using: target)
        } catch {
            errorText = error.localizedDescription
        }
    }
}
