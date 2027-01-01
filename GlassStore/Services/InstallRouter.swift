import Foundation
import UIKit

/// Talks to other apps through their links.
@MainActor
enum InstallRouter {
    static func canOpen(_ scheme: String) -> Bool {
        guard let url = URL(string: "\(scheme)://") else { return false }
        return UIApplication.shared.canOpenURL(url)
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
}
