import XCTest

/// How the keyboard moves and answers, done the same way on Apple's keyboard and on ReThink's (TEST_RUNNER_RETHINK_FEEL
/// is apple or rethink) while the screen is filmed: which boxes a finger can swipe words in, how the suggestion bar's
/// words change, how fast a held delete goes. Then ReThink alone: its warning, and its height after other keyboards.
/// Output: feel/<who>-*.txt and .png in TEST_RUNNER_RETHINK_SHOTS.
final class KeyboardFeelTests: XCTestCase {
    private var who: String { ProcessInfo.processInfo.environment["RETHINK_FEEL"] ?? "rethink" }
    private var apple: Bool { who == "apple" }
    private var report = ""
    private let app = XCUIApplication()

    override func setUp() { continueAfterFailure = true }

    private func save(_ data: Data, _ name: String) {
        guard let dir = ProcessInfo.processInfo.environment["RETHINK_SHOTS"] else { return }
        let url = URL(fileURLWithPath: dir, isDirectory: true).appendingPathComponent("feel", isDirectory: true)
        try? FileManager.default.createDirectory(at: url, withIntermediateDirectories: true)
        try? data.write(to: url.appendingPathComponent("\(who)-\(name)"))
    }

    private func note(_ line: String) {
        report += line + "\n"
        print("FEEL \(line)")
    }

    private func shot(_ name: String) { save(XCUIScreen.main.screenshot().pngRepresentation, name + ".png") }

    private func launch(_ arguments: [String]) {
        app.terminate()
        app.launchArguments = ["-keyboardGallery"] + arguments
        app.launch()
    }

    /// Opens a box, with this test's keyboard in it. False if iOS puts another one there.
    private func open(_ box: XCUIElement, in host: XCUIApplication) -> Bool {
        guard box.waitForExistence(timeout: 10) else { return false }
        box.tap()
        sleep(1)
        for title in ["Continue", "Not Now"] where host.buttons[title].exists { host.buttons[title].tap() }
        if apple { return host.keyboards.firstMatch.waitForExistence(timeout: 6) }
        return host.rethink("rethink.key.space").waitForExistence(timeout: 3) || host.rethink("rethink.key.return").exists
    }

    private var places = [String: CGPoint]()

    /// Where the keys are: letters by themselves, and "space" and "delete".
    private func look(in host: XCUIApplication) {
        places = [:]
        guard let snap = try? host.snapshot() else { return }
        func walk(_ s: XCUIElementSnapshot) {
            let name = s.identifier.hasPrefix("rethink.key.") ? String(s.identifier.dropFirst(12))
                : apple && s.elementType == .key ? s.label.lowercased() : ""
            if !name.isEmpty { places[name] = CGPoint(x: s.frame.midX, y: s.frame.midY) }
            s.children.forEach(walk)
        }
        walk(snap)
        // A keyboard from another maker says where its keys are inside itself.
        if !apple, let q = places["q"] {
            let real = host.rethink("rethink.key.q").frame
            let dx = real.midX - q.x, dy = real.midY - q.y
            places = places.mapValues { CGPoint(x: $0.x + dx, y: $0.y + dy) }
        }
    }

    private func swipe(_ word: String, slow: Double = 1) {
        _ = Finger.move(along: word.compactMap { places[String($0)] }, seconds: 0.18 * Double(word.count) * slow)
        usleep(700_000)
    }

    private func tap(_ key: String, in host: XCUIApplication, hold: Double = 0) {
        guard let p = places[key] else { return note("!! no key \(key)") }
        let at = host.coordinate(withNormalizedOffset: .zero).withOffset(CGVector(dx: p.x, dy: p.y))
        if hold > 0 { at.press(forDuration: hold) } else { at.tap() }
    }

    private func value(_ box: XCUIElement) -> String {
        let v = box.value as? String ?? ""
        return v == box.placeholderValue ? "" : v
    }

    // MARK: - Swiping

