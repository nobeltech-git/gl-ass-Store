import Foundation
import XCTest
@testable import GlassStore

final class SourceTests: XCTestCase {
    private let url = URL(string: "https://example.com/apps.json")!

    func testReadsEveryShapeSourcesUseAndSkipsBrokenApps() throws {
        let json = #"""
        {"name":"Mixed","apps":[
          {"name":"Old","bundleIdentifier":"com.a","version":"1.0","versionDate":"2026-01-02","downloadURL":"https://example.com/a.ipa","size":5},
          {"name":"New","bundleIdentifier":"com.b","screenshots":{"iphone":[{"imageURL":"https://example.com/1.png"},"https://example.com/2.png"]},
           "versions":[{"version":"3.0","downloadURL":"https://example.com/b3.ipa","minOSVersion":"99.0"},
                       {"version":"2.0","downloadURL":"https://example.com/b2.ipa","minOSVersion":"1.0","date":"2026-11-12T12:00:00-04:00"}]},
          {"name":"Again","bundleIdentifier":"com.b","versions":[{"version":"1","downloadURL":"https://example.com/b1.ipa"}]},
          {"name":"Marketplace only","bundleIdentifier":"com.c","versions":[{"version":"1","downloadURL":""}]},
          {"name":"Paid beta","bundleIdentifier":"com.d","patreon":{"pledge":3},"versions":[{"version":"1","downloadURL":"https://example.com/d.ipa"}]},
          {"bundleIdentifier":"com.no.name"}, "junk"
        ]}
        """#
        let source = try SourceLoader.parse(Data(json.utf8), at: url)
        XCTAssertEqual(source.apps.map(\.name), ["Old", "New", "Again"])
        XCTAssertEqual(Set(source.apps.map(\.id)).count, 3)
        XCTAssertNotNil(source.apps[0].latest?.date)
        XCTAssertEqual(source.apps[1].latest?.version, "2.0", "the newest one this iOS runs")
        XCTAssertEqual(source.apps[1].screenshots.count, 2)
        XCTAssertThrowsError(try SourceLoader.parse(Data("<html>".utf8), at: url))
    }

    func testVersionsCompareByNumber() throws {
        XCTAssertTrue(GlassStoreRelease.isNewer("0.10.0", than: "0.9.9"))
        XCTAssertTrue(GlassStoreRelease.isNewer("v2.3", than: "2.2.9"))
        XCTAssertFalse(GlassStoreRelease.isNewer("0.7", than: "0.7.0"))
        XCTAssertFalse(GlassStoreRelease.isNewer("nightly 2026-10-27", than: "0.6"))
        XCTAssertEqual(Version("1.2-beta"), Version("1.2"))
        XCTAssertNil(Version("2b"))
    }

    func testLinksAndTypedAddresses() throws {
        XCTAssertEqual(SourceLoader.normalize(" example.com/apps.json ")?.absoluteString, "https://example.com/apps.json")
        XCTAssertNil(SourceLoader.normalize("hello"))
        XCTAssertNil(SourceLoader.normalize("file:///etc/passwd"))
        let source = URL(string: "https://example.com/a.json?x=1&y=2")!
        XCTAssertEqual(SourceLoader.linkedSource(try XCTUnwrap(SourceLoader.link(to: source))), source)
        XCTAssertNil(SourceLoader.linkedSource(URL(string: "glassstore://source?url=file:///a")!))
    }

    func testRemindsADayBeforeAndNotAboutThePast() {
        let now = Date(timeIntervalSince1970: 1_000_000)
        XCTAssertEqual(RefreshStatus.reminder(for: now.addingTimeInterval(7 * 86400), now: now), now.addingTimeInterval(6 * 86400))
        XCTAssertNil(RefreshStatus.reminder(for: now.addingTimeInterval(3600), now: now))
        XCTAssertNil(RefreshStatus.reminder(for: now.addingTimeInterval(-3600), now: now))
    }

    func testOwnSourceIsAValidSource() throws {
        var own = OwnSource()
        XCTAssertThrowsError(try own.document())
        own.name = "Mine"
        own.apps = [OwnSource.App(name: "App", bundleIdentifier: "com.example.app", version: "1.2", downloadURL: "http://example.com/app.ipa", size: 9)]
        XCTAssertThrowsError(try own.document(), "downloads need HTTPS")
        own.apps[0].downloadURL = "https://example.com/app.ipa"
        let source = try SourceLoader.parse(own.document(), at: url)
        XCTAssertEqual(source.name, "Mine")
        XCTAssertEqual(source.apps.first?.latest?.version, "1.2")
        XCTAssertEqual(source.apps.first?.latest?.size, 9)
        XCTAssertEqual(source.apps.first?.developer, "Mine")
    }

    func testFindsTheNewestGlassStoreRelease() throws {
        let base = "https://github.com/nobeltech-git/gl-ass-Store/releases/download/"
        func release(_ name: String, _ asset: String, draft: Bool = false) -> [String: Any] {
            ["name": name, "draft": draft, "body": "## New\r\n- **Fast**\n* see [this](https://x.y)\n<!-- hidden -->",
             "assets": [["name": "SHA256SUMS.txt", "browser_download_url": base + "x/SHA256SUMS.txt"], ["name": asset, "browser_download_url": base + "x/" + asset]]]
        }
        let data = try JSONSerialization.data(withJSONObject: [
            release("GlassStore Pairing Helper for Windows", "helper.ipa"), release("GlassStore 0.9.0", "GlassStore.ipa"),
            release("GlassStore 0.10.1 — Beta", "GlassStore.ipa"), release("GlassStore 0.11.0", "GlassStore.zip"),
            release("GlassStore 9.0", "GlassStore.ipa", draft: true), release("idevice 20.0", "a.ipa")])
        let newest = try XCTUnwrap(GlassStoreRelease.newest(inAPI: data))
        XCTAssertEqual(newest.version, "0.10.1")
        XCTAssertEqual(newest.notes, "New\n• Fast\n• see this")
        let feed = "<feed><title>Release notes</title><entry><id>1</id><title>GlassStore 0.7.0</title></entry>\n<entry>\n<title type=\"html\">GlassStore Pairing Helper</title></entry></feed>"
        XCTAssertEqual(GlassStoreRelease.versions(inFeed: Data(feed.utf8)), ["0.7.0"])
    }
}
