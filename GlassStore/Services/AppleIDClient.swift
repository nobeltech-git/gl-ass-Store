import Foundation

/// Apple's Grand Slam (GSA) sign-in endpoints and the constants the Xcode-style
/// client sends.
///
/// These are Apple's private developer endpoints (Grand Slam / developer
/// services), not a public API. They are the same ones SideStore, SideSign and
/// AltStore use. Apple can change them at any time; when it does, only this file
/// needs updating.
enum AppleAuthConfig {
    static let grandSlamURL = URL(string: "https://gsa.apple.com/grandslam/GsService2")!
    static let grandSlamValidateURL = URL(string: "https://gsa.apple.com/grandslam/GsService2/validate")!
    static let trustedDeviceURL = URL(string: "https://gsa.apple.com/auth/verify/trusteddevice")!
    static let phoneSecurityCodeURL = URL(string: "https://gsa.apple.com/auth/verify/phone/securitycode?referrer=/auth/verify/phone/put")!
    static let teamsURL = URL(string: "https://developerservices2.apple.com/services/QH65B2/listTeams.action?clientId=XABBG36SBA")!

    static func phonePutURL(mode: String) -> URL {
        URL(string: "https://gsa.apple.com/auth/verify/phone/put?mode=\(mode)")
            ?? URL(string: "https://gsa.apple.com/auth/verify/phone/put?mode=sms")!
    }

    static let grandSlamHeaderVersion = "1.0.1"
    static let grandSlamService = "iCloud"
    static let grandSlamAuthApp = "com.apple.gs.xcode.auth"
    static let grandSlamUserAgent = "AuthKit/1 (Macintosh; OS X 26.6) (com.apple.dt.Xcode/26.0)"

    static let developerClientID = "XABBG36SBA"
    static let developerProtocolVersion = "QH65B2"
    static let developerUserAgent = "Xcode"
    static let xcodeVersion = "26.0"

    /// Only used if a custom anisette server omits these headers.
    static let fallbackClientInfo = "MacBookPro18,3<MacBookPro18,3>; macOS 15.0 (24A335); com.apple.AuthKit/1"
    static let fallbackDeviceID = "6F1E6C1A-4B3B-4A6F-9C2E-2B7C6A9D1E01"
    static let fallbackLocalUserID = "00000000-0000-0000-0000-000000000000"
}

/// Grand Slam / Xcode auth error codes returned by Apple (`Status.ec`).
private enum GrandSlamCode {
    static let incorrectCredentials = -22406
    static let appSpecificPasswordRequired = -20101
    static let appSpecificPasswordRequiredFallback = -20209
    static let incorrectVerificationCode = -21669
    static let tooManyCodesRequested = -20102
    static let tooManyAttempts = -21668
    static let rateLimited = -22411
}

/// How Apple wants the second factor delivered for a pending sign-in.
enum TwoFactorChannel: String, Sendable, Equatable {
    case trustedDevice
    case sms
    case voice
}

/// A session waiting for the 2FA code. In memory only: the password is kept
/// solely so the SRP handshake can be repeated after the code is accepted.
struct PendingAppleSession: Sendable, Equatable {
    let account: String
    let password: String
    let dsid: String
    let idmsToken: String
    let channel: TwoFactorChannel
    let phoneID: String?
    let codeAlreadySent: Bool
    /// The anisette identity that was used when Apple issued this challenge.
    let anisette: AnisetteData
}

/// A signed-in Apple session. Stored in the Keychain.
struct AppleSession: Codable, Sendable, Equatable {
    var account: String
    var dsid: String
    var authToken: String
    var sessionID: String
    var scnt: String
}

struct DeveloperTeam: Codable, Sendable, Identifiable, Equatable {
    let teamID: String
    let name: String
    let type: String

    var id: String { teamID }
}

enum SignInOutcome: Sendable {
    case signedIn(AppleSession)
    case needsTwoFactor(pending: PendingAppleSession, hint: String?)
}

enum AppleAuthError: LocalizedError, Equatable {
    case badCredentials
    case appSpecificPasswordRequired
    case incorrectVerificationCode(String?)
    case tooManyAttempts(String?)
    case anisetteRejected(String)
    case http(Int, String)
    case unexpected(String)
    case noPendingSession

    var errorDescription: String? {
        switch self {
        case .badCredentials:
            return "Apple rejected that Apple ID or password."
        case .appSpecificPasswordRequired:
            return "This Apple ID needs an app-specific password for this sign-in. Create one at account.apple.com and try again with that password."
        case .incorrectVerificationCode(let detail):
            if let detail, !detail.isEmpty { return detail }
            return "That verification code is incorrect. Check the code and try again."
        case .tooManyAttempts(let detail):
            if let detail, !detail.isEmpty { return detail }
            return "Apple is temporarily limiting verification attempts. Wait a few minutes and try again."
        case .anisetteRejected(let detail):
            let suffix = detail.isEmpty ? "" : " Apple said: \(detail)"
            return "Apple could not verify the anisette (device identity) data. This usually means the anisette server's response was rejected. Open Settings, try a different anisette server, then start over.\(suffix)"
        case .http(let code, let detail):
            if !detail.isEmpty { return "Apple answered HTTP \(code): \(detail)" }
            if code == 503 || code == 502 || code == 504 {
                return "Apple's sign-in service is temporarily unavailable (HTTP \(code)). Try again in a little while."
            }
            return "Apple answered with HTTP \(code)."
        case .unexpected(let detail):
            return detail
        case .noPendingSession:
            return "There is no sign-in waiting for a code. Start over."
        }
    }
}

