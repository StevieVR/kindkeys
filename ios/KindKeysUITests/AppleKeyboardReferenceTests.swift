import XCTest

/// Photographs Apple's own keyboard on this simulator and writes down every key's label and frame,
/// so the ReThink keyboard can be matched to it exactly. Runs in Messages before ReThink is turned on.
/// Output goes to TEST_RUNNER_RETHINK_SHOTS/reference; TEST_RUNNER_RETHINK_REFERENCE_TAG names the run
/// (e.g. light or dark).
final class AppleKeyboardReferenceTests: XCTestCase {
    private let env = ProcessInfo.processInfo.environment
    private let messages = XCUIApplication(bundleIdentifier: "com.apple.MobileSMS")
    private var report = ""

    override func setUp() {
        continueAfterFailure = true
    }

    func testAppleKeyboardReference() throws {
        let tag = env["RETHINK_REFERENCE_TAG"] ?? "light"
        messages.launch()
        sleep(2)
        // Messages' first-launch screens.
        for title in ["Continue", "Not Now", "OK", "Close"] where messages.buttons[title].exists {
            messages.buttons[title].tap()
            sleep(1)
        }
        var body = messages.descendants(matching: .any)["messageBodyField"]
        if !body.waitForExistence(timeout: 5) {
            let chat = messages.cells.firstMatch
            XCTAssertTrue(chat.waitForExistence(timeout: 10), "No chat in Messages")
            chat.tap()
        }
        if !body.waitForExistence(timeout: 8) {
            body = messages.textViews.count > 0 ? messages.textViews.firstMatch : messages.textFields.firstMatch
        }
        guard body.waitForExistence(timeout: 5) else {
            save(Data(messages.debugDescription.utf8), "\(tag)-messages-tree.txt")
            XCTFail("No message box in Messages")
            return
        }
        body.tap()
        let keyboard = messages.keyboards.firstMatch
        XCTAssertTrue(keyboard.waitForExistence(timeout: 10), "Apple's keyboard didn't appear")
        for title in ["Continue", "Not Now"] where messages.buttons[title].exists { messages.buttons[title].tap() }
        sleep(1)

        capture("\(tag)-1-shift", keyboard)
        tap(["h", "H"], in: keyboard)
        capture("\(tag)-2-letters", keyboard)
        tap(["more", "numbers", "123"], in: keyboard)
        capture("\(tag)-3-numbers", keyboard)
        tap(["more", "symbols", "#+="], in: keyboard)
        capture("\(tag)-4-symbols", keyboard)
        tap(["more", "letters", "ABC"], in: keyboard)
        tap(["delete", "Delete"], in: keyboard)
        sleep(1)

        // Messages with nothing typed (send greyed out) and with a message typed.
        capture("\(tag)-messages-empty", keyboard)
        body.typeText(GalleryBoxes.message)
        sleep(1)
        capture("\(tag)-messages-typed", keyboard)
        body.typeText(String(repeating: XCUIKeyboardKey.delete.rawValue, count: 30))
        sleep(1)
        save(Data(report.utf8), "\(tag)-keys.txt")
    }

