import CoreGraphics

/// The empty strip iOS leaves above ReThink. Apple's keyboard has 17pt of space above its keys; once it has been up in
/// an app, iOS keeps that space there and puts it above the next keyboard too, until the app is started again. A
/// keyboard isn't told, can't draw in it and can't stop it (about 20 ways were tried on iOS 27.2). So ReThink works
/// out when it's there, from the height iOS first gives it, and is that much shorter: the top is then where Apple's is.
enum HostStrip {
    static let height: CGFloat = 17

    /// first: the height iOS gave as the keyboard came up, before it took notice of the one asked for.
    /// full, bare: ReThink's own heights with and without the suggestion bar. usual: iOS's own height for a keyboard
    /// from another maker, where it's known. last: how tall the last ReThink keyboard was as it went.
    /// switched: it took over from another keyboard in the same app.
    static func isThere(first: CGFloat, full: CGFloat, bare: CGFloat, usual: CGFloat?, last: CGFloat, switched: Bool) -> Bool {
        func same(_ a: CGFloat, _ b: CGFloat) -> Bool { abs(a - b) < 1 }
        // The app has just been started: iOS gives its usual height, and no keyboard has left anything behind.
        if let usual, same(first, usual) { return false }
        // iOS remembers how tall ReThink last was in this app: already made shorter for it there.
        if same(first, full - height) || same(first, bare - height) { return true }
        if switched { return true }
        // As tall as ReThink last was in this app: nothing above it then, and no other keyboard since.
        if same(first, full) || same(first, bare) && same(last, bare) { return false }
        // Taller than usual, but not a height of ReThink's: another keyboard was up in this app before.
        if let usual { return first > usual && first < full }
        return false
    }
}
