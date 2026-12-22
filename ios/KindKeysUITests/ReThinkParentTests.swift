import CoreLocation
import UIKit
import XCTest

/// A parent setting up ReThink on their iPhone, with screenshots of each screen: creating an account,
/// adding a child, the code for linking their phone, the child's page and its limits, alerts and settings.
/// Needs TEST_RUNNER_RETHINK_SERVER; screenshots also go to TEST_RUNNER_RETHINK_SHOTS when it is set.
final class ReThinkParentTests: XCTestCase {
    private let env = ProcessInfo.processInfo.environment
    private let app = XCUIApplication()
    private var shotCount = 0

    override func setUp() {
        continueAfterFailure = false
        addUIInterruptionMonitor(withDescription: "System alerts") { alert in
            for title in ["Allow", "OK", "Continue", "Not Now"] where alert.buttons[title].exists {
                alert.buttons[title].tap()
                return true
            }
            return false
        }
    }

    func testParentSetup() throws {
        let server = try XCTUnwrap(env["RETHINK_SERVER"], "Set TEST_RUNNER_RETHINK_SERVER")
        app.launchArguments = ["-server", server, "-resetForTests"]
        app.launch()
        shot("parent-welcome")

        tap("welcome.parent", "I'm a Parent")
        shot("parent-start")
        tap("parent.signup", "Create Account")
        type("account.name", "Sam Taylor")
        let email = "sam\(Int(Date().timeIntervalSince1970))@example.com"
        type("account.email", email)
        let password = app.secureTextFields["account.password"]
        XCTAssertTrue(password.waitForExistence(timeout: 10))
        password.tap()
        password.typeText("correct horse battery")
        // A secure field shows one dot per character; type again if the first go didn't land.
        if (password.value as? String ?? "").filter({ $0 == "•" }).count < 8 {
            password.tap()
            password.typeText("correct horse battery")
        }
        // Continue waits for the terms to be agreed to.
        XCTAssertFalse(app.buttons["account.submit"].isEnabled)
        tap("account.agree", "the box agreeing to the terms")
        shot("parent-create-account")
        tap("account.submit", "the Continue button")

        // A code goes to the email, to show it's theirs. The test server keeps emails (--test-mail): type its code.
        let code = try emailedCode(server: server, to: email)
        type("signup.code", code)
        shot("parent-email-code")
        tap("signup.submit", "the Create Account button")
        // iOS can raise its Save Password sheet just as the button is tapped, and the tap is lost with it (the
        // server never heard from the app): once the sheet is gone, tap again if the page is still here.
        declineSavePassword(wait: 3)
        let submit = app.descendants(matching: .any)["signup.submit"].firstMatch
        if !app.staticTexts["Create a Passcode"].waitForExistence(timeout: 3) && submit.exists {
            print("The Create Account tap was lost: tapping it again")
            press(submit)
        }

        // Straight on to a passcode for opening ReThink on this iPhone (no recovery key: a forgotten
        // password gets a code by email).
        TestPasscode.create(app) { self.shot($0) }
        shot("parent-passcode-created")
        // iOS asks about notifications now. Answer it directly: a tap on the page to wake the monitor above
        // could land on a button (it opened Add Child on iOS 27).
        let allow = XCUIApplication(bundleIdentifier: "com.apple.springboard").alerts.buttons["Allow"]
        if allow.waitForExistence(timeout: 8) { allow.tap() }
        sleep(2)
        declineSavePassword(wait: 4)
        shot("parent-family-empty")

        // A child, and the code for their phone.
        tap("family.addChild", "Add Child")
        // iOS's Save Password sheet can come up late, over Add Child, and take the tap: answer it, tap again.
        if !app.textFields["child.name"].waitForExistence(timeout: 6) {
            declineSavePassword(wait: 10)
            tap("family.addChild", "Add Child")
        }
        type("child.name", "Alex")
        shot("parent-add-child")
        tap("child.add", "the Add button")
        expect(app.staticTexts["link.code"], "the link code", timeout: 20)
        sleep(1)
        shot("parent-link-code")
        app.navigationBars.buttons["Done"].firstMatch.tap()
        sleep(1)

        // Alex's page: screen time, phones, limits, keyboard alerts, location.
        let row = app.buttons["family.child.Alex"]
        XCTAssertTrue(row.waitForExistence(timeout: 15))
        shot("parent-family")
        press(row)
        sleep(2)
        shot("parent-child-top")
        // The ruler for giving extra time (then Cancel, so nothing is given).
        let give = app.buttons.matching(NSPredicate(format: "label BEGINSWITH 'Give Extra Time'")).firstMatch
        if give.waitForExistence(timeout: 5) {
            press(give)
            sleep(2)
            shot("parent-extra-time-ruler")
            let cancel = app.navigationBars.buttons["Cancel"].firstMatch
            if cancel.waitForExistence(timeout: 3) { cancel.tap() }
            sleep(1)
        }
        app.swipeUp()
        shot("parent-child-limits")
        app.swipeUp()
        shot("parent-child-bottom")
        app.swipeDown(); app.swipeDown()
        let limits = app.buttons.matching(NSPredicate(format: "label BEGINSWITH 'Daily Limits'")).firstMatch
        if limits.waitForExistence(timeout: 5) {
            press(limits)
            sleep(1)
            shot("parent-screen-time")
            app.navigationBars.buttons.firstMatch.tap()
        }

        // A pretend position (Westminster), so the map shows the parent's blue dot. iOS asks the first time.
        XCUIDevice.shared.location = XCUILocation(location: CLLocation(latitude: 51.5007, longitude: -0.1246))
        app.tabBars.buttons["Map"].tap()
        let allowLocation = XCUIApplication(bundleIdentifier: "com.apple.springboard").alerts.buttons["Allow While Using App"]
        if allowLocation.waitForExistence(timeout: 8) {
            shot("parent-map-location-ask")
            allowLocation.tap()
        }
        sleep(6)
        shot("parent-map")
        app.tabBars.buttons["Alerts"].tap()
        sleep(1)
        shot("parent-alerts")
        app.tabBars.buttons["Settings"].tap()
        sleep(1)
        shot("parent-settings")
        // Your Profile: a page of its own, not a pop-up.
        let me = app.buttons.matching(NSPredicate(format: "label CONTAINS 'Sam'")).firstMatch
        if me.waitForExistence(timeout: 5) {
            press(me)
            sleep(2)
            shot("parent-profile")
            app.navigationBars.buttons.firstMatch.tap()
            sleep(1)
        }

        // Dark mode, chosen in Settings › Appearance: the band turns the rows' grey.
        app.tabBars.buttons["Settings"].tap()
        sleep(1)
        let appearance = app.buttons["settings.appearance"].firstMatch
        if !appearance.waitForExistence(timeout: 3) { app.swipeUp(); sleep(1) } // it's below the emails
        if appearance.waitForExistence(timeout: 5) {
            press(appearance)
            sleep(1)
            let dark = app.buttons["Dark"].firstMatch
            if dark.waitForExistence(timeout: 3) {
                dark.tap()
                sleep(1)
                shot("parent-settings-dark")
                familyTop()
                shot("parent-family-dark")
                bandIsDark("in dark mode")
                let alex = app.buttons["family.child.Alex"]
                if alex.waitForExistence(timeout: 5) {
                    press(alex)
                    sleep(2)
                    shot("parent-child-dark")
                }
            }
        }

        // Back to light on Settings, then straight to Family: the band was drawn white here once (it still thought it
        // was dark mode while being drawn in light).
        familyTop()
        app.tabBars.buttons["Settings"].tap()
        sleep(1)
        if !appearance.waitForExistence(timeout: 3) { app.swipeUp(); sleep(1) } // it's below the emails
        if appearance.waitForExistence(timeout: 5) {
            press(appearance)
            sleep(1)
            let light = app.buttons["Light"].firstMatch
            if light.waitForExistence(timeout: 3) {
                light.tap()
                sleep(1)
                app.tabBars.buttons["Family"].tap()
                usleep(300_000)
                bandIsDark("just after switching from Settings, back in light mode")
                sleep(1)
                shot("parent-family-light-again")
                bandIsDark("back in light mode")
            }
        }

        // Search, from the top of Family (a child's page may still be open there): a setting. Last, as
        // the keyboard it brings up stays over the tab bar.
        let search = app.buttons["family.search"].firstMatch
        familyTop()
        if search.waitForExistence(timeout: 5) {
            search.tap()
            sleep(2)
            let field = app.searchFields.firstMatch
            if field.waitForExistence(timeout: 3) {
                if !((field.value(forKey: "hasKeyboardFocus") as? Bool) ?? false) { field.tap() }
                field.typeText("web")
                sleep(1)
            }
            shot("parent-search")
        }
    }

