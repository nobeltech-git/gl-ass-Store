import Foundation
import XCTest
import Zsign
@testable import GlassStore

private final class MemorySigningStorage: AppleSigningStorage, @unchecked Sendable {
    private let lock = NSLock()
    private var values: [String: Data] = [:]
    func load(_ account: String) throws -> Data? { lock.withLock { values[account] } }
    func save(_ data: Data, account: String) throws { lock.withLock { values[account] = data } }
    func delete(_ account: String) { lock.withLock { values[account] = nil } }
}

private actor DeveloperServerMock {
    let certificate: Data
    let profile: Data
    var quotaError = false
    var registered = false
    var appAdded = false
    var requests: [URLRequest] = []
    /// As Apple usually does: the answer to a CSR only acknowledges it, and the
    /// certificate appears in the team's list afterwards.
    var listsCertificateOnlyAfterRequest = false
    private var submitted = false

    init(certificate: Data, profile: Data, quotaError: Bool = false, listsCertificateOnlyAfterRequest: Bool = false) {
        self.listsCertificateOnlyAfterRequest = listsCertificateOnlyAfterRequest
        self.certificate = certificate
        self.profile = profile
        self.quotaError = quotaError
    }

    func send(_ request: URLRequest) throws -> (Data, HTTPURLResponse) {
        requests.append(request)
        let url = try XCTUnwrap(request.url)
        let response = HTTPURLResponse(url: url, statusCode: 200, httpVersion: nil, headerFields: nil)!
        if url.lastPathComponent == "certificates" {
            let certificates: [[String: Any]] = quotaError || (listsCertificateOnlyAfterRequest && !submitted) ? [] : [[
                "id": "CERT-ID", "attributes": ["machineId": "PENDING-MACHINE", "certificateContent": certificate.base64EncodedString()]
            ]]
            return (try JSONSerialization.data(withJSONObject: ["data": certificates]), response)
        }
        var result: [String: Any] = ["resultCode": 0]
        switch url.lastPathComponent {
        case "listDevices.action":
            result["devices"] = registered ? [["deviceNumber": "00008030-0000000000000001"]] : []
        case "addDevice.action":
            registered = true
            result["device"] = ["deviceNumber": "00008030-0000000000000001"]
        case "listAppIds.action":
            result["appIds"] = appAdded ? [["appIdId": "APP-ID", "identifier": "com.glassstore.fixture.gs.testteam01"]] : []
        case "addAppId.action":
            appAdded = true
            result["appId"] = ["appIdId": "APP-ID", "identifier": "com.glassstore.fixture.gs.testteam01"]
        case "downloadTeamProvisioningProfile.action":
            result["provisioningProfile"] = ["encodedProfile": profile]
        case "listAllDevelopmentCerts.action":
            result["certificates"] = quotaError ? [["serialNum": "OLD-SERIAL", "machineName": "Other tool", "certContent": certificate,
                                                    "expirationDate": Date(timeIntervalSince1970: 1_800_000_000)] as [String: Any]] : []
        case "revokeDevelopmentCert.action":
            quotaError = false
        case "submitDevelopmentCSR.action":
            if quotaError {
                result = ["resultCode": 7460, "userString": "Development certificate limit reached"]
            } else if listsCertificateOnlyAfterRequest {
                submitted = true
                result["certRequest"] = ["certRequestId": "REQUEST-ID"]
            } else {
                result["certRequest"] = ["certContent": certificate]
            }
        default:
            throw AppleDeveloperError.invalidResponse
        }
        return (try PropertyListSerialization.data(fromPropertyList: result, format: .xml, options: 0), response)
    }

    func paths() -> [String] { requests.compactMap { $0.url?.lastPathComponent } }
    func submissions() throws -> [[String: String]] {
        try requests.filter { $0.url?.lastPathComponent == "submitDevelopmentCSR.action" }.map {
            try XCTUnwrap(PropertyListSerialization.propertyList(from: XCTUnwrap($0.httpBody), format: nil) as? [String: String])
        }
    }
}

