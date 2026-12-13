import Foundation

/// The switches the UI tests start ReThink with: -server, -resetForTests, -keyboardGallery and the gallery's own.
/// Only test (debug) builds read them. On a child's or parent's phone they're ignored, so starting ReThink from a
/// computer with them can't unlink the phone, open it without the passcode or point it at another server.
/// (Saved settings given the same way, "-role parent" say, are ignored in every build: see SharedStore.init.)
enum TestSwitches {
    static var arguments: [String] {
        #if DEBUG
        return ProcessInfo.processInfo.arguments
        #else
        return []
        #endif
    }

    static func has(_ name: String) -> Bool { arguments.contains(name) }

    /// The word after a switch ("-server http://...").
    static func value(_ name: String) -> String? {
        let args = arguments
        guard let i = args.firstIndex(of: name), i + 1 < args.count else { return nil }
        return args[i + 1]
    }
}
