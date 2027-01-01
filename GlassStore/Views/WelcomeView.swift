import SwiftUI

/// The first-run setup. Also opens when an install needs a step that is still missing.
/// Its pages are pushed like those of Settings, so they slide and can be swiped back.
struct WelcomeView: View {
    static let doneKey = "setupDone"

    private enum Step: Int, CaseIterable, Hashable { case welcome, vpn, pairing, appleID, done }

    @EnvironmentObject private var store: StoreModel
    @Environment(\.dismiss) private var dismiss
    @AppStorage(Self.doneKey) private var done = false
    @AppStorage(GlassSetting.key) private var glassOn = true
    @State private var path: [Step] = []

    private var step: Step { path.last ?? .welcome }

    var body: some View {
        VStack(spacing: 0) {
            NavigationStack(path: $path) {
                page(.welcome).navigationDestination(for: Step.self) { page($0) }
            }
            footer
        }
        .onAppear {
            // Someone who has been here goes on where something is missing.
            guard done, path.isEmpty else { return }
            let target: Step = !store.isPaired ? .vpn : store.isSigningReady ? .done : .appleID
            var still = Transaction()
            still.disablesAnimations = true
            withTransaction(still) { path = Step.allCases.filter { $0 != .welcome && $0.rawValue <= target.rawValue } }
        }
    }

    private func page(_ step: Step) -> some View {
        Group {
            switch step {
            case .welcome: welcome
            case .vpn: VPNView()
            case .pairing: PairingView()
            case .appleID: AppleSigningView()
            case .done: ready
            }
        }
        .toolbar {
            ToolbarItem(placement: .navigationBarTrailing) { if step != .done { Button("Skip") { finish() } } }
                .glass(glassOn)
        }
    }

    private var welcome: some View {
        ScrollView {
            VStack(spacing: 22) {
                Image("Logo").resizable().frame(width: 120, height: 120).clipShape(Circle()).padding(.top, 8)
                Text("Welcome to GlassStore").font(.largeTitle.bold()).multilineTextAlignment(.center)
                Text("Install and refresh apps on this iPhone with your own Apple ID.").font(.title3).foregroundStyle(.secondary).multilineTextAlignment(.center)
                VStack(alignment: .leading, spacing: 18) {
                    point("network", "Turn on a VPN", "LocalDevVPN or WireGuard")
                    point("link", "Pair this iPhone", LocalPairing.isSupported ? "With a code, no file needed" : "With a pairing file")
                    point("person.crop.circle.fill", "Sign in with your Apple ID", "To sign your apps")
                }
                .padding(20).frame(maxWidth: .infinity, alignment: .leading).glassSurface()
                BetaNote().font(.footnote).foregroundStyle(.secondary).multilineTextAlignment(.center)
            }
            .padding(.horizontal, 24).padding(.bottom, 24)
        }
        .glassStoreBackground()
        .navigationBarTitleDisplayMode(.inline)
    }

    private func point(_ symbol: String, _ title: String, _ detail: String) -> some View {
        HStack(spacing: 14) {
            Image(systemName: symbol).font(.title2).foregroundStyle(.tint).frame(width: 34)
            VStack(alignment: .leading, spacing: 1) {
                Text(title).font(.headline)
                Text(detail).font(.subheadline).foregroundStyle(.secondary)
            }
        }
        .accessibilityElement(children: .combine)
    }

    private var ready: some View {
        ScrollView {
            VStack(spacing: 18) {
                let complete = store.onDeviceSetupComplete
                Image(systemName: complete ? "checkmark.circle.fill" : "exclamationmark.circle.fill")
                    .font(.system(size: 84)).foregroundStyle(complete ? .green : .orange).padding(.top, 48)
                Text(complete ? "You’re all set" : "Almost there").font(.largeTitle.bold())
                Text(complete ? "Keep the VPN on when you install or refresh apps." : "GlassStore asks again when you install an app.")
                    .foregroundStyle(.secondary).multilineTextAlignment(.center)
                VStack(alignment: .leading, spacing: 16) {
                    check("iPhone paired", store.isPaired, .pairing)
                    check("Signed in with Apple ID", store.isSigningReady, .appleID)
                    Divider()
                    ReminderToggle()
                }
                .padding(20).glassSurface()
            }
            .padding(.horizontal, 24)
        }
        .glassStoreBackground()
        .navigationBarTitleDisplayMode(.inline)
    }

    /// Goes back to the step when it is still missing.
    private func check(_ title: String, _ complete: Bool, _ step: Step) -> some View {
        HStack {
            Label { Text(title) } icon: {
                Image(systemName: complete ? "checkmark.circle.fill" : "circle").foregroundStyle(complete ? Color.green : .secondary)
            }
            Spacer()
            if !complete { Button("Set up") { path = path.filter { $0.rawValue <= step.rawValue } } }
        }
    }

    private var footer: some View {
        VStack(spacing: 14) {
            HStack(spacing: 7) {
                ForEach(Step.allCases, id: \.self) { item in
                    Capsule().fill(item == step ? AnyShapeStyle(.tint) : AnyShapeStyle(Color(.systemFill)))
                        .frame(width: item == step ? 22 : 7, height: 7)
                }
            }
            .animation(.easeInOut(duration: 0.3), value: step)
            .accessibilityElement()
            .accessibilityLabel("Step \(step.rawValue + 1) of \(Step.allCases.count)")
            Button { advance() } label: {
                Text(step == .welcome ? "Get started" : step == .done ? "Done" : "Continue").font(.headline).frame(maxWidth: .infinity)
            }
            .prominentActionButton()
            .controlSize(.large)
        }
        .padding(.horizontal, 24).padding(.vertical, 12)
        .background { GlassBackdrop().ignoresSafeArea(edges: .bottom) }
    }

    private func advance() {
        guard let next = Step(rawValue: step.rawValue + 1) else { return finish() }
        path.append(next)
    }

    private func finish() {
        done = true
        dismiss()
    }
}

/// Turns the reminders on once iOS allows notifications.
struct ReminderToggle: View {
    @EnvironmentObject private var store: StoreModel
    @AppStorage(ExpiryReminder.key) private var isOn = false
    @State private var refused = false

    var body: some View {
        VStack(alignment: .leading, spacing: 4) {
            Toggle("Remind me before apps expire", isOn: Binding(get: { isOn }, set: { change($0) }))
            if refused { Text("Allow notifications for GlassStore in the Settings app first.").font(.caption).foregroundStyle(.orange) }
        }
    }

    private func change(_ on: Bool) {
        Task {
            refused = false
            if on, !(await ExpiryReminder.allow()) { refused = true }
            isOn = on && !refused
            ExpiryReminder.plan(for: store.managedApps)
        }
    }
}

struct BetaNote: View {
    var body: some View {
        Text(StoreModel.usesLockdownPairing
             ? "GlassStore opens on iOS 16 and later, but on this iOS version it may not work."
             : "GlassStore is for iOS 16 and later. It may not work on every iPhone.")
    }
}
