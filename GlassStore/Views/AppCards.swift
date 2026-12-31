import SwiftUI
import UIKit

extension RefreshStatus.Level {
    var color: Color {
        switch self {
        case .fresh: .green
        case .soon: .orange
        case .urgent, .expired: .red
        }
    }

    var symbol: String {
        switch self {
        case .fresh: "checkmark.circle.fill"
        case .soon: "clock.fill"
        case .urgent: "exclamationmark.triangle.fill"
        case .expired: "xmark.octagon.fill"
        }
    }
}

/// Time left, the exact deadline and a bar. Keeps itself current.
struct RefreshStatusView: View {
    let expiresAt: Date
    var signedAt: Date?

    var body: some View {
        TimelineView(.periodic(from: .now, by: 60)) { timeline in
            let status = RefreshStatus(expiresAt: expiresAt, signedAt: signedAt, now: timeline.date)
            VStack(alignment: .leading, spacing: 5) {
                Label(status.remaining, systemImage: status.level.symbol)
                    .font(.subheadline.weight(.semibold))
                    .foregroundStyle(status.level.color)
                ProgressView(value: status.fraction).tint(status.level.color)
                Text(status.level == .expired
                     ? "Will not open until it is refreshed"
                     : "Refresh before \(expiresAt.formatted(.dateTime.weekday(.abbreviated).day().month(.abbreviated).hour().minute()))")
                    .font(.caption).foregroundStyle(.secondary)
            }
            .accessibilityElement(children: .combine)
        }
    }
}

struct AppIcon: View {
    let image: UIImage?
    let name: String
    var size: CGFloat = 54

    var body: some View {
        Group {
            if let image {
                Image(uiImage: image).resizable().scaledToFill()
            } else {
                Text(name.prefix(1).uppercased())
                    .font(.system(size: size * 0.45, weight: .bold, design: .rounded))
                    .foregroundStyle(.white)
                    .frame(maxWidth: .infinity, maxHeight: .infinity)
                    .background(Color.accentColor.gradient)
            }
        }
        .frame(width: size, height: size)
        .clipShape(RoundedRectangle(cornerRadius: size * 0.225, style: .continuous))
        .accessibilityHidden(true)
    }
}

/// The icon of an app GlassStore installed, read from its saved IPA.
struct ManagedAppIcon: View {
    @EnvironmentObject private var store: StoreModel
    let app: InstalledAppRecord
    var size: CGFloat = 54
    @State private var image: UIImage?

    var body: some View {
        AppIcon(image: image, name: app.name, size: size)
            .task(id: app.originalFile) { image = await store.icon(for: app).flatMap(UIImage.init(data:)) }
    }
}

struct AppCard<Icon: View, Trailing: View>: View {
    let name: String
    let detail: String
    let expiresAt: Date?
    var signedAt: Date?
    @ViewBuilder let icon: Icon
    @ViewBuilder let trailing: Trailing

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            HStack(spacing: 12) {
                icon
                VStack(alignment: .leading, spacing: 2) {
                    Text(name).font(.headline).lineLimit(1)
                    Text(detail).font(.caption).foregroundStyle(.secondary).lineLimit(1)
                }
                Spacer(minLength: 8)
                trailing
            }
            if let expiresAt { RefreshStatusView(expiresAt: expiresAt, signedAt: signedAt) }
        }
        .padding(16)
        .frame(maxWidth: .infinity, alignment: .leading)
        .glassSurface()
        .contentShape(.contextMenuPreview, RoundedRectangle(cornerRadius: GlassMetrics.cardRadius, style: .continuous))
        .contentShape(Rectangle())
    }
}

/// Everything GlassStore keeps about one app, and what can be done with it.
struct AppDetailView: View {
    @EnvironmentObject private var store: StoreModel
    @Environment(\.dismiss) private var dismiss
    let app: InstalledAppRecord
    let onRefresh: () -> Void
    let onGiveCertificate: () -> Void
    @State private var confirmDeleteIPA = false
    @State private var confirmForget = false
    @State private var errorText: String?