    /// Fails if the band at the top of Family is drawn light anywhere (it's near-black, or the rows' grey in dark
    /// mode): the screen's two top corners, the band's two edges below the "ReThink" row, where nothing is written,
    /// and the two curved corners where the page meets it.
    private func bandIsDark(_ when: String) {
        let image = XCUIScreen.main.screenshot().image
        guard let cg = image.cgImage else { return }
        let scale = image.scale, width = image.size.width
        let points: [(String, CGFloat, CGFloat)] = [
            ("top left", 2, 2), ("top right", width - 2, 2),
            ("left edge", 4, 150), ("right edge", width - 4, 150),
            ("left corner", 1.5, 186), ("right corner", width - 1.5, 186),
        ]
        for (name, ptX, ptY) in points {
            let x = Int(ptX * scale), y = Int(ptY * scale)
            var px = [UInt8](repeating: 0, count: 4)
            let drawn: Bool = px.withUnsafeMutableBytes { buffer in
                guard let ctx = CGContext(data: buffer.baseAddress, width: 1, height: 1, bitsPerComponent: 8, bytesPerRow: 4,
                                          space: CGColorSpaceCreateDeviceRGB(),
                                          bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue) else { return false }
                ctx.draw(cg, in: CGRect(x: -CGFloat(x), y: -CGFloat(cg.height - y - 1), width: CGFloat(cg.width), height: CGFloat(cg.height)))
                return true
            }
            guard drawn else { continue }
            let brightness = (Double(px[0]) + Double(px[1]) + Double(px[2])) / 3 / 255
            XCTAssertLessThan(brightness, 0.4, "Family's band is light at its \(name) (\(brightness)) \(when)")
        }
    }

