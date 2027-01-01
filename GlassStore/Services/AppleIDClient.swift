import Foundation

// The order of the sign-in steps, the request shapes and the handling of Apple's
// refusals follow BariStore (https://github.com/barismd/BariStore, MIT License,
// Copyright (c) 2026 BariStore contributors). See THIRD_PARTY_LICENSES.txt.

/// Apple's Grand Slam (GSA) sign-in endpoints and the constants the Xcode-style
/// client sends.
///
/// These are Apple's private developer endpoints, not a public API. They are the
/// same ones SideStore, AltStore and BariStore use, and Apple changes what it
/// accepts from time to time.
enum AppleAuthConfig {
    /// Lists the current address of every other Grand Slam endpoint.
    static let directoryURL = URL(string: "https://gsa.apple.com/grandslam/GsService2/lookup")!
    static let authURL = URL(string: "https://gsa.apple.com/auth")!
    static let phoneURL = URL(string: "https://gsa.apple.com/auth/verify/phone")!
    static let phoneCodeURL = URL(string: "https://gsa.apple.com/auth/verify/phone/securitycode")!
    static let teamsURL = URL(string: "https://developerservices2.apple.com/services/QH65B2/listTeams.action?clientId=XABBG36SBA")!

    static let grandSlamHeaderVersion = "1.0.1"
    static let grandSlamAuthApp = "com.apple.gs.xcode.auth"
    static let developerClientID = "XABBG36SBA"
    static let developerProtocolVersion = "QH65B2"
    static let xcodeVersion = "27.0 (27A5218g)"

    /// Apple answers a password exchange that does not name its app with -20970,
    /// "unknown account", whatever the account is.
    static let appHeaders = ["X-Apple-I-Client-Bundle-Id": "com.illia.glassstore", "X-Apple-Client-App-Name": "GlassStore"]

    /// An address that cannot be an Apple ID: example.com is nobody's.
    static let nobody = "nobody@example.com"
}

/// Where Apple sent the verification code.
enum TwoFactorChannel: Sendable, Equatable {
    case trustedDevice
    case phone(id: Int, voice: Bool)
}

/// A sign-in waiting for its 2FA code. In memory only: the password is kept
/// solely so the SRP handshake can be repeated after the code is accepted.
struct PendingAppleSession: Sendable, Equatable {
    let account: String
    let password: String
    let dsid: String
    let idmsToken: String
    let channel: TwoFactorChannel
    /// The machine Apple issued the challenge to. The code only counts for it.
    let identity: AnisetteIdentity
}

/// A signed-in Apple session. Stored in the Keychain.
struct AppleSession: Codable, Sendable, Equatable {
    var account: String
    var dsid: String
    var authToken: String
    var sessionID: String
    var scnt: String
    /// Missing in sessions saved before 0.5.0, which have to sign in again.
    var identity: AnisetteIdentity? = nil
    /// What a new `authToken` is requested with once the old one expires.
    var renewal: Renewal? = nil

    struct Renewal: Codable, Sendable, Equatable {
        let idmsToken: String
        let sessionKey: Data
        let challenge: Data
        var expiresAt: Date?
    }

    var needsRenewal: Bool {
        guard let expiresAt = renewal?.expiresAt else { return false }
        return expiresAt < Date().addingTimeInterval(10 * 60)
    }
}

struct DeveloperTeam: Codable, Sendable, Identifiable, Equatable {
    let teamID: String
    let name: String
    let type: String

    var id: String { teamID }
}

enum SignInOutcome: Sendable {
    case signedIn(AppleSession)
    case needsTwoFactor(pending: PendingAppleSession, hint: String)
}

enum AppleAuthError: LocalizedError, Equatable {
    case badCredentials(String)
    case unknownAccount
    /// "Unknown account" for every address: Apple wants something else of the client.
    case requestRefused
    case accountLocked
    case incorrectVerificationCode
    case tooManyAttempts
    case codeNotSent(String)
    /// Apple refused the machine identity before looking at the account.
    case identityRefused(Int, String)
    case serviceUnavailable
    case http(Int, String)
    case unexpected(String)
    case noPendingSession

    /// "Possible environment mismatch": this identity will never be accepted, a new one may be.
    static let environmentMismatch = -29004

