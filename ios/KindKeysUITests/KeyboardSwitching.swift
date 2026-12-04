import XCTest

extension XCUIApplication {
    /// One of the ReThink keyboard's keys or views, by accessibility identifier ("rethink.key.q" …).
    func rethink(_ id: String) -> XCUIElement {
        descendants(matching: .any)[id]
    }

    /// Makes ReThink the on-screen keyboard. Tapping the globe moves to the next keyboard; if that
    /// doesn't bring ReThink up, it holds the globe and picks ReThink from iOS's keyboard list.
    /// Returns a description of what it tried, for the test log.
    @discardableResult
    func switchToReThinkKeyboard(attempts: Int = 6) -> String {
        let space = rethink("rethink.key.space")
        var log = ""
        if space.waitForExistence(timeout: 3) { return "already ReThink" }
        let springboard = XCUIApplication(bundleIdentifier: "com.apple.springboard")
        for attempt in 0..<attempts {
            for title in ["Continue", "Not Now"] where buttons[title].exists { buttons[title].tap() }
            let globe = buttons["Next keyboard"].firstMatch
            guard globe.waitForExistence(timeout: 3) else {
                log += "[\(attempt)] no globe; "
                continue
            }
            let next = String(describing: globe.value ?? "")
            if attempt % 2 == 0 {
                log += "[\(attempt)] tap globe (next: \(next)); "
                globe.tap()
            } else {
                log += "[\(attempt)] hold globe; "
                globe.press(forDuration: 1.3)
                let named = NSPredicate(format: "label == 'ReThink' OR label BEGINSWITH 'ReThink,'")
                var item = descendants(matching: .any).matching(named).firstMatch
                if !item.waitForExistence(timeout: 2) {
                    item = springboard.descendants(matching: .any).matching(named).firstMatch
                }
                if item.waitForExistence(timeout: 2) {
                    log += "picked from list; "
                    item.tap()
                } else {
                    log += "no list; "
                    // Close whatever opened.
                    globe.tap()
                }
            }
            if space.waitForExistence(timeout: 8) { return log + "ok" }
        }
        return log + "failed"
    }
}
