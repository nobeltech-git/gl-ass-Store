import Foundation

/// One store the user has added (an AltStore/SideStore-compatible source).
struct StoreSource: Identifiable, Hashable, Sendable {
    let name: String
    let url: URL
    let iconURL: URL?
    let apps: [StoreApp]

    var id: String { url.absoluteString }
}

/// A single app listing inside a source.
struct StoreApp: Identifiable, Hashable, Sendable {
    /// Several sources can carry the same app, so the source is part of it.
    let id: String
    let name: String
    let bundleIdentifier: String
    let developer: String
    let subtitle: String?
    let summary: String
    let iconURL: URL?
    let screenshots: [URL]
    let sourceURL: URL
    let sourceName: String
    /// Newest first, as the source lists them, and only ones that can be downloaded.
    let versions: [StoreVersion]

    /// The newest version this iOS can run.
    var latest: StoreVersion? { versions.first(where: \.isSupported) ?? versions.first }
}

/// One downloadable build of an app.
struct StoreVersion: Identifiable, Hashable, Sendable {
    let id: String
    let version: String
    let date: Date?
    let downloadURL: URL
    let size: Int?
    let notes: String?
    let minimumOS: String?
    let sha256: String?

    var sizeDescription: String? {
        size.flatMap { $0 > 0 ? ByteCountFormatter.string(fromByteCount: Int64($0), countStyle: .file) : nil }
    }

    var isSupported: Bool { isSupported(on: ProcessInfo.processInfo.operatingSystemVersion) }

    func isSupported(on system: OperatingSystemVersion) -> Bool {
        guard let needed = minimumOS.flatMap(Version.init) else { return true }
        return needed <= Version(parts: [system.majorVersion, system.minorVersion, system.patchVersion])
    }
}

/// A version number such as "1.2.3" or "v1.2". Anything else, a date for one, is none.
struct Version: Comparable, Sendable {
    let parts: [Int]

    init(parts: [Int]) { self.parts = parts }

    init?(_ text: String) {
        guard let match = text.range(of: #"^[vV]?\d+(\.\d+)*"#, options: .regularExpression), match.upperBound == text.endIndex
                || !(text[match.upperBound].isLetter || text[match.upperBound].isNumber) else { return nil }
        parts = text[match].drop { !$0.isNumber }.split(separator: ".").map { Int($0) ?? .max }
    }

    private func part(_ index: Int) -> Int { index < parts.count ? parts[index] : 0 }

    static func == (lhs: Version, rhs: Version) -> Bool { !(lhs < rhs) && !(rhs < lhs) }

    static func < (lhs: Version, rhs: Version) -> Bool {
        for index in 0..<max(lhs.parts.count, rhs.parts.count) where lhs.part(index) != rhs.part(index) {
            return lhs.part(index) < rhs.part(index)
        }
        return false
    }
}

// MARK: - Wire format

/// Decodes what it can of a list: one broken entry must not hide a whole source.
private struct Lossy<Element: Decodable>: Decodable {
    let elements: [Element]

    private struct Entry: Decodable {
        let value: Element?
        init(from decoder: Decoder) { value = try? Element(from: decoder) }
    }

    init(from decoder: Decoder) throws {
        elements = try [Entry](from: decoder).compactMap(\.value)
    }
}

/// The subset of the AltStore source schema this app understands.
/// Spec: https://faq.altstore.io/developers/make-a-source
struct SourceDocument: Decodable {
    let name: String
    let iconURL: String?
    private let listed: Lossy<App>
    var apps: [App] { listed.elements }

    private enum CodingKeys: String, CodingKey { case name, iconURL, listed = "apps" }

    struct App: Decodable {
        let name: String
        let bundleIdentifier: String
        let developerName: String?
        let subtitle: String?
        let localizedDescription: String?
        let iconURL: String?
        let versions: [Version]
        let screenshots: [String]
        /// Only for the developer's paying supporters.
        let isForSupporters: Bool

        private enum CodingKeys: String, CodingKey {
            case name, bundleIdentifier, developerName, subtitle, localizedDescription, iconURL, versions, screenshots, screenshotURLs, patreon
            // Older sources keep the current release directly on the app.
            case version, versionDate, versionDescription, downloadURL, size
        }

