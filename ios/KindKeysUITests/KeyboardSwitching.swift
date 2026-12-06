import XCTest

extension XCUIApplication {
    /// The words on the screen, for failure messages: what the app said instead of what the test expected.
    /// The words on screen, read in one go (reading element by element fails if the screen changes meanwhile).
    var visibleText: String {
        guard let snap = try? snapshot() else { return "(couldn't read the screen)" }
        var out: [String] = []
        func walk(_ s: XCUIElementSnapshot) {
            if s.elementType == .staticText, !s.label.isEmpty { out.append(s.label) }
            s.children.forEach(walk)
        }
        walk(snap)
        return out.prefix(40).joined(separator: " | ")
    }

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

/// Taps ReThink's keys where they are on screen, from one look at the whole keyboard, instead of searching
/// the screen for each key before tapping it (each search takes a moment, and typing does one per letter).
/// The keys always sit at the bottom of the screen, so their places hold while the keyboard's height changes.
final class KeyTapper {
    private let host: XCUIApplication
    private var places: [String: CGPoint] = [:]
    /// Keys looked for and not found: looking again for each one would cost seconds every time.
    private var missing: Set<String> = []

    init(_ host: XCUIApplication) {
        self.host = host
    }

    /// Taps the key with this identifier ("rethink.key.q"); false if the keyboard has no such key.
    @discardableResult
    func tap(_ id: String) -> Bool {
        if places[id] == nil && !missing.contains(id) { look() }
        guard let point = places[id] else {
            missing.insert(id)
            return false
        }
        host.coordinate(withNormalizedOffset: .zero).withOffset(CGVector(dx: point.x, dy: point.y)).tap()
        return true
    }

    /// Forgets the places (after switching between letters, 123 and #+=, or to another keyboard).
    func forget() {
        places = [:]
    }

    private func look() {
        places = [:]
        // A snapshot gives each key's frame inside the keyboard; the keyboard's own frame on screen,
        // asked for once, turns those into places on screen.
        let board = host.descendants(matching: .any)["rethink.keyboard"]
        guard board.waitForExistence(timeout: 4), let snap = try? host.snapshot() else {
            print("KeyTapper: no ReThink keyboard on screen")
            return
        }
        var boardInSnapshot: CGRect?
        var frames: [String: CGRect] = [:]
        func walk(_ s: XCUIElementSnapshot) {
            if s.identifier == "rethink.keyboard" { boardInSnapshot = s.frame }
            if s.identifier.hasPrefix("rethink.key.") { frames[s.identifier] = s.frame }
            s.children.forEach(walk)
        }
        walk(snap)
        guard let inSnapshot = boardInSnapshot else {
            print("KeyTapper: no keyboard in the snapshot")
            return
        }
        let dx = board.frame.minX - inSnapshot.minX, dy = board.frame.minY - inSnapshot.minY
        for (id, f) in frames {
            places[id] = CGPoint(x: f.midX + dx, y: f.midY + dy)
        }
        print("KeyTapper: \(frames.count) keys, keyboard at \(board.frame), offset \(dx), \(dy)")
    }
}

/// Holds a key down long enough for its accent picker. A test can't take a screenshot in the middle of a
/// press, so it leaves a note (hold/<name>.go in TEST_RUNNER_RETHINK_SHOTS) and the simulator workflow
/// photographs the screen from outside while the key is still held (hold/<name>.png).
func holdForScreenshot(_ element: XCUIElement, name: String) {
    guard element.waitForExistence(timeout: 4) else { return }
    if let dir = ProcessInfo.processInfo.environment["RETHINK_SHOTS"] {
        let url = URL(fileURLWithPath: dir, isDirectory: true).appendingPathComponent("hold", isDirectory: true)
        try? FileManager.default.createDirectory(at: url, withIntermediateDirectories: true)
        try? Data().write(to: url.appendingPathComponent(name + ".go"))
    }
    element.press(forDuration: 4.5)
    sleep(1)
}
