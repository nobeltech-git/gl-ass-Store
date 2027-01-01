import CryptoKit
import Foundation

enum SourceError: LocalizedError, Equatable {
    case invalidURL
    case badStatus(Int)
    case notASource(String)

    var errorDescription: String? {
        switch self {
        case .invalidURL:
            "That does not look like a valid source URL."
        case .badStatus(let code):
            "The source server answered with HTTP \(code)."
        case .notASource(let detail):
            "That URL is not a store source: \(detail)"
        }
    }
}

/// Sources GlassStore starts with: each one the project's own, as BariStore lists them
/// (https://github.com/barismd/BariStore, MIT License), with AltStore's and SideStore's.
enum DefaultSources {
    static let all: [(name: String, url: String)] = [
        ("SideStore", "https://apps.sidestore.io"),
        ("SideStore Team Picks", "https://community-apps.sidestore.io/sidecommunity.json"),
        ("AltStore", "https://apps.altstore.io"),
        ("BariStore", "https://raw.githubusercontent.com/barismd/BariStore/altsource/apps.json"),
        ("StikDebug", "https://stikdebug.xyz/index.json"),
        ("UTM", "https://alt.getutm.app"),
        ("Provenance", "https://provenance-emu.com/apps.json"),
        ("Aidoku", "https://raw.githubusercontent.com/Aidoku/Aidoku/altstore/apps.json"),
        ("iTorrent", "https://xitrix.github.io/iTorrent/AltStore.json"),
        ("Flycast", "https://raw.githubusercontent.com/chachillie/Flycast-iOS/main/flycast-ios.json"),
        ("ARMSX2", "https://ios.armsx2.net/apps.json"),
        ("LinPad", "https://raw.githubusercontent.com/fspecii/LinPad/main/release/source.json"),
        ("Andarium", "https://raw.githubusercontent.com/imxieyi/Kernarium/main/sideload/source.json")
    ]

    static func name(for url: URL) -> String? { all.first { $0.url == url.absoluteString }?.name }
}

/// Stateless fetcher for AltStore-format source JSON.
enum SourceLoader {
    static func load(from url: URL, session: URLSession = .shared) async throws -> StoreSource {
        if url.isFileURL { return try parse(Data(contentsOf: url), at: url) }
        var request = URLRequest(url: url, cachePolicy: .reloadRevalidatingCacheData, timeoutInterval: 30)
        request.setValue("application/json", forHTTPHeaderField: "Accept")
        let (data, response) = try await session.data(for: request)
        guard let http = response as? HTTPURLResponse else {
            throw SourceError.notASource("no HTTP response")
        }
        guard (200..<300).contains(http.statusCode) else {
            throw SourceError.badStatus(http.statusCode)
        }
        let source = try parse(data, at: url)
        if let file = cacheFile(for: url) {
            try? FileManager.default.createDirectory(at: file.deletingLastPathComponent(), withIntermediateDirectories: true)
            try? data.write(to: file, options: .atomic)
        }
        return source
    }

    /// The source as it was last read, to show something right away and offline.
    static func cached(_ url: URL) -> StoreSource? {
        cacheFile(for: url).flatMap { try? Data(contentsOf: $0) }.flatMap { try? parse($0, at: url) }
    }

    static func forget(_ url: URL) {
        if let file = cacheFile(for: url) { try? FileManager.default.removeItem(at: file) }
    }

    private static func cacheFile(for url: URL) -> URL? {
        guard !url.isFileURL else { return nil }
        let name = SHA256.hash(data: Data(url.absoluteString.utf8)).map { String(format: "%02x", $0) }.joined()
        return FileManager.default.urls(for: .cachesDirectory, in: .userDomainMask).first?
            .appendingPathComponent("Sources", isDirectory: true).appendingPathComponent(name + ".json")
    }

    static func parse(_ data: Data, at url: URL) throws -> StoreSource {
        do {
            return try JSONDecoder().decode(SourceDocument.self, from: data).asStoreSource(at: url)
        } catch let error as DecodingError {
            throw SourceError.notASource(Self.describe(error))
        }
    }

    /// Normalises user input: bare domains get https://, and glassstore:// links give
    /// the source they name.
    static func normalize(_ raw: String) -> URL? {
        let trimmed = raw.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return nil }
        if let url = URL(string: trimmed), let linked = linkedSource(url) { return linked }
        guard let url = URL(string: trimmed.contains("://") ? trimmed : "https://" + trimmed),
              ["http", "https"].contains(url.scheme?.lowercased()), let host = url.host, host.contains(".") else { return nil }
        return url
    }

    /// glassstore://source?url=https://…
    static func linkedSource(_ url: URL) -> URL? {
        guard url.scheme?.lowercased() == "glassstore", url.host == "source",
              let text = URLComponents(url: url, resolvingAgainstBaseURL: false)?.queryItems?.first(where: { $0.name == "url" })?.value,
              let source = URL(string: text), source.scheme?.lowercased() == "https", source.host != nil else { return nil }
        return source
    }

    static func link(to source: URL) -> URL? {
        var link = URLComponents()
        (link.scheme, link.host, link.queryItems) = ("glassstore", "source", [URLQueryItem(name: "url", value: source.absoluteString)])
        return link.url
    }

    private static func describe(_ error: DecodingError) -> String {
        switch error {
        case .keyNotFound(let key, _):
            "missing key '\(key.stringValue)'"
        case .typeMismatch(_, let context):
            "wrong type at \(context.codingPath.map(\.stringValue).joined(separator: "."))"
        case .valueNotFound(_, let context):
            "empty value at \(context.codingPath.map(\.stringValue).joined(separator: "."))"
        case .dataCorrupted:
            "it is not JSON"
        @unknown default:
            "unreadable JSON"
        }
    }
}