    var errorDescription: String? {
        switch self {
        case .badCredentials(let detail):
            return "Apple rejected that Apple ID or password. If they are right, Apple may be limiting sign-ins: wait a while before trying again. (\(detail))"
        case .unknownAccount:
            return "Apple does not know this Apple ID. Check the email address."
        case .requestRefused:
            return "Apple refused the sign-in without looking at your Apple ID (-20970). Your Apple ID is fine. Update GlassStore, or try again later."
        case .accountLocked:
            return "Apple locked this Apple ID for security reasons. Unlock it at iforgot.apple.com, then try again."
        case .incorrectVerificationCode:
            return "That verification code is incorrect. Check the code and try again."
        case .tooManyAttempts:
            return "Apple is limiting sign-ins for this account or network. Wait a while: every attempt can extend the wait."
        case .codeNotSent(let detail):
            return "Apple could not send a verification code (\(detail)). Check the trusted phone number at account.apple.com, or wait a while and try again."
        case .identityRefused(let code, let detail):
            return "Apple refused the sign-in identity (\(code) \(detail)). Your Apple ID is fine. Try again later, or choose another anisette server in Settings."
        case .serviceUnavailable:
            return "Apple's sign-in service is unavailable right now (HTTP 503). Try again later."
        case .http(let code, let detail):
            return detail.isEmpty ? "Apple answered with HTTP \(code)." : "Apple answered HTTP \(code): \(detail)"
        case .unexpected(let detail):
            return detail
        case .noPendingSession:
            return "There is no sign-in waiting for a code. Start over."
        }
    }
}

/// One conversation with Grand Slam as one client (`info`).
private struct GrandSlam: Sendable {
    let info: AnisetteClientInfo
    let server: String
    /// Apple's directory of endpoints.
    let directory: [String: String]

    static func open(info: AnisetteClientInfo, server: String) async throws -> GrandSlam {
        var request = URLRequest(url: AppleAuthConfig.directoryURL, timeoutInterval: 30)
        request.allHTTPHeaderFields = baseHeaders(info: info, json: false)
        var (data, status) = try await send(request)
        if status == 503 {
            try await Task.sleep(nanoseconds: 2_000_000_000)
            (data, status) = try await send(request)
        }
        try checkHTTP(status, data)
        guard let urls = AppleAuthService.dictionary(from: data)?["urls"] as? [String: Any] else {
            throw AppleAuthError.unexpected("Apple's sign-in directory could not be read.")
        }
        return GrandSlam(info: info, server: server, directory: urls.compactMapValues { $0 as? String })
    }

    func url(_ key: String) throws -> URL {
        // Credentials follow, so only Apple's own HTTPS addresses are accepted.
        guard let text = directory[key], let url = URL(string: text), url.scheme == "https",
              let host = url.host, host == "apple.com" || host.hasSuffix(".apple.com") else {
            throw AppleAuthError.unexpected("Apple's sign-in directory has no usable address for \(key).")
        }
        return url
    }

    static func baseHeaders(info: AnisetteClientInfo, json: Bool) -> [String: String] {
        let type = json ? "application/json" : "text/x-xml-plist"
        return ["Content-Type": type, "Accept": type,
                "X-Mme-Client-Info": info.clientInfo, "User-Agent": info.userAgent,
                "X-Xcode-Version": AppleAuthConfig.xcodeVersion,
                "X-Apple-App-Info": AppleAuthConfig.grandSlamAuthApp]
    }

    /// Every request gets its own connection: Apple has answered reused ones with 5xx.
    static func send(_ request: URLRequest) async throws -> (Data, Int) {
        let session = URLSession(configuration: .ephemeral)
        defer { session.finishTasksAndInvalidate() }
        let (data, response) = try await session.data(for: request)
        guard let http = response as? HTTPURLResponse else {
            throw AppleAuthError.unexpected("No HTTP response from Apple's sign-in service.")
        }
        return (data, http.statusCode)
    }

    static func checkHTTP(_ status: Int, _ data: Data) throws {
        switch status {
        case 200..<300: return
        case 429: throw AppleAuthError.tooManyAttempts
        case 503: throw AppleAuthError.serviceUnavailable
        default: throw AppleAuthError.http(status, AppleAuthService.plainErrorText(from: data))
        }
    }

    /// Posts a Grand Slam property list and returns the `Response` dictionary.
    func post(_ url: URL, request parameters: [String: Any], headers: [String: String] = [:],
              version: String? = AppleAuthConfig.grandSlamHeaderVersion) async throws -> [String: Any] {
        let root: [String: Any] = ["Header": version.map { ["Version": $0] } ?? [:], "Request": parameters]
        var request = URLRequest(url: url, timeoutInterval: 30)
        request.httpMethod = "POST"
        request.httpBody = try PropertyListSerialization.data(fromPropertyList: root, format: .xml, options: 0)
        request.allHTTPHeaderFields = Self.baseHeaders(info: info, json: false).merging(headers) { $1 }

        var (data, status) = try await Self.send(request)
        if status == 429 {
            // Often momentary.
            try await Task.sleep(nanoseconds: 3_000_000_000)
            (data, status) = try await Self.send(request)
        }
        // Grand Slam explains some refusals (such as HTTP 401) in a normal response.
        let response = AppleAuthService.dictionary(from: data).map { $0["Response"] as? [String: Any] ?? $0 }
        if let response, (200..<300).contains(status) || response["Status"] != nil { return response }
        try Self.checkHTTP(status, data)
        throw AppleAuthError.unexpected("Apple's sign-in service gave an unreadable answer.")
    }

