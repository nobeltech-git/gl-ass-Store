import Foundation
import ZIPFoundation

/// Apps that need more than a signature to work after they are signed again.
enum AppKind: String, Codable, Sendable {
    case ordinary, liveContainer, kyakContainer, sideStore, altStore

    static func detect(bundleID: String, urlSchemes: [String] = [], hasContainerFramework: Bool = false) -> AppKind {
        let id = bundleID.lowercased()
        if id.contains("kyakcontainer") { return .kyakContainer }
        if id.hasPrefix("com.sidestore.sidestore") { return .sideStore }
        if id.hasPrefix("com.rileytestut.altstore") { return .altStore }
        // Other builds of LiveContainer keep its framework and link scheme.
        if id.hasPrefix("com.kdt.livecontainer")
            || (hasContainerFramework && urlSchemes.contains { $0.lowercased() == "livecontainer" }) { return .liveContainer }
        return .ordinary
    }

    /// Runs other apps, signing them itself with a certificate it is given.
    var isContainer: Bool { self == .liveContainer || self == .kyakContainer }
    var isStore: Bool { self == .sideStore || self == .altStore }

    var title: String {
        switch self {
        case .ordinary: "App"
        case .liveContainer: "LiveContainer"
        case .kyakContainer: "KyakContainer"
        case .sideStore: "SideStore"
        case .altStore: "AltStore"
        }
    }
}

/// What an IPA contains, read without unpacking it.
struct PackageInfo: Sendable, Equatable {
    let bundleID: String
    let name: String
    let version: String
    let kind: AppKind
    /// Some LiveContainer builds carry a whole SideStore inside.
    let containsSideStore: Bool
    let extensionCount: Int
    let hasWatchApp: Bool

    /// The app reads a certificate from inside itself.
    var canEmbedCertificate: Bool { kind.isStore || containsSideStore }
    var canUseCertificate: Bool { canEmbedCertificate || kind.isContainer }

    static let sideStoreFrameworks = ["SideStoreApp.framework", "SideStore.framework"]

    static func inspect(_ ipa: URL) throws -> PackageInfo {
        let archive = try Archive(url: ipa, accessMode: .read)
        let (root, info) = try mainBundle(in: archive)
        guard let bundleID = info["CFBundleIdentifier"] as? String else {
            throw SigningError.message("This IPA has no app identifier.")
        }
        var extensions = Set<Substring>()
        var hasWatchApp = false, hasContainerFramework = false, containsSideStore = false
        for entry in archive where entry.path.hasPrefix(root) {
            let parts = entry.path.dropFirst(root.count).split(separator: "/")
            guard let folder = parts.first else { continue }
            if folder == "Watch" { hasWatchApp = true }
            guard parts.count > 1 else { continue }
            if (folder == "PlugIns" || folder == "Extensions"), parts[1].hasSuffix(".appex") { extensions.insert(parts[1]) }
            if folder == "Frameworks" {
                if parts[1] == "LiveContainerSwiftUI.framework" { hasContainerFramework = true }
                if sideStoreFrameworks.contains(String(parts[1])) { containsSideStore = true }
            }
        }
        let schemes = (info["CFBundleURLTypes"] as? [[String: Any]] ?? [])
            .flatMap { $0["CFBundleURLSchemes"] as? [String] ?? [] }
        return PackageInfo(bundleID: bundleID,
            name: info["CFBundleDisplayName"] as? String ?? info["CFBundleName"] as? String ?? bundleID,
            version: info["CFBundleShortVersionString"] as? String ?? info["CFBundleVersion"] as? String ?? "",
            kind: .detect(bundleID: bundleID, urlSchemes: schemes, hasContainerFramework: hasContainerFramework),
            containsSideStore: containsSideStore, extensionCount: extensions.count, hasWatchApp: hasWatchApp)
    }

    /// The largest of the app's own icon files, if it has loose ones.
    static func icon(in ipa: URL) -> Data? {
        guard let archive = try? Archive(url: ipa, accessMode: .read),
              let (root, info) = try? mainBundle(in: archive) else { return nil }
        let icons = (info["CFBundleIcons"] as? [String: Any])?["CFBundlePrimaryIcon"] as? [String: Any]
        let names = icons?["CFBundleIconFiles"] as? [String] ?? info["CFBundleIconFiles"] as? [String] ?? []
        let candidates = archive.filter { entry in
            guard entry.path.hasPrefix(root), entry.path.lowercased().hasSuffix(".png") else { return false }
            let file = entry.path.dropFirst(root.count)
            return !file.contains("/") && names.contains { file.hasPrefix($0) }
        }
        guard let best = candidates.max(by: { $0.uncompressedSize < $1.uncompressedSize }),
              best.uncompressedSize < 4 * 1024 * 1024 else { return nil }
        var data = Data()
        guard (try? archive.extract(best) { data.append($0) }) != nil, !data.isEmpty else { return nil }
        return data
    }