    func testSwipes() throws {
        launch(["-keyboardBars"])
        if !apple {
            _ = open(app.textFields["gallery.plain"], in: app)
            note("switch: \(app.switchToReThinkKeyboard())")
            sleep(2)
        }
        for name in GalleryBoxes.bars.map(\.name) where !name.hasPrefix("number") && name != "decimal" {
            let box = app.descendants(matching: .any)["gallery.\(name)"].firstMatch
            guard open(box, in: app) else { note("\(name): another keyboard"); continue }
            look(in: app)
            swipe("hello")
            let one = value(box)
            swipe("how")
            note("\(name): '\(one)' then '\(value(box))'")
            if name == "plain" { shot("swiped") }
        }
        launch([])
        for name in ["search", "go", "next", "twitter"] {
            let box = app.descendants(matching: .any)["gallery.\(name)"].firstMatch
            guard open(box, in: app) else { note("\(name): another keyboard"); continue }
            look(in: app)
            swipe("hello")
            swipe("how")
            note("\(name): '\(value(box))'")
        }
        // Slowly, as someone trying it out does.
        let plain = app.textFields["gallery.default"]
        if open(plain, in: app) {
            look(in: app)
            swipe("hello", slow: 4)
            note("slowly: '\(value(plain))'")
            swipe("school", slow: 2)
            note("then school: '\(value(plain))'")
        }
        app.terminate()

        let safari = XCUIApplication(bundleIdentifier: "com.apple.mobilesafari")
        safari.launch()
        sleep(3)
        for title in ["Continue", "Not Now", "Close"] where safari.buttons[title].exists { safari.buttons[title].tap() }
        let address = safari.textFields.firstMatch
        if open(address, in: safari) || (!apple && safari.switchToReThinkKeyboard().hasSuffix("ok")) {
            look(in: safari)
            swipe("hello")
            let one = value(address)
            swipe("how")
            note("Safari's address bar: '\(one)' then '\(value(address))'")
            shot("safari")
        } else {
            note("Safari's address bar: another keyboard")
        }
        safari.terminate()
        save(Data(report.utf8), "swipes.txt")
    }

    // MARK: - The suggestion bar's words, and a held delete

    func testWords() throws {
        launch([])
        let box = app.textFields["gallery.default"]
        XCTAssertTrue(open(box, in: app) || !apple)
        if !apple { note("switch: \(app.switchToReThinkKeyboard())") }
        sleep(2)
        look(in: app)
        for c in ["h", "e", "l", "o"] { tap(c, in: app); usleep(900_000) }
        shot("helo")
        tap("space", in: app)
        sleep(1)
        for c in ["t", "h", "e", "r", "e"] { tap(c, in: app) }
        sleep(1)
        note("typed: '\(value(box))'")
        for _ in 0..<5 { tap("delete", in: app); usleep(700_000) }
        note("after five deletes: '\(value(box))'")
        // Held for 1, 2, 3 and 5 seconds: how much of a long text is left.
        let long = app.textFields["gallery.send"]
        for seconds in [1.0, 2, 3, 5] {
            launch(["-longText"])
            _ = app.buttons["Next keyboard"].firstMatch.waitForExistence(timeout: 15)
            sleep(3)
            look(in: app)
            let before = value(long)
            tap("delete", in: app, hold: seconds)
            sleep(1)
            let after = value(long)
            note("delete held \(seconds)s: \(before.count) letters, then \(after.count): '\(after.suffix(24))'")
        }
        save(Data(report.utf8), "words.txt")
    }

    // MARK: - ReThink's height and its warning

    private var frame: String { app.staticTexts["gallery.kbframe"].label }

    /// How tall the whole keyboard is with iOS's part of it, as the app is told: Apple's is 328pt with its suggestion bar
    /// and 301 without, on an iPhone 402pt wide.
    /// maybeShort: Apple's emoji keyboard was up and nothing was typed with it, which ReThink can't know on iOS 27: it may be
    /// shorter by the strip that isn't there then, never taller.
    private func record(_ step: String, _ tall: CGFloat? = nil, maybeShort: Bool = false) {
        let q = app.rethink("rethink.key.q")
        let up = q.exists
        let screen = XCUIScreen.main.screenshot()
        // What iOS tells the app isn't always so: the top of the grey in the picture is.
        let height = up ? KeyboardPicture.height(above: q.frame, in: screen.image) : 0
        let right = tall == nil || up && (abs(height - tall!) < 1.5 || maybeShort && abs(height - tall! + 17) < 1.5)
        note("\(right ? "ok  " : "!!  ")\(step): \(up ? "ReThink \(height)pt tall" : "Apple") (the app is told \(frame))")
        if !apple { XCTAssertTrue(right, "\(step): \(height)pt, not \(tall ?? 0)") }
        shot(step)
    }

    /// Picks a keyboard from the globe's list.
    private func pick(_ name: String) {
        let globe = app.buttons["Next keyboard"].firstMatch
        guard globe.waitForExistence(timeout: 4) else { return note("no globe") }
        globe.press(forDuration: 1.3)
        let named = NSPredicate(format: "label ==[c] %@ OR label BEGINSWITH[c] %@", name, name + ",")
        var item = app.descendants(matching: .any).matching(named).firstMatch
        if !item.waitForExistence(timeout: 2) {
            item = XCUIApplication(bundleIdentifier: "com.apple.springboard").descendants(matching: .any).matching(named).firstMatch
        }
        if item.waitForExistence(timeout: 2) { item.tap() } else { note("no \(name) in the list"); globe.tap() }
        sleep(3)
        for title in ["Continue", "Not Now"] where app.buttons[title].exists { app.buttons[title].tap(); sleep(1) }
    }

    private func openBox(_ name: String) {
        _ = open(app.descendants(matching: .any)["gallery.\(name)"].firstMatch, in: app)
        sleep(2)
    }

    private func hide() { app.buttons["gallery.hide"].tap(); sleep(2) }

