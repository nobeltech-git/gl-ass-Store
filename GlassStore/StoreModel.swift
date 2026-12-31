import Foundation
import Combine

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

/// An IPA the user picked, copied and read, waiting to be installed.
struct PendingInstall: Identifiable, Sendable {
    static let prefix = "GlassStore-import-"

    let id = UUID()
    let file: URL
    let source: URL
    let package: PackageInfo

    /// Copies left behind when the app was closed before they were installed.
    static func removeAbandoned() {
        let fm = FileManager.default
        for item in (try? fm.contentsOfDirectory(at: fm.temporaryDirectory, includingPropertiesForKeys: nil)) ?? []
            where item.lastPathComponent.hasPrefix(prefix) || item.lastPathComponent == SavedIPA.shareFolder {
            try? fm.removeItem(at: item)
        }
    }
}

@MainActor
final class StoreModel: ObservableObject {
    // Sources
    @Published private(set) var sources: [StoreSource] = []
    @Published private(set) var loadingSourceIDs: Set<String> = []
    @Published private(set) var refreshingApps: Set<String> = []
    @Published private(set) var lastRefresh: Date?
    @Published var searchText = ""
    @Published var lastError: String?

    // Device / integrations
    @Published private(set) var installedVersions: [String: String] = [:]
    @Published var integrations = Integrations()

    // Signing setup
    @Published var authState: AuthState = .signedOut
    @Published var anisetteStatus = "Not checked"
    @Published var pairingSummary: String?
    @Published private(set) var developerTeams: [DeveloperTeam] = []
    @Published var appleSigningStatus = "Not set up"
    /// Filled when Apple has no room for a new certificate.
    @Published private(set) var replaceableCertificates: [ListedCertificate] = []
    @Published private(set) var managedApps: [InstalledAppRecord] = []
    @Published private(set) var installInProgress = false
    @Published private(set) var installationMessage = "Ready"
    @Published private(set) var installationProgress: Double = 0
    @Published var deviceConnectionStatus = "Not checked"
    /// As last read from the device; other tools can change it at any time.
    @Published private(set) var sideloadedApps: [SideloadedApp] = []
    @Published private(set) var sideloadedCheckedAt: Date?
    private let managedStore = InstalledAppStore()

    private var pending: PendingAppleSession?

    private let defaults: UserDefaults
    private static let sourcesKey = "com.illia.glassstore.sourceURLs"
    private static let anisetteKey = "com.illia.glassstore.anisetteServer"
    private static let sessionAccount = "appleSession"
    private static let identityAccount = "anisetteIdentity"

    init(defaults: UserDefaults = .standard) {
        self.defaults = defaults
    }

    // MARK: - Derived state

    var anisetteServer: String {
        get { defaults.string(forKey: Self.anisetteKey) ?? AnisetteClient.defaultServer }
        set { objectWillChange.send(); defaults.set(newValue, forKey: Self.anisetteKey) }
    }

    var deviceUDID: String? { DeviceInfo.udid }

