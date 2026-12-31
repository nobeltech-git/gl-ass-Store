import Foundation
import ZIPFoundation

struct SignedPackageInfo: Sendable {
    let bundleID: String
    let name: String
    let version: String
    let expiresAt: Date

    static func originalIdentity(from ipa: URL) throws -> (bundleID: String, name: String) {
        let archive = try Archive(url: ipa, accessMode: .read)
        let entries = archive.filter {
            let parts = $0.path.split(separator: "/")
            return parts.count == 3 && parts[0] == "Payload" && parts[1].hasSuffix(".app") && parts[2] == "Info.plist"
        }
        guard entries.count == 1, let entry = entries.first, entry.uncompressedSize < 1024 * 1024 else {
            throw SigningError.message("Expected one application in this IPA.")
        }
        var data = Data()
        _ = try archive.extract(entry) { data.append($0) }
        guard let info = try PropertyListSerialization.propertyList(from: data, format: nil) as? [String: Any],
              let identifier = info["CFBundleIdentifier"] as? String else { throw SigningError.message("This IPA has no app identifier.") }
        return (identifier, info["CFBundleDisplayName"] as? String ?? info["CFBundleName"] as? String ?? identifier)
    }

    static func read(from ipa: URL) throws -> SignedPackageInfo {
        let archive = try Archive(url: ipa, accessMode: .read)
        let roots = archive.filter {
            let parts = $0.path.split(separator: "/")
            return parts.count == 3 && parts[0] == "Payload" && parts[1].hasSuffix(".app") && parts[2] == "Info.plist"
        }
        guard roots.count == 1, let infoEntry = roots.first else { throw SigningError.message("The signed IPA has no unique app bundle.") }
        func read(_ entry: Entry) throws -> Data {
            guard entry.uncompressedSize <= 8 * 1024 * 1024 else { throw SigningError.message("Signed app metadata is too large.") }
            var data = Data()
            _ = try archive.extract(entry) { data.append($0) }
            return data
        }
        let infoData = try read(infoEntry)
        guard let info = try PropertyListSerialization.propertyList(from: infoData, format: nil) as? [String: Any],
              let bundleID = info["CFBundleIdentifier"] as? String,
              let version = info["CFBundleShortVersionString"] as? String ?? info["CFBundleVersion"] as? String,
              let profileEntry = archive[String(infoEntry.path.dropLast("Info.plist".count)) + "embedded.mobileprovision"] else {
            throw SigningError.message("The signed IPA is missing its identity or provisioning profile.")
        }
        let profile = try read(profileEntry)
        guard let start = profile.range(of: Data("<?xml".utf8)),
              let end = profile.range(of: Data("</plist>".utf8), in: start.lowerBound..<profile.endIndex),
              let metadata = try PropertyListSerialization.propertyList(from: profile.subdata(in: start.lowerBound..<end.upperBound), format: nil) as? [String: Any],
              let expiry = metadata["ExpirationDate"] as? Date else {
            throw SigningError.message("The signed IPA has no valid profile expiration date.")
        }
        return SignedPackageInfo(bundleID: bundleID, name: info["CFBundleDisplayName"] as? String ?? info["CFBundleName"] as? String ?? bundleID,
                                 version: version, expiresAt: expiry)
    }
}

struct InstalledAppRecord: Codable, Identifiable, Sendable, Equatable {
    let id: String // Original source bundle identifier.
    let signedBundleID: String
    let name: String
    let version: String
    let downloadURL: URL
    let expiresAt: Date
    let installedAt: Date
    let originalFile: String
    // Absent from records made before 0.6.0.
    var kind: AppKind? = nil
    var embedsCertificate: Bool? = nil

    var appKind: AppKind { kind ?? .detect(bundleID: id) }
}

/// Called only after installation_proxy acknowledges a successful install.
/// Original IPAs are retained for re-signing without changing the app version.
struct InstalledAppStore: Sendable {
    let directory: URL

