import XCTest
import CryptoKit
import ZIPFoundation
@testable import GlassStore

final class OnDeviceTests: XCTestCase {
    private func remoteRecord() throws -> Data {
        let key = Curve25519.Signing.PrivateKey()
        return try PropertyListSerialization.data(fromPropertyList: [
            "identifier": "test-remote-host", "private_key": key.rawRepresentation,
            "public_key": key.publicKey.rawRepresentation, "CustomMetadata": "preserve",
            "DeviceUDID": "00008030-0000000000000001"
        ], format: .xml, options: 0)
    }

    func testRemotePairingImportsExportsAndPreservesMetadataWhenUpdated() throws {
        defer { PairingStore.clear() }
        let original = try remoteRecord()
        let record = try PairingStore.save(plistText: String(decoding: original, as: UTF8.self))
        XCTAssertEqual(record.format, .remote)
        XCTAssertEqual(record.deviceUDID, "00008030-0000000000000001")
        XCTAssertEqual(try PairingStore.exportData(), original)
        var updates = try PropertyListSerialization.propertyList(from: original, format: nil) as! [String: Any]
        updates.removeValue(forKey: "CustomMetadata")
        updates["alt_irk"] = Data(repeating: 1, count: 16)
        let bytes = try PropertyListSerialization.data(fromPropertyList: updates, format: .xml, options: 0)
        try PairingStore.updateRemoteSession(bytes, original: original, deviceUDID: "00008030-0000000000000001")
        let exported = try PropertyListSerialization.propertyList(from: PairingStore.exportData(), format: nil) as! [String: Any]
        XCTAssertEqual(exported["CustomMetadata"] as? String, "preserve")
        XCTAssertEqual(exported["alt_irk"] as? Data, Data(repeating: 1, count: 16))
        XCTAssertThrowsError(try PairingStore.updateRemoteSession(bytes, original: original, deviceUDID: record.deviceUDID!))
    }

    func testRemotePairingRejectsMismatchedKeys() throws {
        let original = try remoteRecord()
        var record = try PropertyListSerialization.propertyList(from: original, format: nil) as! [String: Any]
        record["public_key"] = Curve25519.Signing.PrivateKey().publicKey.rawRepresentation
        let bytes = try PropertyListSerialization.data(fromPropertyList: record, format: .xml, options: 0)
        XCTAssertThrowsError(try PairingStore.save(plistText: String(decoding: bytes, as: UTF8.self)))
    }

    func testDeviceEndpointRequiresLocalAddressAndValidPort() throws {
        for host in ["10.7.0.1", "127.0.0.1", "192.168.1.1", "172.16.0.1", "172.31.255.254", "169.254.1.1"] {
            XCTAssertNoThrow(try DeviceEndpoint(host: host, port: 49152).socketAddress())
        }
        for host in ["8.8.8.8", "172.32.0.1", "192.169.0.1", "invalid", "::1"] {
            XCTAssertThrowsError(try DeviceEndpoint(host: host, port: 49152).socketAddress())
        }
        XCTAssertThrowsError(try DeviceEndpoint(host: "10.7.0.1", port: 0).socketAddress())
    }

    func testNativeInstallerRejectsInvalidPairingBeforeConnecting() async throws {
        do {
            _ = try await DeviceInstaller.shared.probe(pairing: Data("not a pairing file".utf8), endpoint: DeviceEndpoint())
            XCTFail("Invalid pairing data must fail before connecting")
        } catch { XCTAssertTrue(error.localizedDescription.contains("Reading remote pairing")) }
    }