    /// Apple's keyboard on every kind of return key and keyboard type (the app's test screen).
    func testAppleKeyboardGallery() throws {
        let tag = env["RETHINK_REFERENCE_TAG"] ?? "light"
        let app = XCUIApplication()
        app.launchArguments = ["-keyboardGallery"]
        app.launch()
        for name in GalleryBoxes.names {
            let field = app.textFields["gallery.\(name)"]
            guard field.waitForExistence(timeout: 10) else {
                report += "!! no box \(name)\n"
                continue
            }
            field.tap()
            let keyboard = app.keyboards.firstMatch
            _ = keyboard.waitForExistence(timeout: 8)
            for title in ["Continue", "Not Now"] where app.buttons[title].exists { app.buttons[title].tap() }
            sleep(1)
            capture("\(tag)-gallery-\(name)", keyboard, in: app)
            // Typing and searching, with something typed.
            if let text = GalleryBoxes.typed[name] {
                field.typeText(text)
                sleep(1)
                capture("\(tag)-gallery-\(name)-typed", keyboard, in: app)
                if name == "default" {
                    // Special characters: the accents under e (top row) and a (middle row).
                    for letter in ["e", "a"] {
                        let key = keyboard.keys.matching(NSPredicate(format: "label ==[c] %@", letter)).firstMatch
                        holdForScreenshot(key, name: "\(tag)-accents-\(letter)")
                    }
                }
                field.typeText(String(repeating: XCUIKeyboardKey.delete.rawValue, count: 30))
                sleep(1)
            }
        }

        // Bright stripes behind the keyboard: how much of them comes through.
        app.terminate()
        app.launchArguments = ["-keyboardGallery", "-stripes"]
        app.launch()
        let box = app.textFields["gallery.default"]
        if box.waitForExistence(timeout: 10) {
            box.tap()
            let keyboard = app.keyboards.firstMatch
            _ = keyboard.waitForExistence(timeout: 8)
            sleep(1)
            capture("\(tag)-stripes", keyboard, in: app)

            // The emoji keyboard: the smiley in the bar under the keys, then back to the letters.
            let emoji = app.buttons.matching(NSPredicate(format: "label IN %@", ["Emoji", "emoji", "Next keyboard"])).firstMatch
            report += "emoji button: \(emoji.exists ? "\(emoji.label) \(emoji.frame)" : "not found, tapping the bar")\n"
            if emoji.exists && emoji.isHittable {
                emoji.tap()
            } else {
                app.coordinate(withNormalizedOffset: .zero).withOffset(CGVector(dx: 42, dy: 833)).tap()
            }
            sleep(2)
            capture("\(tag)-emoji", keyboard, in: app)
            let abc = app.buttons.matching(NSPredicate(format: "label IN %@", ["ABC", "Next keyboard", "letters"])).firstMatch
            report += "back button: \(abc.exists ? "\(abc.label) \(abc.frame)" : "not found, tapping the bar")\n"
            if abc.exists && abc.isHittable {
                abc.tap()
            } else {
                app.coordinate(withNormalizedOffset: .zero).withOffset(CGVector(dx: 42, dy: 833)).tap()
            }
            sleep(1)
            report += "letters back: \(keyboard.keys["q"].exists || keyboard.keys["Q"].exists)\n"
        }
        save(Data(report.utf8), "\(tag)-gallery-keys.txt")
    }

    /// Which boxes Apple's keyboard has its suggestion bar in: reference/<tag>-bar-*.png.
    func testAppleBars() throws {
        let tag = env["RETHINK_REFERENCE_TAG"] ?? "light"
        guard tag == "light" else { return } // the same boxes get it in both looks
        let app = XCUIApplication()
        app.launchArguments = ["-keyboardGallery", "-keyboardBars"]
        app.launch()
        for name in GalleryBoxes.bars.map(\.name) {
            let box = app.descendants(matching: .any)["gallery.\(name)"].firstMatch
            guard box.waitForExistence(timeout: 10) else { report += "!! no box \(name)\n"; continue }
            box.tap()
            _ = app.keyboards.firstMatch.waitForExistence(timeout: 8)
            for title in ["Continue", "Not Now"] where app.buttons[title].exists { app.buttons[title].tap() }
            sleep(1)
            capture("\(tag)-bar-\(name)", app.keyboards.firstMatch, in: app)
        }
        save(Data(report.utf8), "\(tag)-bars.txt")
    }