/// Implements Apple's current Apple ID sign-in flow used by Xcode-style
/// developer services: SRP-6a handshake on Grand Slam (`gsa.apple.com`) ->
/// optional 2FA (trusted device or SMS/voice) -> repeated SRP handshake ->
/// encrypted app token -> developer teams.
enum AppleAuthService {
    private struct PhoneTarget {
        let id: String
        let number: String?
    }

    private struct PhoneCodeResult {
        let phoneID: String
        let number: String?
    }

    private enum AuthenticationResult {
        case complete(dsid: String, authToken: String)
        case needsTwoFactor(pending: PendingAppleSession, hint: String?)
    }

    // MARK: - Public flow

    static func signIn(
        email: String,
        password: String,
        anisette: AnisetteData
    ) async throws -> SignInOutcome {
        let account = email.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        guard !account.isEmpty else {
            throw AppleAuthError.unexpected("Enter your Apple ID email address.")
        }

        let result = try await authenticate(account: account, password: password, anisette: anisette)
        switch result {
        case .complete(let dsid, let authToken):
            return .signedIn(makeSession(account: account, dsid: dsid, authToken: authToken))
        case .needsTwoFactor(let pending, let hint):
            return .needsTwoFactor(pending: pending, hint: hint)
        }
    }

    static func verifyTwoFactor(
        code: String,
        pending: PendingAppleSession,
        anisette: AnisetteData
    ) async throws -> AppleSession {
        let sanitizedCode = code.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !sanitizedCode.isEmpty else {
            throw AppleAuthError.incorrectVerificationCode(nil)
        }

        // Keep the same anisette identity Apple saw when it issued the challenge.
        let authAnisette = pending.anisette
        switch pending.channel {
        case .trustedDevice:
            try await validateTrustedDeviceCode(
                sanitizedCode,
                dsid: pending.dsid,
                idmsToken: pending.idmsToken,
                anisette: authAnisette
            )
        case .sms, .voice:
            let mode = pending.channel == .voice ? "voice" : "sms"
            try await validatePhoneCode(
                sanitizedCode,
                mode: mode,
                phoneID: pending.phoneID ?? "1",
                dsid: pending.dsid,
                idmsToken: pending.idmsToken,
                anisette: authAnisette
            )
        }

        // Apple's GSA flow requires a fresh SRP handshake once 2FA has succeeded.
        let result = try await authenticate(
            account: pending.account,
            password: pending.password,
            anisette: authAnisette
        )
        switch result {
        case .complete(let dsid, let authToken):
            return makeSession(account: pending.account, dsid: dsid, authToken: authToken)
        case .needsTwoFactor:
            throw AppleAuthError.unexpected("Apple is still asking for verification after accepting the code. Start over and try again.")
        }
    }

    /// Teams the account belongs to (paid team if any, otherwise the free
    /// personal team).
    static func teams(session: AppleSession, anisette: AnisetteData) async throws -> [DeveloperTeam] {
        let body: [String: Any] = [
            "clientId": AppleAuthConfig.developerClientID,
            "protocolVersion": AppleAuthConfig.developerProtocolVersion,
            "requestId": UUID().uuidString.uppercased()
        ]
        let bodyData: Data
        do {
            bodyData = try PropertyListSerialization.data(fromPropertyList: body, format: .xml, options: 0)
        } catch {
            throw AppleAuthError.unexpected("Could not encode the team request.")
        }

        let headers = developerHeaders(session: session, anisette: anisette)

        var request = URLRequest(url: AppleAuthConfig.teamsURL)
        request.httpMethod = "POST"
        request.httpBody = bodyData
        request.timeoutInterval = 30
        for (key, value) in headers { request.setValue(value, forHTTPHeaderField: key) }

        let (data, response) = try await URLSession.shared.data(for: request)
        guard let http = response as? HTTPURLResponse else {
            throw AppleAuthError.unexpected("No response from the developer service.")
        }
        guard (200..<300).contains(http.statusCode) else {
            throw AppleAuthError.http(http.statusCode, plainErrorText(from: data))
        }
        guard let root = parsePlistOrJSON(data) else {
            throw AppleAuthError.unexpected("Unreadable team list from Apple.")
        }

        let resultCode = intValue(root["resultCode"]) ?? 0
        if resultCode != 0 {
            let message = stringValue(root["userString"])
                ?? stringValue(root["resultString"])
                ?? stringValue(root["errorString"])
                ?? "Apple's developer service returned error \(resultCode)."
            throw AppleAuthError.unexpected(message)
        }

        let rawTeams = root["teams"] as? [[String: Any]] ?? []
        return rawTeams.compactMap { team in
            guard let id = stringValue(team["teamId"]) ?? stringValue(team["teamID"]), !id.isEmpty else {
                return nil
            }
            let name = stringValue(team["name"]) ?? "Unknown Team"
            var type = stringValue(team["type"]) ?? "Unknown"
            let memberships = team["memberships"] as? [[String: Any]] ?? []
            if type == "Individual",
               memberships.count == 1,
               let membershipName = stringValue(memberships.first?["name"]),
               membershipName.lowercased().contains("free") {
                type = "Free"
            }
            if let teamType = intValue(team["teamType"]) {
                switch teamType {
                case 1: type = "Organization"
                case 2: type = "Individual"
                case 3: type = "Free"
                default: break
                }
            }
            return DeveloperTeam(teamID: id, name: name, type: type)
        }
    }

