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
        let body = messages.textViews["messageBodyField"]
        if !body.waitForExistence(timeout: 5) {
            let chat = messages.cells.firstMatch
            XCTAssertTrue(chat.waitForExistence(timeout: 10), "No chat in Messages")
            chat.tap()
        }
        XCTAssertTrue(body.waitForExistence(timeout: 10), "No message box in Messages")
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
        save(Data(report.utf8), "\(tag)-keys.txt")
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

    private func capture(_ name: String, _ keyboard: XCUIElement) {
        let shot = XCUIScreen.main.screenshot()
        save(shot.pngRepresentation, "\(name).png")
        report += "=== \(name): screen \(messages.windows.firstMatch.frame), keyboard \(keyboard.frame)\n"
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
