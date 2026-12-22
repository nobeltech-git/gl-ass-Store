import Foundation
import Observation

enum AppStatus: Equatable, Sendable {
    case available
    case installed
    case updateAvailable(installed: String, latest: String)
}

enum AuthState: Equatable, Sendable {
    case signedOut
    case awaitingCode(email: String, hint: String?)
    case signedIn(account: String, team: String?)
}

struct Integrations: Sendable, Equatable {
    var liveContainer = false
    var sideStore = false
    var altStore = false
}

@MainActor
@Observable
final class StoreModel {
    // Sources
    private(set) var sources: [StoreSource] = []
    private(set) var loadingSourceIDs: Set<String> = []
    private(set) var refreshingApps: Set<String> = []
    private(set) var lastRefresh: Date?
    var searchText = ""
    var lastError: String?

    // Device / integrations
    private(set) var installedVersions: [String: String] = [:]
    var integrations = Integrations()

    // Signing setup
    var authState: AuthState = .signedOut
    var anisetteStatus = "Not checked"
    var pairingSummary: String?
    private(set) var developerTeams: [DeveloperTeam] = []
    var appleSigningStatus = "Not set up"

    private var pending: PendingAppleSession?

    private let defaults: UserDefaults
    private static let sourcesKey = "com.illia.glassstore.sourceURLs"
    private static let anisetteKey = "com.illia.glassstore.anisetteServer"
    private static let sessionAccount = "appleSession"

    init(defaults: UserDefaults = .standard) {
        self.defaults = defaults
    }

    // MARK: - Derived state

    var anisetteServer: String {
        get { defaults.string(forKey: Self.anisetteKey) ?? AnisetteClient.defaultServer }
        set { defaults.set(newValue, forKey: Self.anisetteKey) }
    }

    var deviceUDID: String? { DeviceInfo.udid }

    var allApps: [StoreApp] { sources.flatMap(\.apps) }

    var searchResults: [StoreApp] {
        let query = searchText.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !query.isEmpty else { return allApps }
        return allApps.filter { app in
            app.name.localizedCaseInsensitiveContains(query)
                || app.developer.localizedCaseInsensitiveContains(query)
                || app.bundleIdentifier.localizedCaseInsensitiveContains(query)
        }
    }

    var installedApps: [StoreApp] {
        searchResults.filter { installedVersions[$0.bundleIdentifier] != nil }
    }

    var availableApps: [StoreApp] {
        searchResults.filter { installedVersions[$0.bundleIdentifier] == nil }
    }

    var updatesCount: Int {
        allApps.filter { app in
            if case .updateAvailable = status(for: app) { return true }
            return false
        }.count
    }

    var sourceURLs: [URL] {
        let stored = defaults.stringArray(forKey: Self.sourcesKey) ?? []
        return stored.compactMap(URL.init(string:))
    }

    var availableTargets: [InstallTarget] {
        InstallRouter.availableTargets()
    }

    func status(for app: StoreApp) -> AppStatus {
        guard let installed = installedVersions[app.bundleIdentifier] else { return .available }
        if let latest = app.latest?.version,
           !installed.isEmpty,
           Self.isNewer(latest, than: installed) {
            return .updateAvailable(installed: installed, latest: latest)
        }
        return .installed
    }

    nonisolated static func isNewer(_ candidate: String, than installed: String) -> Bool {
        let lhs = candidate.split(separator: ".").map { Int($0) ?? 0 }
        let rhs = installed.split(separator: ".").map { Int($0) ?? 0 }
        for index in 0..<max(lhs.count, rhs.count) {
            let left = index < lhs.count ? lhs[index] : 0
            let right = index < rhs.count ? rhs[index] : 0
            if left != right { return left > right }
        }
        return false
    }

    // MARK: - Lifecycle

    /// Called once when the home screen appears.
    func start() async {
        await IPASigner.shared.removeAbandonedWork()
        restoreAuth()
        if let record = PairingStore.load() {
            pairingSummary = "Paired · host \(record.shortHostID)…"
        }
        await reloadInstalled()
        checkIntegrations()
        await restoreSavedSources()
    }

    func reloadInstalled() async {
        installedVersions = AppInventory.installedApps()
    }

