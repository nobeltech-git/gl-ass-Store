import SwiftUI
import UIKit
import UniformTypeIdentifiers

/// What every screen shares: the selected tab, and the steps from picking an app to
/// having it installed.
@MainActor
final class InstallFlow: ObservableObject {
    @Published var tab = AppTab.home
    @Published var importing = false
    @Published var showSetup = false
    @Published var showUpdate = false
    @Published var pending: PendingInstall?
    @Published var errorText: String? {
        didSet { if errorText != nil { UINotificationFeedbackGenerator().notificationOccurred(.error) } }
    }
    /// A picked IPA is being copied and read.
    @Published private(set) var reading = false

    private let store: StoreModel
    /// Set when the user goes on, so that closing the sheet does not discard the copy.
    private var accepted: UUID?
    private var afterSetup: (() -> Void)?

    init(store: StoreModel) { self.store = store }

    var isBusy: Bool { reading || store.installInProgress }

    func run(_ work: @escaping @MainActor () async throws -> Void) {
        Task {
            do { try await work() }
            catch is CancellationError {}
            catch { errorText = error.localizedDescription }
        }
    }

    /// Goes on right away, or after setup when something is still missing.
    private func whenReady(_ action: @escaping () -> Void) {
        if store.onDeviceSetupComplete { return action() }
        afterSetup = action
        showSetup = true
    }

    func setupClosed() {
        defer { afterSetup = nil }
        if store.onDeviceSetupComplete { afterSetup?() }
    }

    // MARK: - Installing

    func importIPA() { whenReady { self.importing = true } }

    func picked(_ result: Result<URL, Error>) {
        reading = true
        run {
            defer { self.reading = false }
            self.offer(try await self.store.prepareInstall(result.get()))
        }
    }

    func install(_ app: StoreApp, version: StoreVersion? = nil) {
        guard let version = version ?? app.latest else { return }
        whenReady {
            self.run { self.offer(try await self.store.prepareInstall(app, version: version)) }
        }
    }

    private func offer(_ item: PendingInstall) {
        if item.package.canUseCertificate { pending = item } else { install(item, certificate: false) }
    }

    func install(_ item: PendingInstall, certificate: Bool) {
        accepted = item.id
        run {
            try await self.store.install(item, embedCertificate: certificate)
            if certificate, item.package.kind.isContainer { try await self.store.giveCertificate(to: item.package.name) }
        }
    }

    func closed(_ item: PendingInstall) { if accepted != item.id { store.discard(item) } }

    // MARK: - Installed apps

    func refresh(_ app: InstalledAppRecord) { run { try await self.store.refreshManagedApp(app) } }
    func refreshGlassStore() { run { try await self.store.refreshGlassStore() } }
    func refreshAll() { run { await self.store.refreshManagedApps() } }
    func giveCertificate(_ app: InstalledAppRecord) { run { try await self.store.giveCertificate(to: app.name) } }
    func update(to release: GlassStoreRelease) { whenReady { self.run { try await self.store.updateGlassStore(to: release) } } }
}

/// The sheets and alerts of `InstallFlow`, attached once to the whole app.
struct InstallFlowSheets: ViewModifier {
    @EnvironmentObject private var flow: InstallFlow
    @EnvironmentObject private var updates: UpdateChecker

    func body(content: Content) -> some View {
        content
            .fileImporter(isPresented: $flow.importing, allowedContentTypes: [UTType(filenameExtension: "ipa") ?? .data]) { flow.picked($0) }
            .sheet(item: $flow.pending) { item in
                InstallOptionsView(pending: item, anotherContainer: InstallRouter.canOpen("livecontainer")) { flow.install(item, certificate: $0) }
                    .onDisappear { flow.closed(item) }
            }
            .background {
                // One view can only present one sheet at a time.
                Color.clear.sheet(isPresented: $flow.showUpdate) {
                    if let release = updates.available { UpdateView(release: release) { flow.update(to: release) } }
                }
            }
            .fullScreenCover(isPresented: $flow.showSetup, onDismiss: flow.setupClosed) { WelcomeView() }
            .alert("GlassStore", isPresented: Binding(get: { flow.errorText != nil }, set: { if !$0 { flow.errorText = nil } })) {
                Button("OK", role: .cancel) {}
            } message: { Text(flow.errorText ?? "") }
    }
}

/// Asks before GlassStore updates itself, and says what is new.
struct UpdateView: View {
    @Environment(\.dismiss) private var dismiss
    let release: GlassStoreRelease
    let onUpdate: () -> Void

    var body: some View {
        ScrollView {
            VStack(spacing: 16) {
                Image("Logo").resizable().frame(width: 84, height: 84).clipShape(Circle()).padding(.top, 28)
                Text("Wohooo!").font(.largeTitle.bold())
                Text("A new GlassStore update just released. Do you want to get it?")
                    .font(.headline).multilineTextAlignment(.center)
                Text("\(UpdateChecker.current) → \(release.version)").font(.subheadline.monospacedDigit()).foregroundStyle(.secondary)
                VStack(alignment: .leading, spacing: 8) {
                    Text("What’s new").font(.headline)
                    Text(release.notes.isEmpty ? "No description." : release.notes).font(.subheadline).textSelection(.enabled)
                }
                .padding(16).frame(maxWidth: .infinity, alignment: .leading).glassSurface()
                Text("Your apps, sources, sign-in and settings stay. GlassStore closes while it installs.")
                    .font(.footnote).foregroundStyle(.secondary).multilineTextAlignment(.center)
            }
            .padding(.horizontal, 20)
        }
        .safeAreaInset(edge: .bottom) {
            HStack(spacing: 12) {
                Button { dismiss() } label: { Text("Not now").frame(maxWidth: .infinity) }.glassActionButton()
                Button { dismiss(); onUpdate() } label: { Text("Yes").frame(maxWidth: .infinity) }.prominentActionButton()
            }
            .controlSize(.large).padding(20)
        }
        .presentationDetents([.medium, .large])
    }
}
