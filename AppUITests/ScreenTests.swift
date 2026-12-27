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

    /// Home lists it once the sample app and the sample source are both loaded.
    private func updateRow(_ app: XCUIApplication) -> XCUIElement { app.descendants(matching: .any)["update-row"].firstMatch }

    private func visitTabs(_ app: XCUIApplication, _ prefix: String) {
        for tab in ["Home", "Library", "Updates", "Search", "Settings"] {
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
        XCTAssertTrue(updateRow(app).waitForExistence(timeout: 20))
        visitTabs(app, dark ? "dark" : "light")
    }

    func testSigningFromStartToExport() throws {
        let app = try launch(seeded: true)
        app.tabBars.buttons["Library"].tap()
        XCTAssertTrue(app.buttons["Import IPA"].firstMatch.exists)
        let sample = app.staticTexts["Ray Sample"].firstMatch
        XCTAssertTrue(sample.waitForExistence(timeout: 20))
        sample.tap()
        app.buttons["Sign this app"].tap()
        let sign = app.buttons["sign-app"]
        XCTAssertTrue(sign.waitForExistence(timeout: 20))
        capture("sign-ready")
        XCTAssertTrue(sign.isEnabled)
        sign.tap()
        XCTAssertTrue(app.staticTexts["Signed and verified"].waitForExistence(timeout: 60))
        capture("sign-result")
        XCTAssertTrue(app.buttons["export-ipa"].exists)

        // The simulator has no installer, so the screen keeps waiting for it.
        app.buttons["install-app"].tap()
        XCTAssertTrue(app.buttons["Use Safari"].waitForExistence(timeout: 30))
        capture("install")
        app.buttons["Close"].tap()
        app.buttons["Done"].tap()
        // The signed copy can be installed again without signing it again.
        XCTAssertTrue(app.buttons["install-app"].waitForExistence(timeout: 5))
        XCTAssertTrue(app.buttons["Sign again"].exists)

        app.tabBars.buttons["Home"].tap()
        XCTAssertTrue(app.staticTexts["Ray Sample"].firstMatch.waitForExistence(timeout: 5))
        capture("home-after-signing")
    }

    func testLibraryMenuRemovesAnApp() throws {
        let app = try launch(seeded: true)
        app.tabBars.buttons["Library"].tap()
        let sample = app.staticTexts["Ray Sample"].firstMatch
        XCTAssertTrue(sample.waitForExistence(timeout: 20))
        sample.press(forDuration: 1)
        XCTAssertTrue(app.buttons["Sign"].waitForExistence(timeout: 5))
        // Nothing is signed yet.
        XCTAssertFalse(app.buttons["Install"].exists)
        capture("library-menu")
        app.buttons["Remove from library"].tap()
        let delete = app.buttons["Delete everything"]
        XCTAssertTrue(delete.waitForExistence(timeout: 5))
        delete.tap()
        XCTAssertTrue(sample.waitForNonExistence(timeout: 5))
    }

    func testUpdateLeadsToTheSource() throws {
        let app = try launch(seeded: true)
        XCTAssertTrue(updateRow(app).waitForExistence(timeout: 20))
        app.tabBars.buttons["Updates"].tap()
        updateRow(app).tap()
        XCTAssertTrue(app.staticTexts["Release notes"].waitForExistence(timeout: 5))
        capture("update-detail")
        app.buttons["Show in source"].tap()
        XCTAssertTrue(app.staticTexts["What's New"].waitForExistence(timeout: 5))
        capture("source-app")
    }

    func testCertificateOpensFromItsButton() throws {
        let app = try launch(seeded: true)
        XCTAssertTrue(app.staticTexts["Discover apps"].waitForExistence(timeout: 20))
        let clock = app.descendants(matching: .any)["certificate-clock"].firstMatch
        XCTAssertFalse(clock.exists)
        app.buttons["certificate-button"].tap()
        XCTAssertTrue(clock.waitForExistence(timeout: 5))
        capture("certificate")
        app.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.8)).tap()
        XCTAssertTrue(clock.waitForNonExistence(timeout: 5))
    }

    func testCertificatePageHasTheProfilesToo() throws {
        let app = try launch(seeded: true)
        app.tabBars.buttons["Settings"].tap()
        app.staticTexts["Certificates"].firstMatch.tap()
        XCTAssertTrue(app.navigationBars["Certificates"].waitForExistence(timeout: 5))
        capture("certificates")
        app.cells.firstMatch.tap()
        XCTAssertTrue(app.staticTexts["Test explicit"].firstMatch.waitForExistence(timeout: 5))
        capture("certificate-detail")
    }

    func testSourceOpensOnceFromItsList() throws {
        let app = try launch(seeded: true)
        XCTAssertTrue(updateRow(app).waitForExistence(timeout: 20))
        app.tabBars.buttons["Settings"].tap()
        app.buttons["Sources"].firstMatch.tap()
        XCTAssertTrue(app.navigationBars["Sources"].waitForExistence(timeout: 5))
        app.cells.firstMatch.tap()
        XCTAssertTrue(app.staticTexts["Address"].waitForExistence(timeout: 5))
        XCTAssertFalse(app.navigationBars["Sources"].exists)
        capture("source")
        app.navigationBars.buttons.firstMatch.tap()
        XCTAssertTrue(app.navigationBars["Sources"].waitForExistence(timeout: 5))
        app.navigationBars.buttons.firstMatch.tap()
        XCTAssertTrue(app.navigationBars["Settings"].waitForExistence(timeout: 5))
    }

    func testAccentColorCanBeChanged() throws {
        let app = try launch(seeded: true)
        app.tabBars.buttons["Settings"].tap()
        app.staticTexts["Appearance"].firstMatch.tap()
        let blue = app.buttons["Blue"]
        XCTAssertTrue(blue.waitForExistence(timeout: 5))
        blue.tap()
        XCTAssertTrue(blue.isSelected)
        capture("appearance")
        app.buttons["Ray"].tap()
    }

    func testSearchFindsAppsOfEverySource() throws {
        let app = try launch(seeded: true)
        app.tabBars.buttons["Search"].tap()
        let field = app.searchFields.firstMatch
        XCTAssertTrue(field.waitForExistence(timeout: 20))
        field.tap()
        field.typeText("Notes")
        XCTAssertTrue(app.buttons["Get Notes"].firstMatch.waitForExistence(timeout: 5))
        XCTAssertFalse(app.buttons["Get Ray Sample"].exists)
        capture("search")
    }

    /// Apple's automated checks for contrast, clipped text, touch targets and labels.
    func testAccessibility() throws {
        let app = try launch(seeded: true)
        XCTAssertTrue(updateRow(app).waitForExistence(timeout: 20))
        for tab in ["Home", "Library", "Updates", "Search", "Settings"] {
            app.tabBars.buttons[tab].tap()
            try app.performAccessibilityAudit(for: [.sufficientElementDescription, .hitRegion, .trait])
        }
    }
}
