import Foundation

private final class DeveloperRedirectPolicy: NSObject, URLSessionTaskDelegate {
    func urlSession(_ session: URLSession, task: URLSessionTask,
                    willPerformHTTPRedirection response: HTTPURLResponse, newRequest request: URLRequest,
                    completionHandler: @escaping @Sendable (URLRequest?) -> Void) {
        // Never forward custom authentication headers to a redirect destination.
        completionHandler(nil)
    }
}

private enum DeveloperNetworking {
    static let session = URLSession(configuration: .ephemeral, delegate: DeveloperRedirectPolicy(), delegateQueue: nil)
}

enum AppleDeveloperError: LocalizedError {
    case response(Int, String)
    case invalidResponse
    case message(String)

    /// The code for "this team has no room for another certificate".
    static let certificateLimit = 7460

    var errorDescription: String? {
        switch self {
        case .response(Self.certificateLimit, _):
            "This Apple ID has no room for another development certificate. Open Settings → Apple ID & team, tap Finish setup, and choose an old certificate to replace."
        case .response(let code, let message): "Apple developer services: \(message) (\(code))."
        case .invalidResponse: "Apple returned an incomplete developer-service response. Sign in again or try later."
        case .message(let text): text
        }
    }
}

struct DeveloperCertificate: Decodable, Sendable {
    let id: String?
    let machineId: String?
    let certContent: Data?
    let certificateContent: Data?
    let attributes: Attributes?

    struct Attributes: Decodable, Sendable {
        let machineId: String?
        let certificateContent: Data?
    }

    var machineIdentifier: String? { machineId ?? attributes?.machineId }
    var bytes: Data? { certContent ?? certificateContent ?? attributes?.certificateContent }
}

/// A development certificate as the team's list shows it.
struct ListedCertificate: Decodable, Sendable, Identifiable, Equatable {
    let serialNumber: String
    let machineName: String
    let machineID: String?
    let expirationDate: Date?

    var id: String { serialNumber }

    private enum CodingKeys: String, CodingKey { case serialNumber, serialNum, machineName, name, machineId, expirationDate }

    init(from decoder: Decoder) throws {
        let values = try decoder.container(keyedBy: CodingKeys.self)
        func text(_ key: CodingKeys) -> String? {
            (try? values.decode(String.self, forKey: key)).flatMap { $0.isEmpty ? nil : $0 }
        }
        serialNumber = text(.serialNumber) ?? text(.serialNum) ?? ""
        machineName = text(.machineName) ?? text(.name) ?? "Unnamed certificate"
        machineID = text(.machineId)
        expirationDate = try? values.decode(Date.self, forKey: .expirationDate)
    }
}

struct DeveloperAppID: Decodable, Sendable {
    let appIdId: String
    let identifier: String
    let allowsAppGroups: Bool

    /// The portal's name for the App Groups capability.
    static let appGroupsFeature = "APG3427HIY"
    private enum CodingKeys: String, CodingKey { case appIdId, identifier, features }
    private enum Features: String, CodingKey { case appGroups = "APG3427HIY" }

    init(from decoder: Decoder) throws {
        let values = try decoder.container(keyedBy: CodingKeys.self)
        appIdId = try values.decode(String.self, forKey: .appIdId)
        identifier = try values.decode(String.self, forKey: .identifier)
        let features = try? values.nestedContainer(keyedBy: Features.self, forKey: .features)
        allowsAppGroups = (try? features?.decode(Bool.self, forKey: .appGroups)) == true
    }
}

struct DeveloperAppGroup: Decodable, Sendable {
    let applicationGroup: String
    let identifier: String
}

struct DeveloperDevice: Decodable, Sendable {
    let deviceNumber: String
}

struct DeveloperServiceResponse: Decodable, Sendable {
    let resultCode: Int?
    let userString: String?
    let resultString: String?
    let certRequest: DeveloperCertificate?
    let devices: [DeveloperDevice]?
    let appIds: [DeveloperAppID]?
    let appId: DeveloperAppID?
    let provisioningProfile: Profile?
    let data: [DeveloperCertificate]?
    let certificates: [ListedCertificate]?
    let applicationGroupList: [DeveloperAppGroup]?
    let applicationGroup: DeveloperAppGroup?
    let errors: [ServiceError]?

    struct Profile: Decodable, Sendable { let encodedProfile: Data }
    struct ServiceError: Decodable, Sendable { let title: String?; let detail: String? }

    private enum CodingKeys: String, CodingKey {
        case resultCode, userString, resultString, certRequest, devices, appIds, appId, provisioningProfile, data, certificates, errors
        case applicationGroupList, applicationGroup
    }