    static func developerHeaders(session: AppleSession, anisette: AnisetteData) -> [String: String] {
        let raw = rawAnisetteHeaders(anisette)
        let locale = raw["X-Apple-Locale"] ?? "en_US"
        return [
            "Content-Type": "text/x-xml-plist",
            "User-Agent": AppleAuthConfig.developerUserAgent,
            "Accept": "text/x-xml-plist",
            "Accept-Language": "en-us",
            "X-Apple-App-Info": AppleAuthConfig.grandSlamAuthApp,
            "X-Xcode-Version": AppleAuthConfig.xcodeVersion,
            "X-Apple-I-Identity-Id": session.dsid,
            "X-Apple-GS-Token": session.authToken,
            "X-Apple-I-MD-M": raw["X-Apple-I-MD-M"] ?? "",
            "X-Apple-I-MD": raw["X-Apple-I-MD"] ?? "",
            "X-Apple-I-MD-LU": raw["X-Apple-I-MD-LU"] ?? AppleAuthConfig.fallbackLocalUserID,
            "X-Apple-I-MD-RINFO": raw["X-Apple-I-MD-RINFO"] ?? "",
            "X-Mme-Device-Id": raw["X-Mme-Device-Id"] ?? AppleAuthConfig.fallbackDeviceID,
            "X-MMe-Client-Info": raw["X-MMe-Client-Info"] ?? AppleAuthConfig.fallbackClientInfo,
            "X-Apple-I-Client-Time": raw["X-Apple-I-Client-Time"] ?? AnisetteData.clientTime,
            "X-Apple-Locale": locale,
            "X-Apple-I-Locale": raw["X-Apple-I-Locale"] ?? locale,
            "X-Apple-I-TimeZone": raw["X-Apple-I-TimeZone"] ?? "UTC"
        ]
    }

    // MARK: - SRP handshake

    private static func authenticate(
        account: String,
        password: String,
        anisette: AnisetteData
    ) async throws -> AuthenticationResult {
        let cpd = clientDictionary(anisette: anisette)
        let srp = SRPClient()
        guard let publicKey = srp.startAuthentication() else {
            throw AppleAuthError.unexpected("Could not start the secure SRP handshake.")
        }

        // 1. Send authentication 'init'.
        let initParameters: [String: Any] = [
            "A2k": publicKey,
            "cpd": cpd,
            "ps": ["s2k", "s2k_fo"],
            "o": "init",
            "u": account
        ]
        let initResponse = try await sendGrandSlam(parameters: initParameters, anisette: anisette)

        guard let challenge = stringValue(initResponse["c"]),
              let salt = dataValue(initResponse["s"]),
              let iterations = intValue(initResponse["i"]),
              let serverPublicKey = dataValue(initResponse["B"]) else {
            throw AppleAuthError.unexpected("Apple's sign-in service returned an incomplete SRP challenge.")
        }
        let protocolName = stringValue(initResponse["sp"])

        guard let passwordData = password.data(using: .utf8) else {
            throw AppleAuthError.unexpected("The password could not be encoded.")
        }
        let digest = GSACrypto.sha256(passwordData)
        let inputDigest: Data
        if protocolName == "s2k_fo" {
            inputDigest = Data(GSACrypto.hexString(digest).utf8)
        } else {
            inputDigest = digest
        }
        guard let derivedPasswordKey = GSACrypto.pbkdf2SHA256(
            password: inputDigest,
            salt: salt,
            rounds: iterations,
            outputLength: digest.count
        ) else {
            throw AppleAuthError.unexpected("Could not derive the SRP password key.")
        }
        guard let verificationMessage = srp.processChallenge(
            username: account,
            password: derivedPasswordKey,
            salt: salt,
            serverPublicKey: serverPublicKey
        ) else {
            throw AppleAuthError.unexpected("Could not process Apple's SRP challenge.")
        }

        // 2. Send authentication 'complete'.
        let completeParameters: [String: Any] = [
            "c": challenge,
            "cpd": cpd,
            "M1": verificationMessage,
            "o": "complete",
            "u": account
        ]
        let completeResponse = try await sendGrandSlam(parameters: completeParameters, anisette: anisette)

        guard let encryptedSPD = dataValue(completeResponse["spd"]) else {
            throw AppleAuthError.unexpected("Apple's sign-in service did not return the encrypted session data (spd).")
        }
        guard let serverProof = dataValue(completeResponse["M2"]) else {
            throw AppleAuthError.unexpected("Apple's sign-in service did not return the server verification message (M2).")
        }
        guard srp.verifyServerProof(serverProof) else {
            throw AppleAuthError.unexpected("Apple's server verification message did not match. The sign-in response could not be trusted.")
        }
        guard let sessionKey = srp.sessionKeyValue else {
            throw AppleAuthError.unexpected("Missing SRP session key.")
        }

        let encKey = GSACrypto.hmacSHA256(key: sessionKey, data: Data("extra data key:".utf8))
        let encIV = GSACrypto.hmacSHA256(key: sessionKey, data: Data("extra data iv:".utf8))
        guard let decrypted = GSACrypto.aesCBCDecrypt(key: encKey, iv: encIV, ciphertext: encryptedSPD),
              let decryptedDictionary = parsePlistOrJSON(decrypted) else {
            throw AppleAuthError.unexpected("Could not decrypt Apple's session data (spd).")
        }
        guard let dsid = stringValue(decryptedDictionary["adsid"]) ?? stringValue(decryptedDictionary["dsid"]) else {
            throw AppleAuthError.unexpected("Apple's session data did not include an account identifier (dsid).")
        }
        guard let idmsToken = stringValue(decryptedDictionary["GsIdmsToken"]) ?? stringValue(decryptedDictionary["idmsToken"]) else {
            throw AppleAuthError.unexpected("Apple's session data did not include an IDMS token.")
        }

        // 3. Check whether Apple requires a second factor.
        let status = completeResponse["Status"] as? [String: Any]
        var authType = stringValue(status?["au"]) ?? stringValue(completeResponse["au"])
        if authType == nil, intValue(status?["hsc"]) == 409 {
            authType = "pushedCode"
        }
        switch authType ?? "" {
        case "trustedDeviceSecondaryAuth", "trustedDevice", "secondaryAuth", "sms", "voice", "phone", "pushedCode":
            let prepared = try await makePendingSession(
                account: account,
                password: password,
                dsid: dsid,
                idmsToken: idmsToken,
                authType: authType ?? "",
                completeResponse: completeResponse,
                status: status,
                anisette: anisette
            )
            return .needsTwoFactor(pending: prepared.session, hint: prepared.hint)

        case "repair":
            let message = stringValue(status?["em"]) ?? stringValue(completeResponse["em"])
            throw AppleAuthError.unexpected(message ?? "Apple says this Apple ID needs attention before it can sign in. Sign in at developer.apple.com or account.apple.com, complete any verification or terms prompt, then try again.")

        default:
            break
        }

        // 4. Fetch the encrypted Grand Slam app token for Xcode-style services.
        guard let appSessionKey = dataValue(decryptedDictionary["sk"]),
              let appChallenge = dataValue(decryptedDictionary["c"]) else {
            throw AppleAuthError.unexpected("Apple's session data is missing the app token keys (sk/c).")
        }
        let checksum = GSACrypto.hmacSHA256(
            key: appSessionKey,
            data: Data(("apptokens" + dsid + AppleAuthConfig.grandSlamAuthApp).utf8)
        )
        let appTokenParameters: [String: Any] = [
            "app": [AppleAuthConfig.grandSlamAuthApp],
            "c": appChallenge,
            "checksum": checksum,
            "cpd": cpd,
            "o": "apptokens",
            "t": idmsToken,
            "u": dsid
        ]
        let appTokenResponse = try await sendGrandSlam(parameters: appTokenParameters, anisette: anisette)
        guard let encryptedToken = dataValue(appTokenResponse["et"]), encryptedToken.count > 35 else {
            throw AppleAuthError.unexpected("Apple's sign-in service did not return the encrypted app token (et).")
        }

        let aad = Data(encryptedToken[..<3])
        let nonce = Data(encryptedToken[3..<19])
        let ciphertext = Data(encryptedToken[19..<(encryptedToken.count - 16)])
        let tag = Data(encryptedToken.suffix(16))
        guard let tokenData = GSACrypto.aesGCMDecrypt(
            key: appSessionKey,
            nonce: nonce,
            aad: aad,
            ciphertext: ciphertext,
            tag: tag
        ),
              let tokenRoot = parsePlistOrJSON(tokenData),
              let appTokens = tokenRoot["t"] as? [String: Any],
              let xcodeAuth = appTokens[AppleAuthConfig.grandSlamAuthApp] as? [String: Any],
              let authToken = stringValue(xcodeAuth["token"]) else {
            throw AppleAuthError.unexpected("Could not read the developer token from Apple's encrypted response.")
        }

        return .complete(dsid: dsid, authToken: authToken)
    }