    func provision(serial: String) async throws -> AnisetteIdentity {
        try await AnisetteClient.provision(server: server, info: info, serial: serial) { key, request, headers in
            let response = try await post(try url(key), request: request, headers: headers, version: nil)
            try AppleAuthService.checkStatus(response)
            return response.compactMapValues { AppleAuthService.stringValue($0) }
        }
    }
}

/// Apple's current Apple ID sign-in as Xcode-style clients use it: machine
/// identity -> SRP-6a handshake -> optional 2FA -> repeated handshake ->
/// encrypted app token -> developer teams.
enum AppleAuthService {
    /// New identities to offer Apple on one server before trying another.
    private static let identitiesPerServer = 3

    private struct Handshake {
        enum Next { case signedIn, trustedDevice(alreadySent: Bool), phone }
        let dsid: String
        let idmsToken: String
        let sessionKey: Data?
        let challenge: Data?
        let next: Next
    }

    // MARK: - Public flow

    /// Tries the saved identity, then new ones, on each server and as each client
    /// until Apple accepts one. Anything Apple says about the *account* (wrong
    /// password, locked, rate limited) ends it at once: repeating those attempts
    /// could get the account locked.
    static func signIn(email: String, password: String, anisetteServer: String,
                       savedIdentity: AnisetteIdentity? = nil) async throws -> SignInOutcome {
        let account = email.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        guard !account.isEmpty else { throw AppleAuthError.unexpected("Enter your Apple ID email address.") }

        let servers = AnisetteClient.servers(preferred: anisetteServer)
        var lastError: Error?
        var unavailable: [AnisetteClaim: Int] = [:]
        var mismatches = 0

        if let savedIdentity = savedIdentity?.withOwnSerial, servers.contains(savedIdentity.server) {
            do {
                let info = AnisetteClientInfo(clientInfo: savedIdentity.clientInfo, userAgent: savedIdentity.userAgent)
                let gs = try await GrandSlam.open(info: info, server: savedIdentity.server)
                return try await attempt(gs, identity: savedIdentity, account: account, password: password, server: anisetteServer)
            } catch {
                guard mayTryAnother(after: error) else { throw error }
                lastError = error
            }
        }

        for server in servers {
            if mismatches >= 2 * identitiesPerServer { break }
            let advertised: AnisetteClientInfo
            do { advertised = try await AnisetteClient.advertised(by: server) }
            catch {
                try Task.checkCancellation()
                lastError = lastError ?? error
                continue
            }
            claims: for claim in AnisetteClaim.allCases {
                guard unavailable[claim, default: 0] < 2,
                      let info = AnisetteClient.claimInfo(claim, advertised: advertised) else { continue }
                for _ in 0..<identitiesPerServer {
                    do {
                        let gs = try await GrandSlam.open(info: info, server: server)
                        let identity = try await gs.provision(serial: AnisetteClient.newSerial())
                        return try await attempt(gs, identity: identity, account: account, password: password, server: anisetteServer)
                    } catch {
                        guard mayTryAnother(after: error) else { throw error }
                        lastError = error
                        switch error as? AppleAuthError {
                        case .identityRefused(AppleAuthError.environmentMismatch, _):
                            mismatches += 1
                            continue
                        case .serviceUnavailable, .requestRefused:
                            unavailable[claim, default: 0] += 1
                        case .codeNotSent:
                            // Apple decides this by the client, not by the server.
                            unavailable[claim] = 2
                        default:
                            // Not about the claim: go on with the next server.
                            if error is AnisetteError { break claims }
                        }
                        continue claims
                    }
                }
                continue
            }
            if AnisetteClaim.allCases.allSatisfy({ unavailable[$0, default: 0] >= 2 }) { break }
        }
        throw lastError ?? AnisetteError.noServer("no server configured")
    }