    func checkIntegrations() {
        var next = Integrations()
        next.liveContainer = installedVersions["com.kdt.livecontainer"] != nil || InstallRouter.canOpen("livecontainer")
        next.sideStore = installedVersions["com.SideStore.SideStore"] != nil || InstallRouter.canOpen("sidestore")
        next.altStore = installedVersions["com.rileytestut.AltStore"] != nil || InstallRouter.canOpen("altstore")
        integrations = next
    }

    // MARK: - Sources

    func restoreSavedSources() async {
        let urls = sourceURLs
        guard !urls.isEmpty, sources.isEmpty else { return }
        await load(urls: urls, remember: false)
    }

    func addSource(_ rawInput: String) async {
        guard let url = SourceLoader.normalize(rawInput) else {
            lastError = SourceError.invalidURL.localizedDescription
            return
        }
        await load(urls: [url], remember: true)
    }

    func removeSource(_ source: StoreSource) {
        sources.removeAll { $0.id == source.id }
        persist()
    }

    /// Refresh every source, one after another.
    func refreshAll() async {
        await load(urls: sources.map(\.url), remember: false)
        lastRefresh = Date()
        await reloadInstalled()
        checkIntegrations()
    }

    /// Refresh just the source that carries this app.
    func refresh(app: StoreApp) async {
        let url = app.sourceURL
        refreshingApps.insert(app.id)
        defer { refreshingApps.remove(app.id) }
        await load(urls: [url], remember: false)
        await reloadInstalled()
    }

    private func load(urls: [URL], remember: Bool) async {
        guard !urls.isEmpty else { return }

        for url in urls {
            loadingSourceIDs.insert(url.absoluteString)
            do {
                let source = try await SourceLoader.load(from: url)
                sources.removeAll { $0.id == source.id || $0.url == source.url }
                sources.append(source)
                lastError = nil
            } catch {
                lastError = "\(url.host() ?? url.absoluteString): \(error.localizedDescription)"
            }
            loadingSourceIDs.remove(url.absoluteString)
        }

        sources.sort { $0.name.localizedCaseInsensitiveCompare($1.name) == .orderedAscending }
        if remember {
            persist()
        }
    }

    private func persist() {
        defaults.set(sources.map(\.url.absoluteString), forKey: Self.sourcesKey)
    }

    // MARK: - Install (hand-off)

    func install(_ app: StoreApp, version: StoreVersion, using target: InstallTarget) async throws {
        try await InstallRouter.install(app: app, version: version, using: target)
        await reloadInstalled()
    }

    // MARK: - Anisette

    func checkAnisette() async {
        do {
            let data = try await AnisetteClient.fetch(server: anisetteServer)
            anisetteStatus = "OK · machine \(String(data.machineID.prefix(8)))…"
        } catch {
            anisetteStatus = error.localizedDescription
        }
    }

    private func fetchAnisette() async throws -> AnisetteData {
        do {
            let data = try await AnisetteClient.fetch(server: anisetteServer)
            anisetteStatus = "OK"
            return data
        } catch {
            anisetteStatus = error.localizedDescription
            throw error
        }
    }

    // MARK: - Apple ID

    func signIn(email: String, password: String) async throws {
        let anisette = try await fetchAnisette()
        let outcome = try await AppleAuthService.signIn(email: email, password: password, anisette: anisette)

        switch outcome {
        case .signedIn(let session):
            let team = try? await teamName(session: session, anisette: anisette)
            try save(session)
            pending = nil
            authState = .signedIn(account: session.account, team: team)

        case .needsTwoFactor(let pendingSession, let hint):
            pending = pendingSession
            authState = .awaitingCode(email: email, hint: hint)
        }
    }

    func submitCode(_ code: String) async throws {
        guard let pending else { throw AppleAuthError.noPendingSession }
        let anisette = try await fetchAnisette()
        let session = try await AppleAuthService.verifyTwoFactor(code: code, pending: pending, anisette: anisette)
        let team = try? await teamName(session: session, anisette: anisette)
        try save(session)
        self.pending = nil
        authState = .signedIn(account: session.account, team: team)
    }

    func cancelPendingSignIn() {
        pending = nil
        authState = .signedOut
    }

