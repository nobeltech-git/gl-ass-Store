import XCTest

/// Opens the real app and walks through its screens, so that a build that crashes
/// is never handed out.
final class LaunchTests: XCTestCase {
    override func setUp() { continueAfterFailure = false }

    @MainActor
    func testFirstLaunchShowsSetup() {
        let app = XCUIApplication()
        app.launchArguments = ["-setupDone", "NO"]
        app.launch()
        XCTAssertTrue(app.staticTexts["Welcome to GlassStore"].waitForExistence(timeout: 30))
        // Long enough for the sources to arrive behind it.
        sleep(15)
        picture("1 Welcome")
        for page in ["2 VPN", "3 Pairing", "4 Apple ID", "5 Done"] {
            app.buttons[page == "2 VPN" ? "Get started" : "Continue"].tap()
            sleep(1)
            picture(page)
        }
        app.buttons["Done"].tap()
        XCTAssertTrue(app.staticTexts["My apps"].waitForExistence(timeout: 10))
    }

    @MainActor
    func testEveryTabWithGlass() { walk(glass: true) }

    @MainActor
    func testEveryTabWithoutGlass() { walk(glass: false) }

    @MainActor
    private func walk(glass: Bool) {
        let app = XCUIApplication()
        app.launchArguments = ["-setupDone", "YES", "-glassOn", glass ? "YES" : "NO"]
        app.launch()
        let name = glass ? "glass" : "flat"
        XCTAssertTrue(app.staticTexts["My apps"].waitForExistence(timeout: 30))
        sleep(15)
        picture("Home \(name)")
        app.swipeUp()
        sleep(1)
        picture("Home below \(name)")
        app.swipeDown()
        app.buttons["Sources"].firstMatch.tap()
        XCTAssertTrue(app.navigationBars["Sources"].waitForExistence(timeout: 10))
        sleep(3)
        picture("Sources \(name)")
        app.buttons["Settings"].firstMatch.tap()
        XCTAssertTrue(app.navigationBars["Settings"].waitForExistence(timeout: 10))
        picture("Settings \(name)")
        app.staticTexts["Customization"].firstMatch.tap()
        XCTAssertTrue(app.switches["Liquid Glass"].waitForExistence(timeout: 10))
        picture("Customization \(name)")
        XCTAssertEqual(app.state, .runningForeground)
    }

    @MainActor
    private func picture(_ name: String) {
        let attachment = XCTAttachment(screenshot: XCUIScreen.main.screenshot())
        attachment.name = name
        attachment.lifetime = .keepAlways
        add(attachment)
    }
}