    private static func makeSession(account: String, dsid: String, authToken: String) -> AppleSession {
        AppleSession(account: account, dsid: dsid, authToken: authToken, sessionID: "", scnt: "")
    }

    // MARK: - Two-factor delivery

    private static func makePendingSession(
        account: String,
        password: String,
        dsid: String,
        idmsToken: String,
        authType: String,
        completeResponse: [String: Any],
        status: [String: Any]?,
        anisette: AnisetteData
    ) async throws -> (session: PendingAppleSession, hint: String?) {
        let codeAlreadySent = authType == "pushedCode"
        let isTrustedDevice = codeAlreadySent
            || authType == "trustedDeviceSecondaryAuth"
            || authType == "trustedDevice"

        if isTrustedDevice {
            if codeAlreadySent {
                let session = PendingAppleSession(
                    account: account,
                    password: password,
                    dsid: dsid,
                    idmsToken: idmsToken,
                    channel: .trustedDevice,
                    phoneID: nil,
                    codeAlreadySent: true,
                    anisette: anisette
                )
                return (session, "Enter the verification code already sent to your trusted Apple devices.")
            }
            try await requestTrustedDeviceCode(dsid: dsid, idmsToken: idmsToken, anisette: anisette)
            let session = PendingAppleSession(
                account: account,
                password: password,
                dsid: dsid,
                idmsToken: idmsToken,
                channel: .trustedDevice,
                phoneID: nil,
                codeAlreadySent: false,
                anisette: anisette
            )
            return (session, "A verification code was sent to your trusted Apple devices.")
        }

        let phoneNumbers = resolvePhoneNumbers(completeResponse: completeResponse, status: status)
        let mode = authType == "voice" ? "voice" : "sms"
        let requestedPhoneID = phoneNumbers.first?.id ?? "1"
        let sent = try await requestPhoneCode(
            mode: mode,
            phoneID: requestedPhoneID,
            dsid: dsid,
            idmsToken: idmsToken,
            anisette: anisette
        )
        let channel: TwoFactorChannel = mode == "voice" ? .voice : .sms
        let number = sent.number ?? phoneNumbers.first(where: { $0.id == sent.phoneID })?.number
        let hint: String
        if let number, !number.isEmpty {
            hint = mode == "voice"
                ? "Apple is calling \(number) with a verification code."
                : "A verification code was sent by SMS to \(number)."
        } else {
            hint = mode == "voice"
                ? "Apple is calling your trusted phone with a verification code."
                : "A verification code was sent by SMS to your trusted phone."
        }
        let session = PendingAppleSession(
            account: account,
            password: password,
            dsid: dsid,
            idmsToken: idmsToken,
            channel: channel,
            phoneID: sent.phoneID,
            codeAlreadySent: false,
            anisette: anisette
        )
        return (session, hint)
    }

