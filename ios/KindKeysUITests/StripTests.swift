import XCTest

final class StripTests: XCTestCase {
    private var report = ""
    private var app = XCUIApplication()
    override func setUp() { continueAfterFailure = true }

    private func save(_ data: Data, _ name: String) {
        guard let dir = ProcessInfo.processInfo.environment["RETHINK_SHOTS"] else { return }
        let url = URL(fileURLWithPath: dir, isDirectory: true).appendingPathComponent("strip", isDirectory: true)
        try? FileManager.default.createDirectory(at: url, withIntermediateDirectories: true)
        try? data.write(to: url.appendingPathComponent(name))
    }
    private var frame: String { app.staticTexts["gallery.kbframe"].label }
    private func record(_ step: String) {
        let re = app.rethink("rethink.key.space").exists
        report += "\(step): \(re ? "ReThink" : "Apple") \(frame)\n"
        print("STRIP \(step): \(re) \(frame)")
        save(XCUIScreen.main.screenshot().pngRepresentation, step + ".png")
    }
    private func launch(_ args: [String]) {
        app.terminate()
        app.launchArguments = ["-keyboardGallery"] + args
        app.launch()
    }
    private var globe: XCUIElement { app.buttons["Next keyboard"].firstMatch }

    private let springboard = XCUIApplication(bundleIdentifier: "com.apple.springboard")
    private func open(_ name: String) {
        let b = app.descendants(matching: .any)["gallery.\(name)"].firstMatch
        guard b.waitForExistence(timeout: 10) else { report += "no box \(name)\n"; return }
        b.tap(); sleep(3)
    }
    /// Picks a keyboard from the globe's list.
    private func pick(_ name: String) {
        guard globe.waitForExistence(timeout: 4) else { report += "no globe\n"; return }
        globe.press(forDuration: 1.3)
        let p = NSPredicate(format: "label ==[c] %@ OR label BEGINSWITH[c] %@", name, name + ",")
        var item = app.descendants(matching: .any).matching(p).firstMatch
        if !item.waitForExistence(timeout: 2) { item = springboard.descendants(matching: .any).matching(p).firstMatch }
        if item.waitForExistence(timeout: 2) { item.tap() } else { report += "no \(name) in the list\n"; globe.tap() }
        sleep(3)
        for title in ["Continue", "Not Now"] where app.buttons[title].exists { app.buttons[title].tap(); sleep(1) }
    }
    private func hide() { app.buttons["gallery.hide"].tap(); sleep(2) }

    func testStates() throws {
        launch([]); open("default"); report += app.switchToReThinkKeyboard(attempts: 3) + "\n"; sleep(1); record("a1-switched")
        // From a fresh app: opened, English and back, emoji and back, English and back, hidden and opened, another box.
        launch([]); open("default"); record("b1-fresh")
        photographSoon("strip-back"); sleep(1)
        pick("English (US)"); record("b2-english")
        pick("ReThink"); record("b3-back")
        pick("Emoji"); record("b4-emoji")
        pick("ReThink"); record("b5-back-from-emoji")
        pick("English (US)"); pick("ReThink"); record("b6-back-from-english")
        hide(); open("send"); record("b7-reopened")
        open("search"); record("b8-search")
        open("go"); record("b9-go")
        save(Data(report.utf8), "states.txt")
        // Fresh, emoji first.
        launch([]); open("default"); record("c1-fresh")
        pick("Emoji"); pick("ReThink"); record("c2-back-from-emoji")
        hide(); open("send"); record("c3-reopened")
        pick("English (US)"); hide(); open("default"); record("c4-english-opened")
        pick("ReThink"); record("c5-back")
        save(Data(report.utf8), "states.txt")
        // Boxes that get Apple's keyboard by themselves: straight there and back, and put away in between.
        launch(["-keyboardBars"]); open("plain"); record("d1-fresh")
        open("username"); record("d2-username")
        open("plain"); record("d3-straight-back")
        open("both-off"); record("d4-no-bar")
        launch(["-keyboardBars"]); open("plain"); record("e1-fresh")
        hide(); open("password"); hide(); open("plain"); record("e2-password-between")
        hide(); open("both-off"); record("e3-no-bar")
        launch(["-keyboardBars"]); open("password"); hide(); open("plain"); record("f1-password-first")
        launch(["-keyboardBars"]); open("both-off"); record("g1-fresh-no-bar")
        pick("English (US)"); pick("ReThink"); record("g2-no-bar-back")
        open("plain"); record("g3-bar")
        // Out of the app and back with the strip; another app that never had Apple's keyboard, and back again.
        XCUIDevice.shared.press(.home); sleep(2); app.activate(); sleep(3); record("g4-app-back")
        save(Data(report.utf8), "states.txt")
        launch(["-holdKeys", "q,t,p"]); open("default"); record("h1-held-fresh")
        pick("English (US)"); pick("ReThink"); record("h2-held-strip")
        open("warning"); record("h3-warning")
        launch([]); open("default"); pick("English (US)"); pick("ReThink")
        for c in ["h", "e", "l", "o"] { app.rethink("rethink.key.\(c)").tap() }
        sleep(1); record("i1-words-strip")
        save(Data(report.utf8), "states.txt")
    }
}
