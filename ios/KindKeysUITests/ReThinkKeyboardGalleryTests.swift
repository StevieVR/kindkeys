import XCTest

/// The boxes on the app's keyboard test screen (KeyboardGalleryView), in order.
enum GalleryBoxes {
    static let names = ["default", "send", "search", "go", "done", "next",
                        "join", "route", "continue", "emergency", "twitter", "numbers"]
    /// The boxes of "-keyboardBars", and whether Apple's keyboard has its suggestion bar there. nil: iOS always puts its
    /// own keyboard up (passwords, the boxes beside a password that a name to sign in with goes in, plain letters and number pads).
    static let bars: [(name: String, bar: Bool?)] = [
        ("plain", true), ("correct-off", true), ("spell-off", true), ("both-off", false), ("web-off", false), ("email-off", false),
        ("search-off", false), ("inline-off", true), ("username", nil), ("email-name", true), ("person", nil), ("password", nil),
        ("password-shown", nil), ("code", true), ("ascii", nil), ("number-pad", nil), ("decimal", nil),
    ]
    /// Typed into these boxes for the "something typed" shots (typing and searching).
    static let typed = ["default": "Hello there", "search": "Pizza near me"]
    /// Typed in Messages.
    static let message = "See you soon"
}

/// ReThink's keyboard on the same boxes Apple's keyboard was photographed on, for side-by-side
/// comparison. Runs after ReThinkFlowTests has turned the keyboard on. Screenshots go to
/// TEST_RUNNER_RETHINK_SHOTS/reference, named like Apple's: rethink-<tag>-1-shift.png …,
/// rethink-<tag>-gallery-<box>.png, -typed, -emoji, -stripes, -messages-empty/-typed; accent pickers
/// in TEST_RUNNER_RETHINK_SHOTS/hold.
final class ReThinkKeyboardGalleryTests: XCTestCase {
    private let env = ProcessInfo.processInfo.environment
    private var report = ""

    override func setUp() {
        continueAfterFailure = true
    }