    static func verifyTwoFactor(code: String, pending: PendingAppleSession, anisetteServer: String) async throws -> AppleSession {
        let digits = code.filter { $0.isASCII && $0.isNumber }
        guard digits.count == 6 else { throw AppleAuthError.incorrectVerificationCode }

        let identity = pending.identity
        let gs = try await GrandSlam.open(
            info: AnisetteClientInfo(clientInfo: identity.clientInfo, userAgent: identity.userAgent), server: identity.server)
        try await checkCode(digits, pending: pending, gs: gs, server: anisetteServer)

        // Apple wants a fresh handshake once the code was accepted.
        let handshake = try await authenticate(gs, identity: identity, account: pending.account,
                                               password: pending.password, server: anisetteServer)
        guard case .signedIn = handshake.next else {
            throw AppleAuthError.unexpected("Apple is still asking for verification after accepting the code. Start over and try again.")
        }
        return try await finish(handshake, gs: gs, identity: identity, account: pending.account, server: anisetteServer)
    }

    /// Exchanges the saved session for a new developer token, without a password.
    static func renew(_ session: AppleSession, anisetteServer: String) async throws -> AppleSession {
        guard let identity = session.identity, let renewal = session.renewal else {
            throw AppleAuthError.unexpected("The saved sign-in has expired. Sign in again.")
        }
        let gs = try await GrandSlam.open(
            info: AnisetteClientInfo(clientInfo: identity.clientInfo, userAgent: identity.userAgent), server: identity.server)
        func request(as identity: AnisetteIdentity) async throws -> (token: String, expiry: Date?) {
            let anisette = try await AnisetteClient.headers(for: identity, preferred: anisetteServer)
            return try await appToken(gs, anisette: anisette, dsid: session.dsid, renewal: renewal)
        }
        var renewed = session
        let (token, expiry): (String, Date?)
        do {
            (token, expiry) = try await request(as: identity)
        } catch AppleAuthError.unknownAccount where identity.serial == AnisetteClient.sharedSerial {
            let own = identity.withOwnSerial
            (token, expiry) = try await request(as: own)
            renewed.identity = own
        }
        renewed.authToken = token
        renewed.renewal?.expiresAt = expiry
        return renewed
    }

    /// Teams the account belongs to (paid team if any, otherwise the free
    /// personal team).
    static func teams(session: AppleSession, anisette: AnisetteData) async throws -> [DeveloperTeam] {
        let body = [
            "clientId": AppleAuthConfig.developerClientID,
            "protocolVersion": AppleAuthConfig.developerProtocolVersion,
            "requestId": UUID().uuidString.uppercased()
        ]
        var request = URLRequest(url: AppleAuthConfig.teamsURL, timeoutInterval: 30)
        request.httpMethod = "POST"
        request.httpBody = try PropertyListSerialization.data(fromPropertyList: body, format: .xml, options: 0)
        request.allHTTPHeaderFields = developerHeaders(session: session, anisette: anisette)

        let (data, response) = try await URLSession.shared.data(for: request)
        guard let http = response as? HTTPURLResponse else {
            throw AppleAuthError.unexpected("No response from the developer service.")
        }
        guard let root = dictionary(from: data), (200..<300).contains(http.statusCode) || root["resultCode"] != nil else {
            if http.statusCode == 403 {
                throw AppleAuthError.unexpected("Apple refuses this Apple ID its developer services (HTTP 403). Try another Apple ID.")
            }
            throw AppleAuthError.http(http.statusCode, plainErrorText(from: data))
        }

        let resultCode = intValue(root["resultCode"]) ?? 0
        if resultCode != 0 {
            let message = stringValue(root["userString"])
                ?? stringValue(root["resultString"])
                ?? "Apple's developer service returned error \(resultCode)."
            throw AppleAuthError.unexpected(message)
        }

        let rawTeams = root["teams"] as? [[String: Any]] ?? []
        return rawTeams.compactMap { team in
            guard let id = stringValue(team["teamId"]) ?? stringValue(team["teamID"]), !id.isEmpty else { return nil }
            var type = stringValue(team["type"]) ?? "Unknown"
            let memberships = team["memberships"] as? [[String: Any]] ?? []
            if type == "Individual", memberships.count == 1,
               stringValue(memberships.first?["name"])?.lowercased().contains("free") == true {
                type = "Free"
            }
            return DeveloperTeam(teamID: id, name: stringValue(team["name"]) ?? "Unknown Team", type: type)
        }
    }

    static func developerHeaders(session: AppleSession, anisette: AnisetteData) -> [String: String] {
        let info = AnisetteClientInfo(clientInfo: anisette.clientInfo, userAgent: anisette.userAgent)
        var headers = GrandSlam.baseHeaders(info: info, json: false).merging(anisette.machineHeaders) { $1 }
        headers["X-Apple-I-Identity-Id"] = session.dsid
        headers["X-Apple-GS-Token"] = session.authToken
        return headers
    }

    // MARK: - Attempts

    /// Whether another identity, client or server could do better.
    static func mayTryAnother(after error: Error) -> Bool {
        if error is AnisetteError { return true }
        switch error as? AppleAuthError {
        case .identityRefused, .serviceUnavailable, .codeNotSent, .requestRefused: return true
        default: return false
        }
    }

