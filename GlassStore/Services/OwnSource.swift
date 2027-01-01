import Foundation

/// The source the user makes. Written as an AltStore source, so GlassStore, SideStore
/// and AltStore can all add it once it is on the web.
struct OwnSource: Codable, Equatable, Sendable {
    struct App: Codable, Equatable, Identifiable, Sendable {
        var id = UUID()
        var name = ""
        var bundleIdentifier = ""
        var developer = ""
        var version = ""
        var downloadURL = ""
        var iconURL = ""
        var summary = ""
        var size = 0
        var date = Date()

        /// What still has to be filled in, or nil when it can be listed.
        var problem: String? {
            if name.trimmed.isEmpty { return "Enter a name." }
            if bundleIdentifier.range(of: #"^[A-Za-z0-9-]+(\.[A-Za-z0-9-]+)+$"#, options: .regularExpression) == nil {
                return "Enter the bundle ID, such as com.example.app."
            }
            if version.trimmed.isEmpty { return "Enter a version." }
            if !downloadURL.isSecureLink { return "Enter the IPA's direct link. It has to start with https://" }
            if !iconURL.trimmed.isEmpty, !iconURL.isSecureLink { return "The icon link has to start with https://" }
            return nil
        }
    }

    var name = ""
    var identifier = "com.glassstore.source." + UUID().uuidString.prefix(8).lowercased()
    var subtitle = ""
    var iconURL = ""
    /// Where the finished file is hosted, to share.
    var publicURL = ""
    var apps: [App] = []

    var problem: String? {
        if name.trimmed.isEmpty { return "Give your source a name." }
        if apps.isEmpty { return "Add at least one app." }
        if !iconURL.trimmed.isEmpty, !iconURL.isSecureLink { return "The icon link has to start with https://" }
        return apps.compactMap { app in app.problem.map { "\(app.name.isEmpty ? "An app" : app.name): \($0)" } }.first
    }

    func document() throws -> Data {
        if let problem { throw SigningError.message(problem) }
        func filled(_ values: [String: String]) -> [String: Any] { values.mapValues(\.trimmed).filter { !$0.value.isEmpty } }
        var root = filled(["name": name, "identifier": identifier, "subtitle": subtitle, "iconURL": iconURL])
        root["apps"] = apps.map { app -> [String: Any] in
            var entry = filled(["name": app.name, "bundleIdentifier": app.bundleIdentifier, "iconURL": app.iconURL])
            entry["developerName"] = app.developer.trimmed.isEmpty ? name.trimmed : app.developer.trimmed
            entry["localizedDescription"] = app.summary.trimmed
            entry["versions"] = [["version": app.version.trimmed, "date": ISO8601DateFormatter().string(from: app.date),
                                  "downloadURL": app.downloadURL.trimmed, "size": app.size]]
            return entry
        }
        root["news"] = [Any]()
        return try JSONSerialization.data(withJSONObject: root, options: [.prettyPrinted, .sortedKeys, .withoutEscapingSlashes])
    }

    // MARK: - Files

    private static func file(_ name: String) throws -> URL {
        let folder = try FileManager.default.url(for: .applicationSupportDirectory, in: .userDomainMask, appropriateFor: nil, create: true)
            .appendingPathComponent("OwnSource", isDirectory: true)
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        return folder.appendingPathComponent(name)
    }

    static func load() -> OwnSource {
        (try? file("draft.json")).flatMap { try? Data(contentsOf: $0) }.flatMap { try? JSONDecoder().decode(OwnSource.self, from: $0) } ?? OwnSource()
    }

    func save() throws { try JSONEncoder().encode(self).write(to: Self.file("draft.json"), options: .atomic) }

    /// Writes the finished source, for sharing and to show it in the Sources tab.
    func export() throws -> URL {
        let url = try Self.file("apps.json")
        try document().write(to: url, options: .atomic)
        return url
    }

    /// The source as last exported. Its folder moves when iOS updates the app.
    static var exported: URL? { (try? file("apps.json")).flatMap { FileManager.default.fileExists(atPath: $0.path) ? $0 : nil } }
}

private extension String {
    var trimmed: String { trimmingCharacters(in: .whitespacesAndNewlines) }
    var isSecureLink: Bool {
        guard let url = URL(string: trimmed) else { return false }
        return url.scheme?.lowercased() == "https" && url.host?.contains(".") == true
    }
}
