import XCTest

@MainActor
final class ScreenTests: XCTestCase {
    override func setUp() { continueAfterFailure = false }

    private func launch(seeded: Bool, dark: Bool = false) throws -> XCUIApplication {
        let app = XCUIApplication()
        app.launchEnvironment["RAYSIGN_SEED"] = seeded ? "1" : "0"
        app.launchEnvironment["RAYSIGN_FIXTURES"] = try XCTUnwrap(ProcessInfo.processInfo.environment["RAYSIGN_FIXTURES"])
        app.launchArguments += ["-appearance", dark ? "dark" : "light"]
        app.launch()
        return app
    }

    private func capture(_ name: String) {
        let attachment = XCTAttachment(screenshot: XCUIScreen.main.screenshot())
        attachment.name = name
        attachment.lifetime = .keepAlways
        add(attachment)
    }

    private func visitTabs(_ app: XCUIApplication, _ prefix: String) {
        for tab in ["Home", "Sign", "Sources", "Updates", "Settings"] {
            app.tabBars.buttons[tab].tap()
            XCTAssertTrue(app.navigationBars.firstMatch.waitForExistence(timeout: 5), tab)
            capture("\(prefix)-\(tab)")
        }
    }

    func testEmptyStates() throws { visitTabs(try launch(seeded: false), "empty") }

    func testTabsInLight() throws { try showSeededTabs(dark: false) }
    func testTabsInDark() throws { try showSeededTabs(dark: true) }

    private func showSeededTabs(dark: Bool) throws {
        let app = try launch(seeded: true, dark: dark)
        XCTAssertTrue(app.staticTexts["Newer versions available"].waitForExistence(timeout: 20))
        visitTabs(app, dark ? "dark" : "light")
    }

    func testSigningFromStartToExport() throws {
        let app = try launch(seeded: true)
        app.tabBars.buttons["Sign"].tap()
        let sign = app.buttons["sign-app"]
        XCTAssertTrue(sign.waitForExistence(timeout: 20))
        capture("sign-ready")
        XCTAssertTrue(sign.isEnabled)
        sign.tap()
        XCTAssertTrue(app.staticTexts["Signed and verified"].waitForExistence(timeout: 60))
        capture("sign-result")
        XCTAssertTrue(app.buttons["export-ipa"].exists)

        // The simulator trusts nothing here, so installing has to begin with the setup.
        app.buttons["install-app"].tap()
        XCTAssertTrue(app.buttons["Get the profile"].waitForExistence(timeout: 10))
        capture("install-setup")
        app.buttons["Close"].tap()

        app.tabBars.buttons["Home"].tap()
        XCTAssertTrue(app.staticTexts["Ray Sample"].firstMatch.waitForExistence(timeout: 5))
        capture("home-after-signing")
    }

    func testUpdateLeadsToTheSource() throws {
        let app = try launch(seeded: true)
        XCTAssertTrue(app.staticTexts["Newer versions available"].waitForExistence(timeout: 20))
        app.tabBars.buttons["Updates"].tap()
        app.staticTexts["Ray Sample"].firstMatch.tap()
        XCTAssertTrue(app.staticTexts["Release notes"].waitForExistence(timeout: 5))
        capture("update-detail")
        app.buttons["Show in source"].tap()
        XCTAssertTrue(app.staticTexts["Latest version"].waitForExistence(timeout: 5))
        capture("source-app")
    }

    /// Apple's automated checks for contrast, clipped text, touch targets and labels.
    func testAccessibility() throws {
        let app = try launch(seeded: true)
        XCTAssertTrue(app.staticTexts["Newer versions available"].waitForExistence(timeout: 20))
        for tab in ["Home", "Sign", "Sources", "Updates", "Settings"] {
            app.tabBars.buttons[tab].tap()
            try app.performAccessibilityAudit(for: [.sufficientElementDescription, .hitRegion, .trait])
        }
    }
}