    private static func attempt(_ gs: GrandSlam, identity: AnisetteIdentity, account: String,
                                password: String, server: String) async throws -> SignInOutcome {
        let handshake: Handshake
        do {
            handshake = try await authenticate(gs, identity: identity, account: account, password: password, server: server)
        } catch AppleAuthError.unknownAccount {
            // The address may be wrong, or Apple may be refusing this client whoever signs in.
            guard await refusesEveryone(gs, identity: identity, server: server) else { throw AppleAuthError.unknownAccount }
            throw AppleAuthError.requestRefused
        }
        let channel: TwoFactorChannel
        let hint: String
        switch handshake.next {
        case .signedIn:
            return .signedIn(try await finish(handshake, gs: gs, identity: identity, account: account, server: server))
        case .trustedDevice(let alreadySent):
            if !alreadySent {
                // Apple may answer this with an error and push the code all the same.
                var request = URLRequest(url: try gs.url("trustedDeviceSecondaryAuth"), timeoutInterval: 30)
                request.allHTTPHeaderFields = try await secondFactorHeaders(gs, identity: identity, dsid: handshake.dsid,
                    idmsToken: handshake.idmsToken, json: false, server: server)
                _ = try await GrandSlam.send(request)
            }
            channel = .trustedDevice
            hint = "Enter the code Apple sent to your trusted devices."
        case .phone:
            (channel, hint) = try await sendPhoneCode(gs, identity: identity, handshake: handshake, server: server)
        }
        return .needsTwoFactor(pending: PendingAppleSession(account: account, password: password, dsid: handshake.dsid,
            idmsToken: handshake.idmsToken, channel: channel, identity: identity), hint: hint)
    }

    /// Whether Apple answers even an address that is nobody's with "unknown account".
    /// Once it does look for the account, it answers that one differently.
    private static func refusesEveryone(_ gs: GrandSlam, identity: AnisetteIdentity, server: String) async -> Bool {
        guard let service = try? gs.url("gsService"), let publicKey = SRPClient().startAuthentication(),
              let anisette = try? await AnisetteClient.headers(for: identity, preferred: server),
              let reply = try? await gs.post(service, request: startRequest(publicKey: publicKey, anisette: anisette,
                account: AppleAuthConfig.nobody), headers: AppleAuthConfig.appHeaders) else { return false }
        return intValue((reply["Status"] as? [String: Any])?["ec"]) == -20970
    }

    private static func finish(_ handshake: Handshake, gs: GrandSlam, identity: AnisetteIdentity,
                               account: String, server: String) async throws -> AppleSession {
        guard let sessionKey = handshake.sessionKey, let challenge = handshake.challenge else {
            throw AppleAuthError.unexpected("Apple's session data is missing the app token keys (sk/c).")
        }
        var renewal = AppleSession.Renewal(idmsToken: handshake.idmsToken, sessionKey: sessionKey, challenge: challenge, expiresAt: nil)
        let anisette = try await AnisetteClient.headers(for: identity, preferred: server)
        let (token, expiry) = try await appToken(gs, anisette: anisette, dsid: handshake.dsid, renewal: renewal)
        renewal.expiresAt = expiry
        return AppleSession(account: account, dsid: handshake.dsid, authToken: token, sessionID: "", scnt: "",
                            identity: identity, renewal: renewal)
    }

    // MARK: - SRP handshake

