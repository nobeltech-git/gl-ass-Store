import SwiftUI
import UIKit

/// The first-run setup. Also opens when an install needs a step that is still missing.
struct WelcomeView: View {
    static let doneKey = "setupDone"

    private enum Step: Int, CaseIterable { case welcome, vpn, pairing, appleID, done }

    @EnvironmentObject private var store: StoreModel
    @Environment(\.dismiss) private var dismiss
    @AppStorage(Self.doneKey) private var done = false
    @State private var step = Step.welcome

    var body: some View {
        NavigationStack {
            page
                .safeAreaInset(edge: .bottom) { buttons }
                .toolbar {
                    ToolbarItem(placement: .cancellationAction) { if step != .done { Button("Skip") { finish() } } }
                }
        }
        .onAppear {
            // Someone who has been here goes on where something is missing.
            if done { step = !store.isPaired ? .vpn : store.isSigningReady ? .done : .appleID }
        }
    }

    @ViewBuilder
    private var page: some View {
        switch step {
        case .welcome: welcome
        case .vpn: VPNView()
        case .pairing: PairingView()
        case .appleID: AppleSigningView()
        case .done: ready
        }
    }

    private var welcome: some View {
        ScrollView {
            VStack(spacing: 22) {
                Image("Logo").resizable().frame(width: 120, height: 120).clipShape(Circle()).padding(.top, 24)
                Text("Welcome to GlassStore").font(.largeTitle.bold()).multilineTextAlignment(.center)
                Text("Install and refresh apps on this iPhone with your own Apple ID.").font(.title3).foregroundStyle(.secondary).multilineTextAlignment(.center)
                VStack(alignment: .leading, spacing: 18) {
                    point("network", "Turn on a VPN", "LocalDevVPN or WireGuard")
                    point("link", "Pair this iPhone", LocalPairing.isSupported ? "With a code, no file needed" : "With a pairing file")
                    point("person.crop.circle.fill", "Sign in with your Apple ID", "To sign your apps")
                }
                .padding(20).frame(maxWidth: .infinity, alignment: .leading).glassSurface()
                BetaNote().font(.footnote).foregroundStyle(.secondary)
            }
            .padding(.horizontal, 24)
        }
        .glassStoreBackground()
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
        VStack(spacing: 18) {
            let complete = store.onDeviceSetupComplete
            Image(systemName: complete ? "checkmark.circle.fill" : "exclamationmark.circle.fill")
                .font(.system(size: 84)).foregroundStyle(complete ? .green : .orange)
            Text(complete ? "You’re all set" : "Almost there").font(.largeTitle.bold())
            Text(complete ? "Keep the VPN on when you install or refresh apps." : missing).foregroundStyle(.secondary).multilineTextAlignment(.center)
        }
        .padding(24).frame(maxWidth: .infinity, maxHeight: .infinity)
        .glassStoreBackground()
    }

    private var missing: String {
        let steps = [store.isPaired ? nil : "pair this iPhone", store.isSigningReady ? nil : "sign in with your Apple ID"].compactMap { $0 }
        return "You still have to \(steps.joined(separator: " and ")). GlassStore asks again when you install an app, or go back now."
    }

    private var buttons: some View {
        HStack(spacing: 12) {
            if step != .welcome {
                Button { move(-1) } label: { Text("Back").frame(maxWidth: .infinity) }.glassActionButton()
            }
            Button { step == .done ? finish() : move(1) } label: {
                Text(step == .welcome ? "Get started" : step == .done ? "Done" : "Continue").frame(maxWidth: .infinity)
            }
            .prominentActionButton()
        }
        .controlSize(.large)
        .padding(.horizontal, 24).padding(.vertical, 12)
        .background(.bar)
    }

    private func move(_ by: Int) { withAnimation { step = Step(rawValue: step.rawValue + by) ?? step } }

    private func finish() {
        done = true
        dismiss()
    }
}

struct BetaNote: View {
    var body: some View {
        Text(StoreModel.usesLockdownPairing
             ? "GlassStore is a beta. It opens on iOS 16 and later, but on this iOS version it may not work."
             : "GlassStore is a beta for iOS 16 and later. It may not work on every iPhone.")
    }
}
