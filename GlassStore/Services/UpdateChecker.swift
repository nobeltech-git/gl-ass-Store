import Foundation

/// Looks for a new GlassStore every five seconds while the app is open.
///
/// GitHub's API only answers 60 questions an hour, so the frequent look reads the
/// release feed, and the API is asked once the feed names a newer version. When GitHub
/// wants fewer requests, the checks slow down by themselves.
@MainActor
final class UpdateChecker: ObservableObject {
    /// A release newer than this app, ready to install.
    @Published private(set) var available: GlassStoreRelease?

    private static let interval: TimeInterval = 5
    private static let slowest: TimeInterval = 5 * 60
    private let feed = URL(string: "https://github.com/\(GlassStoreRelease.repository)/releases.atom")!
    private let api = URL(string: "https://api.github.com/repos/\(GlassStoreRelease.repository)/releases?per_page=20")!
    private var nextAPI = Date.distantPast
    private let session: URLSession = {
        let configuration = URLSessionConfiguration.ephemeral
        configuration.timeoutIntervalForRequest = 15
        return URLSession(configuration: configuration)
    }()

    static var current: String { Bundle.main.infoDictionary?["CFBundleShortVersionString"] as? String ?? "0" }

    /// Runs until its task is cancelled, which is when the app leaves the screen.
    func run() async {
        var wait = Self.interval
        while !Task.isCancelled {
            wait = await look() ? Self.interval : min(wait * 2, Self.slowest)
            try? await Task.sleep(nanoseconds: UInt64(wait * 1_000_000_000))
        }
    }

    /// Whether GitHub answered as it should.
    private func look() async -> Bool {
        let known = available?.version ?? Self.current
        if let data = await get(feed, accept: "application/atom+xml") {
            guard GlassStoreRelease.versions(inFeed: data).contains(where: { GlassStoreRelease.isNewer($0, than: known) }) else { return true }
            await askAPI(every: 90)
            return true
        }
        await askAPI(every: Self.slowest)
        return false
    }

    private func askAPI(every pause: TimeInterval) async {
        guard Date() >= nextAPI else { return }
        nextAPI = Date().addingTimeInterval(pause)
        guard let data = await get(api, accept: "application/vnd.github+json"),
              let newest = try? GlassStoreRelease.newest(inAPI: data),
              GlassStoreRelease.isNewer(newest.version, than: Self.current) else { return }
        if available != newest { available = newest }
    }

    private func get(_ url: URL, accept: String) async -> Data? {
        var request = URLRequest(url: url)
        request.cachePolicy = .reloadIgnoringLocalCacheData
        request.setValue(accept, forHTTPHeaderField: "Accept")
        guard let (data, response) = try? await session.data(for: request),
              (response as? HTTPURLResponse)?.statusCode == 200 else { return nil }
        return data
    }
}
