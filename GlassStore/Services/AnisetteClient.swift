import Foundation

// The anisette v3 exchange, the client descriptions and the serial number below
// follow BariStore (https://github.com/barismd/BariStore, MIT License,
// Copyright (c) 2026 BariStore contributors). See THIRD_PARTY_LICENSES.txt.

/// Anisette headers required by every Apple authentication request.
///
/// They are minted for one `AnisetteIdentity` and hold a one-time password that
/// is only good for a short while, so a fresh set is fetched for each step.
struct AnisetteData: Sendable, Equatable {
    let headers: [String: String]

    /// `X-Apple-I-MD-M` names the machine, `X-Apple-I-MD` is the one-time password.
    var machineID: String { headers["X-Apple-I-MD-M"] ?? "" }
    var routingInfo: String { headers["X-Apple-I-MD-RINFO"] ?? "17106176" }
    var clientInfo: String { headers["X-Mme-Client-Info"] ?? AnisetteClient.currentMacClientInfo }
    var userAgent: String { headers["User-Agent"] ?? AnisetteClient.currentMacUserAgent }

    /// The headers that identify the machine, without the client description.
    var machineHeaders: [String: String] {
        let keys = ["X-Mme-Device-Id", "X-Apple-I-MD", "X-Apple-I-MD-M", "X-Apple-I-SRL-NO"]
        return headers.filter { keys.contains($0.key) && !$0.value.isEmpty }
    }
}

/// Which client Apple is told it is talking to. Apple has refused one or the
/// other at different times, so sign-in tries both.
enum AnisetteClaim: Sendable, CaseIterable {
    case currentMac
    case advertised
}

struct AnisetteClientInfo: Sendable, Equatable {
    let clientInfo: String
    let userAgent: String
}

/// A machine identity Apple provisioned. The servers keep nothing: this record is
/// all there is of it. A session token only works with the identity that signed in,
/// so it is saved in the Keychain next to the session.
struct AnisetteIdentity: Codable, Sendable, Equatable {
    /// The server that made it.
    let server: String
    let clientInfo: String
    let userAgent: String
    let keychainID: Data
    let adiPB: Data
    var serial: String

    var deviceID: String { Self.uuidString(keychainID) }
    var localUser: String { Self.localUser(keychainID) }

    /// The identity with a serial number of its own when it was made with the shared
    /// one. Apple takes it all the same, so nobody has to verify a new machine.
    var withOwnSerial: AnisetteIdentity {
        guard serial == AnisetteClient.sharedSerial else { return self }
        var copy = self
        copy.serial = AnisetteClient.newSerial()
        return copy
    }

    static func uuidString(_ bytes: Data) -> String {
        var rest = Substring(GSACrypto.hexString(bytes))
        return [8, 4, 4, 4, 12].map { length in
            defer { rest = rest.dropFirst(length) }
            return String(rest.prefix(length))
        }.joined(separator: "-")
    }

    static func localUser(_ bytes: Data) -> String {
        GSACrypto.hexString(GSACrypto.sha256(bytes))
    }
}

enum AnisetteError: LocalizedError, Equatable {
    case badServerURL
    case http(Int)
    case unreadable
    case refused(String)
    case androidLibrary
    case identityLost
    case provisioning(String)
    case noServer(String)

    var errorDescription: String? {
        switch self {
        case .badServerURL:
            "That anisette server URL is not valid."
        case .http(let code):
            "The anisette server answered with HTTP \(code). It may be down or private."
        case .unreadable:
            "The anisette server did not give a usable answer. It may not support anisette v3."
        case .refused(let detail):
            "The anisette server refused the request: \(detail)"
        case .androidLibrary:
            "This anisette server uses Apple's Android library, which Apple no longer accepts. Choose another server."
        case .identityLost:
            "The saved sign-in identity no longer works. Sign out, then sign in again."
        case .provisioning(let detail):
            "Could not create a sign-in identity: \(detail)"
        case .noServer(let detail):
            "No anisette server could be used. Check the internet connection and try again. (\(detail))"
        }
    }
}

enum AnisetteClient {
    static let defaultServer = "https://ani.sidestore.io"

    /// Public v3 servers on Apple's macOS library. An identity made by one of them
    /// is understood by the others, so they can stand in for each other.
    static let knownServers = [
        "https://ani.sidestore.io",
        "https://ani.iloader.app",
        "https://mac-ani.jkcoxson.com",
        "https://ani.sidestore.app",
        "https://ani.sidestore.zip",
        "https://new.ani.sidestore.io"
    ]

    // "Mac OS X", not "macOS": Apple answers the latter with HTTP 503.
    static let currentMacClientInfo = "<MacBookPro18,3> <Mac OS X;26.6;25F84> <com.apple.AuthKit/1 (com.apple.akd/1.0)>"
    static let currentMacUserAgent = "AuthKit/1 (Macintosh; OS X 26.6) (com.apple.akd/1.0)"
    private static let akdUserAgent = "akd/1.0 CFNetwork/808.1.4"

