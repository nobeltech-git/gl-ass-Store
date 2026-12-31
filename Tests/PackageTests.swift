import Foundation
import XCTest
import ZIPFoundation
@testable import GlassStore

final class PackageTests: XCTestCase {
    private func makeIPA(info: [String: Any], files: [String: Data] = [:]) throws -> URL {
        let fm = FileManager.default
        let root = fm.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        addTeardownBlock { try? FileManager.default.removeItem(at: root) }
        let app = root.appendingPathComponent("Payload/Test.app")
        try fm.createDirectory(at: app, withIntermediateDirectories: true)
        try PropertyListSerialization.data(fromPropertyList: info, format: .xml, options: 0).write(to: app.appendingPathComponent("Info.plist"))
        for (path, data) in files {
            let file = app.appendingPathComponent(path)
            try fm.createDirectory(at: file.deletingLastPathComponent(), withIntermediateDirectories: true)
            try data.write(to: file)
        }
        let ipa = root.appendingPathComponent("test.ipa")
        try fm.zipItem(at: root.appendingPathComponent("Payload"), to: ipa)
        return ipa
    }

    func testDetectsContainersAndStores() {
        XCTAssertEqual(AppKind.detect(bundleID: "com.VsakTech.KyakContainer"), .kyakContainer)
        XCTAssertEqual(AppKind.detect(bundleID: "com.kdt.livecontainer"), .liveContainer)
        XCTAssertEqual(AppKind.detect(bundleID: "com.SideStore.SideStore"), .sideStore)
        XCTAssertEqual(AppKind.detect(bundleID: "com.rileytestut.AltStore"), .altStore)
        XCTAssertEqual(AppKind.detect(bundleID: "com.example.fork", urlSchemes: ["livecontainer"], hasContainerFramework: true), .liveContainer)
        XCTAssertEqual(AppKind.detect(bundleID: "com.example.other", urlSchemes: ["livecontainer"]), .ordinary)
    }

    func testInspectCountsExtensionsAndFindsEmbeddedSideStoreAndIcon() throws {
        let ipa = try makeIPA(info: [
            "CFBundleIdentifier": "com.kdt.livecontainer", "CFBundleName": "LC", "CFBundleShortVersionString": "3.0",
            "CFBundleIcons": ["CFBundlePrimaryIcon": ["CFBundleIconFiles": ["AppIcon60x60"]]]
        ], files: [
            "PlugIns/A.appex/Info.plist": Data("a".utf8), "PlugIns/B.appex/Info.plist": Data("b".utf8),
            "Frameworks/SideStoreApp.framework/SideStoreApp": Data("s".utf8), "Watch/W.app/Info.plist": Data("w".utf8),
            "AppIcon60x60@2x.png": Data("small".utf8), "AppIcon60x60@3x.png": Data("the larger one".utf8), "Other.png": Data(repeating: 1, count: 99)
        ])
        let package = try PackageInfo.inspect(ipa)
        XCTAssertEqual(package.kind, .liveContainer)
        XCTAssertEqual(package.extensionCount, 2)
        XCTAssertTrue(package.containsSideStore)
        XCTAssertTrue(package.hasWatchApp)
        XCTAssertTrue(package.canEmbedCertificate)
        XCTAssertEqual(PackageInfo.icon(in: ipa), Data("the larger one".utf8))
    }

