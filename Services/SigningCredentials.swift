import Foundation
import Security

enum SigningError: LocalizedError {
    case message(String)

    var errorDescription: String? {
        switch self { case .message(let text): text }
    }
}

struct SigningCredentials: Codable, Sendable {
    let certificate: Data
    let profile: Data
    let password: String
    let name: String
    var bundleIdentifierOverride: String? = nil

    /// Reads profile metadata only. Zsign performs the actual CMS/signing work.
    func profileMetadata() throws -> [String: Any] {
        let start = Data("<?xml".utf8)
        let end = Data("</plist>".utf8)
        guard let first = profile.range(of: start),
              let last = profile.range(of: end, in: first.lowerBound..<profile.endIndex),
              let plist = try PropertyListSerialization.propertyList(
                from: profile.subdata(in: first.lowerBound..<last.upperBound), format: nil
              ) as? [String: Any] else {
            throw SigningError.message("Choose a valid Apple .mobileprovision file.")
        }
        return plist
    }

    func validate(bundleIdentifier: String? = nil) throws {
        var items: CFArray?
        let status = SecPKCS12Import(certificate as CFData, [
            kSecImportExportPassphrase as String: password
        ] as CFDictionary, &items)
        guard status == errSecSuccess,
              let imported = items as? [[String: Any]],
              let item = imported.first,
              let identityValue = item[kSecImportItemIdentity as String],
              CFGetTypeID(identityValue as CFTypeRef) == SecIdentityGetTypeID() else {
            throw SigningError.message("The .p12 certificate could not be opened. Check its password and that it includes a private key.")
        }
        let identity = identityValue as! SecIdentity
        var certificateRef: SecCertificate?
        guard SecIdentityCopyCertificate(identity, &certificateRef) == errSecSuccess,
              let certificateRef else {
            throw SigningError.message("The .p12 does not contain a signing certificate.")
        }

        let metadata = try profileMetadata()
        guard let expiry = metadata["ExpirationDate"] as? Date, expiry > Date() else {
            throw SigningError.message("This provisioning profile has expired or has no expiration date.")
        }
        let certificateData = SecCertificateCopyData(certificateRef) as Data
        guard let certificates = metadata["DeveloperCertificates"] as? [Data],
              certificates.contains(certificateData) else {
            throw SigningError.message("The provisioning profile does not include this signing certificate.")
        }
        if let bundleIdentifier {
            guard let entitlements = metadata["Entitlements"] as? [String: Any],
                  let applicationID = entitlements["application-identifier"] as? String,
                  let separator = applicationID.firstIndex(of: ".") else {
                throw SigningError.message("The profile is missing its application identifier.")
            }
            let allowed = String(applicationID[applicationID.index(after: separator)...])
            let matches = allowed == bundleIdentifier
                || (allowed.hasSuffix("*") && bundleIdentifier.hasPrefix(String(allowed.dropLast())))
            guard matches else {
                throw SigningError.message("This profile allows \(allowed), but the app is \(bundleIdentifier). Import a matching or wildcard profile.")
            }
        }
    }
}

enum SigningCredentialStore {
    private static let account = "localSigningCredentials"

    static func load() -> SigningCredentials? {
        guard let data = Keychain.load(account: account) else { return nil }
        return try? JSONDecoder().decode(SigningCredentials.self, from: data)
    }

    static func save(_ credentials: SigningCredentials) throws {
        try credentials.validate()
        try Keychain.save(JSONEncoder().encode(credentials), account: account)
    }

    static func clear() { Keychain.delete(account: account) }

    static func readFile(_ url: URL) throws -> Data {
        let scoped = url.startAccessingSecurityScopedResource()
        defer { if scoped { url.stopAccessingSecurityScopedResource() } }
        let size = try url.resourceValues(forKeys: [.fileSizeKey]).fileSize ?? 0
        guard size <= 10 * 1024 * 1024 else {
            throw SigningError.message("Signing credential files must be smaller than 10 MB.")
        }
        return try Data(contentsOf: url)
    }
}