    /// Apple refuses most new identities provisioned without a serial number (-29004).
    /// Every sideloading tool sent this same one until Apple stopped taking it at a
    /// sign-in (by 2027-01-01: -20970 for every account).
    static let sharedSerial = "C02000000000"

    /// So each identity gets one of its own, made up in the form Macs have had
    /// since 2021, and keeps it.
    static func newSerial() -> String {
        let characters = Array("0123456789CDFGHJKLMNPQRTVWXY")
        return String((0..<10).map { _ in characters.randomElement()! })
    }

    static func normalize(_ server: String) -> String {
        var text = server.trimmingCharacters(in: .whitespacesAndNewlines)
        while text.hasSuffix("/") { text.removeLast() }
        return text
    }

    /// The chosen server first, then the other public ones. A server the user
    /// typed in is used alone: they may have picked it to avoid the public ones.
    static func servers(preferred: String) -> [String] {
        let chosen = normalize(preferred)
        if chosen.isEmpty { return knownServers }
        guard knownServers.contains(chosen) else { return [chosen] }
        return [chosen] + knownServers.filter { $0 != chosen }
    }

    static func claimInfo(_ claim: AnisetteClaim, advertised: AnisetteClientInfo) -> AnisetteClientInfo? {
        switch claim {
        case .advertised:
            return advertised
        case .currentMac:
            // Only a server that itself names a Mac can claim to be another one.
            guard advertised.clientInfo.contains("<macOS;") || advertised.clientInfo.contains("<Mac OS X;") else { return nil }
            return AnisetteClientInfo(clientInfo: currentMacClientInfo, userAgent: currentMacUserAgent)
        }
    }

    // MARK: - Server requests

    static func advertised(by server: String) async throws -> AnisetteClientInfo {
        let root = try await json(URLRequest(url: endpoint(server, "/v3/client_info"), timeoutInterval: 10))
        guard let info = (root["client_info"] as? String)?.trimmingCharacters(in: .whitespacesAndNewlines),
              !info.isEmpty else { throw AnisetteError.unreadable }
        // These stock descriptions are only still handed out by Android-library servers.
        let stock = ["<MacBookPro13,2> <macOS;13.1;22C65>", "<MacBookPro15,1> <Mac OS X;10.15.2;19C57>"]
        guard !info.contains("<Android;"), !stock.contains(where: { info.hasPrefix($0) }) else { throw AnisetteError.androidLibrary }
        let agent = (root["user_agent"] as? String)?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
        return AnisetteClientInfo(clientInfo: info, userAgent: agent.isEmpty ? akdUserAgent : agent)
    }

    /// Fresh headers for an identity. When its own server does not answer, another
    /// one is asked. `resync` is the data Apple sends when it wants the machine
    /// state brought up to date first.
    static func headers(for identity: AnisetteIdentity, preferred: String, resync: String? = nil) async throws -> AnisetteData {
        var order = servers(preferred: preferred)
        if order.count > 1 {
            order.removeAll { $0 == identity.server }
            order.insert(identity.server, at: 0)
        }
        var firstError: Error?
        var refused = false
        for server in order {
            try Task.checkCancellation()
            do {
                return try await headers(for: identity, from: server, resync: resync)
            } catch {
                switch error as? AnisetteError {
                case .identityLost:
                    // Only the server that made it can say that an identity is gone.
                    if server == identity.server { throw error }
                    refused = true
                case .refused:
                    refused = true
                default:
                    break
                }
                firstError = firstError ?? error
            }
        }
        if refused { throw AnisetteError.identityLost }
        throw AnisetteError.noServer(firstError?.localizedDescription ?? "no server configured")
    }

    private static func headers(for identity: AnisetteIdentity, from server: String, resync: String?) async throws -> AnisetteData {
        var body = ["identifier": identity.keychainID.base64EncodedString(), "adi_pb": identity.adiPB.base64EncodedString()]
        if let resync {
            body["sim"] = resync
            body["device_id"] = identity.deviceID
            body["md_lu"] = identity.localUser
        }
        var request = URLRequest(url: try endpoint(server, "/v3/get_headers"), timeoutInterval: 15)
        request.httpMethod = "POST"
        request.setValue("application/json", forHTTPHeaderField: "Content-Type")
        request.httpBody = try JSONSerialization.data(withJSONObject: body)
        let reply = try await json(request)

        guard reply["result"] as? String == "Headers" else {
            let message = reply["message"] as? String ?? "no headers returned"
            if message.contains("-45061") { throw AnisetteError.identityLost }
            throw AnisetteError.refused(String(message.prefix(160)))
        }
        guard let machine = reply["X-Apple-I-MD-M"] as? String, !machine.isEmpty,
              let otp = reply["X-Apple-I-MD"] as? String, !otp.isEmpty else { throw AnisetteError.unreadable }
        return AnisetteData(headers: [
            "X-Mme-Device-Id": identity.deviceID,
            "X-Apple-I-MD": otp,
            "X-Apple-I-MD-M": machine,
            "X-Apple-I-MD-RINFO": reply["X-Apple-I-MD-RINFO"] as? String ?? "17106176",
            "X-Apple-I-SRL-NO": identity.serial,
            "X-Apple-I-MD-LU": identity.localUser,
            "X-Mme-Client-Info": identity.clientInfo,
            "User-Agent": identity.userAgent
        ])
    }