    var body: some View {
        NavigationStack {
            Form {
                Section {
                    HStack(spacing: 14) {
                        ManagedAppIcon(app: app, size: 64)
                        VStack(alignment: .leading) {
                            Text(app.name).font(.title3.bold())
                            Text("Version \(app.version)").font(.subheadline).foregroundStyle(.secondary)
                        }
                    }
                    RefreshStatusView(expiresAt: app.expiresAt, signedAt: app.installedAt)
                    Button { dismiss(); onRefresh() } label: { Label("Refresh now", systemImage: "arrow.clockwise") }
                        .disabled(store.installInProgress)
                }
                Section {
                    if let size = store.savedSize(of: app) {
                        LabeledContent("Size", value: size.formatted(.byteCount(style: .file)))
                        if let ipa = store.savedIPA(of: app) {
                            ShareLink(item: ipa, preview: SharePreview(ipa.name)) { Label("Share IPA", systemImage: "square.and.arrow.up") }
                        }
                        Button(role: .destructive) { confirmDeleteIPA = true } label: { Label("Delete saved IPA", systemImage: "trash") }
                            .disabled(store.installInProgress)
                    } else {
                        Text("Deleted").foregroundStyle(.secondary)
                    }
                } header: {
                    Text("Saved IPA")
                } footer: {
                    Text(savedIPANote)
                }
                if app.appKind.isContainer {
                    Section {
                        Button { dismiss(); onGiveCertificate() } label: { Label("Give certificate", systemImage: "key.fill") }
                    } footer: {
                        Text("Opens \(app.name) and hands it your signing certificate, so it can run apps without JIT. Do this again if your certificate changes.")
                    }
                }
                Section("Details") {
                    LabeledContent("Installed", value: app.installedAt.formatted(date: .abbreviated, time: .shortened))
                    LabeledContent("Expires", value: app.expiresAt.formatted(date: .abbreviated, time: .shortened))
                    VStack(alignment: .leading, spacing: 2) {
                        Text("Bundle ID")
                        Text(app.signedBundleID).font(.caption.monospaced()).foregroundStyle(.secondary).textSelection(.enabled)
                    }
                    if app.embedsCertificate == true { LabeledContent("Certificate", value: "Inside the app") }
                }
                Section {
                    Button("Remove from GlassStore", role: .destructive) { confirmForget = true }
                        .disabled(store.installInProgress)
                } footer: {
                    Text("GlassStore stops refreshing this app and deletes its saved IPA. The app stays on your iPhone until it expires.")
                }
            }
            .scrollContentBackground(.hidden)
            .background { GlassBackdrop() }
            .navigationTitle(app.name)
            .navigationBarTitleDisplayMode(.inline)
            .toolbar { ToolbarItem(placement: .confirmationAction) { Button("Done") { dismiss() } } }
            .confirmationDialog("Delete the saved IPA of \(app.name)?", isPresented: $confirmDeleteIPA, titleVisibility: .visible) {
                Button("Delete IPA", role: .destructive) { attempt { try store.deleteIPA(of: app) } }
            } message: { Text(savedIPANote) }
            .confirmationDialog("Remove \(app.name) from GlassStore?", isPresented: $confirmForget, titleVisibility: .visible) {
                Button("Remove", role: .destructive) { attempt { try store.forget(app); dismiss() } }
            }
            .alert("Something went wrong", isPresented: Binding(get: { errorText != nil }, set: { if !$0 { errorText = nil } })) {
                Button("OK", role: .cancel) {}
            } message: { Text(errorText ?? "") }
        }
    }

    private var savedIPANote: String {
        store.canDownloadAgain(app)
            ? "GlassStore signs this file again at every refresh. Without it, the app is downloaded again."
            : "GlassStore signs this file again at every refresh. Without it, you have to pick the IPA again to refresh the app."
    }

    private func attempt(_ work: () throws -> Void) {
        do { try work() } catch { errorText = error.localizedDescription }
    }
}

/// Shown before installing an app that can use the signing certificate.
struct InstallOptionsView: View {
    @Environment(\.dismiss) private var dismiss
    let pending: PendingInstall
    /// Another app already answers the link a container takes its certificate from.
    let anotherContainer: Bool
    let onInstall: (_ certificate: Bool) -> Void
    @State private var certificate = true

    private var package: PackageInfo { pending.package }

    var body: some View {
        NavigationStack {
            Form {
                Section {
                    HStack(spacing: 14) {
                        AppIcon(image: PackageInfo.icon(in: pending.file).flatMap(UIImage.init(data:)), name: package.name, size: 60)
                        VStack(alignment: .leading, spacing: 2) {
                            Text(package.name).font(.title3.bold())
                            Text("Version \(package.version)").font(.subheadline).foregroundStyle(.secondary)
                            Label("\(detected) detected", systemImage: "checkmark.seal.fill").font(.caption.bold()).foregroundStyle(.green)
                        }
                    }
                }
                Section {
                    Toggle(package.kind.isContainer ? "Give it my certificate" : "Put my certificate inside", isOn: $certificate)
                } footer: {
                    VStack(alignment: .leading, spacing: 8) {
                        Text(explanation)
                        Text("The certificate includes your private signing key. Only share it with an app you trust.")
                        if package.kind.isContainer, anotherContainer {
                            Text("Another LiveContainer app is already installed. iOS may open that one instead; if it does, import the certificate in \(package.name)’s own settings.")
                        }
                    }
                }
                if package.extensionCount > 0 {
                    Section { LabeledContent("Extensions", value: "\(package.extensionCount)") } footer: {
                        Text("All of them are signed with the app and use no extra App IDs.")
                    }
                }
            }
            .navigationTitle("Install")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) { Button("Cancel") { dismiss() } }
                ToolbarItem(placement: .confirmationAction) { Button("Install") { onInstall(certificate); dismiss() } }
            }
        }
        .presentationDetents([.medium, .large])
    }

    private var detected: String {
        package.containsSideStore && !package.kind.isStore ? "\(package.kind.title) + SideStore" : package.kind.title
    }

    private var explanation: String {
        var parts: [String] = []
        if package.canEmbedCertificate {
            parts.append("\(package.kind.isStore ? package.name : "The SideStore inside") then signs with the same certificate as GlassStore instead of replacing it, which would stop your other apps.")
        }
        if package.kind.isContainer {
            parts.append("\(package.name) uses it to run apps without JIT. It accepts a certificate only through a link, so GlassStore opens it once it is installed.")
        }
        return parts.joined(separator: " ")
    }
}
