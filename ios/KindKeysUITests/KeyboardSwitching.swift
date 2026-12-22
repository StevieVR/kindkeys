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

    /// Where a key's middle is on screen.
    func place(_ id: String) -> CGPoint? {
        if places[id] == nil && !missing.contains(id) { look() }
        return places[id]
    }

    /// Taps anywhere on screen.
    func tap(at p: CGPoint) {
        host.coordinate(withNormalizedOffset: .zero).withOffset(CGVector(dx: p.x, dy: p.y)).tap()
    }

    /// Swipes over a word's letters. False if a finger can't be moved that way here.
    @discardableResult
    func swipe(_ word: String, seconds: Double? = nil) -> Bool {
        let points = word.lowercased().filter(\.isLetter).compactMap { place("rethink.key.\($0)") }
        return Finger.move(along: points, seconds: seconds ?? 0.18 * Double(points.count))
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

/// Moves one finger along a path of places on screen, as a swipe over the keys does. XCUITest itself only drags in a
/// straight line, so this uses the recorder XCUITest drags with (its classes aren't in the headers).
enum Finger {
    /// False if this Xcode has no such recorder.
    static func move(along points: [CGPoint], seconds: Double, rest: Double = 0) -> Bool {
        guard points.count >= 2, let pathClass = NSClassFromString("XCPointerEventPath"), let recordClass = NSClassFromString("XCSynthesizedEventRecord") else {
            print("Finger: no recorder classes")
            return false
        }
        func call<T>(_ cls: AnyClass, _ name: String, _ type: T.Type) -> (Selector, T)? {
            let sel = NSSelectorFromString(name)
            guard class_getInstanceMethod(cls, sel) != nil, let imp = class_getMethodImplementation(cls, sel) else {
                print("Finger: no \(name)")
                return nil
            }
            return (sel, unsafeBitCast(imp, to: type))
        }
        typealias Begin = @convention(c) (AnyObject, Selector, CGPoint, Double) -> Unmanaged<AnyObject>
        typealias Move = @convention(c) (AnyObject, Selector, CGPoint, Double) -> Void
        typealias Lift = @convention(c) (AnyObject, Selector, Double) -> Void
        typealias Named = @convention(c) (AnyObject, Selector, NSString, Int) -> Unmanaged<AnyObject>
        typealias Add = @convention(c) (AnyObject, Selector, AnyObject) -> Void
        typealias Play = @convention(c) (AnyObject, Selector, UnsafeMutablePointer<NSError?>?) -> Bool
        guard let begin = call(pathClass, "initForTouchAtPoint:offset:", Begin.self), let move = call(pathClass, "moveToPoint:atOffset:", Move.self),
              let lift = call(pathClass, "liftUpAtOffset:", Lift.self), let named = call(recordClass, "initWithName:interfaceOrientation:", Named.self),
              let add = call(recordClass, "addPointerEventPath:", Add.self), let play = call(recordClass, "synthesizeWithError:", Play.self) else { return false }
        func fresh(_ cls: AnyClass) -> AnyObject { (cls as AnyObject).perform(NSSelectorFromString("alloc"))!.takeUnretainedValue() }
        let path = begin.1(fresh(pathClass), begin.0, points[0], 0).takeUnretainedValue()
        // Small steps at an even speed, 60 a second, as a real finger's come.
        let lengths = zip(points, points.dropFirst()).map { hypot($1.x - $0.x, $1.y - $0.y) }
        let total = max(lengths.reduce(0, +), 1)
        var at = 0.05
        for (i, length) in lengths.enumerated() {
            let part = seconds * Double(length / total), steps = max(1, Int(part * 60))
            for s in 1...steps {
                let t = CGFloat(s) / CGFloat(steps)
                at += part / Double(steps)
                move.1(path, move.0, CGPoint(x: points[i].x + (points[i + 1].x - points[i].x) * t, y: points[i].y + (points[i + 1].y - points[i].y) * t), at)
            }
        }
        lift.1(path, lift.0, at + 0.03 + rest)
        let record = named.1(fresh(recordClass), named.0, "Swipe", 1).takeUnretainedValue()
        add.1(record, add.0, path)
        var error: NSError?
        let ok = play.1(record, play.0, &error)
        if !ok { print("Finger: \(error?.localizedDescription ?? "didn't move")") }
        return ok
    }
}

/// Asks for a photo of the screen from outside in 2 seconds (see holdForScreenshot), without waiting for it.
func photographSoon(_ name: String) {
    guard let dir = ProcessInfo.processInfo.environment["RETHINK_SHOTS"] else { return }
    let url = URL(fileURLWithPath: dir, isDirectory: true).appendingPathComponent("hold", isDirectory: true)
    try? FileManager.default.createDirectory(at: url, withIntermediateDirectories: true)
    try? Data().write(to: url.appendingPathComponent(name + ".go"))
}

/// Measuring the keyboard in a picture of the screen: iOS doesn't always tell the app its real height.
enum KeyboardPicture {
    /// How tall the keyboard is, from the bottom of the screen to where its grey ends above this key.
    static func height(above key: CGRect, in image: UIImage) -> CGFloat {
        guard let picture = image.cgImage else { return 0 }
        let scale = CGFloat(picture.width) / XCUIApplication().windows.firstMatch.frame.width
        let height = picture.height
        // Beside the first suggested word, where there's nothing but grey.
        guard let line = picture.cropping(to: CGRect(x: (112 * scale).rounded(), y: 0, width: 1, height: CGFloat(height))) else { return 0 }
        var grey = [UInt8](repeating: 0, count: height)
        guard let context = CGContext(data: &grey, width: 1, height: height, bitsPerComponent: 8, bytesPerRow: 1,
                                      space: CGColorSpaceCreateDeviceGray(), bitmapInfo: CGImageAlphaInfo.none.rawValue) else { return 0 }
        context.draw(line, in: CGRect(x: 0, y: 0, width: 1, height: CGFloat(height)))
        var y = Int(key.minY * scale) - 9
        while y > 0, grey[y] < 246 { y -= 1 }
        return ((CGFloat(height - y - 1) / scale) * 10).rounded() / 10
    }
}