    private static func resolvePhoneNumbers(
        completeResponse: [String: Any],
        status: [String: Any]?
    ) -> [PhoneTarget] {
        var items: [[String: Any]] = []
        var sources: [[String: Any]] = [completeResponse]
        if let status { sources.append(status) }
        for source in sources {
            if let list = source["trustedPhoneNumbers"] as? [[String: Any]] {
                items.append(contentsOf: list)
            }
            if let list = source["phoneNumbers"] as? [[String: Any]] {
                items.append(contentsOf: list)
            }
            if let single = source["phoneNumber"] as? [String: Any] {
                items.append(single)
            }
        }

        var results: [PhoneTarget] = []
        var seen = Set<String>()
        for item in items {
            guard let id = stringValue(item["id"]), !id.isEmpty, !seen.contains(id) else { continue }
            seen.insert(id)
            results.append(PhoneTarget(id: id, number: phoneNumberText(item)))
        }
        return results
    }

    private static func phoneNumberText(_ dict: [String: Any]) -> String? {
        if let value = stringValue(dict["numberWithDialCode"]), !value.isEmpty { return value }
        if let value = stringValue(dict["obfuscatedNumber"]), !value.isEmpty { return value }
        if let value = stringValue(dict["lastTwoDigits"]), !value.isEmpty { return "ending in \(value)" }
        return nil
    }

    private static func requestTrustedDeviceCode(
        dsid: String,
        idmsToken: String,
        anisette: AnisetteData
    ) async throws {
        var request = makeTwoFactorRequest(
            url: AppleAuthConfig.trustedDeviceURL,
            dsid: dsid,
            idmsToken: idmsToken,
            anisette: anisette
        )
        request.httpMethod = "GET"
        let (data, response) = try await URLSession.shared.data(for: request)
        guard let http = response as? HTTPURLResponse else {
            throw AppleAuthError.unexpected("No HTTP response from Apple while requesting a verification code.")
        }
        if let alert = xmlUIAlert(from: data) {
            throw AppleAuthError.unexpected(alert)
        }
        let statusCode = http.statusCode
        let parsed = parsePlistOrJSON(data)
        let statusDict = parsed?["Status"] as? [String: Any]
        let errorCode = intValue(parsed?["ec"]) ?? intValue(statusDict?["ec"]) ?? 0
        let errorMessage = stringValue(parsed?["em"]) ?? stringValue(statusDict?["em"])
        if statusCode == 429 || isRateLimitCode(errorCode) {
            throw AppleAuthError.tooManyAttempts(errorMessage)
        }
        if errorCode != 0 {
            throw AppleAuthError.unexpected(errorMessage ?? "Apple could not send a verification code (error \(errorCode)).")
        }
        guard statusCode == 200 else {
            throw AppleAuthError.unexpected(errorMessage ?? "Apple could not send a verification code to your trusted devices (HTTP \(statusCode)).")
        }
    }

    private static func requestPhoneCode(
        mode: String,
        phoneID: String,
        dsid: String,
        idmsToken: String,
        anisette: AnisetteData
    ) async throws -> PhoneCodeResult {
        let parameters: [String: Any] = [
            "serverInfo": [
                "mode": mode,
                "phoneNumber.id": phoneID
            ]
        ]
        let body: Data
        do {
            body = try PropertyListSerialization.data(fromPropertyList: parameters, format: .xml, options: 0)
        } catch {
            throw AppleAuthError.unexpected("Could not encode the verification code request.")
        }
        var request = makeTwoFactorRequest(
            url: AppleAuthConfig.phonePutURL(mode: mode),
            dsid: dsid,
            idmsToken: idmsToken,
            anisette: anisette
        )
        request.httpMethod = "POST"
        request.httpBody = body

        let (data, response) = try await URLSession.shared.data(for: request)
        guard let http = response as? HTTPURLResponse else {
            throw AppleAuthError.unexpected("No HTTP response from Apple while requesting a verification code.")
        }
        if let alert = xmlUIAlert(from: data) {
            throw AppleAuthError.unexpected(alert)
        }
        let statusCode = http.statusCode
        let parsed = parsePlistOrJSON(data)
        let statusDict = parsed?["Status"] as? [String: Any]
        let errorCode = intValue(parsed?["ec"]) ?? intValue(statusDict?["ec"]) ?? 0
        let errorMessage = stringValue(parsed?["em"]) ?? stringValue(statusDict?["em"])
        if statusCode == 429 || isRateLimitCode(errorCode) {
            throw AppleAuthError.tooManyAttempts(errorMessage)
        }
        if errorCode != 0 {
            throw AppleAuthError.unexpected(errorMessage ?? "Apple could not send a verification code (error \(errorCode)).")
        }
        guard statusCode == 200 else {
            throw AppleAuthError.unexpected(errorMessage ?? "Apple could not send a verification code to your trusted phone (HTTP \(statusCode)).")
        }

        var resolvedPhoneID = phoneID
        var number: String?
        let xmlInfo = xmlUIServerInfo(from: data)
        if let single = parsed?["phoneNumber"] as? [String: Any] {
            if let id = stringValue(single["id"]), !id.isEmpty { resolvedPhoneID = id }
            number = phoneNumberText(single)
        }
        if number == nil {
            let list = (parsed?["phoneNumbers"] as? [[String: Any]])
                ?? (parsed?["trustedPhoneNumbers"] as? [[String: Any]])
                ?? []
            if let first = list.first {
                if let id = stringValue(first["id"]), !id.isEmpty { resolvedPhoneID = id }
                number = phoneNumberText(first)
            }
        }
        if resolvedPhoneID == phoneID, let xmlID = xmlInfo.phoneID, !xmlID.isEmpty {
            resolvedPhoneID = xmlID
        }
        if number == nil {
            number = xmlUIObfuscatedNumber(from: data)
        }
        return PhoneCodeResult(phoneID: resolvedPhoneID, number: number)
    }

