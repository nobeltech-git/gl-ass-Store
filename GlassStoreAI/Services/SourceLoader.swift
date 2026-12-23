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

/// Stateless fetcher for AltStore-format source JSON.
enum SourceLoader {
    static func load(from url: URL, session: URLSession = .shared) async throws -> StoreSource {
        var request = URLRequest(url: url)
        request.setValue("application/json", forHTTPHeaderField: "Accept")
        request.timeoutInterval = 30

        let (data, response) = try await session.data(for: request)
        guard let http = response as? HTTPURLResponse else {
            throw SourceError.notASource("no HTTP response")
        }
        guard (200..<300).contains(http.statusCode) else {
            throw SourceError.badStatus(http.statusCode)
        }

        do {
            let document = try JSONDecoder().decode(SourceDocument.self, from: data)
            return document.asStoreSource(at: url)
        } catch let error as DecodingError {
            throw SourceError.notASource(Self.describe(error))
        }
    }

    /// Normalises user input: bare domains get https://, and a trailing
    /// "/apps.json" is optional for most hosts but not for all, so we keep
    /// whatever path the user typed.
    static func normalize(_ raw: String) -> URL? {
        let trimmed = raw.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return nil }

        if let url = URL(string: trimmed), url.scheme != nil, url.host() != nil {
            return url
        }
        if let url = URL(string: "https://\(trimmed)"), url.host() != nil {
            return url
        }
        return nil
    }

    private static func describe(_ error: DecodingError) -> String {
        switch error {
        case .keyNotFound(let key, _):
            "missing key '\(key.stringValue)'"
        case .typeMismatch(_, let context):
            "wrong type at \(context.codingPath.map(\.stringValue).joined(separator: "."))"
        case .valueNotFound(_, let context):
            "empty value at \(context.codingPath.map(\.stringValue).joined(separator: "."))"
        case .dataCorrupted(let context):
            "corrupted JSON (\(context.debugDescription))"
        @unknown default:
            "unreadable JSON"
        }
    }
}