    /// ReThink is as tall as Apple's keyboard whatever was up before it: iOS can leave an empty strip above it (HostStrip).
    func testHeights() throws {
        launch([])
        openBox("default")
        note(app.switchToReThinkKeyboard())
        launch([]); openBox("default"); record("b1-fresh", 329)
        pick("English (US)"); record("b2-english")
        pick("ReThink"); record("b3-back", 329)
        pick("Emoji"); pick("ReThink"); record("b5-back-from-emoji", 329, maybeShort: true)
        hide(); openBox("send"); record("b7-reopened", 329, maybeShort: true)
        openBox("go"); record("b9-web-address", 329, maybeShort: true)
        openBox("search"); record("b8-bar-again", 329, maybeShort: true)
        save(Data(report.utf8), "heights.txt")
        launch([]); openBox("default"); record("c1-fresh", 329)
        pick("Emoji"); pick("ReThink"); record("c2-back-from-emoji", 329, maybeShort: true)
        hide(); openBox("send"); record("c3-reopened", 329, maybeShort: true)
        pick("English (US)"); hide(); openBox("default"); pick("ReThink"); record("c5-back", 329)
        launch(["-keyboardBars"]); openBox("plain"); record("d1-fresh", 329)
        openBox("username"); record("d2-username")
        openBox("plain"); record("d3-straight-back", 329)
        openBox("both-off"); record("d4-no-bar", 301)
        openBox("plain"); record("d5-bar", 329)
        openBox("number-pad"); openBox("plain"); record("d6-back-from-numbers", 329)
        save(Data(report.utf8), "heights.txt")
        launch(["-keyboardBars"]); openBox("number-pad"); openBox("plain"); record("n1-numbers-first", 329)
        launch(["-keyboardBars"]); openBox("number-pad"); hide(); openBox("plain"); record("n2-numbers-first-hidden", 329)
        // An emoji put in with Apple's emoji keyboard, then back.
        launch([]); openBox("default"); pick("English (US)"); pick("ReThink"); record("h1-back", 329)
        pick("Emoji"); shot("h2-emoji")
        app.coordinate(withNormalizedOffset: .zero).withOffset(CGVector(dx: 30, dy: 640)).tap()
        sleep(1); note("emoji typed: '\(value(app.textFields["gallery.default"]))'")
        pick("ReThink"); record("h3-back-from-emoji", 329)
        hide(); openBox("send"); record("h4-reopened", 329)
        save(Data(report.utf8), "heights.txt")
        launch(["-keyboardBars"]); openBox("plain"); hide(); openBox("password"); hide(); openBox("plain"); record("e2-password-between", 329)
        launch(["-keyboardBars"]); openBox("password"); hide(); openBox("plain"); record("f1-password-first", 329)
        launch(["-keyboardBars"]); openBox("both-off"); record("g1-fresh-no-bar", 301)
        pick("English (US)"); pick("ReThink"); record("g2-no-bar-back", 301)
        openBox("plain"); record("g3-bar", 329)
        XCUIDevice.shared.press(.home); sleep(2); app.activate(); sleep(3); record("g4-app-back", 329)
        save(Data(report.utf8), "heights.txt")
    }

    /// The warning is above the keys, in every kind of box, with and without the strip, and also (slim) when iOS won't
    /// make the keyboard any taller.
    func testWarning() throws {
        launch([])
        openBox("default")
        note(app.switchToReThinkKeyboard())
        func check(_ step: String) {
            let title = app.rethink("rethink.banner.title"), q = app.rethink("rethink.key.q"), delete = app.rethink("rethink.banner.delete")
            let there = title.waitForExistence(timeout: 6)
            sleep(1)
            let clear = there && delete.exists && delete.frame.maxY <= q.frame.minY + 1 && title.frame.maxY <= q.frame.minY + 1
            note("\(clear ? "ok  " : "!!  ")\(step): title \(there ? "\(title.frame)" : "-"), delete \(delete.exists ? "\(delete.frame)" : "-"), Q \(q.frame), \(frame)")
            XCTAssertTrue(clear, "\(step): the warning is over the keys, or isn't there")
            shot(step)
        }
        openBox("warning"); check("w1-opened")
        hide(); launch([]); openBox("default")
        look(in: app)
        for c in ["n", "o", "b", "o", "d", "y", "space", "l", "i", "k", "e", "s", "space", "y", "o", "u", "space"] { tap(c, in: app) }
        check("w2-typed")
        app.rethink("rethink.banner.hide").tap()
        sleep(1); record("w3-hidden", 329)
        pick("English (US)"); pick("ReThink")
        openBox("warning"); check("w4-strip")
        launch(["-shortKeyboard"]); openBox("default"); openBox("warning"); check("w5-no-room")
        app.rethink("rethink.banner.delete").tap()
        sleep(1)
        note("deleted: '\(value(app.textFields["gallery.warning"]))'")
        launch([]) // the keyboard is told that -shortKeyboard is over
        save(Data(report.utf8), "warning.txt")
    }
}