    func testBundleIdentifiersKeepInstalledAppsInPlace() throws {
        let team = "TESTTEAM01"
        func id(_ original: String, _ needs: AppSigningNeeds, preserve: Bool = false) throws -> String {
            try AppleSigningService.signingBundleID(original: original, teamID: team, needs: needs, preserve: preserve)
        }
        XCTAssertEqual(try id("com.example", AppSigningNeeds()), "com.example.gs.testteam01")
        XCTAssertEqual(try id("com.SideStore.SideStore", AppSigningNeeds(kind: .sideStore)), "com.SideStore.SideStore.TESTTEAM01")
        XCTAssertEqual(try id("com.kdt.livecontainer", AppSigningNeeds(kind: .liveContainer, installedBundleID: "com.kdt.livecontainer.gs.testteam01")),
                       "com.kdt.livecontainer.gs.testteam01")
        // An identifier from another team cannot be registered again.
        XCTAssertEqual(try id("com.example", AppSigningNeeds(installedBundleID: "com.example.gs.otherteam1")), "com.example.gs.testteam01")
        XCTAssertEqual(try id("com.illia.glassstore.x", AppSigningNeeds(installedBundleID: "a.TESTTEAM01"), preserve: true), "com.illia.glassstore.x")
    }

    func testAppGroupsAreNamedAsEachAppLooksThemUp() {
        let team = "TESTTEAM01"
        XCTAssertEqual(AppSigningNeeds(kind: .kyakContainer, signedGroups: ["group.com.SideStore.SideStore"])
            .groups(originalBundleID: "com.VsakTech.KyakContainer", teamID: team), ["group.com.VsakTech.KyakContainer.TESTTEAM01"])
        XCTAssertEqual(AppSigningNeeds(kind: .liveContainer, containsSideStore: true)
            .groups(originalBundleID: "com.kdt.livecontainer", teamID: team), ["group.com.SideStore.SideStore.TESTTEAM01"])
        XCTAssertEqual(AppSigningNeeds(signedGroups: ["group.a", "group.b.TESTTEAM01", "group.a"])
            .groups(originalBundleID: "x", teamID: team), ["group.a.TESTTEAM01", "group.b.TESTTEAM01"])
        XCTAssertEqual(AppSigningNeeds().groups(originalBundleID: "x", teamID: team), [])
    }

    func testKeychainGroupsMoveToTheNewTeam() throws {
        let profile: [String: Any] = ["com.apple.developer.team-identifier": "TESTTEAM01", "keychain-access-groups": ["TESTTEAM01.*"]]
        let merged = try XCTUnwrap(SignedEntitlements.addingKeychainGroups(
            from: ["keychain-access-groups": ["AAAAA11111.com.app.shared", "com.apple.token", "AAAAA11111.com.app.shared"]], to: profile))
        XCTAssertEqual(merged["keychain-access-groups"] as? [String], ["TESTTEAM01.*", "TESTTEAM01.com.app.shared"])
        XCTAssertNil(SignedEntitlements.addingKeychainGroups(from: [:], to: profile))
        let narrow: [String: Any] = ["com.apple.developer.team-identifier": "TESTTEAM01", "keychain-access-groups": ["TESTTEAM01.only"]]
        XCTAssertNil(SignedEntitlements.addingKeychainGroups(from: ["keychain-access-groups": ["AAAAA11111.other"]], to: narrow))
    }

    func testEntitlementReaderSurvivesDamagedFiles() {
        XCTAssertNil(SignedEntitlements.read(Data()))
        XCTAssertNil(SignedEntitlements.read(Data([0xCF, 0xFA, 0xED, 0xFE])))
        var truncated = Data([0xCF, 0xFA, 0xED, 0xFE] + [UInt8](repeating: 0xFF, count: 60))
        XCTAssertNil(SignedEntitlements.read(truncated))
        truncated.replaceSubrange(16..<20, with: [1, 0, 0, 0])
        XCTAssertNil(SignedEntitlements.read(truncated))
    }

    func testRefreshStatusWording() {
        let now = Date(timeIntervalSince1970: 1_800_000_000)
        func status(_ hours: Double) -> RefreshStatus { RefreshStatus(expiresAt: now.addingTimeInterval(hours * 3600), now: now) }
        XCTAssertEqual(status(100).level, .fresh)
        XCTAssertEqual(status(100).remaining, "4 days 4 hours left")
        XCTAssertEqual(status(25).remaining, "1 day 1 hour left")
        XCTAssertEqual(status(25).level, .soon)
        XCTAssertEqual(status(1.5).remaining, "1 hour 30 min left")
        XCTAssertEqual(status(1.5).level, .urgent)
        XCTAssertEqual(status(-48).remaining, "Expired 2 days ago")
        XCTAssertEqual(status(-48).level, .expired)
        XCTAssertEqual(status(84).fraction, 0.5, accuracy: 0.001)
        XCTAssertEqual(status(-48).fraction, 0)
    }

