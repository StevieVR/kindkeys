import XCTest

/// The passcode ReThink asks for on every parent's and child's iPhone: the tests create one when asked, and
/// type it whenever ReThink is locked (when it starts, and after being left for a while).
enum TestPasscode {
    static let code = "2468"

    static func enter(_ app: XCUIApplication, _ digits: String = code) {
        for d in digits {
            dismissSavePassword(app)
            let key = app.buttons["passcode.key.\(d)"].firstMatch
            XCTAssertTrue(key.waitForExistence(timeout: 8), "Couldn't find the passcode key \(d)")
            key.tap()
        }
    }

    /// iOS may offer to save a new account's password, sometimes only a few seconds after the account was made:
    /// say Not Now when it's there. Not while the passcode screen is up: the offer is then underneath it, and a tap
    /// on Not Now would land on the keypad instead. It's answered once the passcode screen has gone.
    static func dismissSavePassword(_ app: XCUIApplication) {
        if app.buttons["passcode.key.1"].exists { return }
        let notNow = app.sheets.buttons["Not Now"].firstMatch
        if notNow.exists { notNow.tap(); sleep(1) }
    }

    /// Types the passcode until the screen moves on to `next` (a key tap can land on a sheet that has just come
    /// up): what was typed is deleted first each time.
    private static func enter(_ app: XCUIApplication, until next: String) -> Bool {
        for _ in 0..<3 {
            if app.staticTexts[next].exists { return true }
            dismissSavePassword(app)
            let delete = app.buttons["passcode.delete"].firstMatch
            for _ in 0..<4 where delete.exists && delete.isHittable { delete.tap() }
            enter(app)
            if app.staticTexts[next].waitForExistence(timeout: 6) { return true }
        }
        return false
    }

    /// Creating it: it comes right after signing in or linking.
    /// `shot` takes pictures of the screen on the way.
    static func create(_ app: XCUIApplication, shot: ((String) -> Void)? = nil) {
        let notNow = app.sheets.buttons["Not Now"].firstMatch
        if notNow.waitForExistence(timeout: 2) { notNow.tap() }
        XCTAssertTrue(app.staticTexts["Create a Passcode"].waitForExistence(timeout: 20), "The Create a Passcode screen didn't come")
        sleep(1) // it rises in
        shot?("passcode-create")
        XCTAssertTrue(enter(app, until: "Confirm Your Passcode"), "The Confirm Your Passcode screen didn't come")
        dismissSavePassword(app)
        enter(app, String(code.prefix(2)))
        shot?("passcode-confirm-half-typed")
        enter(app, String(code.dropFirst(2)))
        sleep(2) // the passcode screen lifts away
        dismissSavePassword(app)
    }

    /// Types it if ReThink is asking for it.
    static func unlockIfAsked(_ app: XCUIApplication, wait: TimeInterval = 5) {
        guard app.staticTexts["Enter Your Passcode"].waitForExistence(timeout: wait) else { return }
        enter(app)
        sleep(2)
    }
}
