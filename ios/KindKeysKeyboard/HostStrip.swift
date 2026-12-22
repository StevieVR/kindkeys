import CoreGraphics

/// The empty strip iOS leaves above ReThink. Apple's keyboard has 17pt of space above its keys; once it has been up in
/// an app, iOS keeps that space there and puts it above the next keyboard too, until Apple's emoji keyboard has been up
/// or the app is started again. (On iOS 26 it's always there: 26.5 has it in an app just opened and after emoji too.)
/// A keyboard isn't told, can't draw in it and can't stop it (about 20 ways were tried on
/// iOS 27.2). So ReThink works out when it's there, and is that much shorter: the top is then where Apple's is.
enum HostStrip {
    static let height: CGFloat = 17

    static var always: Bool {
        if #available(iOS 27, *) { return false }
        return true
    }

    /// What was up in this app since ReThink last was.
    enum Since {
        case nothing
        /// Apple's letters or numbers: the strip is there now. (Or its emoji keyboard, if none was typed: iOS doesn't say
        /// which it was. ReThink is then a little short, which looks better than the strip.)
        case apples
        /// Apple's emoji keyboard, which has no such space: it's gone.
        case emoji
    }

    /// Whether there's an emoji in this, also one that is a plain sign made into an emoji (❤️).
    static func hasEmoji(_ text: String) -> Bool {
        text.contains { letter in
            let parts = letter.unicodeScalars
            return parts.contains { $0.properties.isEmojiPresentation } || parts.count > 1 && parts.first!.properties.isEmoji && parts.contains("\u{FE0F}")
        }
    }

    /// first: the height iOS gave as the keyboard came up, before it took notice of the one asked for. It's how tall
    /// ReThink last was in this app, so shorter by the strip if it was there then; in an app that has just been started
    /// it's iOS's own height for a keyboard from another maker.
    /// full, bare: ReThink's own heights with and without the suggestion bar.
    /// before: whether the strip was there the last time, for a height that doesn't say (the warning's).
    static func isThere(first: CGFloat, full: CGFloat, bare: CGFloat, since: Since, before: Bool) -> Bool {
        func same(_ a: CGFloat, _ b: CGFloat) -> Bool { abs(a - b) < 1 }
        if always { return true }
        switch since {
        case .apples: return true
        case .emoji: return false
        case .nothing: break
        }
        if same(first, full - height) || same(first, bare - height) { return true }
        return first > full + 1 && before
    }
}
