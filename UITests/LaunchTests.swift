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
        // The pages can be swiped back like those of Settings.
        app.coordinate(withNormalizedOffset: CGVector(dx: 0.005, dy: 0.5))
            .press(forDuration: 0.05, thenDragTo: app.coordinate(withNormalizedOffset: CGVector(dx: 0.9, dy: 0.5)))
        XCTAssertTrue(app.navigationBars["Apple ID & team"].waitForExistence(timeout: 5))
        app.buttons["Continue"].tap()
        app.buttons["Done"].tap()
        XCTAssertTrue(app.staticTexts["My apps"].waitForExistence(timeout: 10))
    }

    @MainActor
    func testEveryTabWithGlass() { walk(glass: true) }

    @MainActor
    func testEveryTabWithoutGlass() { walk(glass: false) }

    @MainActor
    func testMoreAppsCanBeHiddenAndComesBack() {
        let app = XCUIApplication()
        app.launchArguments = ["-setupDone", "YES"]
        app.launch()
        XCTAssertTrue(app.staticTexts["More apps"].waitForExistence(timeout: 30))
        sleep(8)
        picture("Hide 1 before")
        app.buttons["Hide"].tap()
        sleep(1)
        XCTAssertFalse(app.staticTexts["More apps"].exists)
        picture("Hide 2 after")
        // It stays hidden the next time GlassStore opens.
        app.terminate()
        app.launch()
        XCTAssertTrue(app.staticTexts["My apps"].waitForExistence(timeout: 30))
        XCTAssertFalse(app.staticTexts["More apps"].exists)
        app.buttons["Settings"].firstMatch.tap()
        app.staticTexts["Customization"].firstMatch.tap()
        let toggle = app.switches["Show More apps"].firstMatch
        XCTAssertTrue(toggle.waitForExistence(timeout: 10))
        picture("Hide 3 switch")
        toggle.coordinate(withNormalizedOffset: CGVector(dx: 0.92, dy: 0.5)).tap()
        sleep(1)
        app.buttons["Home"].firstMatch.tap()
        XCTAssertTrue(app.staticTexts["More apps"].waitForExistence(timeout: 10))
    }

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