    func signOut() {
        Keychain.delete(account: Self.sessionAccount)
        developerTeams = []
        appleSigningStatus = "Not set up"
        pending = nil
        authState = .signedOut
    }

    private func teamName(session: AppleSession, anisette: AnisetteData) async throws -> String? {
        guard !session.authToken.isEmpty else { return nil }
        let teams = try await AppleAuthService.teams(session: session, anisette: anisette)
        developerTeams = teams
        if teams.count == 1, let only = teams.first {
            defaults.set(only.teamID, forKey: "signingTeam.\(session.dsid)")
        }
        return teams.first?.name
    }

    private func save(_ session: AppleSession) throws {
        try Keychain.save(JSONEncoder().encode(session), account: Self.sessionAccount)
    }

    private func storedSession() throws -> AppleSession {
        guard let data = Keychain.load(account: Self.sessionAccount),
              let session = try? JSONDecoder().decode(AppleSession.self, from: data) else {
            throw AppleDeveloperError.message("Sign in with your Apple ID first.")
        }
        return session
    }

    var signingTeamID: String {
        guard let session = try? storedSession() else { return "" }
        return defaults.string(forKey: "signingTeam.\(session.dsid)") ?? ""
    }

    var registrationUDID: String {
        defaults.string(forKey: "signingDeviceUDID") ?? deviceUDID ?? ""
    }

    func loadSigningTeams() async throws {
        let session = try storedSession()
        _ = try await teamName(session: session, anisette: fetchAnisette())
        appleSigningStatus = await AppleSigningService.shared.hasIdentity(dsid: session.dsid, teamID: signingTeamID)
            ? "Certificate ready" : "Not set up"
    }

    func configureAppleSigning(teamID: String, udid: String) throws {
        guard developerTeams.contains(where: { $0.teamID == teamID }) else {
            throw AppleDeveloperError.message("Choose a developer team from this Apple ID.")
        }
        let device = udid.trimmingCharacters(in: .whitespacesAndNewlines)
        guard AppleSigningService.validUDID(device) else {
            throw AppleDeveloperError.message("Enter the hardware UDID from Finder or your device-management tool.")
        }
        let session = try storedSession()
        defaults.set(teamID, forKey: "signingTeam.\(session.dsid)")
        defaults.set(device, forKey: "signingDeviceUDID")
    }

    func appleSigningContext() async throws -> AppleSigningContext {
        let session = try storedSession()
        let anisette = try await fetchAnisette()
        let teams = try await AppleAuthService.teams(session: session, anisette: anisette)
        guard teams.contains(where: { $0.teamID == signingTeamID }) else {
            throw AppleDeveloperError.message("Open Apple ID signing settings and select a developer team.")
        }
        let server = anisetteServer
        let client = AppleDeveloperClient(session: session, anisette: anisette,
            anisetteProvider: { try await AnisetteClient.fetch(server: server) })
        return AppleSigningContext(client: client,
            teamID: signingTeamID, deviceUDID: registrationUDID, deviceName: DeviceInfo.name)
    }

    func prepareAppleSigning() async throws {
        appleSigningStatus = "Requesting certificate and registering device…"
        do {
            try await AppleSigningService.shared.prepare(context: appleSigningContext())
            appleSigningStatus = "Certificate ready"
        } catch {
            appleSigningStatus = "Setup failed"
            throw error
        }
    }

    private func restoreAuth() {
        guard let data = Keychain.load(account: Self.sessionAccount),
              let session = try? JSONDecoder().decode(AppleSession.self, from: data) else {
            authState = .signedOut
            return
        }
        authState = .signedIn(account: session.account, team: nil)
    }

    // MARK: - Pairing

    func importPairing(text: String) {
        do {
            let record = try PairingStore.save(plistText: text)
            pairingSummary = "Paired · host \(record.shortHostID)…"
            lastError = nil
        } catch {
            lastError = error.localizedDescription
        }
    }

    func importPairing(fileURL: URL) {
        do {
            let record = try PairingStore.save(fileURL: fileURL)
            pairingSummary = "Paired · host \(record.shortHostID)…"
            lastError = nil
        } catch {
            lastError = error.localizedDescription
        }
    }

    func forgetPairing() {
        PairingStore.clear()
        pairingSummary = nil
    }
}