    init(from decoder: Decoder) throws {
        let values = try decoder.container(keyedBy: CodingKeys.self)
        if let integer = try? values.decode(Int.self, forKey: .resultCode) {
            resultCode = integer
        } else if let string = try? values.decode(String.self, forKey: .resultCode), let integer = Int(string) {
            resultCode = integer
        } else if values.contains(.resultCode) {
            throw AppleDeveloperError.invalidResponse
        } else { resultCode = nil }
        userString = try values.decodeIfPresent(String.self, forKey: .userString)
        resultString = try values.decodeIfPresent(String.self, forKey: .resultString)
        certRequest = try values.decodeIfPresent(DeveloperCertificate.self, forKey: .certRequest)
        devices = try values.decodeIfPresent([DeveloperDevice].self, forKey: .devices)
        appIds = try values.decodeIfPresent([DeveloperAppID].self, forKey: .appIds)
        appId = try values.decodeIfPresent(DeveloperAppID.self, forKey: .appId)
        provisioningProfile = try values.decodeIfPresent(Profile.self, forKey: .provisioningProfile)
        data = try values.decodeIfPresent([DeveloperCertificate].self, forKey: .data)
        certificates = try values.decodeIfPresent([ListedCertificate].self, forKey: .certificates)
        applicationGroupList = try values.decodeIfPresent([DeveloperAppGroup].self, forKey: .applicationGroupList)
        applicationGroup = try values.decodeIfPresent(DeveloperAppGroup.self, forKey: .applicationGroup)
        errors = try values.decodeIfPresent([ServiceError].self, forKey: .errors)
    }

    func check() throws {
        if let code = resultCode, code != 0 {
            throw AppleDeveloperError.response(code, String((userString ?? resultString ?? "Request rejected").prefix(300)))
        }
        if let error = errors?.first {
            throw AppleDeveloperError.message(String((error.detail ?? error.title ?? "Apple rejected this request.").prefix(300)))
        }
    }
}

/// Authenticated developer requests. Tokens only go to Apple's fixed HTTPS host.
struct AppleDeveloperClient: Sendable {
    typealias Transport = @Sendable (URLRequest) async throws -> (Data, HTTPURLResponse)
    let session: AppleSession
    let anisette: AnisetteData
    var anisetteProvider: (@Sendable () async throws -> AnisetteData)? = nil
    var transport: Transport = { request in
        let (data, response) = try await DeveloperNetworking.session.data(for: request)
        guard let http = response as? HTTPURLResponse else { throw AppleDeveloperError.invalidResponse }
        return (data, http)
    }

    func request(_ action: String, teamID: String, fields: [String: any Sendable] = [:]) async throws -> DeveloperServiceResponse {
        let allowed = ["listDevices", "addDevice", "submitDevelopmentCSR", "listAppIds", "addAppId", "downloadTeamProvisioningProfile",
                       "listAllDevelopmentCerts", "revokeDevelopmentCert",
                       "listApplicationGroups", "addApplicationGroup", "updateAppId", "assignApplicationGroupToAppId"]
        guard allowed.contains(action) else { throw AppleDeveloperError.invalidResponse }
        let address = "https://developerservices2.apple.com/services/\(AppleAuthConfig.developerProtocolVersion)/ios/\(action).action?clientId=\(AppleAuthConfig.developerClientID)"
        var body = fields
        body["teamId"] = teamID
        body["clientId"] = AppleAuthConfig.developerClientID
        body["protocolVersion"] = AppleAuthConfig.developerProtocolVersion
        body["requestId"] = UUID().uuidString.uppercased()
        var request = URLRequest(url: URL(string: address)!, timeoutInterval: 45)
        request.httpMethod = "POST"
        request.httpBody = try PropertyListSerialization.data(fromPropertyList: body, format: .xml, options: 0)
        let freshAnisette = try await anisetteProvider?() ?? anisette
        request.allHTTPHeaderFields = AppleAuthService.developerHeaders(session: session, anisette: freshAnisette)
        let response = try await perform(request)
        guard response.resultCode != nil else { throw AppleDeveloperError.invalidResponse }
        return response
    }

    func certificates(teamID: String) async throws -> [DeveloperCertificate] {
        var query = URLComponents()
        query.queryItems = [URLQueryItem(name: "teamId", value: teamID),
                            URLQueryItem(name: "filter[certificateType]", value: "IOS_DEVELOPMENT")]
        var request = URLRequest(url: URL(string: "https://developerservices2.apple.com/services/v1/certificates")!, timeoutInterval: 45)
        request.httpMethod = "POST"
        request.httpBody = try JSONEncoder().encode(["urlEncodedQueryParams": query.percentEncodedQuery ?? ""])
        let freshAnisette = try await anisetteProvider?() ?? anisette
        request.allHTTPHeaderFields = AppleAuthService.developerHeaders(session: session, anisette: freshAnisette)
        request.setValue("GET", forHTTPHeaderField: "X-HTTP-Method-Override")
        request.setValue("application/vnd.api+json", forHTTPHeaderField: "Content-Type")
        request.setValue("application/vnd.api+json", forHTTPHeaderField: "Accept")
        guard let certificates = try await perform(request).data else { throw AppleDeveloperError.invalidResponse }
        return certificates
    }

    private func perform(_ request: URLRequest) async throws -> DeveloperServiceResponse {
        let (data, response) = try await transport(request)
        guard response.url?.scheme == "https", response.url?.host == "developerservices2.apple.com" else {
            throw AppleDeveloperError.invalidResponse
        }
        let result = (try? PropertyListDecoder().decode(DeveloperServiceResponse.self, from: data))
            ?? (try? JSONDecoder().decode(DeveloperServiceResponse.self, from: data))
        // Prefer Apple's structured explanation for quota/authentication errors.
        try result?.check()
        guard (200..<300).contains(response.statusCode) else {
            throw AppleDeveloperError.response(response.statusCode, "Request failed; sign in again if the session expired")
        }
        guard let result else { throw AppleDeveloperError.invalidResponse }
        return result
    }
}
