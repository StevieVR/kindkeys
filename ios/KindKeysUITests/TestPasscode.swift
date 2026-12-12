import XCTest

/// The passcode ReThink asks for on every parent's and child's iPhone: the tests create one when asked, and
/// type it whenever ReThink is locked (when it starts, and after being left for a while).
enum TestPasscode {
    static let code = "2468"

    static func enter(_ app: XCUIApplication, _ digits: String = code) {
        for d in digits {
            let key = app.buttons["passcode.key.\(d)"].firstMatch
            XCTAssertTrue(key.waitForExistence(timeout: 8), "Couldn't find the passcode key \(d)")
            key.tap()
        }
    }

    /// Creating it: it comes right after signing in or linking.
    static func create(_ app: XCUIApplication) {
        // iOS may offer to save a new account's password first, in a sheet over everything.
        let notNow = app.sheets.buttons["Not Now"].firstMatch
        if notNow.waitForExistence(timeout: 2) { notNow.tap() }
        XCTAssertTrue(app.staticTexts["Create a Passcode"].waitForExistence(timeout: 20), "The Create a Passcode screen didn't come")
        enter(app)
        XCTAssertTrue(app.staticTexts["Confirm Your Passcode"].waitForExistence(timeout: 8), "The Confirm Your Passcode screen didn't come")
        enter(app)
        sleep(2) // the passcode screen lifts away
    }

    /// Types it if ReThink is asking for it.
    static func unlockIfAsked(_ app: XCUIApplication, wait: TimeInterval = 5) {
        guard app.staticTexts["Enter Your Passcode"].waitForExistence(timeout: wait) else { return }
        enter(app)
        sleep(2)
    }
}