final class AppleSigningTests: XCTestCase {
    private let dsid = "TEST-ACCOUNT"
    private let team = "TESTTEAM01"

    private func fixture(_ name: String) throws -> Data {
        let url = try XCTUnwrap(Bundle(for: Self.self).url(forResource: name, withExtension: nil, subdirectory: "Fixtures"))
        return try Data(contentsOf: url)
    }

    private func context(mock: DeveloperServerMock) -> AppleSigningContext {
        let session = AppleSession(account: "fixture@example.invalid", dsid: dsid, authToken: "TEST-TOKEN", sessionID: "", scnt: "")
        let anisette = AnisetteData(headers: ["X-Apple-I-MD": "TEST-OTP", "X-Apple-I-MD-M": "TEST-MACHINE", "X-Apple-I-SRL-NO": "0"])
        return AppleSigningContext(client: AppleDeveloperClient(session: session, anisette: anisette,
            transport: { try await mock.send($0) }), teamID: team,
            deviceUDID: "00008030-0000000000000001", deviceName: "Test device")
    }

    private func seedPending(_ storage: MemorySigningStorage, issued: Bool) throws {
        let material = CertificateRequestMaterial(csr: Data("test request".utf8), privateKey: try fixture("synthetic.key.pem"))
        let pending = PendingSigningRequest(material: material, machineID: "PENDING-MACHINE",
            issuedCertificate: issued ? try fixture("synthetic.cer") : nil)
        try storage.save(JSONEncoder().encode(pending), account: AppleSigningService.pendingAccount(dsid: dsid, teamID: team))
    }

    func testNativeCSRAndPKCS12InteroperateWithSecurityFramework() async throws {
        let request = try XCTUnwrap(ProvisioningIdentity.createRequest())
        XCTAssertTrue(String(decoding: request.csr, as: UTF8.self).contains("BEGIN CERTIFICATE REQUEST"))
        XCTAssertTrue(String(decoding: request.privateKey, as: UTF8.self).contains("BEGIN PRIVATE KEY"))
        let certificate = try fixture("synthetic.cer")
        XCTAssertNil(ProvisioningIdentity.pkcs12(privateKey: request.privateKey, certificate: certificate, password: "test"))
        let p12 = try XCTUnwrap(ProvisioningIdentity.pkcs12(privateKey: fixture("synthetic.key.pem"),
            certificate: certificate, password: "test"))
        let credentials = SigningCredentials(certificate: p12, profile: try fixture("synthetic.mobileprovision"), password: "test", name: "Test")
        try credentials.validate(bundleIdentifier: "com.glassstore.fixture")
    }

    func testPendingIdentityRecoveryRegistersDeviceAndReusesCertificateAndAppID() async throws {
        let storage = MemorySigningStorage()
        try seedPending(storage, issued: false)
        let mock = try DeveloperServerMock(certificate: fixture("synthetic.cer"), profile: fixture("synthetic.apple.mobileprovision"))
        let service = AppleSigningService(storage: storage)
        let context = context(mock: mock)
        try await service.prepare(context: context)
        let first = try await service.credentials(originalBundleID: "com.glassstore.fixture", appName: "Fixture", context: context)
        let second = try await service.credentials(originalBundleID: "com.glassstore.fixture", appName: "Fixture", context: context)
        XCTAssertEqual(first.certificate, second.certificate)
        XCTAssertEqual(first.bundleIdentifierOverride, "com.glassstore.fixture.gs.testteam01")
        try first.validate(bundleIdentifier: first.bundleIdentifierOverride)
        XCTAssertNil(try storage.load(AppleSigningService.pendingAccount(dsid: dsid, teamID: team)))
        let paths = await mock.paths()
        XCTAssertEqual(paths.filter { $0 == "certificates" }.count, 1)
        XCTAssertEqual(paths.filter { $0 == "addDevice.action" }.count, 1)
        XCTAssertEqual(paths.filter { $0 == "addAppId.action" }.count, 1)
        XCTAssertFalse(paths.contains("submitDevelopmentCSR.action"))
    }