    init(directory: URL = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask)[0]
        .appendingPathComponent("ManagedApps", isDirectory: true)) {
        self.directory = directory
    }

    func load() throws -> [InstalledAppRecord] {
        let index = directory.appendingPathComponent("apps.json")
        guard FileManager.default.fileExists(atPath: index.path) else { return [] }
        let records = try JSONDecoder().decode([InstalledAppRecord].self, from: Data(contentsOf: index))
        guard records.allSatisfy({ $0.originalFile == URL(fileURLWithPath: $0.originalFile).lastPathComponent && $0.originalFile.hasSuffix(".ipa") }) else {
            throw SigningError.message("The installed-app index contains an invalid cache path.")
        }
        return records
    }

    func originalIPA(for record: InstalledAppRecord) throws -> URL {
        guard record.originalFile == URL(fileURLWithPath: record.originalFile).lastPathComponent,
              record.originalFile.hasSuffix(".ipa") else { throw SigningError.message("Invalid cached IPA path.") }
        return directory.appendingPathComponent(record.originalFile)
    }

    func record(originalID: String, downloadURL: URL, originalIPA: URL, signed: SignedPackageInfo,
                kind: AppKind = .ordinary, embedsCertificate: Bool = false) throws -> [InstalledAppRecord] {
        let fm = FileManager.default
        try fm.createDirectory(at: directory, withIntermediateDirectories: true, attributes: [.protectionKey: FileProtectionType.completeUntilFirstUserAuthentication])
        var excluded = directory
        var values = URLResourceValues()
        values.isExcludedFromBackup = true
        try excluded.setResourceValues(values)
        var records = try load()
        let old = records.first { $0.id == originalID }
        let filename = UUID().uuidString + ".ipa"
        let destination = directory.appendingPathComponent(filename)
        try fm.copyItem(at: originalIPA, to: destination)
        do {
            try fm.setAttributes([.protectionKey: FileProtectionType.completeUntilFirstUserAuthentication], ofItemAtPath: destination.path)
            records.removeAll { $0.id == originalID }
            records.append(InstalledAppRecord(id: originalID, signedBundleID: signed.bundleID, name: signed.name,
                version: signed.version, downloadURL: downloadURL, expiresAt: signed.expiresAt, installedAt: Date(), originalFile: filename,
                kind: kind, embedsCertificate: embedsCertificate))
            records.sort { $0.name.localizedCaseInsensitiveCompare($1.name) == .orderedAscending }
            try write(records)
        } catch {
            try? fm.removeItem(at: destination)
            throw error
        }
        if let old { removeFiles(of: old) }
        return records
    }

    private func write(_ records: [InstalledAppRecord]) throws {
        try JSONEncoder().encode(records).write(to: directory.appendingPathComponent("apps.json"),
            options: [.atomic, .completeFileProtectionUntilFirstUserAuthentication])
    }

    private func iconFile(for record: InstalledAppRecord) throws -> URL {
        try originalIPA(for: record).deletingPathExtension().appendingPathExtension("png")
    }

    private func removeFiles(of record: InstalledAppRecord) {
        for file in [try? originalIPA(for: record), try? iconFile(for: record)].compactMap({ $0 }) {
            try? FileManager.default.removeItem(at: file)
        }
    }

    /// The size of the saved IPA, or nil when there is none.
    func savedSize(of record: InstalledAppRecord) -> Int64? {
        guard let file = try? originalIPA(for: record),
              let size = (try? FileManager.default.attributesOfItem(atPath: file.path))?[.size] as? NSNumber else { return nil }
        return size.int64Value
    }

    /// The app's icon, kept beside its IPA so that it outlives it.
    func icon(for record: InstalledAppRecord) -> Data? {
        guard let file = try? iconFile(for: record), let ipa = try? originalIPA(for: record) else { return nil }
        if let saved = try? Data(contentsOf: file) { return saved }
        guard let icon = PackageInfo.icon(in: ipa) else { return nil }
        try? icon.write(to: file, options: .atomic)
        return icon
    }

    /// Frees the space the saved IPA takes. The app stays installed and listed.
    func deleteIPA(of record: InstalledAppRecord) throws {
        _ = icon(for: record)
        try FileManager.default.removeItem(at: originalIPA(for: record))
    }

    /// Stops tracking an app. It stays on the iPhone until its signature expires.
    func forget(_ record: InstalledAppRecord) throws -> [InstalledAppRecord] {
        let records = try load().filter { $0.id != record.id }
        try write(records)
        removeFiles(of: record)
        return records
    }
}