    // MARK: - Two-factor verification

    private static func validateTrustedDeviceCode(
        _ code: String,
        dsid: String,
        idmsToken: String,
        anisette: AnisetteData
    ) async throws {
        var request = makeTwoFactorRequest(
            url: AppleAuthConfig.grandSlamValidateURL,
            dsid: dsid,
            idmsToken: idmsToken,
            anisette: anisette
        )
        request.httpMethod = "GET"
        request.setValue(code, forHTTPHeaderField: "security-code")

        let (data, response) = try await URLSession.shared.data(for: request)
        guard let http = response as? HTTPURLResponse else {
            throw AppleAuthError.unexpected("No HTTP response from Apple while checking the verification code.")
        }
        try handleVerificationResponse(
            data: data,
            statusCode: http.statusCode,
            headers: http,
            requirePEToken: false
        )
    }

    private static func validatePhoneCode(
        _ code: String,
        mode: String,
        phoneID: String,
        dsid: String,
        idmsToken: String,
        anisette: AnisetteData
    ) async throws {
        let parameters: [String: Any] = [
            "securityCode.code": code,
            "serverInfo": [
                "mode": mode,
                "phoneNumber.id": phoneID
            ]
        ]
        let body: Data
        do {
            body = try PropertyListSerialization.data(fromPropertyList: parameters, format: .xml, options: 0)
        } catch {
            throw AppleAuthError.unexpected("Could not encode the verification code.")
        }
        var request = makeTwoFactorRequest(
            url: AppleAuthConfig.phoneSecurityCodeURL,
            dsid: dsid,
            idmsToken: idmsToken,
            anisette: anisette
        )
        request.httpMethod = "POST"
        request.httpBody = body

        let (data, response) = try await URLSession.shared.data(for: request)
        guard let http = response as? HTTPURLResponse else {
            throw AppleAuthError.unexpected("No HTTP response from Apple while checking the verification code.")
        }
        try handleVerificationResponse(
            data: data,
            statusCode: http.statusCode,
            headers: http,
            requirePEToken: true
        )
    }

    private static func handleVerificationResponse(
        data: Data,
        statusCode: Int,
        headers: HTTPURLResponse,
        requirePEToken: Bool
    ) throws {
        let parsed = parsePlistOrJSON(data)
        let statusDict = parsed?["Status"] as? [String: Any]
        let errorCode = intValue(parsed?["ec"]) ?? intValue(statusDict?["ec"]) ?? 0
        let alert = xmlUIAlert(from: data)
        let errorMessage = stringValue(parsed?["em"])
            ?? stringValue(statusDict?["em"])
            ?? alert

        if statusCode == 429 || isRateLimitCode(errorCode) {
            throw AppleAuthError.tooManyAttempts(errorMessage)
        }
        if errorCode == GrandSlamCode.incorrectVerificationCode {
            throw AppleAuthError.incorrectVerificationCode(errorMessage)
        }
        if errorCode != 0 {
            throw AppleAuthError.unexpected(errorMessage ?? "Apple rejected the verification code (error \(errorCode)).")
        }
        if alert != nil {
            throw AppleAuthError.unexpected(errorMessage ?? "Apple rejected the verification code.")
        }
        guard statusCode == 200 else {
            if statusCode == 400 || statusCode == 401 || statusCode == 403 || statusCode == 409 {
                throw AppleAuthError.incorrectVerificationCode(errorMessage)
            }
            throw AppleAuthError.unexpected(errorMessage ?? "Apple could not verify the code (HTTP \(statusCode)).")
        }
        if requirePEToken {
            let hasPEToken = headers.allHeaderFields.keys.contains { key in
                (key as? String)?.lowercased() == "x-apple-pe-token"
            }
            guard hasPEToken else {
                throw AppleAuthError.incorrectVerificationCode(errorMessage)
            }
        }
    }

    // MARK: - Grand Slam transport