    func testSignedMetadataUsesActualProfileExpiration() throws {
        let fm = FileManager.default
        let directory = fm.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? fm.removeItem(at: directory) }
        let payload = directory.appendingPathComponent("Payload")
        let app = payload.appendingPathComponent("Fixture.app")
        try fm.createDirectory(at: app, withIntermediateDirectories: true)
        let info = ["CFBundleIdentifier": "com.glassstore.fixture.gs.testteam01", "CFBundleName": "Fixture", "CFBundleShortVersionString": "1.2"]
        try PropertyListSerialization.data(fromPropertyList: info, format: .xml, options: 0).write(to: app.appendingPathComponent("Info.plist"))
        let fixture = try XCTUnwrap(Bundle(for: Self.self).url(forResource: "synthetic.apple.mobileprovision", withExtension: nil, subdirectory: "Fixtures"))
        try fm.copyItem(at: fixture, to: app.appendingPathComponent("embedded.mobileprovision"))
        let ipa = directory.appendingPathComponent("fixture.ipa")
        try fm.zipItem(at: payload, to: ipa)
        let metadata = try SignedPackageInfo.read(from: ipa)
        XCTAssertEqual(metadata.bundleID, "com.glassstore.fixture.gs.testteam01")
        XCTAssertEqual(metadata.version, "1.2")
        XCTAssertGreaterThan(metadata.expiresAt, Date())
        XCTAssertLessThan(metadata.expiresAt, Date().addingTimeInterval(3 * 24 * 60 * 60))
        XCTAssertEqual(try SignedPackageInfo.originalIdentity(from: ipa).bundleID, metadata.bundleID)
    }

    func testManagedAppRefreshReplacesCacheAndRetainsSignedIdentifier() throws {
        let fm = FileManager.default
        let root = fm.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? fm.removeItem(at: root) }
        try fm.createDirectory(at: root, withIntermediateDirectories: true)
        let original = root.appendingPathComponent("input.ipa")
        try Data("original app".utf8).write(to: original)
        let store = InstalledAppStore(directory: root.appendingPathComponent("managed"))
        let download = URL(string: "https://example.invalid/app.ipa")!
        let first = SignedPackageInfo(bundleID: "com.example.gs.team", name: "Example", version: "1", expiresAt: Date().addingTimeInterval(60))
        let records = try store.record(originalID: "com.example", downloadURL: download, originalIPA: original, signed: first)
        let cached = try store.originalIPA(for: XCTUnwrap(records.first))
        XCTAssertTrue(fm.fileExists(atPath: cached.path))
        let renewed = SignedPackageInfo(bundleID: first.bundleID, name: first.name, version: first.version, expiresAt: Date().addingTimeInterval(7 * 86400))
        let refreshed = try store.record(originalID: "com.example", downloadURL: download, originalIPA: cached, signed: renewed)
        XCTAssertEqual(refreshed.count, 1)
        XCTAssertEqual(refreshed[0].signedBundleID, first.bundleID)
        XCTAssertEqual(refreshed[0].expiresAt, renewed.expiresAt)
        XCTAssertFalse(fm.fileExists(atPath: cached.path))
        XCTAssertEqual(try Data(contentsOf: store.originalIPA(for: refreshed[0])), Data("original app".utf8))
        XCTAssertEqual(try store.load(), refreshed)
    }

    func testManagedIndexRejectsPathTraversal() throws {
        let fm = FileManager.default
        let root = fm.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? fm.removeItem(at: root) }
        try fm.createDirectory(at: root, withIntermediateDirectories: true)
        let record = InstalledAppRecord(id: "original", signedBundleID: "signed", name: "App", version: "1",
            downloadURL: URL(string: "https://example.invalid/app.ipa")!, expiresAt: Date(), installedAt: Date(), originalFile: "../outside.ipa")
        try JSONEncoder().encode([record]).write(to: root.appendingPathComponent("apps.json"))
        let store = InstalledAppStore(directory: root)
        XCTAssertThrowsError(try store.load())
        XCTAssertThrowsError(try store.originalIPA(for: record))
    }

    func testSelfRefreshRetainsInstalledBundleIdentifier() throws {
        let current = "com.illia.glassstore.originalsuffix"
        XCTAssertEqual(try AppleSigningService.signingBundleID(original: current, teamID: "TESTTEAM01", preserve: true), current)
    }
}