        init(from decoder: Decoder) throws {
            let values = try decoder.container(keyedBy: CodingKeys.self)
            func text(_ key: CodingKeys) -> String? { try? values.decodeIfPresent(String.self, forKey: key) }
            name = try values.decode(String.self, forKey: .name)
            bundleIdentifier = try values.decode(String.self, forKey: .bundleIdentifier)
            (developerName, subtitle, localizedDescription, iconURL) =
                (text(.developerName), text(.subtitle), text(.localizedDescription), text(.iconURL))
            let patreon = try? values.decode(Patreon.self, forKey: .patreon)
            isForSupporters = patreon?.hidden == true || (patreon?.pledge ?? 0) > 0
            if let listed = try? values.decode(Lossy<Version>.self, forKey: .versions), !listed.elements.isEmpty {
                versions = listed.elements
            } else {
                versions = text(.version).map {
                    [Version(version: $0, date: text(.versionDate), downloadURL: text(.downloadURL),
                             size: try? values.decode(Int.self, forKey: .size), localizedDescription: text(.versionDescription),
                             minOSVersion: nil, sha256: nil)]
                } ?? []
            }
            let shots = (try? values.decode(Shots.self, forKey: .screenshots).urls) ?? []
            screenshots = shots.isEmpty ? (try? values.decode([String].self, forKey: .screenshotURLs)) ?? [] : shots
        }
    }

    private struct Patreon: Decodable {
        let pledge: Double?
        let hidden: Bool?
    }

    /// Plain addresses, or objects with one, listed alone or per device.
    private struct Shots: Decodable {
        struct Shot: Decodable {
            let url: String
            private enum CodingKeys: String, CodingKey { case imageURL }
            init(from decoder: Decoder) throws {
                url = try (try? decoder.singleValueContainer().decode(String.self))
                    ?? decoder.container(keyedBy: CodingKeys.self).decode(String.self, forKey: .imageURL)
            }
        }
        let urls: [String]
        private enum CodingKeys: String, CodingKey { case iphone }
        init(from decoder: Decoder) throws {
            let list = try (try? Lossy<Shot>(from: decoder))
                ?? decoder.container(keyedBy: CodingKeys.self).decode(Lossy<Shot>.self, forKey: .iphone)
            urls = list.elements.map(\.url)
        }
    }

    struct Version: Decodable {
        let version: String
        let date: String?
        let downloadURL: String?
        let size: Int?
        let localizedDescription: String?
        let minOSVersion: String?
        let sha256: String?
    }
}

extension SourceDocument {
    func asStoreSource(at url: URL) -> StoreSource {
        var seen: [String: Int] = [:]
        let mapped = apps.compactMap { app -> StoreApp? in
            guard !app.isForSupporters else { return nil }
            let versions = app.versions.enumerated().compactMap { index, version -> StoreVersion? in
                // Listings without a download are for Apple's marketplaces.
                guard let download = Self.web(version.downloadURL) else { return nil }
                return StoreVersion(id: "\(index) \(version.version)", version: version.version, date: Self.parseDate(version.date),
                    downloadURL: download, size: version.size, notes: version.localizedDescription,
                    minimumOS: version.minOSVersion, sha256: version.sha256)
            }
            guard !versions.isEmpty else { return nil }
            let copy = seen[app.bundleIdentifier, default: 0]
            seen[app.bundleIdentifier] = copy + 1
            return StoreApp(id: "\(url.absoluteString)|\(app.bundleIdentifier)|\(copy)", name: app.name,
                bundleIdentifier: app.bundleIdentifier, developer: app.developerName ?? "Unknown developer",
                subtitle: app.subtitle, summary: app.localizedDescription ?? "", iconURL: Self.web(app.iconURL),
                screenshots: app.screenshots.compactMap(Self.web), sourceURL: url, sourceName: name, versions: versions)
        }
        return StoreSource(name: name, url: url, iconURL: Self.web(iconURL), apps: mapped)
    }

    private static func web(_ text: String?) -> URL? {
        guard let text = text?.trimmingCharacters(in: .whitespacesAndNewlines), let url = URL(string: text),
              ["http", "https"].contains(url.scheme?.lowercased()) else { return nil }
        return url
    }

    /// "2026-12-01T13:25:01Z", with a zone or fractions of a second, or only the day.
    static func parseDate(_ string: String?) -> Date? {
        guard let string else { return nil }
        let formatter = ISO8601DateFormatter()
        for options: ISO8601DateFormatter.Options in [.withInternetDateTime, [.withInternetDateTime, .withFractionalSeconds], .withFullDate] {
            formatter.formatOptions = options
            if let date = formatter.date(from: string) { return date }
        }
        return nil
    }
}
