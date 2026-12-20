import CoreLocation
import UIKit
import XCTest

/// Pictures of ReThink for the website (and later the App Store): a parent signed in to the made-up family that
/// server/scripts/demo.ts --pictures fills in, on Family, a child's page, the map and alerts, light and dark.
/// Needs TEST_RUNNER_RETHINK_SERVER (a test server with that family on it); pictures go to TEST_RUNNER_RETHINK_SHOTS.
final class ReThinkShowcaseTests: XCTestCase {
    private let env = ProcessInfo.processInfo.environment
    private let app = XCUIApplication()

    override func setUp() {
        continueAfterFailure = false
        addUIInterruptionMonitor(withDescription: "System alerts") { alert in
            for title in ["Allow", "Allow While Using App", "OK", "Not Now"] where alert.buttons[title].exists {
                alert.buttons[title].tap()
                return true
            }
            return false
        }
    }

    func testShowcase() throws {
        let server = try XCTUnwrap(env["RETHINK_SERVER"], "Set TEST_RUNNER_RETHINK_SERVER")
        // The parent at home in London, near the family's places.
        XCUIDevice.shared.location = XCUILocation(location: CLLocation(latitude: 51.4995, longitude: -0.1300))
        app.launchArguments = ["-server", server, "-resetForTests"]
        app.launch()

        tap("welcome.parent")
        tap("parent.signin")
        type("account.email", "demo@example.com")
        let password = app.secureTextFields["account.password"]
        XCTAssertTrue(password.waitForExistence(timeout: 10))
        password.tap()
        password.typeText("demo-password")
        tap("account.submit")
        declineSavePassword(wait: 4)

        TestPasscode.create(app)
        let allow = XCUIApplication(bundleIdentifier: "com.apple.springboard").alerts.buttons["Allow"]
        if allow.waitForExistence(timeout: 8) { allow.tap() }
        declineSavePassword(wait: 4)
        XCTAssertTrue(app.buttons["family.child.Alex"].waitForExistence(timeout: 20), "the sample family's Alex")
        sleep(3)
        shot("family")

        press(app.buttons["family.child.Alex"])
        sleep(3)
        shot("child")
        app.swipeUp()
        sleep(1)
        shot("child-limits")
        app.navigationBars.buttons.firstMatch.tap()
        sleep(1)

        app.tabBars.buttons["Map"].tap()
        let allowLocation = XCUIApplication(bundleIdentifier: "com.apple.springboard").alerts.buttons["Allow While Using App"]
        if allowLocation.waitForExistence(timeout: 8) { allowLocation.tap() }
        sleep(8)
        shot("map")

        app.tabBars.buttons["Alerts"].tap()
        sleep(2)
        shot("alerts")

        // The same in dark mode, chosen in Settings › Appearance.
        app.tabBars.buttons["Settings"].tap()
        sleep(1)
        let appearance = app.buttons["settings.appearance"].firstMatch
        if appearance.waitForExistence(timeout: 5) {
            press(appearance)
            let dark = app.buttons["Dark"].firstMatch
            if dark.waitForExistence(timeout: 3) {
                dark.tap()
                sleep(1)
                app.tabBars.buttons["Family"].tap()
                sleep(2)
                shot("family-dark")
                press(app.buttons["family.child.Alex"])
                sleep(3)
                shot("child-dark")
                app.navigationBars.buttons.firstMatch.tap()
                app.tabBars.buttons["Map"].tap()
                sleep(5)
                shot("map-dark")
            }
        }
    }

    // MARK: - Helpers (as in ReThinkParentTests)

    private func tap(_ id: String) {
        let e = app.descendants(matching: .any)[id].firstMatch
        XCTAssertTrue(e.waitForExistence(timeout: 15), "Couldn't find \(id). On screen: \(app.visibleText)")
        press(e)
    }

    /// Taps an element, scrolling to it first; where iOS says it can't be hit in plain view, taps where it is.
    private func press(_ e: XCUIElement) {
        declineSavePassword()
        for _ in 0..<4 where !onScreen(e) {
            if e.frame.isEmpty || e.frame.minY >= app.frame.midY { app.swipeUp() } else { app.swipeDown() }
            sleep(1)
        }
        if onScreen(e), e.isHittable { return e.tap() }
        e.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.5)).tap()
    }

    private func onScreen(_ e: XCUIElement) -> Bool {
        let f = e.frame
        return !f.isEmpty && app.frame.contains(f)
    }

    private func declineSavePassword(wait: TimeInterval = 0) {
        let notNow = app.sheets.buttons["Not Now"].firstMatch
        if wait > 0 ? notNow.waitForExistence(timeout: wait) : notNow.exists {
            notNow.tap()
            sleep(1)
        }
    }

    private func type(_ id: String, _ text: String) {
        let field = app.textFields[id]
        XCTAssertTrue(field.waitForExistence(timeout: 15), "Couldn't find the \(id) field")
        for _ in 0..<4 {
            press(field)
            if (field.value(forKey: "hasKeyboardFocus") as? Bool) == true { break }
            sleep(1)
        }
        field.typeText(text)
    }

    private func shot(_ name: String) {
        let screenshot = XCUIScreen.main.screenshot()
        let attachment = XCTAttachment(screenshot: screenshot)
        attachment.name = "showcase-\(name).png"
        attachment.lifetime = .keepAlways
        add(attachment)
        if let dir = env["RETHINK_SHOTS"] {
            let url = URL(fileURLWithPath: dir, isDirectory: true)
            try? FileManager.default.createDirectory(at: url, withIntermediateDirectories: true)
            try? screenshot.pngRepresentation.write(to: url.appendingPathComponent("showcase-\(name).png"))
        }
    }
}