    func testSideloadedExpiryUsesTheLongestMatchingProfile() {
        let day = Date(timeIntervalSince1970: 0)
        func profile(_ id: String, _ days: Double) -> SideloadedApp.Profile { .init(applicationID: id, expiresAt: day.addingTimeInterval(days * 86400)) }
        let profiles = [profile("T.com.a", 1), profile("T.com.a", 5), profile("T.*", 300), profile("U.com.a", 9)]
        XCTAssertEqual(SideloadedApp.expiry(applicationID: "T.com.a", profiles: profiles), day.addingTimeInterval(5 * 86400))
        XCTAssertEqual(SideloadedApp.expiry(applicationID: "T.com.b", profiles: profiles), day.addingTimeInterval(300 * 86400))
        XCTAssertNil(SideloadedApp.expiry(applicationID: "V.com.a", profiles: profiles))
    }

    func testDeletingASavedIPAKeepsTheAppListedAndForgettingRemovesIt() throws {
        let ipa = try makeIPA(info: ["CFBundleIdentifier": "com.example", "CFBundleIconFiles": ["Icon"]], files: ["Icon.png": Data("icon".utf8)])
        let store = InstalledAppStore(directory: ipa.deletingLastPathComponent().appendingPathComponent("managed"))
        let signed = SignedPackageInfo(bundleID: "com.example.gs.team", name: "Example", version: "1", expiresAt: Date())
        let app = try XCTUnwrap(store.record(originalID: "com.example", downloadURL: ipa, originalIPA: ipa, signed: signed,
                                             kind: .kyakContainer, embedsCertificate: true).first)
        XCTAssertEqual(app.appKind, .kyakContainer)
        XCTAssertNotNil(store.savedSize(of: app))
        try store.deleteIPA(of: app)
        XCTAssertNil(store.savedSize(of: app))
        XCTAssertEqual(try store.load(), [app])
        XCTAssertEqual(store.icon(for: app), Data("icon".utf8))
        XCTAssertEqual(try store.forget(app), [])
        XCTAssertEqual(try FileManager.default.contentsOfDirectory(atPath: store.directory.path), ["apps.json"])
    }

    func testRecordsFromEarlierVersionsStillLoad() throws {
        let old = #"[{"id":"com.kdt.livecontainer","signedBundleID":"s","name":"LC","version":"1","downloadURL":"https://example.invalid/a.ipa","expiresAt":0,"installedAt":0,"originalFile":"a.ipa"}]"#
        let record = try XCTUnwrap(JSONDecoder().decode([InstalledAppRecord].self, from: Data(old.utf8)).first)
        XCTAssertNil(record.embedsCertificate)
        XCTAssertEqual(record.appKind, .liveContainer)
    }

    func testCertificateLinkSurvivesTheContainersDecoding() throws {
        // Every byte, so that the base64 has the characters links give a meaning to.
        let p12 = Data(0...255) + Data([0xFB, 0xFF, 0xFE])
        let link = try XCTUnwrap(InstallRouter.certificateLink(p12, password: "abc234"))
        XCTAssertEqual(link.scheme, "livecontainer")
        XCTAssertEqual(link.host, "certificate")
        let items = try XCTUnwrap(URLComponents(url: link, resolvingAgainstBaseURL: false)?.queryItems)
        let certificate = items.first { $0.name == "cert" }?.value?.removingPercentEncoding
        XCTAssertEqual(certificate.flatMap { Data(base64Encoded: $0) }, p12)
        XCTAssertEqual(items.first { $0.name == "password" }?.value, "abc234")
    }
}
