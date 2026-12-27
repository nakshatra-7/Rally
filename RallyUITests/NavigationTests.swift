import XCTest

final class NavigationTests: XCTestCase {
    @MainActor func testTabsAndAlertSetup() {
        continueAfterFailure = false
        let app = XCUIApplication()
        app.launchArguments.append("-RallyUITests")
        app.launch()
        XCTAssertTrue(app.navigationBars["Rally"].waitForExistence(timeout: 15))
        for title in ["Activity", "Spending", "Groups", "Home"] {
            let tab = app.tabBars.buttons[title]
            XCTAssertTrue(tab.waitForExistence(timeout: 10))
            XCTAssertTrue(tab.isHittable)
            tab.tap()
            let screenshot = XCTAttachment(screenshot: app.screenshot())
            screenshot.name = "After selecting " + title
            add(screenshot)
            XCTAssertTrue(app.navigationBars[title == "Home" ? "Rally" : title].waitForExistence(timeout: 10))
        }
        app.buttons["Add or import"].tap()
        let alertAction = app.buttons["Import bank alert"]
        XCTAssertTrue(alertAction.waitForExistence(timeout: 10))
        XCTAssertTrue(alertAction.isHittable)
        alertAction.tap()
        let done = app.buttons["Done"]
        guard done.waitForExistence(timeout: 10) else {
            add(XCTAttachment(screenshot: app.screenshot()))
            return XCTFail(app.debugDescription)
        }
        let submit = app.buttons["Import payment"]
        if !submit.exists { app.swipeUp() }
        XCTAssertTrue(submit.waitForExistence(timeout: 5))
        XCTAssertFalse(submit.isEnabled)
        done.tap()
        XCTAssertTrue(app.navigationBars["Rally"].waitForExistence(timeout: 10))
    }
}
