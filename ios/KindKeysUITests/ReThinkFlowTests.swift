import XCTest

/// Sets up a child's iPhone with ReThink the way a person would, taking screenshots along the way:
/// link to the parent's server, turn on the keyboard and Allow Full Access in Settings, type a hurtful
/// message with the ReThink keyboard in Messages and send it.
///
/// Needs the server address, a link code, the parent's session and the link's id (to approve this
/// iPhone as the parent would), passed to xcodebuild as TEST_RUNNER_RETHINK_SERVER, _CODE, _PARENT_TOKEN
/// and _LINK_ID. Screenshots also go to TEST_RUNNER_RETHINK_SHOTS (a folder) when it is set.
final class ReThinkFlowTests: XCTestCase {
    private let env = ProcessInfo.processInfo.environment
    private let app = XCUIApplication()
    private let settings = XCUIApplication(bundleIdentifier: "com.apple.Preferences")
    private let messages = XCUIApplication(bundleIdentifier: "com.apple.MobileSMS")
    private let message = "nobody likes you just go away"
    private var shotCount = 0
    /// Set when the warning showed up while typing (and was hidden to carry on).
    private var sawWarning = false

    override func setUp() {
        continueAfterFailure = false
        addUIInterruptionMonitor(withDescription: "System alerts") { alert in
            for title in ["Allow", "Allow While Using App", "OK", "Continue"] where alert.buttons[title].exists {
                alert.buttons[title].tap()
                return true
            }
            return false
        }
    }