    private static func sendGrandSlam(
        parameters: [String: Any],
        anisette: AnisetteData
    ) async throws -> [String: Any] {
        let root: [String: Any] = [
            "Header": ["Version": AppleAuthConfig.grandSlamHeaderVersion],
            "Request": parameters
        ]
        let body: Data
        do {
            body = try PropertyListSerialization.data(fromPropertyList: root, format: .xml, options: 0)
        } catch {
            throw AppleAuthError.unexpected("Could not encode the sign-in request.")
        }

        let raw = rawAnisetteHeaders(anisette)
        var request = URLRequest(url: AppleAuthConfig.grandSlamURL)
        request.httpMethod = "POST"
        request.httpBody = body
        request.timeoutInterval = 30
        request.setValue("text/x-xml-plist", forHTTPHeaderField: "Content-Type")
        request.setValue(raw["X-MMe-Client-Info"] ?? AppleAuthConfig.fallbackClientInfo, forHTTPHeaderField: "X-MMe-Client-Info")
        request.setValue("*/*", forHTTPHeaderField: "Accept")
        request.setValue(AppleAuthConfig.grandSlamUserAgent, forHTTPHeaderField: "User-Agent")
        request.setValue("close", forHTTPHeaderField: "Connection")

        let (data, response) = try await URLSession.shared.data(for: request)
        guard let http = response as? HTTPURLResponse else {
            throw AppleAuthError.unexpected("No HTTP response from Apple's sign-in service.")
        }
        let statusCode = http.statusCode

        if let parsed = parsePlistOrJSON(data) {
            let dictionary = (parsed["Response"] as? [String: Any]) ?? parsed
            let status = dictionary["Status"] as? [String: Any]
            let errorCode = intValue(status?["ec"]) ?? intValue(dictionary["ec"]) ?? 0
            if errorCode != 0 {
                let description = stringValue(status?["em"]) ?? stringValue(dictionary["em"]) ?? ""
                throw mappedError(code: errorCode, description: description)
            }
            guard (200..<300).contains(statusCode) else {
                let description = stringValue(status?["em"]) ?? stringValue(dictionary["em"]) ?? ""
                throw httpError(status: statusCode, detail: description)
            }
            return dictionary
        }

        // Not a plist/JSON body: usually an HTML maintenance or gateway page.
        let detail: String
        if statusCode == 502 || statusCode == 503 || statusCode == 504 {
            detail = ""
        } else {
            detail = plainErrorText(from: data)
        }
        throw httpError(status: statusCode, detail: detail)
    }

    private static func makeTwoFactorRequest(
        url: URL,
        dsid: String,
        idmsToken: String,
        anisette: AnisetteData
    ) -> URLRequest {
        let raw = rawAnisetteHeaders(anisette)
        let locale = raw["X-Apple-Locale"] ?? "en_US"
        let identityToken = Data("\(dsid):\(idmsToken)".utf8).base64EncodedString()
        let headers: [String: String] = [
            "Accept": "application/x-buddyml",
            "Accept-Language": "en-us",
            "Content-Type": "application/x-plist",
            "User-Agent": AppleAuthConfig.developerUserAgent,
            "X-Apple-App-Info": AppleAuthConfig.grandSlamAuthApp,
            "X-Xcode-Version": AppleAuthConfig.xcodeVersion,
            "X-Apple-Identity-Token": identityToken,
            "X-Apple-I-MD": raw["X-Apple-I-MD"] ?? "",
            "X-Apple-I-MD-M": raw["X-Apple-I-MD-M"] ?? "",
            "X-Mme-Device-Id": raw["X-Mme-Device-Id"] ?? AppleAuthConfig.fallbackDeviceID,
            "X-MMe-Client-Info": raw["X-MMe-Client-Info"] ?? AppleAuthConfig.fallbackClientInfo,
            "X-Apple-I-MD-LU": raw["X-Apple-I-MD-LU"] ?? AppleAuthConfig.fallbackLocalUserID,
            "X-Apple-I-MD-RINFO": raw["X-Apple-I-MD-RINFO"] ?? "",
            "X-Apple-I-SRL-NO": raw["X-Apple-I-SRL-NO"] ?? "0",
            "X-Apple-I-Client-Time": raw["X-Apple-I-Client-Time"] ?? AnisetteData.clientTime,
            "X-Apple-Locale": locale,
            "X-Apple-I-TimeZone": raw["X-Apple-I-TimeZone"] ?? "UTC",
            "Connection": "close"
        ]
        var request = URLRequest(url: url)
        request.timeoutInterval = 30
        for (key, value) in headers { request.setValue(value, forHTTPHeaderField: key) }
        return request
    }

    private static func clientDictionary(anisette: AnisetteData) -> [String: Any] {
        let raw = rawAnisetteHeaders(anisette)
        let locale = raw["X-Apple-Locale"] ?? "en_US"
        return [
            "bootstrap": true,
            "icscrec": true,
            "pbe": false,
            "prkgen": true,
            "svct": AppleAuthConfig.grandSlamService,
            "loc": locale,
            "X-Apple-Locale": locale,
            "X-Apple-I-MD": raw["X-Apple-I-MD"] ?? "",
            "X-Apple-I-MD-M": raw["X-Apple-I-MD-M"] ?? "",
            "X-Mme-Device-Id": raw["X-Mme-Device-Id"] ?? AppleAuthConfig.fallbackDeviceID,
            "X-Apple-I-MD-LU": raw["X-Apple-I-MD-LU"] ?? AppleAuthConfig.fallbackLocalUserID,
            "X-Apple-I-MD-RINFO": raw["X-Apple-I-MD-RINFO"] ?? "",
            "X-Apple-I-SRL-NO": raw["X-Apple-I-SRL-NO"] ?? "0",
            "X-Apple-I-Client-Time": raw["X-Apple-I-Client-Time"] ?? AnisetteData.clientTime,
            "X-Apple-I-TimeZone": raw["X-Apple-I-TimeZone"] ?? "UTC"
        ]
    }

    private static func rawAnisetteHeaders(_ anisette: AnisetteData) -> [String: String] {
        var headers = anisette.requestHeaders
        if (headers["X-MMe-Client-Info"] ?? "").isEmpty {
            headers["X-MMe-Client-Info"] = AppleAuthConfig.fallbackClientInfo
        }
        if (headers["X-Mme-Device-Id"] ?? "").isEmpty {
            headers["X-Mme-Device-Id"] = AppleAuthConfig.fallbackDeviceID
        }
        if (headers["X-Apple-I-MD-LU"] ?? "").isEmpty {
            headers["X-Apple-I-MD-LU"] = AppleAuthConfig.fallbackLocalUserID
        }
        return headers
    }

