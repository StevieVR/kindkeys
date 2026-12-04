import XCTest

/// The boxes on the app's keyboard test screen (KeyboardGalleryView), in order.
enum GalleryBoxes {
    static let names = ["default", "send", "search", "go", "done", "next",
                        "join", "route", "continue", "emergency", "twitter", "numbers"]
}

/// ReThink's keyboard on the same boxes Apple's keyboard was photographed on, for side-by-side
/// comparison. Runs after ReThinkFlowTests has turned the keyboard on. Screenshots go to
/// TEST_RUNNER_RETHINK_SHOTS/reference, named rethink-<tag>-gallery-<box>.png.
final class ReThinkKeyboardGalleryTests: XCTestCase {
    private let env = ProcessInfo.processInfo.environment

    override func setUp() {
        continueAfterFailure = true
    }

    func testReThinkKeyboardGallery() throws {
        let tag = env["RETHINK_REFERENCE_TAG"] ?? "light"
        let app = XCUIApplication()
        app.launchArguments = ["-keyboardGallery"]
        app.launch()
        let space = app.descendants(matching: .any)["rethink.key.space"]
        for (index, name) in GalleryBoxes.names.enumerated() {
            let field = app.textFields["gallery.\(name)"]
            guard field.waitForExistence(timeout: 10) else { continue }
            field.tap()
            if index == 0 {
                for _ in 0..<6 where !space.waitForExistence(timeout: 4) {
                    let globe = app.buttons["Next keyboard"]
                    if globe.exists { globe.tap() }
                }
            }
            XCTAssertTrue(space.waitForExistence(timeout: 6), "ReThink keyboard not showing on \(name)")
            sleep(1)
            save(XCUIScreen.main.screenshot().pngRepresentation, "rethink-\(tag)-gallery-\(name).png")
        }
    }

    private func save(_ data: Data, _ file: String) {
        let attachment = XCTAttachment(data: data, uniformTypeIdentifier: "public.png")
        attachment.name = file
        attachment.lifetime = .keepAlways
        add(attachment)
        guard let dir = env["RETHINK_SHOTS"] else { return }
        let url = URL(fileURLWithPath: dir, isDirectory: true).appendingPathComponent("reference", isDirectory: true)
        try? FileManager.default.createDirectory(at: url, withIntermediateDirectories: true)
        try? data.write(to: url.appendingPathComponent(file))
    }
}