    func testCertificateIsTakenFromTheListWhenTheRequestIsOnlyAcknowledged() async throws {
        let storage = MemorySigningStorage()
        try seedPending(storage, issued: false)
        let mock = try DeveloperServerMock(certificate: fixture("synthetic.cer"), profile: fixture("synthetic.apple.mobileprovision"),
                                           listsCertificateOnlyAfterRequest: true)
        try await AppleSigningService(storage: storage).prepare(context: context(mock: mock))
        XCTAssertNotNil(try storage.load(AppleSigningService.identityAccount(dsid: dsid, teamID: team)))
        let submissions = try await mock.submissions()
        XCTAssertEqual(submissions.count, 1)
    }

    func testRevokingTheChosenCertificateMakesRoom() async throws {
        let storage = MemorySigningStorage()
        try seedPending(storage, issued: false)
        let mock = try DeveloperServerMock(certificate: fixture("synthetic.cer"), profile: fixture("synthetic.apple.mobileprovision"), quotaError: true)
        let service = AppleSigningService(storage: storage)
        let context = context(mock: mock)
        do {
            try await service.prepare(context: context)
            XCTFail("Certificate limit must be surfaced")
        } catch AppleDeveloperError.response(let code, _) { XCTAssertEqual(code, AppleDeveloperError.certificateLimit) }

        let listed = try await service.certificates(context: context)
        XCTAssertEqual(listed.map(\.serialNumber), ["OLD-SERIAL"])
        XCTAssertEqual(listed.first?.machineName, "Other tool")
        XCTAssertNotNil(listed.first?.expirationDate)
        try await service.revoke(serialNumber: "OLD-SERIAL", context: context)
        try await service.prepare(context: context)
        XCTAssertNotNil(try storage.load(AppleSigningService.identityAccount(dsid: dsid, teamID: team)))
    }

    func testAppleRefusalsAreToldApart() throws {
        func error(_ code: Int) -> AppleAuthError? {
            do { try AppleAuthService.checkStatus(["Status": ["ec": code, "em": "text"]]); return nil }
            catch { return error as? AppleAuthError }
        }
        XCTAssertNil(error(0))
        // The account's fault: another attempt could lock it.
        for code in [-20101, -22406, -20970, -20209, -22411] {
            XCTAssertFalse(AppleAuthService.mayTryAnother(after: try XCTUnwrap(error(code))), "\(code)")
        }
        // The machine identity's fault: another one may be accepted.
        for code in [-29004, -80045, -80046, -23782, -22410] {
            XCTAssertTrue(AppleAuthService.mayTryAnother(after: try XCTUnwrap(error(code))), "\(code)")
        }
    }

    func testAnisetteServerOrderAndIdentityFormat() {
        let known = AnisetteClient.servers(preferred: " https://ani.iloader.app/ ")
        XCTAssertEqual(known.first, "https://ani.iloader.app")
        XCTAssertEqual(Set(known), Set(AnisetteClient.knownServers))
        XCTAssertEqual(AnisetteClient.servers(preferred: "https://ani.example.com"), ["https://ani.example.com"])
        XCTAssertEqual(AnisetteIdentity.uuidString(Data(0..<16)), "00010203-0405-0607-0809-0a0b0c0d0e0f")
    }