    /// UDID of the iPhone this pairing file was created for.
    var pairedUDID: String? { PairingStore.load()?.deviceUDID }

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
        searchResults.filter { status(for: $0) != .available }
    }

    var availableApps: [StoreApp] {
        searchResults.filter { status(for: $0) == .available }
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
        let managed = managedApps.first { $0.id == app.bundleIdentifier }
        guard let installed = managed.flatMap({ installedVersions[$0.signedBundleID] ?? $0.version })
            ?? installedVersions[app.bundleIdentifier] else { return .available }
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
        PendingInstall.removeAbandoned()
        restoreSideloaded()
        do { managedApps = try managedStore.load() }
        catch { lastError = "Could not read the app refresh index: \(error.localizedDescription)" }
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
        await refreshManagedApps()
    }

    /// Refresh just the source that carries this app.
    func refresh(app: StoreApp) async {
        if let managed = managedApps.first(where: { $0.id == app.bundleIdentifier }) {
            do { try await refreshManagedApp(managed) }
            catch { lastError = error.localizedDescription }
            return
        }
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
        if target == .glassStore {
            guard let url = version.downloadURL else { throw InstallRouteError.noDownloadURL }
            try await installManaged(downloadURL: url, originalID: app.bundleIdentifier)
            return
        }
        try await InstallRouter.install(app: app, version: version, using: target)
        await reloadInstalled()
    }

    var deviceEndpoint: DeviceEndpoint {
        let port = defaults.integer(forKey: "devicePort")
        return DeviceEndpoint(host: defaults.string(forKey: "deviceHost") ?? "10.7.0.1",
                       port: port > 0 ? UInt16(exactly: port) ?? 49152 : 49152)
    }

    func configureDeviceEndpoint(host: String, port: UInt16) throws {
        let endpoint = DeviceEndpoint(host: host.trimmingCharacters(in: .whitespacesAndNewlines), port: port)
        _ = try endpoint.socketAddress()
        defaults.set(endpoint.host, forKey: "deviceHost")
        defaults.set(Int(endpoint.port), forKey: "devicePort")
    }

    var onDeviceSetupComplete: Bool {
        guard case .signedIn = authState else { return false }
        return PairingStore.load()?.format == .remote && !signingTeamID.isEmpty
    }

    private func remotePairingData() throws -> Data {
        guard PairingStore.load()?.format == .remote else {
            throw DeviceInstallError.setup("Import a remote pairing file from GlassStore Pairing Helper. A legacy lockdown file cannot establish the modern on-device connection.")
        }
        return try PairingStore.exportData()
    }

    func checkDeviceConnection() async throws {
        deviceConnectionStatus = "Connecting…"
        do {
            let udid = try await DeviceInstaller.shared.probe(pairing: remotePairingData(), endpoint: deviceEndpoint)
            defaults.set(udid, forKey: "signingDeviceUDID")
            deviceConnectionStatus = "Connected to this device"
        } catch {
            deviceConnectionStatus = "Connection failed"
            throw error
        }
    }

    private func beginInstall() throws {
        guard !installInProgress else { throw SigningError.message("Another install or refresh is in progress.") }
        installInProgress = true
        installationProgress = 0
    }

    private func downloadIPA(_ url: URL) async throws -> URL {
        guard url.scheme?.lowercased() == "https" else { throw SigningError.message("The app download must use HTTPS.") }
        let (file, response) = try await URLSession.shared.download(for: URLRequest(url: url, timeoutInterval: 300))
        guard let response = response as? HTTPURLResponse, (200..<300).contains(response.statusCode),
              response.url?.scheme?.lowercased() == "https" else {
            try? FileManager.default.removeItem(at: file)
            throw SigningError.message("The app download failed.")
        }
        return file
    }

    func installManaged(downloadURL: URL, originalID: String) async throws {
        try beginInstall()
        defer { installInProgress = false }
        installationMessage = "Downloading app…"
        let original = try await downloadIPA(downloadURL)
        defer { try? FileManager.default.removeItem(at: original) }
        try await signAndInstall(original: original, originalID: originalID, downloadURL: downloadURL)
    }

    /// Copies a picked IPA, whose access ends with the file picker, and reads what it is.
    func prepareInstall(_ url: URL) async throws -> PendingInstall {
        try await Task.detached(priority: .userInitiated) {
            let fm = FileManager.default
            let scoped = url.startAccessingSecurityScopedResource()
            defer { if scoped { url.stopAccessingSecurityScopedResource() } }
            let directory = fm.temporaryDirectory.appendingPathComponent("\(PendingInstall.prefix)\(UUID().uuidString)")
            try fm.createDirectory(at: directory, withIntermediateDirectories: true)
            do {
                let file = directory.appendingPathComponent("app.ipa")
                try fm.copyItem(at: url, to: file)
                return PendingInstall(file: file, source: url, package: try PackageInfo.inspect(file))
            } catch {
                try? fm.removeItem(at: directory)
                throw error
            }
        }.value
    }

    func discard(_ pending: PendingInstall) {
        try? FileManager.default.removeItem(at: pending.file.deletingLastPathComponent())
    }

    func install(_ pending: PendingInstall, embedCertificate: Bool) async throws {
        try beginInstall()
        defer { installInProgress = false; discard(pending) }
        try await signAndInstall(original: pending.file, originalID: pending.package.bundleID,
                                 downloadURL: pending.source, embedCertificate: embedCertificate)
    }

    private func signAndInstall(original: URL, originalID: String, downloadURL: URL, embedCertificate: Bool = false) async throws {
        let pairing = try remotePairingData()
        installationMessage = "Connecting to device…"
        let udid = try await DeviceInstaller.shared.probe(pairing: pairing, endpoint: deviceEndpoint)
        defaults.set(udid, forKey: "signingDeviceUDID")
        installationMessage = "Signing with Apple ID…"
        let context = try await appleSigningContext()
        let package = try PackageInfo.inspect(original)
        let options = SigningOptions(embedCertificate: embedCertificate,
                                     installedBundleID: managedApps.first { $0.id == originalID }?.signedBundleID)
        let signed = try await IPASigner.shared.sign(localURL: original, identity: .appleID(context), options: options)
        // This copy can hold the signing certificate, so it does not stay in the cache.
        defer { try? FileManager.default.removeItem(at: signed) }
        let metadata = try SignedPackageInfo.read(from: signed)
        try Task.checkCancellation()
        installationMessage = "Sending and installing \(metadata.name)…"
        try await DeviceInstaller.shared.install(ipa: signed, pairing: remotePairingData(), endpoint: deviceEndpoint, expectedUDID: udid) { [weak self] value in
            Task { @MainActor in self?.installationProgress = value }
        }
        do {
            managedApps = try managedStore.record(originalID: originalID, downloadURL: downloadURL, originalIPA: original, signed: metadata,
                                                  kind: package.kind, embedsCertificate: embedCertificate && package.canEmbedCertificate)
        } catch {
            throw SigningError.message("The app installed, but its refresh cache could not be saved: \(error.localizedDescription)")
        }
        forgetSideloaded(metadata.bundleID)
        installationMessage = "Installed \(metadata.name)"
        installationProgress = 1
        await reloadInstalled()
    }

    func refreshManagedApp(_ record: InstalledAppRecord) async throws {
        try beginInstall()
        defer { installInProgress = false }
        let embed = record.embedsCertificate ?? false
        let cached = try managedStore.originalIPA(for: record)
        if FileManager.default.fileExists(atPath: cached.path) {
            try await signAndInstall(original: cached, originalID: record.id, downloadURL: record.downloadURL, embedCertificate: embed)
        } else {
            guard canDownloadAgain(record) else {
                throw SigningError.message("The saved IPA of \(record.name) was deleted. Tap + and pick its IPA again to refresh it.")
            }
            installationMessage = "Downloading \(record.name)…"
            let downloaded = try await downloadIPA(record.downloadURL)
            defer { try? FileManager.default.removeItem(at: downloaded) }
            try await signAndInstall(original: downloaded, originalID: record.id, downloadURL: record.downloadURL, embedCertificate: embed)
        }
    }

    // MARK: - Saved IPAs

    func canDownloadAgain(_ record: InstalledAppRecord) -> Bool { record.downloadURL.scheme?.lowercased() == "https" }
    func savedSize(of record: InstalledAppRecord) -> Int64? { managedStore.savedSize(of: record) }

    func savedIPA(of record: InstalledAppRecord) -> SavedIPA? {
        guard savedSize(of: record) != nil, let file = try? managedStore.originalIPA(for: record) else { return nil }
        return SavedIPA(file: file, name: "\(record.name) \(record.version)")
    }

    func icon(for record: InstalledAppRecord) async -> Data? {
        let files = managedStore
        return await Task.detached(priority: .utility) { files.icon(for: record) }.value
    }

    func deleteIPA(of record: InstalledAppRecord) throws {
        guard !installInProgress else { throw SigningError.message("Wait until the current install or refresh has finished.") }
        objectWillChange.send()
        try managedStore.deleteIPA(of: record)
    }

    func forget(_ record: InstalledAppRecord) throws {
        guard !installInProgress else { throw SigningError.message("Wait until the current install or refresh has finished.") }
        managedApps = try managedStore.forget(record)
    }

    // MARK: - Container certificate

    /// Opens the container with the current signing certificate for it to store.
    func giveCertificate(to name: String) async throws {
        let session = try storedSession()
        let letters = Array("abcdefghjkmnpqrstuvwxyz23456789")
        let password = String((0..<16).map { _ in letters.randomElement()! })
        let p12 = try await AppleSigningService.shared.exportIdentity(dsid: session.dsid, teamID: signingTeamID, password: password)
        guard await InstallRouter.giveCertificate(p12, password: password) else {
            throw SigningError.message("\(name) did not open. Trust your Apple ID in Settings → General → VPN & Device Management, open \(name) once, then hold its card here and tap Give certificate.")
        }
    }

    // MARK: - Other apps on this iPhone

    /// Apps other tools installed, such as SideStore, with their own expiry dates.
    var otherSideloadedApps: [SideloadedApp] {
        let own = Set(managedApps.map(\.signedBundleID) + [Bundle.main.bundleIdentifier ?? ""])
        return sideloadedApps.filter { !own.contains($0.bundleID) }
    }

    func checkSideloadedApps() async throws {
        let apps = try await DeviceInstaller.shared.sideloadedApps(pairing: remotePairingData(), endpoint: deviceEndpoint)
        sideloadedApps = apps.sorted { $0.expiresAt < $1.expiresAt }
        sideloadedCheckedAt = Date()
        saveSideloaded()
    }

    private func forgetSideloaded(_ bundleID: String) {
        sideloadedApps.removeAll { $0.bundleID == bundleID }
        saveSideloaded()
    }

    private func saveSideloaded() {
        defaults.set(try? JSONEncoder().encode(sideloadedApps), forKey: "sideloadedApps")
        defaults.set(sideloadedCheckedAt, forKey: "sideloadedCheckedAt")
    }

    private func restoreSideloaded() {
        sideloadedApps = defaults.data(forKey: "sideloadedApps")
            .flatMap { try? JSONDecoder().decode([SideloadedApp].self, from: $0) } ?? []
        sideloadedCheckedAt = defaults.object(forKey: "sideloadedCheckedAt") as? Date
    }

    func refreshManagedApps(onlyExpiring: Bool = false, reportErrors: Bool = true) async {
        guard !installInProgress else { return }
        let records = managedApps.filter { !onlyExpiring || $0.expiresAt < Date().addingTimeInterval(24 * 60 * 60) }
        var failures: [String] = []
        for record in records {
            if Task.isCancelled { break }
            do { try await refreshManagedApp(record) }
            catch { failures.append("\(record.name): \(error.localizedDescription)") }
        }
        if reportErrors, !failures.isEmpty { lastError = failures.joined(separator: "\n") }
    }

    func refreshInBackground() async {
        restoreAuth()
        guard onDeviceSetupComplete else { return }
        guard let entries = try? managedStore.load() else { return }
        managedApps = entries
        await refreshManagedApps(onlyExpiring: true, reportErrors: false)
        if !Task.isCancelled, let expiry = CurrentAppProfile.expiration,
           expiry < Date().addingTimeInterval(24 * 60 * 60) {
            try? await refreshGlassStore()
        }
    }

    func refreshGlassStore() async throws {
        try beginInstall()
        defer { installInProgress = false }
        let pairing = try remotePairingData()
        installationMessage = "Connecting to device…"
        let udid = try await DeviceInstaller.shared.probe(pairing: pairing, endpoint: deviceEndpoint)
        defaults.set(udid, forKey: "signingDeviceUDID")
        var context = try await appleSigningContext()
        // Updating this process must retain its installed identifier, so its
        // container and Keychain remain accessible after the app restarts.
        context.preserveBundleIdentifier = true
        installationMessage = "Preparing GlassStore refresh…"
        let original = try await AppSnapshot.shared.makeIPA(bundle: Bundle.main.bundleURL)
        defer { try? FileManager.default.removeItem(at: original.deletingLastPathComponent()) }
        let signed = try await IPASigner.shared.sign(localURL: original, identity: .appleID(context))
        installationMessage = "Refreshing GlassStore; the app may close…"
        try await DeviceInstaller.shared.install(ipa: signed, pairing: remotePairingData(), endpoint: deviceEndpoint, expectedUDID: udid) { _ in }
        // iOS may terminate us before this returns. Expiration is always read
        // from the installed bundle after relaunch, never assumed in advance.
        installationMessage = "Refresh submitted. Reopen GlassStore if it closes."
    }

    // MARK: - Anisette

    func checkAnisette() async {
        anisetteStatus = "Checking…"
        do {
            let info = try await AnisetteClient.advertised(by: anisetteServer)
            anisetteStatus = "OK · \(info.clientInfo.prefix { $0 != ">" }.dropFirst())"
        } catch {
            anisetteStatus = error.localizedDescription
        }
    }

    private func fetchAnisette(for session: AppleSession) async throws -> AnisetteData {
        guard let identity = session.identity else { throw AnisetteError.identityLost }
        do {
            let data = try await AnisetteClient.headers(for: identity, preferred: anisetteServer)
            anisetteStatus = "OK"
            return data
        } catch {
            anisetteStatus = error.localizedDescription
            throw error
        }
    }

    // MARK: - Apple ID

    func signIn(email: String, password: String) async throws {
        let saved = Keychain.load(account: Self.identityAccount)
            .flatMap { try? JSONDecoder().decode(AnisetteIdentity.self, from: $0) }
        let outcome = try await AppleAuthService.signIn(email: email, password: password,
                                                        anisetteServer: anisetteServer, savedIdentity: saved)
        switch outcome {
        case .signedIn(let session):
            try await completeSignIn(session)

        case .needsTwoFactor(let pendingSession, let hint):
            pending = pendingSession
            authState = .awaitingCode(email: email, hint: hint)
        }
    }

    func submitCode(_ code: String) async throws {
        guard let pending else { throw AppleAuthError.noPendingSession }
        try await completeSignIn(try await AppleAuthService.verifyTwoFactor(code: code, pending: pending, anisetteServer: anisetteServer))
    }

    private func completeSignIn(_ session: AppleSession) async throws {
        try save(session)
        pending = nil
        authState = .signedIn(account: session.account, team: nil)
        // The sign-in itself worked, so a problem from here on must not undo it,
        // but it has to be seen: nothing can be signed without a team.
        do {
            let team = try await teamName(session: session, anisette: fetchAnisette(for: session))
            authState = .signedIn(account: session.account, team: team)
        } catch {
            lastError = "Signed in, but the developer team could not be loaded: \(error.localizedDescription)"
        }
    }

    func cancelPendingSignIn() {
        pending = nil
        authState = .signedOut
    }

    func signOut() {
        Keychain.delete(account: Self.sessionAccount)
        developerTeams = []
        replaceableCertificates = []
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
        // Kept after signing out as well, so that signing in again is not a new
        // machine to Apple (and usually needs no new code).
        if let identity = session.identity {
            try Keychain.save(JSONEncoder().encode(identity), account: Self.identityAccount)
        }
    }

    /// The saved session, with its developer token renewed when that has run out.
    private func currentSession() async throws -> AppleSession {
        let session = try storedSession()
        guard session.needsRenewal else { return session }
        let renewed = try await AppleAuthService.renew(session, anisetteServer: anisetteServer)
        try save(renewed)
        return renewed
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
        let session = try await currentSession()
        var lastError: Error?
        for attempt in 1...3 {
            do {
                _ = try await teamName(session: session, anisette: fetchAnisette(for: session))
                lastError = nil
                break
            } catch let error as URLError where error.code == .timedOut {
                lastError = error
                if attempt < 3 { try? await Task.sleep(nanoseconds: 2_000_000_000) }
            } catch {
                throw error
            }
        }
        if let lastError { throw lastError }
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
        let session = try await currentSession()
        let anisette = try await fetchAnisette(for: session)
        let teams = try await AppleAuthService.teams(session: session, anisette: anisette)
        guard teams.contains(where: { $0.teamID == signingTeamID }) else {
            throw AppleDeveloperError.message("Open Apple ID signing settings and select a developer team.")
        }
        let server = anisetteServer
        let client = AppleDeveloperClient(session: session, anisette: anisette,
            anisetteProvider: {
                guard let identity = session.identity else { throw AnisetteError.identityLost }
                return try await AnisetteClient.headers(for: identity, preferred: server)
            })
        return AppleSigningContext(client: client,
            teamID: signingTeamID, deviceUDID: registrationUDID, deviceName: DeviceInfo.name)
    }

    func prepareAppleSigning() async throws {
        appleSigningStatus = "Requesting certificate and registering device…"
        replaceableCertificates = []
        do {
            let context = try await appleSigningContext()
            do {
                try await AppleSigningService.shared.prepare(context: context)
            } catch AppleDeveloperError.response(AppleDeveloperError.certificateLimit, let message) {
                let certificates = try await AppleSigningService.shared.certificates(context: context)
                guard !certificates.isEmpty else {
                    throw AppleDeveloperError.message("Apple says: \(message) It lists no certificate to replace, so try again in a few minutes.")
                }
                replaceableCertificates = certificates
                appleSigningStatus = "Choose a certificate to replace"
                return
            }
            appleSigningStatus = "Certificate ready"
        } catch {
            appleSigningStatus = "Setup failed"
            throw error
        }
    }

    /// Revokes the certificate the user chose, then finishes the setup.
    func replaceCertificate(_ certificate: ListedCertificate) async throws {
        appleSigningStatus = "Removing the old certificate…"
        do {
            try await AppleSigningService.shared.revoke(serialNumber: certificate.serialNumber, context: appleSigningContext())
        } catch {
            appleSigningStatus = "Setup failed"
            throw error
        }
        try await prepareAppleSigning()
    }

    private func restoreAuth() {
        guard let data = Keychain.load(account: Self.sessionAccount),
              let session = try? JSONDecoder().decode(AppleSession.self, from: data),
              // Sessions from before 0.5.0 lack the identity they need to work.
              session.identity != nil else {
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
            if let udid = record.deviceUDID, AppleSigningService.validUDID(udid) { defaults.set(udid, forKey: "signingDeviceUDID") }
            lastError = nil
        } catch {
            lastError = error.localizedDescription
        }
    }

    func importPairing(fileURL: URL) {
        do {
            let record = try PairingStore.save(fileURL: fileURL)
            pairingSummary = "Paired · host \(record.shortHostID)…"
            if let udid = record.deviceUDID, AppleSigningService.validUDID(udid) { defaults.set(udid, forKey: "signingDeviceUDID") }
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