    // MARK: - Provisioning

    /// Apple's half of provisioning: posts `request` to the URL that Apple's
    /// directory lists under `bagKey` and returns the response's text values.
    typealias AppleExchange = @Sendable (_ bagKey: String, _ request: [String: String], _ headers: [String: String]) async throws -> [String: String]

    /// Makes a new machine identity. The server never sees the Apple ID: it gets
    /// a random identifier and relays Apple's opaque provisioning blobs.
    static func provision(server: String, info: AnisetteClientInfo, serial: String,
                          apple: AppleExchange) async throws -> AnisetteIdentity {
        let keychainID = Data((0..<16).map { _ in UInt8.random(in: .min ... .max) })
        var extra = ["X-Apple-I-MD-LU": AnisetteIdentity.localUser(keychainID),
                     "X-Mme-Device-Id": AnisetteIdentity.uuidString(keychainID)]
        if !serial.isEmpty { extra["X-Apple-I-SRL-NO"] = serial }

        // https -> wss, http -> ws (a self-hosted server on the local network).
        let page = try endpoint(server, "/v3/provisioning_session").absoluteString
        guard let url = URL(string: "ws" + page.dropFirst("http".count)) else { throw AnisetteError.badServerURL }
        let session = URLSession(configuration: .ephemeral)
        let socket = session.webSocketTask(with: url)
        socket.resume()
        // A silent server would otherwise keep `receive()` waiting for good.
        let watchdog = Task {
            try await Task.sleep(nanoseconds: 45_000_000_000)
            socket.cancel(with: .goingAway, reason: nil)
        }
        defer {
            watchdog.cancel()
            socket.cancel(with: .normalClosure, reason: nil)
            session.finishTasksAndInvalidate()
        }

        for _ in 0..<12 {
            try Task.checkCancellation()
            let message = try await receive(socket)
            let reply: [String: String]
            switch message["result"] as? String {
            case "GiveIdentifier":
                reply = ["identifier": keychainID.base64EncodedString()]
            case "GiveStartProvisioningData":
                let answer = try await apple("midStartProvisioning", [:], extra)
                reply = ["spim": answer["spim"] ?? ""]
            case "GiveEndProvisioningData":
                let answer = try await apple("midFinishProvisioning", ["cpim": message["cpim"] as? String ?? ""], extra)
                reply = ["ptm": answer["ptm"] ?? "", "tk": answer["tk"] ?? ""]
            case "ProvisioningSuccess":
                guard let text = message["adi_pb"] as? String, let adiPB = Data(base64Encoded: text), !adiPB.isEmpty else {
                    throw AnisetteError.unreadable
                }
                return AnisetteIdentity(server: normalize(server), clientInfo: info.clientInfo, userAgent: info.userAgent,
                                        keychainID: keychainID, adiPB: adiPB, serial: serial)
            default:
                let detail = message["message"] as? String ?? message["result"] as? String ?? "unknown answer"
                throw AnisetteError.provisioning(String(detail.prefix(160)))
            }
            let data = try JSONSerialization.data(withJSONObject: reply)
            do { try await socket.send(.string(String(decoding: data, as: UTF8.self))) }
            catch { throw AnisetteError.provisioning(error.localizedDescription) }
        }
        throw AnisetteError.provisioning("the server kept asking for more")
    }

    private static func receive(_ socket: URLSessionWebSocketTask) async throws -> [String: Any] {
        let message: URLSessionWebSocketTask.Message
        do { message = try await socket.receive() }
        catch { throw AnisetteError.provisioning(error.localizedDescription) }
        let data: Data
        switch message {
        case .string(let text): data = Data(text.utf8)
        case .data(let bytes): data = bytes
        @unknown default: throw AnisetteError.unreadable
        }
        guard let object = try? JSONSerialization.jsonObject(with: data) as? [String: Any] else { throw AnisetteError.unreadable }
        return object
    }

    // MARK: - Helpers

    private static func endpoint(_ server: String, _ path: String) throws -> URL {
        guard let url = URL(string: normalize(server) + path), url.host != nil,
              ["https", "http"].contains(url.scheme?.lowercased() ?? "") else { throw AnisetteError.badServerURL }
        return url
    }

    private static func json(_ request: URLRequest) async throws -> [String: Any] {
        let (data, response) = try await URLSession.shared.data(for: request)
        guard let http = response as? HTTPURLResponse else { throw AnisetteError.unreadable }
        guard (200..<300).contains(http.statusCode) else { throw AnisetteError.http(http.statusCode) }
        guard let object = try? JSONSerialization.jsonObject(with: data) as? [String: Any] else { throw AnisetteError.unreadable }
        return object
    }
}