    private static func mainBundle(in archive: Archive) throws -> (root: String, info: [String: Any]) {
        let entries = archive.filter {
            let parts = $0.path.split(separator: "/")
            return parts.count == 3 && parts[0] == "Payload" && parts[1].hasSuffix(".app") && parts[2] == "Info.plist"
        }
        guard entries.count == 1, let entry = entries.first, entry.uncompressedSize < 1024 * 1024 else {
            throw SigningError.message("Expected one application in this IPA.")
        }
        var data = Data()
        _ = try archive.extract(entry) { data.append($0) }
        guard let info = try PropertyListSerialization.propertyList(from: data, format: nil) as? [String: Any] else {
            throw SigningError.message("This IPA's Info.plist cannot be read.")
        }
        return (String(entry.path.dropLast("Info.plist".count)), info)
    }
}

/// The entitlements an app came signed with, read from its executable.
enum SignedEntitlements {
    static let appGroups = "com.apple.security.application-groups"
    static let keychainGroups = "keychain-access-groups"

    static func read(_ executable: URL) -> [String: Any]? {
        guard let data = try? Data(contentsOf: executable, options: .mappedIfSafe) else { return nil }
        return read(data)
    }

    static func read(_ data: Data) -> [String: Any]? {
        func word(_ offset: Int, bigEndian: Bool) -> Int? {
            guard offset >= 0, offset <= data.count - 4 else { return nil }
            let bytes = (0..<4).map { UInt32(data[data.startIndex + offset + $0]) }
            let value = bytes.enumerated().reduce(UInt32(0)) { $0 | $1.element << UInt32(bigEndian ? 24 - 8 * $1.offset : 8 * $1.offset) }
            return Int(value)
        }
        var start = 0
        if word(0, bigEndian: true) == 0xCAFE_BABE, let count = word(4, bigEndian: true), count < 32 {
            let slices = (0..<count).map { 8 + $0 * 20 }
            guard let slice = slices.first(where: { word($0, bigEndian: true) == 0x0100_000C }) ?? slices.first,
                  let offset = word(slice + 8, bigEndian: true) else { return nil }
            start = offset
        }
        guard word(start, bigEndian: false) == 0xFEED_FACF, let commands = word(start + 16, bigEndian: false), commands < 10_000 else { return nil }
        var position = start + 32
        for _ in 0..<commands {
            guard let command = word(position, bigEndian: false), let size = word(position + 4, bigEndian: false), size >= 8 else { return nil }
            if command == 0x1D { // LC_CODE_SIGNATURE
                guard let offset = word(position + 8, bigEndian: false) else { return nil }
                return entitlements(at: start + offset, in: data, word: { word($0, bigEndian: true) })
            }
            position += size
        }
        return nil
    }

    private static func entitlements(at signature: Int, in data: Data, word: (Int) -> Int?) -> [String: Any]? {
        guard word(signature) == 0xFADE_0CC0, let count = word(signature + 8), count < 64 else { return nil }
        for index in 0..<count where word(signature + 12 + index * 8) == 5 {
            guard let offset = word(signature + 16 + index * 8) else { return nil }
            let blob = signature + offset
            guard word(blob) == 0xFADE_7171, let length = word(blob + 4), length > 8, blob <= data.count - length else { return nil }
            let xml = data.subdata(in: (data.startIndex + blob + 8)..<(data.startIndex + blob + length))
            return (try? PropertyListSerialization.propertyList(from: xml, format: nil)) as? [String: Any]
        }
        return nil
    }

    /// The profile's entitlements with the app's own keychain groups named under
    /// the new team, or nil when there are none to add. LiveContainer keeps each
    /// guest app's sign-ins in a group of its own. The profile's groups stay
    /// first: the first one is where an app's existing items are.
    static func addingKeychainGroups(from signed: [String: Any], to profile: [String: Any]) -> [String: Any]? {
        guard let allowed = profile[keychainGroups] as? [String],
              let team = profile["com.apple.developer.team-identifier"] as? String,
              let wanted = signed[keychainGroups] as? [String] else { return nil }
        var groups = allowed
        for group in wanted {
            guard group.range(of: #"^[A-Z0-9]{10}\."#, options: .regularExpression) != nil else { continue }
            let own = team + group.dropFirst(10)
            let permitted = allowed.contains { $0 == own || ($0.hasSuffix("*") && own.hasPrefix($0.dropLast())) }
            if permitted, !groups.contains(own) { groups.append(own) }
        }
        guard groups.count > allowed.count else { return nil }
        var result = profile
        result[keychainGroups] = groups
        return result
    }
}