    func testChildPhoneFlow() throws {
        let server = try XCTUnwrap(env["RETHINK_SERVER"], "Set TEST_RUNNER_RETHINK_SERVER")
        let code = try XCTUnwrap(env["RETHINK_CODE"], "Set TEST_RUNNER_RETHINK_CODE")
        let parent = try XCTUnwrap(env["RETHINK_PARENT_TOKEN"], "Set TEST_RUNNER_RETHINK_PARENT_TOKEN")
        let linkID = try XCTUnwrap(env["RETHINK_LINK_ID"], "Set TEST_RUNNER_RETHINK_LINK_ID")

        // 1. Link this iPhone: the child enters the parent's code, and the parent approves it.
        // "-role parent" is a saved setting given at launch, which ReThink ignores (from a computer, a child could
        // otherwise skip its passcode or change its server): the welcome screen still comes up.
        app.launchArguments = ["-server", server, "-resetForTests", "-role", "parent"]
        app.launch()
        // iOS quits ReThink when Full Access is turned on, and activate() then starts it again with these
        // arguments: without -resetForTests, so it comes back linked (still a child's iPhone: -role is ignored).
        app.launchArguments = ["-server", server, "-role", "parent"]
        XCTAssertTrue(app.buttons["welcome.child"].waitForExistence(timeout: 20),
                      "ReThink took a setting given at launch (-role parent) instead of ignoring it")
        shot("welcome", app)
        find(app.buttons["welcome.child"], in: app, "the Set Up My Child's iPhone button").tap()
        turnOn(find(app.switches["child.agree"], in: app, "the 'I know about ReThink' switch"))
        shot("child-intro", app)
        find(app.buttons["child.enterCode"], in: app, "the Enter Code button").tap()
        let codeField = find(app.textFields["child.code"], in: app, "the code field")
        codeField.tap()
        codeField.typeText(code)
        find(app.staticTexts["Waiting for Approval"], in: app, "the waiting-for-approval screen", timeout: 20)
        shot("waiting-for-approval", app)
        try approveAsParent(server: server, token: parent, linkID: linkID)
        // Then the child creates a passcode for opening ReThink on this iPhone.
        TestPasscode.create(app) { self.shot($0, self.app) }
        let openSettings = find(app.buttons["setup.openSettings"], in: app, "the keyboard setup screen", timeout: 20)
        shot("linked", app)

        // 2. Settings › ReThink › Keyboards: turn on the keyboard and Allow Full Access.
        openInSettings(openSettings)
        // Settings opens on ReThink's own page or on its main page: carry on with whichever comes up,
        // rather than waiting out the first before trying the second.
        let keyboardsRow = row("Keyboards", in: settings)
        let general = settings.buttons["com.apple.settings.general"]
        var onReThinkPage = false
        for _ in 0..<16 {
            if keyboardsRow.exists { onReThinkPage = true; break }
            if general.exists {
                // The main page can show for a moment on the way to ReThink's page.
                sleep(1)
                onReThinkPage = keyboardsRow.exists
                break
            }
            usleep(500_000)
        }
        if onReThinkPage {
            // ReThink's own page in Settings.
            tapRow("Keyboards", in: settings)
            turnOn(find(settings.switches["ReThink"], in: settings, "the ReThink keyboard switch"))
        } else {
            addKeyboard()
        }
        allowFullAccess()
        shot("keyboard-settings", settings)

        // 3. Back in ReThink (it has no box to try the keyboard in: that's done in Messages).
        // iOS quits ReThink once Full Access changes, and activate() can't always bring a quit app back
        // ("Failed to activate application (current state: Not Running)"): start it again in that case.
        // It can take iOS a while to quit it on a busy Mac: activating it just as it quits fails the test.
        if app.wait(for: .notRunning, timeout: 15) {
            app.launch()
        } else {
            app.activate()
        }
        TestPasscode.unlockIfAsked(app)
        sleep(1)

        // 4. Messages: the ReThink keyboard and its number and symbol keys, then the hurtful message, sent.
        //    iOS lets keyboards see the text but not the send button, so ReThink spots the send when
        //    Messages empties the text box.
        if #available(iOS 16.4, *) {
            XCUIDevice.shared.system.open(URL(string: "sms:5551234")!)
        } else {
            messages.launch()
        }
        // The sms: link doesn't always bring Messages up on iOS 27: open it directly if it hasn't come.
        if !messages.wait(for: .runningForeground, timeout: 12) { messages.activate() }
        XCTAssertTrue(messages.wait(for: .runningForeground, timeout: 25), "Messages didn't open")
        dismissSheets(messages)
        // The simulator's Messages has sample chats but no new-message button: open the first chat.
        if !textBoxQuery(in: messages, labelled: "messageBodyField").waitForExistence(timeout: 4) {
            find(messages.cells.firstMatch, in: messages, "a chat in Messages").tap()
        }
        let body = textBox(in: messages, labelled: "messageBodyField")
        body.tap()
        useReThinkKeyboard(in: messages)
        sleep(1)
        print("ReThink frames: q \(key("rethink.key.q", in: messages).frame), space \(key("rethink.key.space", in: messages).frame), "
              + "globe bar \(messages.buttons["Next keyboard"].firstMatch.frame), window \(messages.windows.firstMatch.frame)")
        shot("rethink-keyboard", messages)
        tapKeyboardElement("rethink.key.numbers", in: messages)
        shot("rethink-numbers", messages)
        tapKeyboardElement("rethink.key.symbols", in: messages)
        shot("rethink-symbols", messages)
        tapKeyboardElement("rethink.key.letters", in: messages)
        sawWarning = false
        type(message, in: messages)
        if !sawWarning { find(banner(in: messages), in: messages, "the warning in Messages", timeout: 8) }
        shot("warning-in-messages", messages)
        let send = messages.buttons.matching(NSPredicate(format: "identifier == 'sendButton' OR label == 'Send'")).firstMatch
        find(send, in: messages, "Messages' send button").tap()
        sleep(3)
        dismissSheets(messages)
        shot("sent-in-messages", messages)
        sleep(4) // time for the keyboard to tell the server

        // 5. ReThink shows the keyboard is working, and the parent was told about the message.
        app.activate()
        TestPasscode.unlockIfAsked(app, wait: 3)
        sleep(2)
        shot("app-status", app)
        let alerts = try serverCall("GET", server + "/v1/alerts", token: parent)
        let list = (alerts["alerts"] as? [[String: Any]]) ?? []
        // The keyboard capitalises the start of the message, as Apple's does ("Nobody likes you...").
        XCTAssertTrue(list.contains { ($0["message"] as? String)?.localizedCaseInsensitiveContains("nobody likes you") == true },
                      "The parent wasn't told about the message (alerts: \(list.count))")