    /// The Family tab at its top: the tab, then back until its search button shows.
    private func familyTop() {
        app.tabBars.buttons["Family"].tap()
        sleep(1)
        let search = app.buttons["family.search"].firstMatch
        for _ in 0..<4 where !search.exists {
            let back = app.navigationBars.buttons["BackButton"].firstMatch
            (back.exists ? back : app.navigationBars.buttons.firstMatch).tap()
            sleep(1)
        }
    }

    // MARK: - Helpers

    private func tap(_ id: String, _ what: String) {
        let e = app.descendants(matching: .any)[id].firstMatch
        expect(e, what)
        press(e)
    }

    /// Taps an element, scrolling first if it's below the screen. On iOS 27 a button or text box in a List
    /// can say it can't be hit while it's in plain view, and XCUITest's own tap then does nothing: tap
    /// where it is on screen instead.
    private func press(_ e: XCUIElement) {
        declineSavePassword()
        // Scroll towards it until it's fully on screen. Asking iOS 27 whether something off screen (or with
        // no frame yet) can be hit fails the whole test, so that's only asked once it's in view.
        for _ in 0..<4 where !onScreen(e) {
            if e.frame.isEmpty || e.frame.minY >= app.frame.midY { app.swipeUp() } else { app.swipeDown() }
            sleep(1)
        }
        if onScreen(e), e.isHittable { return e.tap() }
        // The List row around it is where iOS 27 really draws it (the element's own frame can be off).
        let id = e.identifier
        let cell = app.cells.containing(NSPredicate(format: "identifier == %@", id)).firstMatch
        print("Tapping \(id) by position: its frame \(e.frame), its row \(cell.exists ? "\(cell.frame)" : "none")")
        if !id.isEmpty, cell.exists, app.frame.contains(cell.frame) {
            app.coordinate(withNormalizedOffset: .zero).withOffset(CGVector(dx: cell.frame.midX, dy: cell.frame.midY)).tap()
        } else {
            e.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.5)).tap()
        }
    }

    private func onScreen(_ e: XCUIElement) -> Bool {
        let f = e.frame
        return !f.isEmpty && app.frame.contains(f)
    }

    /// iOS offers to save the new account's password in a sheet over the page, which takes the taps meant
    /// for the page (Add Child sits right under it): say Not Now.
    private func declineSavePassword(wait: TimeInterval = 0) {
        let notNow = app.sheets.buttons["Not Now"].firstMatch
        if wait > 0 ? notNow.waitForExistence(timeout: wait) : notNow.exists {
            notNow.tap()
            sleep(1)
        }
    }

    /// Waits for an element; if it never comes, says what was on the screen instead (an error message, say).
    private func expect(_ e: XCUIElement, _ what: String, timeout: TimeInterval = 15) {
        if e.waitForExistence(timeout: timeout) { return }
        shot("missing")
        let words = app.visibleText
        print("On screen: \(words)")
        print("==== UI tree while looking for \(what) ====\n\(app.debugDescription)\n==== end of UI tree ====")
        XCTFail("Couldn't find \(what). On screen: \(words)")
    }

    private func type(_ id: String, _ text: String) {
        let field = app.textFields[id]
        expect(field, "the \(id) field")
        // A box in a sheet that is still sliding up can miss the tap: tap again until it has the cursor.
        for _ in 0..<4 {
            press(field)
            if (field.value(forKey: "hasKeyboardFocus") as? Bool) == true { break }
            sleep(1)
        }
        field.typeText(text)
    }

    /// The code in the newest email the test server kept for [to], once it's there.
    private func emailedCode(server: String, to: String) throws -> String {
        let url = URL(string: server + "/test/mail?to=" + (to.addingPercentEncoding(withAllowedCharacters: .alphanumerics) ?? to))!
        for _ in 0..<15 {
            var subject: String?
            let done = expectation(description: "the emailed code")
            URLSession.shared.dataTask(with: url) { data, _, _ in
                subject = (data.flatMap { try? JSONSerialization.jsonObject(with: $0) } as? [String: Any])?["subject"] as? String
                done.fulfill()
            }.resume()
            wait(for: [done], timeout: 20)
            if let code = subject?.prefix(6), code.count == 6, code.allSatisfy(\.isNumber) { return String(code) }
            sleep(1)
        }
        throw NSError(domain: "ReThinkParentTests", code: 1, userInfo: [
            NSLocalizedDescriptionKey: "No code was emailed to \(to): is the test server started with --test-mail?"])
    }

    private func shot(_ name: String) {
        shotCount += 1
        let screenshot = XCUIScreen.main.screenshot()
        let file = String(format: "%02d-%@.png", shotCount, name)
        let attachment = XCTAttachment(screenshot: screenshot)
        attachment.name = file
        attachment.lifetime = .keepAlways
        add(attachment)
        if let dir = env["RETHINK_SHOTS"] {
            let url = URL(fileURLWithPath: dir, isDirectory: true)
            try? FileManager.default.createDirectory(at: url, withIntermediateDirectories: true)
            try? screenshot.pngRepresentation.write(to: url.appendingPathComponent(file))
        }
    }
}
