import XCTest
import ZIPFoundation
import Zsign
@testable import GlassStore

final class GlassStoreTests: XCTestCase {
    private func fixture(_ name: String) throws -> Data {
        let url = try XCTUnwrap(Bundle(for: Self.self).url(forResource: name, withExtension: nil, subdirectory: "Fixtures"))
        return try Data(contentsOf: url)
    }

    private func credentials(password: String = "glassstore-tests") throws -> SigningCredentials {
        try SigningCredentials(certificate: fixture("synthetic.p12"), profile: fixture("synthetic.mobileprovision"),
                               password: password, name: "Synthetic test identity")
    }

    func testSourceWithoutIdentifierAndLegacyVersion() throws {
        let json = Data(#"{"name":"Orbyte","apps":[{"name":"Browser","bundleIdentifier":"com.example.browser","version":"1.0","downloadURL":"https://example.com/app.ipa"}]}"#.utf8)
        let url = URL(string: "https://example.com/source.json")!
        let source = try JSONDecoder().decode(SourceDocument.self, from: json).asStoreSource(at: url)
        XCTAssertEqual(source.id, url.absoluteString)
        XCTAssertEqual(source.apps.first?.latest?.version, "1.0")
        XCTAssertEqual(source.apps.first?.latest?.downloadURL?.scheme, "https")
    }

    func testCredentialsRequireMatchingProfileAndPassword() async throws {
        try credentials().validate(bundleIdentifier: "com.glassstore.fixture")
        XCTAssertThrowsError(try credentials(password: "incorrect").validate())
        XCTAssertThrowsError(try credentials().validate(bundleIdentifier: "com.other.app"))
        let original = try credentials()
        let invalid = SigningCredentials(certificate: original.certificate, profile: Data("not a profile".utf8),
                                         password: original.password, name: original.name)
        XCTAssertThrowsError(try invalid.validate())
    }

    func testExpiredProfileIsRejected() async throws {
        let original = try credentials()
        var metadata = try original.profileMetadata()
        metadata["ExpirationDate"] = Date.distantPast
        let expired = try SigningCredentials(certificate: original.certificate,
            profile: PropertyListSerialization.data(fromPropertyList: metadata, format: .xml, options: 0),
            password: original.password, name: original.name)
        XCTAssertThrowsError(try expired.validate())
    }

    func testPairingExportPreservesOriginalBytesAndOptionalFields() throws {
        defer { PairingStore.clear() }
        let plist: [String: Any] = [
            "HostID": "test-host", "SystemBUID": "test-system",
            "DeviceCertificate": Data([1]), "HostCertificate": Data([2]),
            "HostPrivateKey": Data([3]), "RootCertificate": Data([4]),
            "EscrowBag": Data([5, 6, 7]), "WiFiMACAddress": "00:00:00:00:00:00"
        ]
        let data = try PropertyListSerialization.data(fromPropertyList: plist, format: .xml, options: 0)
        _ = try PairingStore.save(plistText: String(decoding: data, as: UTF8.self))
        XCTAssertEqual(try PairingStore.exportData(), data)
        PairingStore.clear()
        XCTAssertThrowsError(try PairingStore.exportData())
    }

    private func makeFixtureApp(in work: URL) throws -> URL {
        let fm = FileManager.default
        let payload = work.appendingPathComponent("Payload")
        let app = payload.appendingPathComponent("Fixture.app")
        try fm.createDirectory(at: app, withIntermediateDirectories: true)
        try fixture("FixtureExecutable").write(to: app.appendingPathComponent("Fixture"))
        try fm.setAttributes([.posixPermissions: 0o755], ofItemAtPath: app.appendingPathComponent("Fixture").path)
        let plist: [String: Any] = ["CFBundleIdentifier": "com.glassstore.fixture", "CFBundleExecutable": "Fixture",
                                    "CFBundleName": "Fixture", "CFBundleVersion": "1", "CFBundlePackageType": "APPL"]
        try PropertyListSerialization.data(fromPropertyList: plist, format: .xml, options: 0)
            .write(to: app.appendingPathComponent("Info.plist"))
        return app
    }

    func testSignerRejectsUnsupportedIssuerAndCleansUp() async throws {
        let fm = FileManager.default
        let work = fm.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? fm.removeItem(at: work) }
        _ = try makeFixtureApp(in: work)
        let input = work.appendingPathComponent("input.ipa")
        try fm.zipItem(at: work.appendingPathComponent("Payload"), to: input)
        do {
            _ = try await IPASigner.shared.sign(localURL: input, credentials: credentials())
            XCTFail("A synthetic certificate must not produce an apparently signed export")
        } catch {
            XCTAssertTrue(error.localizedDescription.contains("Apple-issued"))
        }
        let remaining = try fm.contentsOfDirectory(at: fm.temporaryDirectory, includingPropertiesForKeys: nil)
        XCTAssertFalse(remaining.contains { $0.lastPathComponent.hasPrefix("GlassStore-sign-") })
    }

    func testNativeSignerEmbedsProfileBeforeReportingUnsupportedIssuer() async throws {
        let fm = FileManager.default
        let work = fm.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? fm.removeItem(at: work) }
        let app = try makeFixtureApp(in: work)
        let identity = try credentials()
        let p12 = work.appendingPathComponent("synthetic.p12")
        let profile = work.appendingPathComponent("synthetic.mobileprovision")
        try identity.certificate.write(to: p12)
        try identity.profile.write(to: profile)
        let result = Zsign.sign(appPath: app.path, provisionPath: profile.path,
                               p12Path: p12.path, p12Password: identity.password, completion: { _ in })
        XCTAssertFalse(result)
        XCTAssertEqual(try Data(contentsOf: app.appendingPathComponent("embedded.mobileprovision")), identity.profile)
    }

    func testSignerRejectsUnsafeArchivePaths() async throws {
        let path = FileManager.default.temporaryDirectory.appendingPathComponent("\(UUID().uuidString).ipa")
        defer { try? FileManager.default.removeItem(at: path) }
        let archive = try Archive(url: path, accessMode: .create)
        let data = Data("outside".utf8)
        try archive.addEntry(with: "../outside", type: .file, uncompressedSize: Int64(data.count)) { position, size in
            data.subdata(in: Int(position)..<min(Int(position) + size, data.count))
        }
        do {
            _ = try await IPASigner.shared.sign(localURL: path, credentials: credentials())
            XCTFail("Unsafe archive should have been rejected")
        } catch {
            XCTAssertTrue(error.localizedDescription.contains("unsafe paths"))
        }
    }
}