    private static func authenticate(_ gs: GrandSlam, identity: AnisetteIdentity, account: String,
                                     password: String, server: String) async throws -> Handshake {
        let service = try gs.url("gsService")
        var anisette = try await AnisetteClient.headers(for: identity, preferred: server)
        let srp = SRPClient()
        guard let publicKey = srp.startAuthentication() else {
            throw AppleAuthError.unexpected("Could not start the secure SRP handshake.")
        }

        func start() async throws -> [String: Any] {
            try await gs.post(service, request: startRequest(publicKey: publicKey, anisette: anisette, account: account),
                              headers: AppleAuthConfig.appHeaders)
        }
        var first = try await start()
        if let resync = resyncData(first) {
            // Apple wants the machine state updated first; then the same request works.
            anisette = try await AnisetteClient.headers(for: identity, preferred: server, resync: resync)
            first = try await start()
        }
        try checkStatus(first)

        guard let challenge = stringValue(first["c"]),
              let salt = dataValue(first["s"]),
              let iterations = intValue(first["i"]),
              let serverPublicKey = dataValue(first["B"]) else {
            throw AppleAuthError.unexpected("Apple's sign-in service returned an incomplete SRP challenge.")
        }
        let digest = GSACrypto.sha256(Data(password.utf8))
        let secret: Data
        switch stringValue(first["sp"]) ?? "s2k" {
        case "s2k": secret = digest
        case "s2k_fo": secret = Data(GSACrypto.hexString(digest).utf8)
        case let other: throw AppleAuthError.unexpected("Apple asked for an unsupported sign-in protocol (\(other)).")
        }
        guard let passwordKey = GSACrypto.pbkdf2SHA256(password: secret, salt: salt, rounds: iterations, outputLength: 32),
              let proof = srp.processChallenge(username: account, password: passwordKey, salt: salt, serverPublicKey: serverPublicKey) else {
            throw AppleAuthError.unexpected("Could not process Apple's SRP challenge.")
        }

        let second = try await gs.post(service, request: [
            "c": challenge, "cpd": clientDictionary(anisette), "M1": proof, "o": "complete", "u": account
        ], headers: AppleAuthConfig.appHeaders)
        try checkStatus(second)

        guard let serverProof = dataValue(second["M2"]), srp.verifyServerProof(serverProof) else {
            throw AppleAuthError.unexpected("Apple's server proof did not match. The sign-in response could not be trusted.")
        }
        guard let sealed = dataValue(second["spd"]), let key = srp.sessionKeyValue,
              let opened = GSACrypto.aesCBCDecrypt(
                key: GSACrypto.hmacSHA256(key: key, data: Data("extra data key:".utf8)),
                iv: GSACrypto.hmacSHA256(key: key, data: Data("extra data iv:".utf8)), ciphertext: sealed),
              let details = dictionary(from: opened) else {
            throw AppleAuthError.unexpected("Could not decrypt Apple's session data (spd).")
        }
        guard let dsid = stringValue(details["adsid"]), let idmsToken = stringValue(details["GsIdmsToken"]) else {
            throw AppleAuthError.unexpected("Apple's session data did not identify the account.")
        }
        return Handshake(dsid: dsid, idmsToken: idmsToken, sessionKey: dataValue(details["sk"]),
                         challenge: dataValue(details["c"]), next: nextStep(second))
    }

    private static func nextStep(_ response: [String: Any]) -> Handshake.Next {
        let status = response["Status"] as? [String: Any]
        switch stringValue(status?["au"]) {
        case "trustedDeviceSecondaryAuth": return .trustedDevice(alreadySent: false)
        case "secondaryAuth": return .phone
        // No second factor is set up on this account. The sign-in is complete.
        case "repair": return .signedIn
        default: return intValue(status?["hsc"]) == 409 ? .trustedDevice(alreadySent: true) : .signedIn
        }
    }

    private static func appToken(_ gs: GrandSlam, anisette: AnisetteData, dsid: String,
                                 renewal: AppleSession.Renewal) async throws -> (token: String, expiry: Date?) {
        let app = AppleAuthConfig.grandSlamAuthApp
        let checksum = GSACrypto.hmacSHA256(key: renewal.sessionKey, data: Data(("apptokens" + dsid + app).utf8))
        let response = try await gs.post(try gs.url("gsService"), request: [
            "app": [app], "c": renewal.challenge, "checksum": checksum, "cpd": clientDictionary(anisette),
            "o": "apptokens", "t": renewal.idmsToken, "u": dsid
        ], headers: AppleAuthConfig.appHeaders)
        try checkStatus(response)
        // "XYZ" | 16-byte nonce | ciphertext | 16-byte tag
        guard let sealed = dataValue(response["et"]).map({ Data($0) }), sealed.count > 35, sealed.prefix(3) == Data("XYZ".utf8),
              let opened = GSACrypto.aesGCMDecrypt(key: renewal.sessionKey, nonce: Data(sealed[3..<19]), aad: Data(sealed[..<3]),
                ciphertext: Data(sealed[19..<(sealed.count - 16)]), tag: Data(sealed.suffix(16))),
              let tokens = dictionary(from: opened)?["t"] as? [String: Any],
              let entry = tokens[app] as? [String: Any],
              let token = stringValue(entry["token"]), !token.isEmpty else {
            throw AppleAuthError.unexpected("Could not read the developer token from Apple's response.")
        }
        // Milliseconds since 1970.
        let expiry = (entry["expiry"] as? NSNumber).map { Date(timeIntervalSince1970: $0.doubleValue / 1000) }
        return (token, expiry)
    }

    // MARK: - Second factor