    // MARK: - Errors

    private static func isRateLimitCode(_ code: Int) -> Bool {
        code == GrandSlamCode.tooManyAttempts
            || code == GrandSlamCode.tooManyCodesRequested
            || code == GrandSlamCode.rateLimited
    }

    private static func mappedError(code: Int, description: String) -> AppleAuthError {
        switch code {
        case GrandSlamCode.incorrectCredentials:
            return .badCredentials
        case GrandSlamCode.appSpecificPasswordRequired, GrandSlamCode.appSpecificPasswordRequiredFallback:
            return .appSpecificPasswordRequired
        case GrandSlamCode.incorrectVerificationCode:
            return .incorrectVerificationCode(description.isEmpty ? nil : description)
        case GrandSlamCode.tooManyAttempts, GrandSlamCode.tooManyCodesRequested, GrandSlamCode.rateLimited:
            return .tooManyAttempts(description.isEmpty ? nil : description)
        default:
            let lower = description.lowercased()
            if lower.contains("idms server") || lower.contains("anisette") || lower.contains("srp initial") {
                return .anisetteRejected(description)
            }
            if description.isEmpty {
                return .unexpected("Apple sign-in failed (error \(code)).")
            }
            return .unexpected("\(description) (code \(code))")
        }
    }

    private static func httpError(status: Int, detail: String) -> AppleAuthError {
        if status == 502 || status == 503 || status == 504 {
            return .http(status, status == 503 ? "" : detail)
        }
        return .http(status, detail)
    }

    // MARK: - Parsing helpers

    private static func parsePlistOrJSON(_ data: Data) -> [String: Any]? {
        if let object = try? PropertyListSerialization.propertyList(from: data, options: [], format: nil),
           let dictionary = object as? [String: Any] {
            return dictionary
        }
        if let object = try? JSONSerialization.jsonObject(with: data, options: []),
           let dictionary = object as? [String: Any] {
            return dictionary
        }
        return nil
    }

    private static func stringValue(_ value: Any?) -> String? {
        if let string = value as? String { return string }
        if let number = value as? NSNumber { return number.stringValue }
        return nil
    }

    private static func intValue(_ value: Any?) -> Int? {
        if let number = value as? NSNumber { return number.intValue }
        if let int = value as? Int { return int }
        if let string = value as? String { return Int(string) }
        return nil
    }

    private static func dataValue(_ value: Any?) -> Data? {
        if let data = value as? Data { return data }
        if let string = value as? String { return Data(base64Encoded: string) }
        return nil
    }

    private static func firstMatch(_ pattern: String, in text: String) -> String? {
        guard let range = text.range(of: pattern, options: .regularExpression) else { return nil }
        return String(text[range])
    }

    private static func xmlUIAlert(from data: Data) -> String? {
        guard let text = String(data: data, encoding: .utf8),
              text.contains("<alert"),
              !text.contains("<pinView") else { return nil }
        guard let tag = firstMatch(#"<alert(?![^>]*\bid=)[^>]*>"#, in: text) else { return nil }
        let title = firstMatch(#"(?<=title=")[^"]+"#, in: tag)
        let message = firstMatch(#"(?<=message=")[^"]+"#, in: tag)
        let parts = [title, message]
            .compactMap { $0?.trimmingCharacters(in: .whitespacesAndNewlines) }
            .filter { !$0.isEmpty }
        return parts.isEmpty ? nil : parts.joined(separator: ": ")
    }

    private static func xmlUIServerInfo(from data: Data) -> (phoneID: String?, mode: String?) {
        guard let text = String(data: data, encoding: .utf8),
              let tag = firstMatch(#"<serverInfo[^>]*>"#, in: text) else { return (nil, nil) }
        return (
            firstMatch(#"(?<=phoneNumber\.id=")[^"]+"#, in: tag),
            firstMatch(#"(?<=mode=")[^"]+"#, in: tag)
        )
    }

    private static func xmlUIObfuscatedNumber(from data: Data) -> String? {
        guard let text = String(data: data, encoding: .utf8) else { return nil }
        let patterns = [
            #"(?:to|at)\s+([+\u2022\d\s\(\)-]{4,25})[.\s<]"#,
            #"([+\u2022\d\s\(\)-]*[\u2022]+[+\u2022\d\s\(\)-]*)"#
        ]
        let trimmable = CharacterSet(charactersIn: " .<>\n\r\t")
        for pattern in patterns {
            guard let match = firstMatch(pattern, in: text) else { continue }
            let cleaned = match
                .replacingOccurrences(of: "to ", with: "")
                .replacingOccurrences(of: "at ", with: "")
                .trimmingCharacters(in: trimmable)
            if cleaned.contains("\u{2022}") && cleaned.count >= 3 { return cleaned }
        }
        return nil
    }

    private static func plainErrorText(from data: Data) -> String {
        guard let raw = String(data: data, encoding: .utf8) else { return "" }
        let stripped = raw.replacingOccurrences(of: #"<[^>]+>"#, with: " ", options: .regularExpression)
        let collapsed = stripped
            .replacingOccurrences(of: #"\s+"#, with: " ", options: .regularExpression)
            .trimmingCharacters(in: .whitespacesAndNewlines)
        return collapsed.count > 160 ? String(collapsed.prefix(160)) + "..." : collapsed
    }
}
