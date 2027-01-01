import Combine
import CryptoKit
import Foundation
import UIKit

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

/// An IPA the user picked, copied and read, waiting to be installed.
struct PendingInstall: Identifiable, Sendable {
    static let prefix = "GlassStore-import-"

    let id = UUID()
    let file: URL
    /// Where it can be downloaded again, or the picked file.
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
    @Published private(set) var sourceURLs: [URL] = []
    /// Why a source could not be read at its last try.
    @Published private(set) var sourceErrors: [URL: String] = [:]
    @Published private(set) var loadingSources = false
    @Published var lastError: String?

    // Device
    @Published private(set) var installedVersions: [String: String] = [:]
    /// The VPN that hands packets for this iPhone back to it.
    @Published private(set) var vpn: VPNKind = .localDevVPN

    // Signing setup
    @Published var authState: AuthState = .signedOut
    @Published var anisetteStatus = "Not checked"
    @Published var pairingSummary: String?
    @Published private(set) var developerTeams: [DeveloperTeam] = []
    @Published var appleSigningStatus = "Not set up"
    /// Filled when Apple has no room for a new certificate.
    @Published private(set) var replaceableCertificates: [ListedCertificate] = []
    @Published private(set) var managedApps: [InstalledAppRecord] = [] { didSet { ExpiryReminder.plan(for: managedApps) } }
    /// What just succeeded, shown for a few seconds.
    @Published private(set) var success: String?
    @Published private(set) var installInProgress = false
    @Published private(set) var installationMessage = "Ready"
    @Published private(set) var installationProgress: Double = 0
    @Published var deviceConnectionStatus = "Not checked"
    private let managedStore = InstalledAppStore()

    private var pending: PendingAppleSession?

    private let defaults: UserDefaults
    private static let sourcesKey = "com.illia.glassstore.sourceURLs"
    private static let knownDefaultsKey = "knownDefaultSources"
    private static let vpnKey = "vpnKind"
    private static let wireGuardAccount = "wireGuardKeys"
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

    var allApps: [StoreApp] { sources.flatMap(\.apps) }

    func status(for app: StoreApp) -> AppStatus {
        let managed = managedApps.first { $0.id == app.bundleIdentifier }
        guard let installed = managed.flatMap({ installedVersions[$0.signedBundleID] ?? $0.version })
            ?? installedVersions[app.bundleIdentifier] else { return .available }
        if let latest = app.latest, latest.isSupported,
           GlassStoreRelease.isNewer(latest.version, than: installed) {
            return .updateAvailable(installed: installed, latest: latest.version)
        }
        return .installed
    }

    /// The listing with a newer version of an installed app: from the source it came from
    /// when that still has it, or else from any.
    func update(for record: InstalledAppRecord) -> StoreApp? {
        let listed = allApps.filter { $0.bundleIdentifier == record.id }
        guard let app = listed.first(where: { $0.versions.contains { $0.downloadURL == record.downloadURL } }) ?? listed.first,
              case .updateAvailable = status(for: app) else { return nil }
        return app
    }

    private func celebrate(_ text: String) {
        success = text
        UINotificationFeedbackGenerator().notificationOccurred(.success)
        Task {
            try? await Task.sleep(nanoseconds: 4_000_000_000)
            if success == text { success = nil }
        }
    }

    // MARK: - Lifecycle

    /// Called once when the app opens.
    func start() async {
        await IPASigner.shared.removeAbandonedWork()
        PendingInstall.removeAbandoned()
        restoreVPN()
        do { managedApps = try managedStore.load() }
        catch { lastError = "Could not read the app refresh index: \(error.localizedDescription)" }
        restoreAuth()
        if let record = PairingStore.load() {
            pairingSummary = "Paired · host \(record.shortHostID)…"
        }
        await reloadInstalled()
        restoreSources()
    }

    func reloadInstalled() async {
        installedVersions = AppInventory.installedApps()
    }

    // MARK: - VPN

    private func restoreVPN() {
        vpn = defaults.string(forKey: Self.vpnKey).flatMap(VPNKind.init) ?? .localDevVPN
        if vpn == .wireGuard { try? startWireGuard() }
    }