    private static func secondFactorHeaders(_ gs: GrandSlam, identity: AnisetteIdentity, dsid: String, idmsToken: String,
                                            json: Bool, server: String) async throws -> [String: String] {
        let anisette = try await AnisetteClient.headers(for: identity, preferred: server)
        var headers = GrandSlam.baseHeaders(info: gs.info, json: json).merging(anisette.machineHeaders) { $1 }
        headers["X-Apple-Identity-Token"] = Data("\(dsid):\(idmsToken)".utf8).base64EncodedString()
        headers["X-Apple-I-MD-RINFO"] = anisette.routingInfo
        return headers
    }

    /// The trusted numbers in an answer from Apple's `/auth` service.
    static func trustedNumbers(in reply: [String: Any]?) -> [(id: Int, label: String, voiceOnly: Bool)] {
        (reply?["trustedPhoneNumbers"] as? [[String: Any]] ?? []).compactMap { number in
            guard let id = intValue(number["id"]) else { return nil }
            return (id, stringValue(number["numberWithDialCode"]) ?? "your trusted number", stringValue(number["pushMode"]) == "voice")
        }
    }

    private static func serviceError(in reply: [String: Any]?) -> (code: String, text: String)? {
        guard let error = (reply?["serviceErrors"] as? [[String: Any]])?.first else { return nil }
        let text = [stringValue(error["title"]), stringValue(error["message"])].compactMap { $0 }.joined(separator: ": ")
        return (stringValue(error["code"]) ?? "", text)
    }

    private static func sendPhoneCode(_ gs: GrandSlam, identity: AnisetteIdentity, handshake: Handshake,
                                      server: String) async throws -> (TwoFactorChannel, String) {
        func call(_ url: URL, method: String, body: [String: Any]?) async throws -> (reply: [String: Any]?, status: Int) {
            var request = URLRequest(url: url, timeoutInterval: 30)
            request.httpMethod = method
            request.allHTTPHeaderFields = try await secondFactorHeaders(gs, identity: identity, dsid: handshake.dsid,
                idmsToken: handshake.idmsToken, json: true, server: server)
            if let body { request.httpBody = try JSONSerialization.data(withJSONObject: body) }
            let (data, status) = try await GrandSlam.send(request)
            return (dictionary(from: data), status)
        }

        let numbers = trustedNumbers(in: try await call(AppleAuthConfig.authURL, method: "GET", body: nil).reply)
        var target = numbers.first { !$0.voiceOnly } ?? numbers.first ?? (id: 1, label: "your trusted number", voiceOnly: false)
        for retry in [false, true] {
            let (reply, status) = try await call(AppleAuthConfig.phoneURL, method: "PUT", body: [
                "phoneNumber": ["id": target.id], "mode": target.voiceOnly ? "voice" : "sms"
            ])
            // HTTP 412 names the number Apple has when it is not the one asked for.
            if status == 412, !retry, let theirs = trustedNumbers(in: reply).first, theirs.id != target.id {
                target = theirs
                continue
            }
            let error = serviceError(in: reply)
            // These two mean a recent code is still valid.
            guard (200..<300).contains(status) || status == 412 || ["-22979", "-22981"].contains(error?.code) else {
                throw AppleAuthError.codeNotSent(error.map { "\($0.code) \($0.text)" } ?? "HTTP \(status)")
            }
            break
        }
        return (.phone(id: target.id, voice: target.voiceOnly),
                target.voiceOnly ? "Apple is calling \(target.label) with a code." : "Enter the code Apple texted to \(target.label).")
    }

    private static func checkCode(_ code: String, pending: PendingAppleSession, gs: GrandSlam, server: String) async throws {
        var isPhone = false
        if case .phone = pending.channel { isPhone = true }
        var headers = try await secondFactorHeaders(gs, identity: pending.identity, dsid: pending.dsid,
                                                    idmsToken: pending.idmsToken, json: isPhone, server: server)
        switch pending.channel {
        case .trustedDevice:
            headers["security-code"] = code
            var request = URLRequest(url: try gs.url("validateCode"), timeoutInterval: 30)
            request.allHTTPHeaderFields = headers
            let (data, status) = try await GrandSlam.send(request)
            guard let reply = dictionary(from: data) else {
                try GrandSlam.checkHTTP(status, data)
                throw AppleAuthError.unexpected("Apple could not check the code. Try again.")
            }
            try checkStatus(reply["Response"] as? [String: Any] ?? reply)

        case .phone(let id, let voice):
            var request = URLRequest(url: AppleAuthConfig.phoneCodeURL, timeoutInterval: 30)
            request.httpMethod = "POST"
            request.allHTTPHeaderFields = headers
            request.httpBody = try JSONSerialization.data(withJSONObject: [
                "securityCode": ["code": code], "phoneNumber": ["id": id], "mode": voice ? "voice" : "sms"
            ] as [String: Any])
            let (data, status) = try await GrandSlam.send(request)
            if (200..<300).contains(status) { return }
            if let error = serviceError(in: dictionary(from: data)), error.code != "-21669" {
                throw AppleAuthError.unexpected("Apple refused the code: \(error.text) (\(error.code))")
            }
            if status == 429 || status >= 500 { try GrandSlam.checkHTTP(status, data) }
            throw AppleAuthError.incorrectVerificationCode
        }
    }