    func testSessionsSavedByOlderVersionsStillDecode() throws {
        let old = Data(#"{"account":"a","dsid":"1","authToken":"t","sessionID":"","scnt":""}"#.utf8)
        let session = try JSONDecoder().decode(AppleSession.self, from: old)
        XCTAssertNil(session.identity)
        XCTAssertFalse(session.needsRenewal)
    }

    func testQuotaFailureRetainsSamePrivateKeyAndCSRWithoutRevocation() async throws {
        let storage = MemorySigningStorage()
        let mock = try DeveloperServerMock(certificate: fixture("synthetic.cer"), profile: fixture("synthetic.apple.mobileprovision"), quotaError: true)
        let service = AppleSigningService(storage: storage)
        let context = context(mock: mock)
        for _ in 0..<2 {
            do {
                try await service.prepare(context: context)
                XCTFail("Certificate limit must be surfaced")
            } catch AppleDeveloperError.response(let code, _) { XCTAssertEqual(code, 7460) }
        }
        let pending = try XCTUnwrap(storage.load(AppleSigningService.pendingAccount(dsid: dsid, teamID: team)))
        XCTAssertFalse(try JSONDecoder().decode(PendingSigningRequest.self, from: pending).material.privateKey.isEmpty)
        let submissions = try await mock.submissions()
        XCTAssertEqual(submissions.count, 2)
        XCTAssertEqual(submissions.first?["machineId"], submissions.last?["machineId"])
        XCTAssertEqual(submissions.first?["csrContent"], submissions.last?["csrContent"])
        XCTAssertFalse(submissions.description.contains("BEGIN PRIVATE KEY"))
        let paths = await mock.paths()
        XCTAssertFalse(paths.contains { $0.lowercased().contains("revoke") || $0.lowercased().contains("delete") })
    }

    func testProfileForWrongBundleIsRejected() async throws {
        let storage = MemorySigningStorage()
        try seedPending(storage, issued: true)
        let mock = try DeveloperServerMock(certificate: fixture("synthetic.cer"), profile: fixture("synthetic.mobileprovision"))
        let service = AppleSigningService(storage: storage)
        do {
            _ = try await service.credentials(originalBundleID: "com.glassstore.fixture", appName: "Fixture", context: context(mock: mock))
            XCTFail("Wrong profile must be rejected")
        } catch { XCTAssertTrue(error.localizedDescription.contains("profile allows")) }
    }

    func testUDIDAndBundleIDValidation() throws {
        XCTAssertTrue(AppleSigningService.validUDID("00008030-0000000000000001"))
        XCTAssertTrue(AppleSigningService.validUDID(String(repeating: "a", count: 40)))
        XCTAssertFalse(AppleSigningService.validUDID(UUID().uuidString))
        XCTAssertThrowsError(try AppleSigningService.signingBundleID(original: "../app", teamID: team))
        XCTAssertEqual(try AppleSigningService.signingBundleID(original: "com.example.app", teamID: team), "com.example.app.gs.testteam01")
    }

    func testDeveloperRequestRefreshesHeadersAndSurfacesExpiredSession() async throws {
        let session = AppleSession(account: "fixture@example.invalid", dsid: dsid, authToken: "TEST-TOKEN", sessionID: "", scnt: "")
        let stale = AnisetteData(headers: ["X-Apple-I-MD": "STALE"])
        let client = AppleDeveloperClient(session: session, anisette: stale,
            anisetteProvider: { AnisetteData(headers: ["X-Apple-I-MD": "FRESH"]) }, transport: { request in
                XCTAssertEqual(request.value(forHTTPHeaderField: "X-Apple-I-MD"), "FRESH")
                XCTAssertEqual(request.value(forHTTPHeaderField: "X-Apple-GS-Token"), "TEST-TOKEN")
                XCTAssertEqual(request.url?.host, "developerservices2.apple.com")
                let data = try PropertyListSerialization.data(fromPropertyList: ["resultCode": "1100", "userString": "Session expired"], format: .xml, options: 0)
                return (data, HTTPURLResponse(url: request.url!, statusCode: 200, httpVersion: nil, headerFields: nil)!)
            })
        do {
            _ = try await client.request("listDevices", teamID: team)
            XCTFail("An expired session must fail")
        } catch AppleDeveloperError.response(let code, let message) {
            XCTAssertEqual(code, 1100)
            XCTAssertEqual(message, "Session expired")
        }
    }
}