    func use(_ kind: VPNKind) throws {
        // Left running when another VPN is chosen: it is idle without the WireGuard app,
        // and its port is not free at once after stopping.
        if kind == .wireGuard { try startWireGuard() }
        vpn = kind
        defaults.set(kind.rawValue, forKey: Self.vpnKey)
    }

    private func wireGuardKeys() throws -> WireGuardKeys {
        if let data = Keychain.load(account: Self.wireGuardAccount),
           let keys = try? JSONDecoder().decode(WireGuardKeys.self, from: data) { return keys }
        let keys = WireGuardKeys.generate()
        try Keychain.save(JSONEncoder().encode(keys), account: Self.wireGuardAccount)
        return keys
    }

    private func startWireGuard() throws { try WireGuardReflector.shared.start(keys: wireGuardKeys()) }

    /// The tunnel for the WireGuard app to import.
    func wireGuardConfiguration() throws -> Data { Data(try wireGuardKeys().configuration().utf8) }

    /// Everything that talks to the device gets its address here, so that GlassStore's
    /// end of the WireGuard tunnel is up by then.
    private func readyEndpoint() throws -> DeviceEndpoint {
        if vpn == .wireGuard { try startWireGuard() }
        return deviceEndpoint
    }

    func checkVPN() async throws -> Bool { await LoopbackProbe.check(host: try readyEndpoint().host) }

    // MARK: - Sources

    private func restoreSources() {
        var urls = (defaults.stringArray(forKey: Self.sourcesKey) ?? []).compactMap(URL.init(string:))
        // A default source joins once; removing it is remembered.
        let known = Set(defaults.stringArray(forKey: Self.knownDefaultsKey) ?? [])
        urls += DefaultSources.all.filter { !known.contains($0.url) }.compactMap { URL(string: $0.url) }.filter { !urls.contains($0) }
        defaults.set(Array(known.union(DefaultSources.all.map(\.url))), forKey: Self.knownDefaultsKey)
        sourceURLs = urls
        saveSources()
        sources = listedURLs.compactMap(SourceLoader.cached)
    }

    /// The user's own source comes first.
    private var listedURLs: [URL] { (OwnSource.exported.map { [$0] } ?? []) + sourceURLs }

    private func saveSources() { defaults.set(sourceURLs.map(\.absoluteString), forKey: Self.sourcesKey) }

    /// Reads every source again, all at once. One that cannot be reached keeps what it had.
    func reloadSources() async {
        guard !loadingSources else { return }
        loadingSources = true
        defer { loadingSources = false }
        let urls = listedURLs
        await withTaskGroup(of: (URL, Result<StoreSource, Error>).self) { group in
            for url in urls {
                group.addTask {
                    do { return (url, .success(try await SourceLoader.load(from: url))) } catch { return (url, .failure(error)) }
                }
            }
            for await (url, result) in group {
                // It may have been removed meanwhile.
                guard listedURLs.contains(url) else { continue }
                switch result {
                case .success(let source): show(source)
                case .failure(let error): sourceErrors[url] = error.localizedDescription
                }
            }
        }
    }

    private func show(_ source: StoreSource) {
        sourceErrors[source.url] = nil
        let order = listedURLs
        sources = (sources.filter { $0.url != source.url && order.contains($0.url) } + [source])
            .sorted { (order.firstIndex(of: $0.url) ?? 0) < (order.firstIndex(of: $1.url) ?? 0) }
    }

    /// Adds a source once it was read, so that a wrong address is not kept.
    func addSource(_ input: String) async throws {
        guard let url = SourceLoader.normalize(input) else { throw SourceError.invalidURL }
        let source = try await SourceLoader.load(from: url)
        if !sourceURLs.contains(url) {
            sourceURLs.append(url)
            saveSources()
        }
        show(source)
    }

    func removeSource(_ url: URL) {
        sourceURLs.removeAll { $0 == url }
        sources.removeAll { $0.url == url }
        sourceErrors[url] = nil
        SourceLoader.forget(url)
        saveSources()
    }

    func showOwnSource(at url: URL) async throws { show(try await SourceLoader.load(from: url)) }

    // MARK: - Install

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

    /// iOS before 17.4 has no remote pairing tunnel; there the older kind of file is used.
    static var usesLockdownPairing: Bool {
        if #available(iOS 17.4, *) { return false }
        return true
    }