    func testReThinkKeyboardGallery() throws {
        let tag = env["RETHINK_REFERENCE_TAG"] ?? "light"
        let app = XCUIApplication()
        app.launchArguments = ["-keyboardGallery"]
        app.launch()
        let space = app.rethink("rethink.key.space")

        // The four pages, as on Apple's reference shots: shift on, lowercase letters, 123, #+=.
        let first = app.textFields["gallery.default"]
        XCTAssertTrue(first.waitForExistence(timeout: 10))
        first.tap()
        report += "switch: \(app.switchToReThinkKeyboard())\n"
        XCTAssertTrue(space.waitForExistence(timeout: 6), "ReThink keyboard not showing")
        sleep(1)
        capture("rethink-\(tag)-1-shift", app)
        tap("rethink.key.h", app)
        capture("rethink-\(tag)-2-letters", app)
        tap("rethink.key.numbers", app)
        capture("rethink-\(tag)-3-numbers", app)
        tap("rethink.key.symbols", app)
        capture("rethink-\(tag)-4-symbols", app)
        tap("rethink.key.letters", app)
        tap("rethink.key.delete", app)

        for name in GalleryBoxes.names {
            let field = app.textFields["gallery.\(name)"]
            guard field.waitForExistence(timeout: 10) else { continue }
            field.tap()
            // The web-address keyboard ("go") has no space bar, so the return key is checked too.
            XCTAssertTrue(space.waitForExistence(timeout: 6) || app.rethink("rethink.key.return").exists
                          || app.rethink("rethink.key.letters").exists,
                          "ReThink keyboard not showing on \(name)")
            sleep(1)
            capture("rethink-\(tag)-gallery-\(name)", app)
            if name == "numbers" {
                XCTAssertTrue(app.rethink("rethink.key.letters").exists, "The numbers box didn't open on the numbers")
            }
            // Typing and searching, with something typed.
            if let text = GalleryBoxes.typed[name] {
                typeKeys(text, app)
                capture("rethink-\(tag)-gallery-\(name)-typed", app)
                if name == "default" {
                    // Special characters: the accents under e (top row) and a (middle row).
                    for letter in ["e", "a"] {
                        holdForScreenshot(app.rethink("rethink.key.\(letter)"), name: "rethink-\(tag)-accents-\(letter)")
                    }
                    clearText(app)
                    // The suggestion bar sits in iOS's strip above the keyboard's view: check taps there
                    // get through, and that autocorrect fixes a misspelt word on space.
                    typeKeys("helo", app)
                    capture("rethink-\(tag)-autocorrect-before", app)
                    let slot = app.rethink("rethink.suggestion.0")
                    report += "suggestions: " + (0..<3).map { i -> String in
                        let s = app.rethink("rethink.suggestion.\(i)")
                        return s.exists ? "'\(s.label)' \(s.frame)" : "-"
                    }.joined(separator: ", ") + "\n"
                    tap("rethink.key.space", app)
                    report += "autocorrect: 'helo' + space -> '\(field.value as? String ?? "")'\n"
                    capture("rethink-\(tag)-autocorrect-after", app)
                    clearText(app)
                    typeKeys("Hello ther", app)
                    let before = field.value as? String ?? ""
                    if slot.exists {
                        slot.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.5)).tap()
                        sleep(1)
                    }
                    let after = field.value as? String ?? ""
                    report += "tapped suggestion 0: '\(before)' -> '\(after)'\n"
                    // The word as typed, kept, and a space after it.
                    if #available(iOS 26, *) { XCTAssertEqual(after, before + " ", "A tap on a suggestion didn't pick it") }
                    capture("rethink-\(tag)-suggestion-tapped", app)
                }
                clearText(app)
            }
        }
        // The warning, on a box that already holds a hurtful message.
        app.textFields["gallery.warning"].tap()
        _ = app.rethink("rethink.banner.title").waitForExistence(timeout: 6)
        sleep(1)
        capture("rethink-\(tag)-warning", app)

        // Keys held down (f in the middle row, q in the top row, delete), to compare the pop-ups and
        // pressed colours with a screen recording of Apple's keyboard. Typing "h" first turns shift off.
        app.terminate()
        app.launchArguments = ["-keyboardGallery", "-holdKeys", "f,q,delete"]
        app.launch()
        let box = app.textFields["gallery.default"]
        if box.waitForExistence(timeout: 10) {
            box.tap()
            if !space.waitForExistence(timeout: 4) { report += "switch: \(app.switchToReThinkKeyboard())\n" }
            tap("rethink.key.h", app)
            app.buttons["gallery.hide"].tap()
            sleep(1)
            box.tap()
            _ = space.waitForExistence(timeout: 6)
            sleep(1)
            capture("rethink-\(tag)-held", app)
        }

        // The emoji page. iOS 26+ has no key for it on a third-party keyboard (Apple's smiley sits in
        // iOS's own bar, where other keyboards get the globe), so the test build opens it directly.
        app.terminate()
        app.launchArguments = ["-keyboardGallery", "-showEmoji"]
        app.launch()
        if box.waitForExistence(timeout: 10) {
            box.tap()
            _ = app.rethink("rethink.emoji").waitForExistence(timeout: 6)
            sleep(1)
            capture("rethink-\(tag)-emoji", app)
        }

        // Bright stripes behind the keyboard: how much of them comes through.
        app.terminate()
        app.launchArguments = ["-keyboardGallery", "-stripes"]
        app.launch()
        if box.waitForExistence(timeout: 10) {
            box.tap()
            _ = space.waitForExistence(timeout: 6)
            sleep(1)
            capture("rethink-\(tag)-stripes", app)
        }

        // Messages with nothing typed (send greyed out) and with a message typed.
        let messages = XCUIApplication(bundleIdentifier: "com.apple.MobileSMS")
        messages.launch()
        sleep(2)
        for title in ["Continue", "Not Now", "OK", "Close"] where messages.buttons[title].exists {
            messages.buttons[title].tap()
        }
        var body = messages.descendants(matching: .any)["messageBodyField"]
        if !body.waitForExistence(timeout: 4), messages.cells.firstMatch.waitForExistence(timeout: 8) {
            messages.cells.firstMatch.tap()
        }
        if !body.waitForExistence(timeout: 8) {
            body = messages.textViews.count > 0 ? messages.textViews.firstMatch : messages.textFields.firstMatch
        }
        if !body.exists {
            save(XCUIScreen.main.screenshot().pngRepresentation, "rethink-\(tag)-messages-missing.png")
            save(Data(messages.debugDescription.utf8), "rethink-\(tag)-messages-tree.txt")
        }
        if body.waitForExistence(timeout: 5) {
            body.tap()
            report += "switch (Messages): \(messages.switchToReThinkKeyboard())\n"
            sleep(1)
            capture("rethink-\(tag)-messages-empty", messages)
            typeKeys(GalleryBoxes.message, messages)
            capture("rethink-\(tag)-messages-typed", messages)
            clearText(messages)
        } else {
            report += "!! no message box in Messages\n"
        }
        save(Data(report.utf8), "rethink-\(tag)-keys.txt")
    }

    /// Types with ReThink's keys (the keyboard capitalises the first letter itself), tapping each key where
    /// it is rather than searching the screen for it first.
    private func typeKeys(_ text: String, _ host: XCUIApplication) {
        let keys = KeyTapper(host)
        for ch in text {
            let id = ch == " " ? "rethink.key.space" : "rethink.key." + String(ch).lowercased()
            if !keys.tap(id) { report += "!! no \(id)\n" }
        }
        typed += text.count
        sleep(1)
    }

    /// Characters typed since the box was last emptied, so delete is held only as long as needed.
    private var typed = 0

    /// Holds delete until the box is empty: the first character goes at once, then one every 0.1s after
    /// half a second (ReThink's delete repeat), plus some to spare. Autocorrect can lengthen a word, so
    /// there's always at least a second and a half.
    private func clearText(_ host: XCUIApplication) {
        let delete = host.rethink("rethink.key.delete")
        let hold = min(3.5, 1.5 + 0.1 * Double(typed))
        if delete.waitForExistence(timeout: 3) { delete.press(forDuration: hold) }
        typed = 0
        usleep(500_000)
    }

    /// The keyboard's height: as tall as Apple's (254pt on iOS 26+) from the first time it's up, taller while a warning
    /// shows with every key still in view, and back; then a top-row key's pop-up in the room above the keys, and the
    /// suggestion bar in it. Output: heights/*.png and heights.txt.
    func testHeight() throws {
        let app = XCUIApplication()
        app.launchArguments = ["-keyboardGallery"]
        app.launch()
        let plain = app.textFields["gallery.default"]
        XCTAssertTrue(plain.waitForExistence(timeout: 10))
        plain.tap()
        report += "switch: \(app.switchToReThinkKeyboard())\n"

        func record(_ step: String, tall: ClosedRange<CGFloat>?) {
            sleep(2)
            var line = "\(step):"
            for id in ["rethink.keyboard", "rethink.key.q", "rethink.key.space", "rethink.banner.title"] {
                let e = app.rethink(id)
                line += " \(id.replacingOccurrences(of: "rethink.", with: "")) " + (e.exists ? "\(e.frame)" : "-")
            }
            // The whole of it in the picture, with any empty strip iOS has left above it (HostStrip): 329pt, as Apple's is.
            let screen = XCUIScreen.main.screenshot()
            let height = KeyboardPicture.height(above: app.rethink("rethink.key.q").frame, in: screen.image)
            let right = tall?.contains(height) ?? true
            report += (right ? "ok   " : "!!   ") + line + ", \(height)pt in the picture\n"
            if #available(iOS 26, *) { XCTAssertTrue(right, "\(step): \(height)pt tall") }
            save(screen.pngRepresentation, "\(step).png", folder: "heights")
        }
        record("1-open", tall: 327...330)
        app.textFields["gallery.warning"].tap()
        record("2-warning", tall: nil)
        let title = app.rethink("rethink.banner.title"), q = app.rethink("rethink.key.q")
        XCTAssertTrue(title.exists && title.frame.maxY < q.frame.minY, "the warning covers the keys")
        plain.tap()
        record("3-back", tall: 327...330)
        app.buttons["gallery.hide"].tap()
        sleep(1)
        plain.tap()
        record("4-reopen", tall: 327...330)
        app.textFields["gallery.send"].tap()
        record("5-other-box", tall: 327...330)
        typeKeys("Hello ther", app)
        record("6-suggestions", tall: 327...330)
        report += "suggestions: " + (0..<3).map { i -> String in
            let word = app.rethink("rethink.suggestion.\(i)")
            return word.exists ? "'\(word.label)' \(word.frame)" : "-"
        }.joined(separator: ", ") + "\n"

        app.terminate()
        app.launchArguments = ["-keyboardGallery", "-holdKeys", "q,t,p"]
        app.launch()
        if plain.waitForExistence(timeout: 10) {
            plain.tap()
            _ = q.waitForExistence(timeout: 6)
            record("7-pop-ups", tall: 327...330)
        }
        save(Data(report.utf8), "heights.txt", folder: "heights")
    }

    /// The suggestion bar is where Apple's keyboard has one, and only there: with it the keyboard is 254pt tall, without
    /// it 226, as Apple's is (or 17 less, see HostStrip). Output: bars/*.png and bars.txt, to set against Apple's (AppleKeyboardReferenceTests).
    func testSuggestionBoxes() throws {
        let app = XCUIApplication()
        app.launchArguments = ["-keyboardGallery", "-keyboardBars"]
        app.launch()
        let first = app.textFields["gallery.plain"]
        XCTAssertTrue(first.waitForExistence(timeout: 10))
        first.tap()
        report += "switch: \(app.switchToReThinkKeyboard())\n"
        for (name, wanted) in GalleryBoxes.bars {
            let box = app.descendants(matching: .any)["gallery.\(name)"].firstMatch
            guard box.waitForExistence(timeout: 10) else { report += "!!   no box \(name)\n"; continue }
            box.tap()
            sleep(1)
            let keyboard = app.rethink("rethink.keyboard")
            let bar = app.rethink("rethink.suggestion.0").exists
            let height = keyboard.exists ? keyboard.frame.height : 0
            // 17pt less when iOS has left Apple's empty strip above it (HostStrip): the boxes in between had Apple's up.
            let tall: CGFloat = bar ? 254 : 226
            let right = keyboard.exists ? bar == wanted && min(abs(height - tall), abs(height - tall + 17)) < 1.5 : wanted == nil
            report += "\(right ? "ok  " : "!!  ") \(name): " + (keyboard.exists ? "\(bar ? "bar" : "no bar"), \(Int(height))pt" : "Apple's keyboard") + "\n"
            if #available(iOS 26, *) { XCTAssertTrue(right, "\(name): bar \(bar), \(height)pt") }
            save(XCUIScreen.main.screenshot().pngRepresentation, "\(name).png", folder: "bars")
        }
        save(Data(report.utf8), "bars.txt", folder: "bars")
    }

    /// Leaving ReThink for Apple's emoji keyboard and coming back. On iOS 26+ the only way to emoji from
    /// a third-party keyboard is iOS's globe, so this checks where a child ends up: (1) a single tap on the
    /// globe, (2) Emoji picked from the globe's list, then Apple's ABC key. Output: emoji-return/*.png and
    /// emoji-return.txt, with "back on ReThink: yes/no" after each step.
    func testEmojiRoundTrip() throws {
        let app = XCUIApplication()
        app.launchArguments = ["-keyboardGallery"]
        app.launch()
        let space = app.rethink("rethink.key.space")
        let springboard = XCUIApplication(bundleIdentifier: "com.apple.springboard")
        let box = app.textFields["gallery.default"]
        XCTAssertTrue(box.waitForExistence(timeout: 10))
        box.tap()
        report += "switch: \(app.switchToReThinkKeyboard())\n"
        XCTAssertTrue(space.waitForExistence(timeout: 6), "ReThink keyboard not showing")

        func shot(_ step: String) {
            sleep(1)
            save(XCUIScreen.main.screenshot().pngRepresentation, "\(step).png", folder: "emoji-return")
        }
        /// Which keyboard is up: ReThink, Apple's emoji keyboard, or Apple's letters.
        func which() -> String {
            if space.waitForExistence(timeout: 3) { return "ReThink" }
            if app.keys["Q"].exists || app.keys["q"].exists { return "Apple's letters" }
            if app.buttons.matching(NSPredicate(format: "label CONTAINS[c] 'recent' OR label CONTAINS[c] 'smileys'")).count > 0 {
                return "Apple's emoji"
            }
            return "something else"
        }
        /// The keyboard's buttons and keys, for working out what to tap on Apple's emoji keyboard.
        func dumpButtons(_ step: String) {
            var out = ""
            if let snap = try? app.snapshot() {
                func walk(_ s: XCUIElementSnapshot) {
                    if (s.elementType == .button || s.elementType == .key) && s.frame.minY > 500 {
                        out += "  \(s.elementType == .key ? "key" : "button") '\(s.label)' id='\(s.identifier)' \(s.frame)\n"
                    }
                    s.children.forEach(walk)
                }
                walk(snap)
            }
            report += "--- \(step) buttons:\n" + out
        }
        /// The ABC key on Apple's emoji keyboard, under whichever name iOS gives it.
        func abcKey() -> XCUIElement? {
            let names = NSPredicate(format: "label ==[c] 'ABC' OR label CONTAINS[c] 'alphabet' OR label ==[c] 'letters' OR label ==[c] 'more, letters' OR identifier ==[c] 'more'")
            for q in [app.keys.matching(names), app.buttons.matching(names)] where q.firstMatch.exists {
                return q.firstMatch
            }
            return nil
        }
        /// Gets back onto ReThink for the next part, with the test's own switching.
        func backToReThink() {
            if !space.exists { report += "  (switching back: \(app.switchToReThinkKeyboard()))\n" }
        }

        // 1. One tap on the globe in iOS's bar.
        let globe = app.buttons["Next keyboard"].firstMatch
        report += "globe: \(globe.exists ? "\(globe.frame) value '\(globe.value ?? "")'" : "not found")\n"
        shot("0-rethink")
        if globe.exists {
            globe.tap()
            sleep(1)
            report += "1. one tap on the globe -> \(which())\n"
            shot("1-globe-tapped")
            dumpButtons("after one globe tap")
            if let abc = abcKey() {
                abc.tap()
                sleep(1)
                report += "1b. ABC -> \(which())\n"
                shot("1b-abc")
            }
        }
        backToReThink()

        // 2. Hold the globe and pick Emoji from iOS's list, then Apple's ABC key.
        if globe.waitForExistence(timeout: 3) {
            globe.press(forDuration: 1.3)
            sleep(1)
            shot("2-list")
            var listed = [String]()
            for host in [app, springboard] {
                if let snap = try? host.snapshot() {
                    func walk(_ s: XCUIElementSnapshot) {
                        if s.elementType == .cell || s.elementType == .button || s.elementType == .staticText,
                           ["Emoji", "English", "ReThink"].contains(where: { s.label.hasPrefix($0) }) {
                            listed.append(s.label)
                        }
                        s.children.forEach(walk)
                    }
                    walk(snap)
                }
            }
            report += "list: \(listed)\n"
            let named = NSPredicate(format: "label ==[c] 'Emoji' OR label BEGINSWITH[c] 'Emoji,'")
            var item = app.descendants(matching: .any).matching(named).firstMatch
            if !item.waitForExistence(timeout: 2) { item = springboard.descendants(matching: .any).matching(named).firstMatch }
            if item.waitForExistence(timeout: 2) {
                item.tap()
                sleep(1)
                report += "2. Emoji from the list -> \(which())\n"
                shot("3-apple-emoji")
                dumpButtons("Apple's emoji keyboard")
                if let abc = abcKey() {
                    report += "ABC key: '\(abc.label)' \(abc.frame)\n"
                    abc.tap()
                    sleep(1)
                    report += "2b. ABC -> \(which())\n"
                    shot("4-after-abc")
                } else {
                    report += "!! no ABC key found on Apple's emoji keyboard\n"
                    save(Data(app.debugDescription.utf8), "emoji-tree.txt", folder: "emoji-return")
                }
            } else {
                report += "!! no Emoji in the list\n"
                globe.tap()
            }
        }
        save(Data(report.utf8), "emoji-return.txt", folder: "emoji-return")
    }

    /// iOS lets a child switch from ReThink to another keyboard with the globe, and ReThink can't switch
    /// itself back. Words typed with Apple's keyboard should be spotted when ReThink comes back to the box
    /// ("typed with another keyboard" in keyboard.log). The keyboard's log also shows what it can see as it
    /// goes away each way (put away, one tap on the globe, the globe's list, the app going to the
    /// background), with the times of each step in switching/switching.txt to match them up.
    func testSwitchingAway() throws {
        let app = XCUIApplication()
        app.launchArguments = ["-keyboardGallery"]
        app.launch()
        let space = app.rethink("rethink.key.space")
        let box = app.textFields["gallery.default"]
        XCTAssertTrue(box.waitForExistence(timeout: 10))
        box.tap()
        report += "switch: \(app.switchToReThinkKeyboard())\n"
        XCTAssertTrue(space.waitForExistence(timeout: 6), "ReThink keyboard not showing")
        let clock = DateFormatter()
        clock.dateFormat = "HH:mm:ss.SSS"
        func mark(_ step: String) {
            report += "\(clock.string(from: Date())) \(step)\n"
            print("STEP \(step)")
        }
        func shot(_ name: String) {
            save(XCUIScreen.main.screenshot().pngRepresentation, "\(name).png", folder: "switching")
        }
        func onReThink() -> String { space.waitForExistence(timeout: 4) ? "ReThink" : "not ReThink" }
        let globe = app.buttons["Next keyboard"].firstMatch

        mark("0. typing 'hi' with ReThink")
        typeKeys("hi", app)
        sleep(1)

        mark("1. put away (the box's Done)")
        app.buttons["gallery.hide"].tap()
        sleep(2)
        mark("1b. box tapped again")
        box.tap()
        report += "  -> \(onReThink())\n"
        sleep(1)

        mark("2. one tap on the globe")
        globe.tap()
        sleep(2)
        for title in ["Continue", "Not Now"] where app.buttons[title].exists { app.buttons[title].tap() }
        shot("1-apple-keyboard")
        mark("2b. ' there' typed with Apple's keyboard")
        box.typeText(" there")
        sleep(1)
        mark("2c. back to ReThink")
        report += "  \(app.switchToReThinkKeyboard())\n"
        sleep(2)
        report += "  box: '\(box.value as? String ?? "")'\n"
        shot("2-back-on-rethink")

        mark("3. Emoji from the globe's list")
        globe.press(forDuration: 1.3)
        sleep(1)
        let springboard = XCUIApplication(bundleIdentifier: "com.apple.springboard")
        let emoji = NSPredicate(format: "label ==[c] 'Emoji' OR label BEGINSWITH[c] 'Emoji,'")
        var item = app.descendants(matching: .any).matching(emoji).firstMatch
        if !item.waitForExistence(timeout: 2) { item = springboard.descendants(matching: .any).matching(emoji).firstMatch }
        if item.waitForExistence(timeout: 2) {
            item.tap()
            sleep(2)
            mark("3b. ABC on Apple's emoji keyboard")
            let abc = NSPredicate(format: "label ==[c] 'ABC' OR label ==[c] 'letters'")
            let key = app.keys.matching(abc).firstMatch.exists ? app.keys.matching(abc).firstMatch : app.buttons.matching(abc).firstMatch
            if key.exists { key.tap() } else { report += "  !! no ABC key\n" }
            report += "  -> \(onReThink())\n"
        } else {
            report += "  !! no Emoji in the list\n"
            globe.tap()
        }
        if !space.exists { report += "  \(app.switchToReThinkKeyboard())\n" }
        sleep(1)

        mark("4. the app to the background")
        XCUIDevice.shared.press(.home)
        sleep(2)
        mark("4b. the app again")
        app.activate()
        report += "  -> \(onReThink())\n"
        sleep(2)
        mark("end")
        save(Data(report.utf8), "switching.txt", folder: "switching")
    }

    /// What fingers do besides tapping the middle of a key: taps between keys, swiped words, and what a space, a letter
    /// and delete do after one. Also that the space bar says its language only when the keyboard is switched to.
    /// Output: touch/*.png and touch.txt.
    func testTouch() throws {
        let app = XCUIApplication()
        app.launchArguments = ["-keyboardGallery"]
        app.launch()
        let space = app.rethink("rethink.key.space")
        let box = app.textFields["gallery.default"]
        XCTAssertTrue(box.waitForExistence(timeout: 10))
        box.tap()
        report += "switch: \(app.switchToReThinkKeyboard())\n"
        XCTAssertTrue(space.waitForExistence(timeout: 6), "ReThink keyboard not showing")
        func shot(_ step: String) { save(XCUIScreen.main.screenshot().pngRepresentation, "\(step).png", folder: "touch") }
        shot("0-switched-to")
        sleep(2) // the word model is read as the keyboard first opens
        let keys = KeyTapper(app)
        // iOS gives an empty box's placeholder as its value.
        func text() -> String { let v = box.value as? String ?? ""; return v == box.placeholderValue ? "" : v }
        func expect(_ what: String, _ wanted: String) {
            usleep(400_000)
            let got = text()
            report += "\(got == wanted ? "ok  " : "!!  ") \(what): '\(got)'\(got == wanted ? "" : ", wanted '\(wanted)'")\n"
            XCTAssertEqual(got, wanted, what)
        }
        func middle(_ a: String, _ b: String) -> CGPoint? {
            guard let p = keys.place("rethink.key.\(a)"), let q = keys.place("rethink.key.\(b)") else { return nil }
            return CGPoint(x: (p.x + q.x) / 2, y: (p.y + q.y) / 2)
        }

        // Exactly between two keys, beside each other and one above the other; beside the A, and just above the top row.
        var count = 0
        for (a, b) in [("t", "y"), ("g", "h"), ("v", "b"), ("e", "r"), ("k", "l"), ("e", "d"), ("j", "n"), ("w", "s")] {
            guard let p = middle(a, b) else { continue }
            keys.tap(at: p)
            count += 1
            usleep(250_000)
            let got = text().count
            report += "\(got == count ? "ok  " : "!!  ") between \(a) and \(b): \(got) of \(count) letters\n"
            XCTAssertEqual(got, count, "A tap between \(a) and \(b) typed nothing")
            count = got
        }
        if let a = keys.place("rethink.key.a"), let t = keys.place("rethink.key.t") {
            for (what, p) in [("beside a", CGPoint(x: a.x - 24, y: a.y)), ("above t", CGPoint(x: t.x, y: t.y - 28))] {
                keys.tap(at: p)
                count += 1
                usleep(250_000)
                let got = text().count
                report += "\(got == count ? "ok  " : "!!  ") \(what): \(got) of \(count) letters\n"
                XCTAssertEqual(got, count, "A tap \(what) typed nothing")
                count = got
            }
        }
        report += "typed between keys: '\(text())'\n"
        typed = count
        clearText(app)

        // Swiping.
        if keys.swipe("hello") {
            expect("swiped hello", "Hello")
            keys.swipe("how")
            expect("then how", "Hello how")
            keys.swipe("are")
            keys.swipe("you")
            expect("then are, you", "Hello how are you")
            shot("1-swiped")
            keys.tap("rethink.key.delete")
            expect("delete takes the word", "Hello how are ")
            keys.swipe("they")
            expect("swiped again", "Hello how are they")
            for c in ["t", "o", "d", "a", "y"] { keys.tap("rethink.key.\(c)") }
            expect("typed after a swipe", "Hello how are they today")
            keys.tap("rethink.key.space")
            keys.swipe("tomorrow")
            keys.tap("rethink.key.space")
            expect("space after a swipe", "Hello how are they today tomorrow ")
            typed = 34
            clearText(app)
            // The line behind the finger, as it goes round and round the letters.
            let loop = "poiuytrewqasdfghjklmnbvcxzasdfghjkl".compactMap { keys.place("rethink.key.\($0)") }
            photographSoon("rethink-swipe")
            _ = Finger.move(along: loop + loop, seconds: 5)
            sleep(1)
            typed = 20
            clearText(app)
        } else {
            report += "!! couldn't swipe here\n"
            XCTFail("No way to swipe in this Xcode")
        }

        // Put away and opened again: no language name. Away with the globe and back: there it is.
        app.buttons["gallery.hide"].tap()
        sleep(2)
        box.tap()
        _ = space.waitForExistence(timeout: 6)
        shot("2-opened-again")
        XCUIDevice.shared.press(.home)
        sleep(2)
        app.activate()
        sleep(1)
        if !space.exists { box.tap() }
        _ = space.waitForExistence(timeout: 6)
        shot("3-app-again")
        app.buttons["Next keyboard"].firstMatch.tap()
        sleep(2)
        for title in ["Continue", "Not Now"] where app.buttons[title].exists { app.buttons[title].tap() }
        // Photographed from outside as it happens: the name is gone again before a test gets to take its own picture.
        photographSoon("rethink-language")
        report += "back: \(app.switchToReThinkKeyboard())\n"
        shot("4-switched-back")
        save(Data(report.utf8), "touch.txt", folder: "touch")
    }

    private func tap(_ id: String, _ app: XCUIApplication) {
        let e = app.rethink(id)
        if e.waitForExistence(timeout: 4) {
            e.tap()
            sleep(1)
        } else {
            report += "!! no \(id)\n"
        }
    }

    /// Screenshot plus every ReThink key's frame (same format as Apple's reference key lists).
    private func capture(_ name: String, _ app: XCUIApplication) {
        save(XCUIScreen.main.screenshot().pngRepresentation, "\(name).png")
        report += "=== \(name)\n"
        // One snapshot of the whole screen is much quicker than asking for each key.
        guard let snap = try? app.snapshot() else { return }
        func walk(_ s: XCUIElementSnapshot) {
            if s.identifier.hasPrefix("rethink.") {
                let f = s.frame
                report += "  '\(s.label)' id='\(s.identifier)' "
                    + String(format: "x=%.2f y=%.2f w=%.2f h=%.2f\n", f.minX, f.minY, f.width, f.height)
            }
            s.children.forEach(walk)
        }
        walk(snap)
    }

    private func save(_ data: Data, _ file: String, folder: String = "reference") {
        let attachment = XCTAttachment(data: data, uniformTypeIdentifier: file.hasSuffix(".png") ? "public.png" : "public.plain-text")
        attachment.name = file
        attachment.lifetime = .keepAlways
        add(attachment)
        guard let dir = env["RETHINK_SHOTS"] else { return }
        let url = URL(fileURLWithPath: dir, isDirectory: true).appendingPathComponent(folder, isDirectory: true)
        try? FileManager.default.createDirectory(at: url, withIntermediateDirectories: true)
        try? data.write(to: url.appendingPathComponent(file))
    }
}
