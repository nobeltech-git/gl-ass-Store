import SwiftUI
import UIKit

enum AppTab: Hashable, CaseIterable {
    case home, sources, settings

    var title: String {
        switch self {
        case .home: "Home"
        case .sources: "Sources"
        case .settings: "Settings"
        }
    }

    var symbol: String {
        switch self {
        case .home: "house.fill"
        case .sources: "square.grid.2x2.fill"
        case .settings: "gearshape.fill"
        }
    }
}

/// What sits above the tab bar, like the player in Music: the install that is running,
/// or else the app that has to be refreshed first.
struct MiniBar: View {
    @EnvironmentObject private var store: StoreModel
    @EnvironmentObject private var flow: InstallFlow

    private enum Next {
        case glassStore(Date), app(InstalledAppRecord)

        var expiry: Date {
            switch self {
            case .glassStore(let date): date
            case .app(let app): app.expiresAt
            }
        }
    }

    private var next: Next? {
        let apps = store.managedApps.map(Next.app)
        return (apps + (CurrentAppProfile.expiration.map { [.glassStore($0)] } ?? [])).min { $0.expiry < $1.expiry }
    }

    var body: some View {
        HStack(spacing: 12) {
            if let success = store.success, !store.installInProgress {
                Image(systemName: "checkmark.circle.fill").font(.title2).foregroundStyle(.green).frame(width: 32, height: 32)
                Text(success).font(.subheadline.weight(.medium)).lineLimit(1)
                Spacer(minLength: 4)
            } else if store.installInProgress {
                ProgressView(value: store.installationProgress).progressViewStyle(.circular).frame(width: 32, height: 32)
                Text(store.installationMessage).font(.subheadline.weight(.medium)).lineLimit(1)
                Spacer(minLength: 4)
                if store.installationProgress > 0 {
                    Text(store.installationProgress, format: .percent.precision(.fractionLength(0)))
                        .font(.caption.monospacedDigit()).foregroundStyle(.secondary)
                }
            } else {
                let next = next
                if case .app(let app) = next { ManagedAppIcon(app: app, size: 32) } else { logo }
                TimelineView(.periodic(from: .now, by: 60)) { timeline in
                    let status = next.map { RefreshStatus(expiresAt: $0.expiry, now: timeline.date) }
                    VStack(alignment: .leading, spacing: 0) {
                        Text(title(next)).font(.subheadline.weight(.medium)).lineLimit(1)
                        Text(status?.remaining ?? "Tap + to install an IPA").font(.caption)
                            .foregroundStyle(status.map { $0.level == .fresh ? Color.secondary : $0.level.color } ?? .secondary).lineLimit(1)
                    }
                }
                Spacer(minLength: 4)
                if let next {
                    button("arrow.clockwise", "Refresh \(title(next))") {
                        if case .app(let app) = next { flow.refresh(app) } else { flow.refreshGlassStore() }
                    }
                }
                button("plus", "Install IPA") { flow.importIPA() }
            }
        }
        .foregroundStyle(.primary)
        .animation(.easeInOut(duration: 0.25), value: store.installInProgress)
        .animation(.easeInOut(duration: 0.25), value: store.success)
        .padding(.horizontal, 14)
        .contentShape(Rectangle())
        .onTapGesture { flow.tab = .home }
    }

    private var logo: some View {
        Image("Logo").resizable().frame(width: 32, height: 32).clipShape(Circle()).accessibilityHidden(true)
    }

    private func title(_ next: Next?) -> String { if case .app(let app) = next { app.name } else { "GlassStore" } }

    private func button(_ symbol: String, _ label: String, action: @escaping () -> Void) -> some View {
        Button(action: action) { Image(systemName: symbol).font(.body.weight(.semibold)).frame(width: 36, height: 36).contentShape(Rectangle()) }
            .buttonStyle(.plain).disabled(flow.isBusy).accessibilityLabel(label)
    }
}

/// The bar from before Liquid Glass, for older iOS and for when glass is off.
struct ClassicBar: View {
    @Binding var tab: AppTab

    var body: some View {
        VStack(spacing: 8) {
            MiniBar()
                .frame(height: 52)
                .background(Color(.secondarySystemBackground), in: RoundedRectangle(cornerRadius: 14, style: .continuous))
                .overlay { RoundedRectangle(cornerRadius: 14, style: .continuous).strokeBorder(Color(.separator).opacity(0.6)) }
                .padding(.horizontal, 12)
            HStack {
                ForEach(AppTab.allCases, id: \.self) { item in
                    Button {
                        if tab != item { UISelectionFeedbackGenerator().selectionChanged() }
                        tab = item
                    } label: {
                        VStack(spacing: 3) {
                            Image(systemName: item.symbol).font(.system(size: 22)).frame(height: 26)
                            Text(item.title).font(.caption2.weight(.medium))
                        }
                        .foregroundStyle(tab == item ? AnyShapeStyle(.tint) : AnyShapeStyle(.secondary))
                        .frame(maxWidth: .infinity).contentShape(Rectangle())
                    }
                    .buttonStyle(.plain)
                    .accessibilityAddTraits(tab == item ? .isSelected : [])
                }
            }
        }
        .padding(.top, 8).padding(.bottom, 4)
        .background { Color(.systemBackground).ignoresSafeArea(edges: .bottom) }
        .overlay(alignment: .top) { Divider() }
    }
}