    /// What only shows while typing: the line Apple's keyboard draws behind a swiping finger, the letter that pops up over
    /// a held key, and the suggestion bar's words in boxes set up in different ways (reference/<tag>-typed-*.png). The
    /// line and the pop-ups are gone before a test can take a picture: they're in the film (apple-<tag>.mp4).
    func testAppleTyping() throws {
        let tag = env["RETHINK_REFERENCE_TAG"] ?? "light"
        let app = XCUIApplication()
        app.launchArguments = ["-keyboardGallery", "-keyboardBars"]
        app.launch()
        let box = app.textFields["gallery.plain"]
        guard box.waitForExistence(timeout: 10) else { return }
        box.tap()
        let keyboard = app.keyboards.firstMatch
        _ = keyboard.waitForExistence(timeout: 8)
        for title in ["Continue", "Not Now"] where app.buttons[title].exists { app.buttons[title].tap() }
        sleep(1)
        var places = [Character: CGPoint]()
        for c in "abcdefghijklmnopqrstuvwxyz" {
            let key = keyboard.keys.matching(NSPredicate(format: "label ==[c] %@", String(c))).firstMatch
            if key.exists { places[c] = CGPoint(x: key.frame.midX, y: key.frame.midY) }
        }
        func swipe(_ word: String) { _ = Finger.move(along: word.compactMap { places[$0] }, seconds: 0.18 * Double(word.count)); usleep(600_000) }
        swipe("hello")
        swipe("how")
        report += "swiped: '\(box.value as? String ?? "")'\n"
        keyboard.keys["delete"].firstMatch.tap()
        sleep(1)
        report += "after delete: '\(box.value as? String ?? "")'\n"
        let loop = "poiuytrewqasdfghjklmnbvcxzasdfghjkl".compactMap { places[$0] }
        _ = Finger.move(along: loop + loop, seconds: 5)
        sleep(1)

        // Held keys that have no accents to offer, at both edges and in the middle; the first with capitals on.
        let origin = app.coordinate(withNormalizedOffset: .zero)
        func at(_ c: Character) -> XCUICoordinate? { places[c].map { origin.withOffset(CGVector(dx: $0.x, dy: $0.y)) } }
        app.textFields["gallery.spell-off"].tap()
        sleep(1)
        for c in "qphv" { at(c)?.press(forDuration: 1.2) }

        for name in ["correct-off", "spell-off", "code", "ascii", "email-name"] {
            app.textFields["gallery.\(name)"].tap()
            sleep(1)
            for c in "helo" { at(c)?.tap() }
            sleep(1)
            save(XCUIScreen.main.screenshot().pngRepresentation, "\(tag)-typed-\(name).png")
        }
        save(Data(report.utf8), "\(tag)-typing.txt")
    }

    private func tap(_ labels: [String], in keyboard: XCUIElement) {
        for label in labels {
            let match = keyboard.descendants(matching: .any).matching(NSPredicate(format: "label == %@", label)).firstMatch
            if match.exists && match.isHittable {
                match.tap()
                sleep(1)
                return
            }
        }
        report += "!! couldn't tap any of \(labels)\n"
    }

    private func capture(_ name: String, _ keyboard: XCUIElement, in host: XCUIApplication? = nil) {
        let shot = XCUIScreen.main.screenshot()
        save(shot.pngRepresentation, "\(name).png")
        report += "=== \(name): screen \((host ?? messages).windows.firstMatch.frame), keyboard \(keyboard.frame)\n"
        if let snap = try? keyboard.snapshot() { dump(snap, 0) }
    }

    private func dump(_ s: XCUIElementSnapshot, _ depth: Int) {
        let kind = s.elementType == .key ? "key" : s.elementType == .button ? "button" : "type\(s.elementType.rawValue)"
        if s.elementType == .key || s.elementType == .button || !s.label.isEmpty || !s.identifier.isEmpty {
            let f = s.frame
            report += String(repeating: "  ", count: depth)
                + "\(kind) '\(s.label)' id='\(s.identifier)' value='\(String(describing: s.value ?? ""))' "
                + String(format: "x=%.2f y=%.2f w=%.2f h=%.2f\n", f.minX, f.minY, f.width, f.height)
        }
        for child in s.children { dump(child, depth + 1) }
    }

    private func save(_ data: Data, _ file: String) {
        let attachment = XCTAttachment(data: data, uniformTypeIdentifier: file.hasSuffix(".png") ? "public.png" : "public.plain-text")
        attachment.name = file
        attachment.lifetime = .keepAlways
        add(attachment)
        guard let dir = env["RETHINK_SHOTS"] else { return }
        let url = URL(fileURLWithPath: dir, isDirectory: true).appendingPathComponent("reference", isDirectory: true)
        try? FileManager.default.createDirectory(at: url, withIntermediateDirectories: true)
        try? data.write(to: url.appendingPathComponent(file))
    }
}