    // MARK: - Request and response pieces

    private static func startRequest(publicKey: Data, anisette: AnisetteData, account: String) -> [String: Any] {
        ["A2k": publicKey, "cpd": clientDictionary(anisette), "ps": ["s2k", "s2k_fo"], "o": "init", "u": account]
    }

    /// The "client provided data" every Grand Slam request carries: what Apple's own
    /// sign-in says of the device and the app. The routing info stays out, as Apple
    /// refuses one that is not the identity's own (-22405).
    static func clientDictionary(_ anisette: AnisetteData, now: Date = Date()) -> [String: String] {
        var data = ["bootstrap": "true", "icscrec": "true", "loc": "en_US", "pbe": "false", "prkgen": "true", "svct": "iCloud",
                    "X-Apple-I-Client-Time": ISO8601DateFormatter().string(from: now),
                    "X-Apple-I-TimeZone": "UTC", "X-Apple-Locale": "en_US"]
        data["X-Apple-I-MD-LU"] = anisette.headers["X-Apple-I-MD-LU"]
        data["cbid"] = AppleAuthConfig.appHeaders["X-Apple-I-Client-Bundle-Id"]
        data["capp"] = AppleAuthConfig.appHeaders["X-Apple-Client-App-Name"]
        return data.merging(anisette.machineHeaders) { $1 }
    }

    /// The resync data of an answer whose status asks for one (hsc 434).
    private static func resyncData(_ response: [String: Any]) -> String? {
        guard let status = response["Status"] as? [String: Any], intValue(status["hsc"]) == 434 else { return nil }
        if let data = status["X-Apple-I-MD-DATA"] as? Data { return data.base64EncodedString() }
        return status["X-Apple-I-MD-DATA"] as? String
    }

    /// Turns a refusal in a Grand Slam response into an error.
    static func checkStatus(_ response: [String: Any]) throws {
        let status = response["Status"] as? [String: Any]
        let code = intValue(status?["ec"]) ?? intValue(response["ec"]) ?? 0
        guard code != 0 else { return }
        let text = stringValue(status?["em"]) ?? stringValue(response["em"]) ?? ""
        switch code {
        case -20101, -22406: throw AppleAuthError.badCredentials("\(code) \(text)")
        case -20970: throw AppleAuthError.unknownAccount
        case -20209: throw AppleAuthError.accountLocked
        case -21669: throw AppleAuthError.incorrectVerificationCode
        case -21668, -20102, -22411: throw AppleAuthError.tooManyAttempts
        case -80045, -80046, -23782, -22410, AppleAuthError.environmentMismatch:
            throw AppleAuthError.identityRefused(code, text)
        default: throw AppleAuthError.unexpected("Apple refused the sign-in: \(text) (\(code))")
        }
    }

    static func dictionary(from data: Data) -> [String: Any]? {
        var data = data
        // Apple sometimes sends a bare <dict> without the <plist> around it.
        if let text = String(data: data, encoding: .utf8)?.trimmingCharacters(in: .whitespacesAndNewlines), text.hasPrefix("<dict") {
            data = Data("<plist version=\"1.0\">\(text)</plist>".utf8)
        }
        if let object = try? PropertyListSerialization.propertyList(from: data, options: [], format: nil) as? [String: Any] { return object }
        return try? JSONSerialization.jsonObject(with: data) as? [String: Any]
    }

    static func stringValue(_ value: Any?) -> String? {
        if let string = value as? String { return string }
        return (value as? NSNumber)?.stringValue
    }

    private static func intValue(_ value: Any?) -> Int? {
        if let number = value as? NSNumber { return number.intValue }
        return (value as? String).flatMap { Int($0) }
    }

    private static func dataValue(_ value: Any?) -> Data? {
        if let data = value as? Data { return data }
        return (value as? String).flatMap { Data(base64Encoded: $0) }
    }

    static func plainErrorText(from data: Data) -> String {
        guard let raw = String(data: data, encoding: .utf8) else { return "" }
        let text = raw.replacingOccurrences(of: #"<[^>]+>"#, with: " ", options: .regularExpression)
            .replacingOccurrences(of: #"\s+"#, with: " ", options: .regularExpression)
            .trimmingCharacters(in: .whitespacesAndNewlines)
        return text.count > 160 ? String(text.prefix(160)) + "…" : text
    }
}
