import Foundation

/// Anisette headers required by every Apple authentication request.
///
/// Apple binds a session to a *machine* identity that must be produced by an
/// anisette server (`X-Apple-I-MD`, `X-Apple-I-MD-M`, `X-Apple-I-MD-RINFO`).
/// It cannot be derived on-device, which is why SideStore runs its own server.
/// Point `server` at any SideServer/Provision-compatible instance.
struct AnisetteData: Sendable, Equatable {
    let headers: [String: String]

    var machineID: String { headers["X-Apple-I-MD"] ?? "" }
    var otp: String { headers["X-Apple-I-MD-M"] ?? "" }
    var serverInfo: String { headers["X-Apple-I-MD-RINFO"] ?? "" }
    var router: String { headers["X-Apple-I-MD-LU"] ?? "" }

    var isValid: Bool {
        !machineID.isEmpty && !otp.isEmpty && headers["X-Apple-I-SRL-NO"] != nil
    }

    /// Headers to attach to Apple requests, with local values filled in for
    /// anything the server did not provide.
    var requestHeaders: [String: String] {
        var all = headers
        all["X-Apple-I-Client-Time"] = all["X-Apple-I-Client-Time"] ?? Self.clientTime
        all["X-Apple-I-TimeZone"] = all["X-Apple-I-TimeZone"] ?? TimeZone.current.identifier
        all["X-Apple-I-Locale"] = all["X-Apple-I-Locale"] ?? Locale.current.identifier
        all["X-Apple-I-SRL-NO"] = all["X-Apple-I-SRL-NO"] ?? "0"
        return all
    }

    static var clientTime: String {
        let formatter = DateFormatter()
        formatter.locale = Locale(identifier: "en_US_POSIX")
        formatter.timeZone = TimeZone(identifier: "UTC")
        formatter.dateFormat = "yyyy-MM-dd'T'HH:mm:ss'Z'"
        return formatter.string(from: Date())
    }
}

enum AnisetteError: LocalizedError, Equatable {
    case badServerURL
    case http(Int)
    case unreadable
    case incomplete(missing: [String])

    var errorDescription: String? {
        switch self {
        case .badServerURL:
            "That anisette server URL is not valid."
        case .http(let code):
            "The anisette server answered with HTTP \(code). It may be down or private."
        case .unreadable:
            "The anisette server did not return JSON headers."
        case .incomplete(let missing):
            "Anisette response is missing \(missing.joined(separator: ", "))."
        }
    }
}

enum AnisetteClient {
    static let defaultServer = "https://ani.sidestore.io"

    /// Fetches a fresh machine identity. Tries `/provision` first, then the bare
    /// server URL, so both common server layouts work.
    static func fetch(server: String) async throws -> AnisetteData {
        let trimmed = server.trimmingCharacters(in: .whitespacesAndNewlines)
        guard let base = URL(string: trimmed), base.host() != nil else {
            throw AnisetteError.badServerURL
        }

        var lastError: Error = AnisetteError.unreadable
        for candidate in [base.appendingPathComponent("provision"), base] {
            do {
                let payload = try await get(candidate)
                let data = try parse(payload)
                guard data.isValid else {
                    throw AnisetteError.incomplete(missing: requiredKeys(missingFrom: data))
                }
                return data
            } catch {
                lastError = error
            }
        }
        throw lastError
    }

    private static func requiredKeys(missingFrom data: AnisetteData) -> [String] {
        var missing: [String] = []
        if data.machineID.isEmpty { missing.append("X-Apple-I-MD") }
        if data.otp.isEmpty { missing.append("X-Apple-I-MD-M") }
        if data.headers["X-Apple-I-SRL-NO"] == nil { missing.append("X-Apple-I-SRL-NO") }
        return missing
    }

    private static func get(_ url: URL) async throws -> Data {
        var request = URLRequest(url: url)
        request.timeoutInterval = 20
        request.setValue("application/json", forHTTPHeaderField: "Accept")

        let (data, response) = try await URLSession.shared.data(for: request)
        guard let http = response as? HTTPURLResponse else { throw AnisetteError.unreadable }
        guard (200..<300).contains(http.statusCode) else { throw AnisetteError.http(http.statusCode) }
        return data
    }

    /// Servers return either a flat dictionary of headers or one wrapped in a
    /// `provisioning` / `data` object. Handle both.
    private static func parse(_ data: Data) throws -> AnisetteData {
        guard let root = try? JSONSerialization.jsonObject(with: data) as? [String: Any] else {
            throw AnisetteError.unreadable
        }

        var object = root
        for key in ["provisioning", "data", "headers"] {
            if let nested = root[key] as? [String: Any] {
                object = nested
                break
            }
        }

        var headers: [String: String] = [:]
        for (key, value) in object {
            if let string = value as? String {
                headers[key] = string
            } else if let number = value as? NSNumber {
                headers[key] = number.stringValue
            }
        }
        return AnisetteData(headers: headers)
    }
}