    var isPaired: Bool { PairingStore.load().map { $0.format == .remote || Self.usesLockdownPairing } ?? false }

    var isSigningReady: Bool {
        guard case .signedIn = authState else { return false }
        return !signingTeamID.isEmpty
    }

    var onDeviceSetupComplete: Bool { isPaired && isSigningReady }

    private func pairingData() throws -> Data {
        guard isPaired else {
            throw DeviceInstallError.setup("Pair this iPhone with GlassStore first, in Settings → Pairing.")
        }
        return try PairingStore.exportData()
    }

    func checkDeviceConnection() async throws {
        deviceConnectionStatus = "Connecting…"
        do {
            let udid = try await DeviceInstaller.shared.probe(pairing: pairingData(), endpoint: readyEndpoint())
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

    private func downloadIPA(_ url: URL, sha256: String? = nil) async throws -> URL {
        guard url.scheme?.lowercased() == "https" else { throw SigningError.message("The app download must use HTTPS.") }
        let progress = DownloadProgress { value in Task { @MainActor [weak self] in self?.installationProgress = value } }
        let (file, response) = try await URLSession.shared.download(for: URLRequest(url: url, timeoutInterval: 300), delegate: progress)
        guard let response = response as? HTTPURLResponse, (200..<300).contains(response.statusCode),
              response.url?.scheme?.lowercased() == "https" else {
            try? FileManager.default.removeItem(at: file)
            throw SigningError.message("The app download failed.")
        }
        if let sha256, !sha256.isEmpty {
            let matches = try await Task.detached { try Self.hash(of: file) == sha256.lowercased() }.value
            guard matches else {
                try? FileManager.default.removeItem(at: file)
                throw SigningError.message("The download does not match the checksum its source gives, so it was not installed.")
            }
        }
        installationProgress = 0
        return file
    }

    private nonisolated static func hash(of file: URL) throws -> String {
        let handle = try FileHandle(forReadingFrom: file)
        defer { try? handle.close() }
        var hasher = SHA256()
        while let chunk = try handle.read(upToCount: 1024 * 1024), !chunk.isEmpty { hasher.update(data: chunk) }
        return hasher.finalize().map { String(format: "%02x", $0) }.joined()
    }

    /// Downloads an app of a source and reads what it is.
    func prepareInstall(_ app: StoreApp, version: StoreVersion) async throws -> PendingInstall {
        try beginInstall()
        defer { installInProgress = false }
        installationMessage = "Downloading \(app.name)…"
        let file = try await downloadIPA(version.downloadURL, sha256: version.sha256)
        defer { try? FileManager.default.removeItem(at: file) }
        return try await prepareInstall(file, source: version.downloadURL)
    }

    /// Copies a picked IPA, whose access ends with the file picker, and reads what it is.
    func prepareInstall(_ url: URL, source: URL? = nil) async throws -> PendingInstall {
        try await Task.detached(priority: .userInitiated) {
            let fm = FileManager.default
            let scoped = url.startAccessingSecurityScopedResource()
            defer { if scoped { url.stopAccessingSecurityScopedResource() } }
            let directory = fm.temporaryDirectory.appendingPathComponent("\(PendingInstall.prefix)\(UUID().uuidString)")
            try fm.createDirectory(at: directory, withIntermediateDirectories: true)
            do {
                let file = directory.appendingPathComponent("app.ipa")
                try fm.copyItem(at: url, to: file)
                return PendingInstall(file: file, source: source ?? url, package: try PackageInfo.inspect(file))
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
        let pairing = try pairingData()
        installationMessage = "Connecting to device…"
        let udid = try await DeviceInstaller.shared.probe(pairing: pairing, endpoint: readyEndpoint())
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
        try await DeviceInstaller.shared.install(ipa: signed, pairing: pairingData(), endpoint: readyEndpoint(), expectedUDID: udid) { [weak self] value in
            Task { @MainActor in self?.installationProgress = value }
        }
        do {
            managedApps = try managedStore.record(originalID: originalID, downloadURL: downloadURL, originalIPA: original, signed: metadata,
                                                  kind: package.kind, embedsCertificate: embedCertificate && package.canEmbedCertificate)
        } catch {
            throw SigningError.message("The app installed, but its refresh cache could not be saved: \(error.localizedDescription)")
        }
        installationMessage = "Installed \(metadata.name)"
        celebrate("\(metadata.name) is ready")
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
        restoreVPN()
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
        installationMessage = "Preparing GlassStore refresh…"
        let original = try await AppSnapshot.shared.makeIPA(bundle: Bundle.main.bundleURL)
        defer { try? FileManager.default.removeItem(at: original.deletingLastPathComponent()) }
        try await installGlassStore(original)
    }

    /// Installs a new GlassStore over this one. Under the same name iOS keeps its data:
    /// apps, sources, sign-in, pairing and settings.
    func updateGlassStore(to release: GlassStoreRelease) async throws {
        guard onDeviceSetupComplete else { throw SigningError.message("Finish setup first, so GlassStore can install its update.") }
        try beginInstall()
        defer { installInProgress = false }
        installationMessage = "Downloading GlassStore \(release.version)…"
        let file = try await downloadIPA(release.ipa)
        defer { try? FileManager.default.removeItem(at: file) }
        let package = try PackageInfo.inspect(file)
        guard package.bundleID == GlassStoreRelease.bundleID, GlassStoreRelease.isNewer(package.version, than: UpdateChecker.current) else {
            throw SigningError.message("This release does not hold a newer GlassStore, so nothing was changed.")
        }
        try await installGlassStore(file)
    }

    private func installGlassStore(_ original: URL) async throws {
        installationMessage = "Connecting to device…"
        let udid = try await DeviceInstaller.shared.probe(pairing: pairingData(), endpoint: readyEndpoint())
        defaults.set(udid, forKey: "signingDeviceUDID")
        var context = try await appleSigningContext()
        // Updating this process must retain its installed identifier, so its
        // container and Keychain remain accessible after the app restarts.
        context.preserveBundleIdentifier = true
        installationMessage = "Signing GlassStore…"
        let signed = try await IPASigner.shared.sign(localURL: original, identity: .appleID(context),
                                                     options: SigningOptions(installedBundleID: Bundle.main.bundleIdentifier))
        defer { try? FileManager.default.removeItem(at: signed) }
        installationMessage = "Installing GlassStore; the app will close…"
        try await DeviceInstaller.shared.install(ipa: signed, pairing: pairingData(), endpoint: readyEndpoint(), expectedUDID: udid) { _ in }
        // iOS may terminate us before this returns. Expiration is always read
        // from the installed bundle after relaunch, never assumed in advance.
        installationMessage = "Done. Reopen GlassStore if it closes."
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

    func importPairing(text: String) throws { try remember(PairingStore.save(plistText: text)) }
    func importPairing(fileURL: URL) throws { try remember(PairingStore.save(fileURL: fileURL)) }
    func importPairing(_ data: Data) throws { try remember(PairingStore.save(data)) }

    private func remember(_ record: PairingRecord) throws {
        pairingSummary = "Paired · host \(record.shortHostID)…"
        deviceConnectionStatus = "Not checked"
        if let udid = record.deviceUDID, AppleSigningService.validUDID(udid) { defaults.set(udid, forKey: "signingDeviceUDID") }
    }

    func forgetPairing() {
        PairingStore.clear()
        pairingSummary = nil
    }
}

/// How this iPhone is reached from itself.
enum VPNKind: String, CaseIterable, Identifiable, Sendable {
    case localDevVPN, wireGuard, other

    var id: String { rawValue }

    var title: String {
        switch self {
        case .localDevVPN: "LocalDevVPN"
        case .wireGuard: "WireGuard"
        case .other: "Other VPN"
        }
    }
}

private final class DownloadProgress: NSObject, URLSessionTaskDelegate, @unchecked Sendable {
    private let report: @Sendable (Double) -> Void
    private var observation: NSKeyValueObservation?

    init(report: @escaping @Sendable (Double) -> Void) { self.report = report }

    func urlSession(_ session: URLSession, didCreateTask task: URLSessionTask) {
        observation = task.progress.observe(\.fractionCompleted) { [report] progress, _ in report(progress.fractionCompleted) }
    }
}
