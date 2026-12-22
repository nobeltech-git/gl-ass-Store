import Foundation

/// One store the user has added (an AltStore/SideStore-compatible source).
struct StoreSource: Identifiable, Hashable, Sendable {
    let id: String
    let name: String
    let url: URL
    let apps: [StoreApp]
}

/// A single app listing inside a source.
struct StoreApp: Identifiable, Hashable, Sendable {
    let id: String
    let name: String
    let bundleIdentifier: String
    let developer: String
    let subtitle: String?
    let summary: String
    let iconURL: URL?
    let tint: String?
    /// Which source this listing came from, so a single app can be refreshed.
    let sourceURL: URL
    let versions: [StoreVersion]

    var latest: StoreVersion? { versions.first }
}

/// One downloadable build of an app.
struct StoreVersion: Identifiable, Hashable, Sendable {
    let id: String
    let version: String
    let date: Date?
    let downloadURL: URL?
    let size: Int?

    var sizeDescription: String? {
        guard let size else { return nil }
        return ByteCountFormatter.string(fromByteCount: Int64(size), countStyle: .file)
    }
}

// MARK: - Wire format

/// The subset of the AltStore source schema this app understands.
/// Spec: https://github.com/altstoreio/AltStore/wiki/Source-JSON-Format
struct SourceDocument: Decodable {
    let name: String
    let identifier: String?
    let apps: [App]

    struct App: Decodable {
        let name: String
        let bundleIdentifier: String
        let developerName: String?
        let subtitle: String?
        let localizedDescription: String?
        let iconURL: String?
        let tintColor: String?
        let versions: [Version]?
        // Older sources keep the current release directly on the app.
        let version: String?
        let versionDate: String?
        let downloadURL: String?
        let size: Int?
    }

    struct Version: Decodable {
        let version: String
        let date: String?
        let downloadURL: String?
        let size: Int?
    }
}

extension SourceDocument {
    func asStoreSource(at url: URL) -> StoreSource {
        let mapped = apps.map { app in
            let releases = app.versions ?? app.version.map {
                [Version(version: $0, date: app.versionDate, downloadURL: app.downloadURL, size: app.size)]
            } ?? []
            let builds = releases.map { version in
                StoreVersion(
                    id: version.version,
                    version: version.version,
                    date: Self.parseDate(version.date),
                    downloadURL: version.downloadURL.flatMap(URL.init(string:)),
                    size: version.size
                )
            }
            return StoreApp(
                id: app.bundleIdentifier,
                name: app.name,
                bundleIdentifier: app.bundleIdentifier,
                developer: app.developerName ?? "Unknown developer",
                subtitle: app.subtitle,
                summary: app.localizedDescription ?? "",
                iconURL: app.iconURL.flatMap(URL.init(string:)),
                tint: app.tintColor,
                sourceURL: url,
                versions: builds.sorted { ($0.date ?? .distantPast) > ($1.date ?? .distantPast) }
            )
        }

        return StoreSource(
            id: identifier ?? url.absoluteString,
            name: name,
            url: url,
            apps: mapped.sorted { $0.name.localizedCaseInsensitiveCompare($1.name) == .orderedAscending }
        )
    }

    /// Source dates show up both with and without fractional seconds.
    private static func parseDate(_ string: String?) -> Date? {
        guard let string, !string.isEmpty else { return nil }
        if let date = try? Date.ISO8601FormatStyle(includingFractionalSeconds: true).parse(string) {
            return date
        }
        if let date = try? Date.ISO8601FormatStyle().parse(string) {
            return date
        }
        return try? Date(string, strategy: .iso8601)
    }
}
