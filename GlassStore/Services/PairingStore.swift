import Foundation
import CryptoKit

/// Imported trust credentials. Modern installation uses remote pairing;
/// legacy lockdown records remain importable and exportable.
struct PairingRecord: Sendable, Equatable {
    enum Format: String, Sendable { case lockdown, remote }
    let hostID: String
    let format: Format
    let deviceUDID: String?

    var shortHostID: String {
        String(hostID.prefix(8))
    }
}

enum PairingError: LocalizedError, Equatable {
    case notAPlist
    case missingKeys([String])
    case noRecord
    case invalidRemote(String)

    var errorDescription: String? {
        switch self {
        case .noRecord:
            "Import a pairing record before exporting it."
        case .invalidRemote(let reason):
            "Remote pairing file is not valid: \(reason)."
        case .notAPlist:
            "Expected a remote pairing .plist or a legacy .mobiledevicepairing record with valid keys."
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
        try save(Data(plistText.utf8))
    }

    static func save(_ data: Data) throws -> PairingRecord {
        let record = try parse(data)
        try Keychain.save(data, account: account)
        return record
    }

    /// Imports a `.mobiledevicepairing` file picked with the document browser.
    static func save(fileURL: URL) throws -> PairingRecord {
        let scoped = fileURL.startAccessingSecurityScopedResource()
        defer { if scoped { fileURL.stopAccessingSecurityScopedResource() } }

        guard (try fileURL.resourceValues(forKeys: [.fileSizeKey])).fileSize ?? 0 <= 1024 * 1024 else { throw PairingError.notAPlist }
        return try save(Data(contentsOf: fileURL))
    }

    static func load() -> PairingRecord? {
        guard let data = Keychain.load(account: account) else { return nil }
        return try? parse(data)
    }

    /// The device a lockdown pairing file is for, or nil for any other data.
    static func lockdownUDID(in data: Data) -> String? {
        guard let record = try? parse(data), record.format == .lockdown else { return nil }
        return record.deviceUDID ?? ""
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

    /// Remote pairing can rotate/update its session credentials. Merge them
    /// without discarding helper metadata or overwriting a newly imported file.
    static func updateRemoteSession(_ updated: Data, original: Data, deviceUDID: String) throws {
        guard Keychain.load(account: account) == original,
              var plist = try PropertyListSerialization.propertyList(from: original, format: nil) as? [String: Any],
              let changes = try PropertyListSerialization.propertyList(from: updated, format: nil) as? [String: Any] else {
            throw SigningError.message("The pairing file changed during connection. Try connecting again.")
        }
        for (key, value) in changes { plist[key] = value }
        plist["DeviceUDID"] = deviceUDID
        let data = try PropertyListSerialization.data(fromPropertyList: plist, format: .xml, options: 0)
        guard try parse(data).format == .remote else { throw PairingError.notAPlist }
        try Keychain.save(data, account: account)
    }

    private static func parse(_ data: Data) throws -> PairingRecord {
        guard let plist = try? PropertyListSerialization.propertyList(
            from: data,
            options: [],
            format: nil
        ) as? [String: Any] else {
            throw PairingError.notAPlist
        }

        if plist["identifier"] != nil || plist["private_key"] != nil {
            guard let identifier = plist["identifier"] as? String, !identifier.isEmpty else {
                throw PairingError.invalidRemote("identifier is missing")
            }
            guard let privateKey = plist["private_key"] as? Data else {
                throw PairingError.invalidRemote("private_key is missing or not data")
            }
            guard privateKey.count == 32 else {
                throw PairingError.invalidRemote("private_key is \(privateKey.count) bytes, expected 32")
            }
            guard let publicKey = plist["public_key"] as? Data else {
                throw PairingError.invalidRemote("public_key is missing or not data")
            }
            guard publicKey.count == 32 else {
                throw PairingError.invalidRemote("public_key is \(publicKey.count) bytes, expected 32")
            }
            guard let key = try? Curve25519.Signing.PrivateKey(rawRepresentation: privateKey) else {
                throw PairingError.invalidRemote("private_key is not a valid Ed25519 key")
            }
            guard key.publicKey.rawRepresentation == publicKey else {
                throw PairingError.invalidRemote("public_key does not match private_key")
            }
            return PairingRecord(hostID: identifier, format: .remote, deviceUDID: plist["DeviceUDID"] as? String)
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

        guard !hostID.isEmpty, !systemBUID.isEmpty,
              [deviceCertificate, hostCertificate, hostPrivateKey, rootCertificate].allSatisfy({ !$0.isEmpty }) else {
            throw PairingError.notAPlist
        }
        return PairingRecord(hostID: hostID, format: .lockdown, deviceUDID: plist["UDID"] as? String ?? plist["UniqueDeviceID"] as? String)
    }
}
