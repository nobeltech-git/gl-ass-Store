import Foundation
@preconcurrency import NetworkExtension
import Combine

enum TunnelState: Equatable, Sendable {
    case unavailable(String)
    case disconnected
    case connecting
    case connected
    case failed(String)

    var label: String {
        switch self {
        case .unavailable(let reason): reason
        case .disconnected: "Not running"
        case .connecting: "Connecting…"
        case .connected: "Running on 127.0.0.1"
        case .failed(let reason): "Failed: \(reason)"
        }
    }

    var isConnected: Bool { self == .connected }
}

/// The loopback tunnel sideloading needs in order to talk to `installd`.
///
/// ## Reality check
///
/// A real tunnel is a **Network Extension** (`NEPacketTunnelProvider`) that
/// ships as a second app-extension target and needs the
/// `com.apple.developer.networking.networkextension` entitlement with
/// `packet-tunnel-provider`. Free Apple IDs cannot sign that entitlement;
/// SideStore distributes its app with it via their own signing service.
///
/// So this class does the honest thing: it manages a real
/// `NETunnelProviderManager` profile and starts/stops it when one exists, and
/// otherwise reports a precise reason instead of pretending to be connected.
/// Add the extension target + entitlement and this becomes live without changes
/// to the UI or the calling code.
/// `NETunnelProviderManager` is not marked `Sendable`, but the continuation
/// hand-off below is safe: the array is only created in the completion handler
/// and consumed on the main actor after the continuation resumes.
private struct TunnelManagersBox: @unchecked Sendable {
    let managers: [NETunnelProviderManager]
}

@MainActor
final class TunnelManager: ObservableObject {
    @Published private(set) var state: TunnelState = .unavailable("Not configured")
    private var manager: NETunnelProviderManager?

    private var providerBundleIdentifier: String {
        (Bundle.main.bundleIdentifier ?? "com.illia.glassstore") + ".tunnel"
    }

    func refresh() async {
        do {
            let managers = try await Self.loadManagers()
            let match = managers.first { manager in
                (manager.protocolConfiguration as? NETunnelProviderProtocol)?
                    .providerBundleIdentifier == providerBundleIdentifier
            }

            guard let match else {
                manager = nil
                state = .unavailable("No tunnel profile yet — needs the Network Extension target.")
                return
            }

            manager = match
            sync()
        } catch {
            state = .failed(error.localizedDescription)
        }
    }

    func start() async {
        guard let manager else {
            state = .unavailable("No tunnel profile yet — needs the Network Extension target.")
            return
        }
        do {
            try manager.connection.startVPNTunnel()
            state = .connecting
        } catch {
            state = .failed(error.localizedDescription)
        }
    }

    func stop() {
        manager?.connection.stopVPNTunnel()
        state = .disconnected
    }

    private func sync() {
        guard let status = manager?.connection.status else {
            state = .disconnected
            return
        }
        switch status {
        case .connected: state = .connected
        case .connecting, .reasserting: state = .connecting
        case .disconnecting: state = .disconnected
        case .invalid: state = .unavailable("Tunnel profile is invalid")
        case .disconnected: state = .disconnected
        @unknown default: state = .disconnected
        }
    }

    private static func loadManagers() async throws -> [NETunnelProviderManager] {
        let box: TunnelManagersBox = try await withCheckedThrowingContinuation { continuation in
            NETunnelProviderManager.loadAllFromPreferences { managers, error in
                if let error {
                    continuation.resume(throwing: error)
                } else {
                    continuation.resume(returning: TunnelManagersBox(managers: managers ?? []))
                }
            }
        }
        return box.managers
    }
}
