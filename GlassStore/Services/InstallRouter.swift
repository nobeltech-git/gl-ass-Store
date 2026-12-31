import Foundation
import UIKit

/// Where an install is handed off to.
///
/// This is the part of the app that genuinely works end to end today: instead
/// of reimplementing Apple's signing (which needs anisette + pairing + a
/// stitched-entitlement re-signer), we ask an installed tool to do it.
///
/// - LiveContainer installs and runs the IPA without a certificate at all.
/// - SideStore / AltStore sign the IPA with the user's Apple ID and install it.
///
/// All three expose an `install?url=` URL scheme, so the hand-off is a single
/// `open` call and needs no private API.
enum InstallTarget: String, CaseIterable, Identifiable, Sendable {
    case glassStore
    case liveContainer
    case sideStore
    case altStore
    case browser

    var id: String { rawValue }

    var title: String {
        switch self {
        case .glassStore: "GlassStore · Apple ID"
        case .liveContainer: "LiveContainer"
        case .sideStore: "SideStore"
        case .altStore: "AltStore"
        case .browser: "Download in Safari"
        }
    }

    var detail: String {
        switch self {
        case .glassStore: "Signs and installs on this device using your Apple ID, remote pairing and local VPN"
        case .liveContainer: "Runs unsigned apps inside a container"
        case .sideStore: "Signs with your Apple ID, refreshes itself"
        case .altStore: "Signs with your Apple ID"
        case .browser: "Save the .ipa and install it manually"
        }
    }

    var scheme: String? {
        switch self {
        case .glassStore: nil
        case .liveContainer: "livecontainer"
        case .sideStore: "sidestore"
        case .altStore: "altstore"
        case .browser: nil
        }
    }

    var symbol: String {
        switch self {
        case .glassStore: "signature"
        case .liveContainer: "shippingbox.fill"
        case .sideStore: "arrow.triangle.2.circlepath"
        case .altStore: "arrow.down.app.fill"
        case .browser: "safari.fill"
        }
    }
}

enum InstallRouteError: LocalizedError {
    case noDownloadURL
    case targetNotInstalled(InstallTarget)
    case badURL

    var errorDescription: String? {
        switch self {
        case .noDownloadURL:
            "This version has no download URL in its source."
        case .targetNotInstalled(let target):
            "\(target.title) is not installed, or the system blocked opening it."
        case .badURL:
            "Could not build the install URL."
        }
    }
}

@MainActor
enum InstallRouter {
    static func canOpen(_ scheme: String) -> Bool {
        guard let url = URL(string: "\(scheme)://") else { return false }
        return UIApplication.shared.canOpenURL(url)
    }

    /// Targets that are actually installed, plus the Safari fallback.
    static func availableTargets() -> [InstallTarget] {
        InstallTarget.allCases.filter { target in
            guard let scheme = target.scheme else { return true }
            return canOpen(scheme)
        }
    }

    static func preferredTarget() -> InstallTarget {
        let available = availableTargets()
        return available.first { $0 != .browser } ?? .browser
    }

    /// Hands a container app the certificate it signs its apps with. LiveContainer
    /// and KyakContainer take it only through this link, never from their IPA.
    static func giveCertificate(_ p12: Data, password: String) async -> Bool {
        guard let url = certificateLink(p12, password: password) else { return false }
        return await UIApplication.shared.open(url)
    }

    nonisolated static func certificateLink(_ p12: Data, password: String) -> URL? {
        let plain = CharacterSet(charactersIn: "abcdefghijklmnopqrstuvwxyzABCDEFGHIJKLMNOPQRSTUVWXYZ0123456789")
        guard let certificate = p12.base64EncodedString().addingPercentEncoding(withAllowedCharacters: plain),
              let password = password.addingPercentEncoding(withAllowedCharacters: plain) else { return nil }
        return URL(string: "livecontainer://certificate?cert=\(certificate)&password=\(password)")
    }

    static func install(
        app: StoreApp,
        version: StoreVersion,
        using target: InstallTarget
    ) async throws {
        guard let download = version.downloadURL else { throw InstallRouteError.noDownloadURL }
        guard target != .glassStore else {
            throw DeviceInstallError.setup("Use the built-in GlassStore installation workflow.")
        }

        guard let scheme = target.scheme else {
            guard await UIApplication.shared.open(download) else { throw InstallRouteError.badURL }
            return
        }

        let encoded = download.absoluteString
            .addingPercentEncoding(withAllowedCharacters: .alphanumerics) ?? ""
        guard let url = URL(string: "\(scheme)://install?url=\(encoded)") else {
            throw InstallRouteError.badURL
        }

        let opened = await UIApplication.shared.open(url)
        guard opened else { throw InstallRouteError.targetNotInstalled(target) }
    }
}