        // 6. Another keyboard: the child switches to Apple's keyboard with the globe, types, and comes back
        //    to ReThink, which spots the words it didn't type and tells the parent (iOS doesn't let a
        //    keyboard stop the switch or switch itself back).
        messages.activate()
        XCTAssertTrue(messages.wait(for: .runningForeground, timeout: 15), "Messages didn't come back")
        dismissSheets(messages)
        let box = textBox(in: messages, labelled: "messageBodyField")
        box.tap()
        useReThinkKeyboard(in: messages)
        type("hi", in: messages)
        find(messages.buttons["Next keyboard"].firstMatch, in: messages, "iOS's globe key").tap()
        sleep(2)
        dismissKeyboardTips(messages)
        box.typeText(" there")
        shot("typed-with-another-keyboard", messages)
        useReThinkKeyboard(in: messages)
        sleep(4) // time for the keyboard to tell the server
        shot("back-on-rethink", messages)
        // It can take a little longer on a busy runner: look again for up to 20 seconds.
        var now: [[String: Any]] = []
        for _ in 0..<5 {
            now = (try serverCall("GET", server + "/v1/alerts", token: parent)["alerts"] as? [[String: Any]]) ?? []
            if now.contains(where: { ($0["message"] as? String)?.contains("another keyboard") == true }) { break }
            sleep(4)
        }
        XCTAssertTrue(now.contains { ($0["message"] as? String)?.contains("another keyboard") == true },
                      "The parent wasn't told about words typed with another keyboard (alerts: \(now.map { $0["message"] ?? "" }))")
    }

    /// Waits for this iPhone to show up on the parent's side, then approves it, as the parent's app does.
    private func approveAsParent(server: String, token: String, linkID: String) throws {
        for _ in 0..<30 {
            let link = try serverCall("GET", "\(server)/v1/links/\(linkID)", token: token)
            if (link["link"] as? [String: Any])?["status"] as? String == "claimed" {
                _ = try serverCall("POST", "\(server)/v1/links/\(linkID)/approve", token: token)
                return
            }
            sleep(1)
        }
        XCTFail("The parent never saw this iPhone asking to link")
    }

    private func serverCall(_ method: String, _ url: String, token: String) throws -> [String: Any] {
        var req = URLRequest(url: URL(string: url)!)
        req.httpMethod = method
        req.setValue("Bearer \(token)", forHTTPHeaderField: "Authorization")
        req.setValue("application/json", forHTTPHeaderField: "Content-Type")
        if method != "GET" { req.httpBody = Data("{}".utf8) }
        var result: [String: Any] = [:]
        let done = expectation(description: url)
        URLSession.shared.dataTask(with: req) { data, _, _ in
            result = (data.flatMap { try? JSONSerialization.jsonObject(with: $0) } as? [String: Any]) ?? [:]
            done.fulfill()
        }.resume()
        wait(for: [done], timeout: 20)
        return result
    }

    // MARK: - Helpers

    @discardableResult
    private func find(_ element: XCUIElement, in host: XCUIApplication, _ what: String,
                      timeout: TimeInterval = 15) -> XCUIElement {
        if !element.waitForExistence(timeout: timeout) {
            shot("missing", host)
            let tree = host.debugDescription
            print("==== UI tree while looking for \(what) ====\n\(tree)\n==== end of UI tree ====")
            let attachment = XCTAttachment(string: tree)
            attachment.name = "UI tree: \(what)"
            attachment.lifetime = .keepAlways
            add(attachment)
            let words = host.visibleText
            print("On screen: \(words)")
            XCTFail("Couldn't find \(what). On screen: \(words)")
        }
        return element
    }

    /// Taps ReThink's Open Settings button and waits for Settings. On iOS 27 the tap is sometimes delivered
    /// and nothing opens (the button sits in a List, whose frames iOS 27 can misreport): tap the middle of its
    /// row instead, then open Settings directly. Settings then starts on its main page, which the walkthrough
    /// handles (General › Keyboard › Keyboards).
    private func openInSettings(_ button: XCUIElement) {
        button.tap()
        if settings.wait(for: .runningForeground, timeout: 10) { return }
        let cell = app.cells.containing(NSPredicate(format: "identifier == %@", button.identifier)).firstMatch
        print("Settings didn't open: button \(button.frame), row \(cell.exists ? "\(cell.frame)" : "none")")
        if app.state == .runningForeground {
            let frame = cell.exists && app.frame.contains(cell.frame) ? cell.frame : button.frame
            app.coordinate(withNormalizedOffset: .zero).withOffset(CGVector(dx: frame.midX, dy: frame.midY)).tap()
            if settings.wait(for: .runningForeground, timeout: 10) { return }
        }
        print("Opening Settings directly")
        settings.activate()
        XCTAssertTrue(settings.wait(for: .runningForeground, timeout: 20), "Settings didn't open")
    }

    /// A Settings row by its title ("Keyboards" also matches "Keyboards, 3").
    /// Buttons, cells and plain text are looked for in one search, so waiting for a row doesn't sit on
    /// one kind (while the page is still loading) when it turns out to be another.
    private func row(_ title: String, in host: XCUIApplication, prefix: Bool = false) -> XCUIElement {
        let label = prefix
            ? NSPredicate(format: "label BEGINSWITH %@", title)
            : NSPredicate(format: "label == %@ OR label BEGINSWITH %@", title, title + ",")
        let types = [XCUIElement.ElementType.button, .cell, .staticText].map { $0.rawValue } as NSArray
        let kind = NSPredicate(format: "elementType IN %@", types)
        return host.descendants(matching: .any)
            .matching(NSCompoundPredicate(andPredicateWithSubpredicates: [kind, label])).firstMatch
    }

    /// Taps a Settings row, scrolling down to it if needed. Skips the page's own title: on iOS 27.2,
    /// General › Keyboard is titled "Keyboards", the same as the row that leads to the keyboard list.
    private func tapRow(_ title: String, in host: XCUIApplication, prefix: Bool = false) {
        for attempt in 0..<7 {
            _ = row(title, in: host, prefix: prefix).waitForExistence(timeout: attempt == 0 ? 6 : 3)
            if let frame = rowFrame(title, in: host, prefix: prefix) {
                host.coordinate(withNormalizedOffset: .zero)
                    .withOffset(CGVector(dx: frame.midX, dy: frame.midY)).tap()
                return
            }
            host.swipeUp()
        }
        find(row(title, in: host, prefix: prefix), in: host, "the \(title) row", timeout: 3).tap()
    }

    /// Where the row is on screen, read in one go: the first match outside the navigation bar that is fully
    /// between the bar and the bottom of the screen, or whatever floats over the bottom of the list.
    private func rowFrame(_ title: String, in host: XCUIApplication, prefix: Bool) -> CGRect? {
        guard let snap = try? host.snapshot() else { return nil }
        let screen = snap.frame
        var barBottom: CGFloat = 0
        var bottom = screen.maxY - 20
        var matches: [CGRect] = []
        func named(_ label: String) -> Bool {
            prefix ? label.hasPrefix(title) : (label == title || label.hasPrefix(title + ","))
        }
        func walk(_ s: XCUIElementSnapshot, inBar: Bool, parent: CGRect?) {
            let bar = inBar || s.elementType == .navigationBar
            if s.elementType == .navigationBar { barBottom = max(barBottom, s.frame.maxY) }
            // A search field, tab bar or toolbar floating over the bottom of the list (Add New Keyboard on
            // iOS 27 has a search field there): a row under it isn't one to tap.
            if [.searchField, .tabBar, .toolbar].contains(s.elementType), s.frame.minY > screen.midY {
                bottom = min(bottom, s.frame.minY - 4)
            }
            // iOS 27 can put a row's text at the top of the screen while the row itself is further down:
            // only a frame inside its parent's is where the row really is.
            let inParent = parent.map { $0.insetBy(dx: -2, dy: -2).contains(s.frame) } ?? true
            if !bar, inParent, [.cell, .button, .staticText].contains(s.elementType), named(s.label), s.frame.height > 0 {
                matches.append(s.frame)
            }
            s.children.forEach { walk($0, inBar: bar, parent: s.frame.isEmpty ? parent : s.frame) }
        }
        walk(snap, inBar: false, parent: nil)
        return matches.first { $0.minY >= barBottom && $0.maxY <= bottom }
    }

    private func turnOn(_ toggle: XCUIElement) {
        if toggle.value as? String == "1" { return }
        toggle.tap()
        if toggle.value as? String != "1" {
            // SwiftUI rows: the switch itself sits at the right-hand end.
            toggle.coordinate(withNormalizedOffset: CGVector(dx: 0.93, dy: 0.5)).tap()
        }
        XCTAssertEqual(toggle.value as? String, "1", "\(toggle.label) didn't turn on")
    }

    /// A text view or text field, found in one search (looking for a text view first cost 10 seconds
    /// wherever the box turned out to be a text field: Messages on iOS 27, whose text box is a text view
    /// up to iOS 26).
    private func textBox(in host: XCUIApplication, labelled label: String) -> XCUIElement {
        let box = textBoxQuery(in: host, labelled: label)
        if box.waitForExistence(timeout: 10) { return box }
        let any = host.textViews.firstMatch.exists ? host.textViews.firstMatch : host.textFields.firstMatch
        return find(any, in: host, "a text box (\(label))")
    }

    /// The text view or text field with this identifier, label or placeholder, without waiting for it.
    private func textBoxQuery(in host: XCUIApplication, labelled label: String) -> XCUIElement {
        let types = [XCUIElement.ElementType.textView, .textField].map { $0.rawValue } as NSArray
        let match = NSPredicate(format: "elementType IN %@ AND (identifier == %@ OR label == %@ OR placeholderValue == %@)",
                                types, label, label, label)
        return host.descendants(matching: .any).matching(match).firstMatch
    }

    /// Only turns the ReThink keyboard on, in Settings, for tests of the keyboard by itself (no server, no link).
    func testTurnOnKeyboard() throws {
        // Settings lists the keyboard once its app has been opened.
        app.launchArguments = ["-keyboardGallery"]
        app.launch()
        XCTAssertTrue(app.buttons["gallery.hide"].waitForExistence(timeout: 30), "ReThink didn't open")
        sleep(3)
        settings.terminate()
        settings.launch()
        addKeyboard()
        allowFullAccess()
        shot("keyboard-settings", settings)
    }

    /// From Settings' main page: General › Keyboard › Keyboards › Add New Keyboard.
    private func addKeyboard() {
        find(settings.buttons["com.apple.settings.general"], in: settings, "General in Settings").tap()
        tapRow("Keyboard", in: settings)
        tapRow("Keyboards", in: settings)
        shot("keyboards-list", settings)
        tapRow("Add New Keyboard", in: settings, prefix: true)
        tapRow("ReThink", in: settings, prefix: true)
        sleep(1)
        tapRow("ReThink", in: settings, prefix: true)
    }

    private func allowFullAccess() {
        turnOn(find(settings.switches["Allow Full Access"], in: settings, "the Allow Full Access switch"))
        let allow = settings.alerts.buttons["Allow"]
        if allow.waitForExistence(timeout: 6) { allow.tap() }
        sleep(1)
    }

    private func key(_ id: String, in host: XCUIApplication) -> XCUIElement {
        host.descendants(matching: .any)[id]
    }

    private func banner(in host: XCUIApplication) -> XCUIElement {
        key("rethink.banner.title", in: host)
    }

    /// Switches to the ReThink keyboard with the globe key if another keyboard is showing.
    private func useReThinkKeyboard(in host: XCUIApplication) {
        let log = host.switchToReThinkKeyboard()
        print("Switching to ReThink: \(log)")
        _ = find(key("rethink.key.q", in: host), in: host, "the ReThink keyboard (\(log))", timeout: 2)
    }

    /// Types with the ReThink keys. The warning can appear part-way through and, when iOS keeps the keyboard
    /// short, it covers the top rows: like a child carrying on, the test photographs it, taps Hide and goes on.
    private func type(_ text: String, in host: XCUIApplication) {
        // Keys are tapped where they are, without searching the screen for each one first.
        let keys = KeyTapper(host)
        for ch in text {
            let hide = key("rethink.banner.hide", in: host)
            if hide.exists && hide.isHittable {
                if !sawWarning { shot("warning-while-typing", host) }
                sawWarning = true
                sleep(1) // the warning ignores taps for its first moment
                if hide.exists && hide.isHittable { hide.tap() }
                sleep(1)
            }
            let id = ch == " " ? "rethink.key.space" : "rethink.key." + String(ch).lowercased()
            if !keys.tap(id) { tapKeyboardElement(id, in: host) }
        }
    }

    private func tapKeyboardElement(_ id: String, in host: XCUIApplication) {
        find(key(id, in: host), in: host, "keyboard element \(id)", timeout: 5).tap()
    }

    private func dismissKeyboardTips(_ host: XCUIApplication) {
        for title in ["Continue", "Not Now"] where host.buttons[title].exists {
            host.buttons[title].tap()
        }
    }

    private func dismissSheets(_ host: XCUIApplication) {
        for title in ["Continue", "Not Now", "OK", "Close", "Cancel"] {
            let button = host.buttons[title]
            if button.exists && button.isHittable { button.tap() }
        }
        for alert in host.alerts.allElementsBoundByIndex {
            alert.buttons.firstMatch.tap()
        }
    }

    private func shot(_ name: String, _ host: XCUIApplication) {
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
