import Foundation

/// A lockdown pairing record. Produced once by a computer
/// (`jitterbugpair` / `ilibswift`) and then imported here.
///
/// The record is signed with Apple's lockdown key pair, so it cannot be minted
/// on the phone — that is the one step that needs a desktop.
struct PairingRecord: Sendable, Equatable {
    let hostID: String
    let systemBUID: String
    let deviceCertificate: Data
    let hostCertificate: Data
    let hostPrivateKey: Data
    let rootCertificate: Data

    var shortHostID: String {
        String(hostID.prefix(8))
    }
}

enum PairingError: LocalizedError, Equatable {
    case notAPlist
    case missingKeys([String])
    case noRecord

    var errorDescription: String? {
        switch self {
        case .noRecord:
            "Import a pairing record before exporting it."
        case .notAPlist:
            "That is not a pairing record. Expected the XML from a .mobiledevicepairing file."
        case .missingKeys(let keys):
            "Pairing record is missing \(keys.joined(separator: ", "))."
        }
    }
}

enum PairingStore {
    private static let account = "pairing"
    private static let requiredKeys = [
        "HostID", "SystemBUID", "DeviceCertificate",
        "HostCertificate", "HostPrivateKey", "RootCertificate"
    ]

    /// Imports a pairing record pasted as XML text.
    static func save(plistText: String) throws -> PairingRecord {
        guard let data = plistText.data(using: .utf8) else { throw PairingError.notAPlist }
        let record = try parse(data)
        try Keychain.save(data, account: account)
        return record
    }

    /// Imports a `.mobiledevicepairing` file picked with the document browser.
    static func save(fileURL: URL) throws -> PairingRecord {
        let scoped = fileURL.startAccessingSecurityScopedResource()
        defer { if scoped { fileURL.stopAccessingSecurityScopedResource() } }

        let data = try Data(contentsOf: fileURL)
        let record = try parse(data)
        try Keychain.save(data, account: account)
        return record
    }

    static func load() -> PairingRecord? {
        guard let data = Keychain.load(account: account) else { return nil }
        return try? parse(data)
    }

    static func clear() {
        Keychain.delete(account: account)
    }

    /// Return the original bytes, preserving optional lockdown fields too.
    static func exportData() throws -> Data {
        guard let data = Keychain.load(account: account) else { throw PairingError.noRecord }
        _ = try parse(data)
        return data
    }

    private static func parse(_ data: Data) throws -> PairingRecord {
        guard let plist = try? PropertyListSerialization.propertyList(
            from: data,
            options: [],
            format: nil
        ) as? [String: Any] else {
            throw PairingError.notAPlist
        }

        let missing = requiredKeys.filter { plist[$0] == nil }
        guard missing.isEmpty else { throw PairingError.missingKeys(missing) }

        guard let hostID = plist["HostID"] as? String,
              let systemBUID = plist["SystemBUID"] as? String,
              let deviceCertificate = plist["DeviceCertificate"] as? Data,
              let hostCertificate = plist["HostCertificate"] as? Data,
              let hostPrivateKey = plist["HostPrivateKey"] as? Data,
              let rootCertificate = plist["RootCertificate"] as? Data else {
            throw PairingError.notAPlist
        }

        return PairingRecord(
            hostID: hostID,
            systemBUID: systemBUID,
            deviceCertificate: deviceCertificate,
            hostCertificate: hostCertificate,
            hostPrivateKey: hostPrivateKey,
            rootCertificate: rootCertificate
        )
    }
}
