import UIKit

/// iOS 26 and later draw the keyboard differently (flat keys, all one colour, symbols on the return key).
let isModernKeyboard = ProcessInfo.processInfo.operatingSystemVersion.majorVersion >= 26

/// Colours of the iPhone system keyboard (light and dark). The iOS 26+ values were measured from
/// screenshots of Apple's keyboard on the iOS 27 simulator.
struct KeyboardTheme {
    let dark: Bool
    let modern: Bool

    init(dark: Bool) {
        self.dark = dark
        self.modern = isModernKeyboard
    }

    static func rgb(_ r: CGFloat, _ g: CGFloat, _ b: CGFloat) -> UIColor {
        UIColor(red: r / 255, green: g / 255, blue: b / 255, alpha: 1)
    }

    var keyColor: UIColor {
        guard dark else { return .white }
        return modern ? Self.rgb(68, 68, 68) : UIColor(white: 0.42, alpha: 1)
    }
    /// Shift, delete, 123 and return: a darker shade before iOS 26, the same colour as letters since.
    var systemKeyColor: UIColor { modern ? keyColor : pressedKeyColor }
    /// A key while it is held down (keys without a balloon). iOS 26+ values measured from a screen
    /// recording of Apple's keyboard (delete held down).
    var pressedKeyColor: UIColor {
        if modern { return dark ? Self.rgb(125, 125, 125) : Self.rgb(189, 190, 195) }
        return dark ? UIColor(white: 0.28, alpha: 1) : Self.rgb(171, 176, 186)
    }
    /// iOS 26+: a letter key under its pop-up bubble turns a lighter grey (dark) or a pale grey (light).
    var pressedCharacterColor: UIColor {
        guard modern else { return pressedKeyColor }
        return dark ? Self.rgb(101, 101, 101) : Self.rgb(223, 224, 228)
    }
    /// The iOS 26+ pop-up bubble above a pressed letter.
    var bubbleColor: UIColor { dark ? Self.rgb(86, 86, 86) : .white }
    /// Apple's dark pop-ups are glass: over the keys they go from this grey at the top to this one by the key.
    var bubbleGlass: [UIColor]? { dark ? [Self.rgb(78, 78, 78), Self.rgb(94, 94, 94)] : nil }
    /// The blue return key while held down.
    var pressedBlue: UIColor { Self.rgb(0, 96, 214) }
    /// iOS 26+ return key when there is nothing to send or search yet (greyed out).
    var disabledKeyColor: UIColor {
        guard modern else { return systemKeyColor }
        return dark ? Self.rgb(121, 121, 121) : Self.rgb(192, 193, 197)
    }
    /// Its symbol, which Apple makes faint.
    var disabledText: UIColor { modern ? UIColor(white: dark ? 1 : 0, alpha: 0.1) : secondaryText }
    /// iOS 26+ keys are glass: what's behind the keyboard tints them. Measured over bright stripes on the
    /// iOS 27 simulator: dark keys are grey 182 at 24% over iOS's keyboard background (exactly 68 on a plain one,
    /// where 185 came out as 69). Light keys stay pure white on a plain background yet pick up a little colour
    /// over bright ones, which takes a blend mode iOS doesn't apply to a third-party keyboard. A plain one is
    /// what's behind nearly every app's keyboard, so they're pure white (92% white came out as 253, not 255).
    var glassKeys: Bool { modern }
    var glassColor: UIColor { dark ? UIColor(white: 182 / 255, alpha: 0.24) : .white }
    /// iOS 26 keys are flat; earlier ones have a 1pt shadow underneath.
    var keyShadow: Bool { !modern }
    var shadowColor: UIColor {
        dark ? UIColor(white: 0, alpha: 0.45) : Self.rgb(137, 138, 141)
    }
    var textColor: UIColor { dark ? .white : .black }
    var secondaryText: UIColor { dark ? UIColor(white: 1, alpha: 0.55) : UIColor(white: 0, alpha: 0.45) }
    /// The line behind a finger swiping over the letters (from a film of Apple's keyboard on iOS 27.2).
    var trailColor: UIColor { dark ? Self.rgb(152, 156, 164).withAlphaComponent(0.53) : Self.rgb(165, 170, 175).withAlphaComponent(0.44) }
    /// iOS doesn't tell a keyboard about touches where it's completely see-through, as between the keys: they'd be lost.
    /// This is there for iOS and can't be seen.
    var touchable: UIColor { UIColor(white: dark ? 0 : 1, alpha: 0.012) }
    /// The words in the suggestion bar (grey on iOS 26+, as on Apple's keyboard).
    var suggestionText: UIColor {
        guard modern else { return textColor }
        return dark ? Self.rgb(166, 166, 166) : Self.rgb(74, 74, 76)
    }
    var blue: UIColor { Self.rgb(0, 122, 255) }
    var divider: UIColor {
        if modern { return dark ? Self.rgb(49, 49, 51) : Self.rgb(211, 212, 217) }
        return dark ? UIColor(white: 1, alpha: 0.18) : UIColor(white: 0, alpha: 0.16)
    }
    /// The suggestion that return or space will pick: a pill on iOS 26+, a little lighter than what's behind it, and
    /// its word.
    var suggestionPicked: UIColor { dark ? .white : UIColor(white: 0, alpha: 0.81) }
    var suggestionHighlight: UIColor {
        if modern { return UIColor(white: 1, alpha: dark ? 0.372 : 0.33) }
        return dark ? UIColor(white: 1, alpha: 0.22) : .white
    }
    var cornerRadius: CGFloat { modern ? 8 : 5 }
    var calloutRadius: CGFloat { modern ? 12 : 9 }

    // KindKeys warning colours (same as the Android app and dashboard)
    var warnBackground: UIColor { dark ? UIColor(red: 0.227, green: 0.169, blue: 0.078, alpha: 1) : UIColor(red: 1, green: 0.945, blue: 0.839, alpha: 1) }
    var warnInk: UIColor { dark ? UIColor(red: 1, green: 0.812, blue: 0.541, alpha: 1) : UIColor(red: 0.478, green: 0.263, blue: 0, alpha: 1) }
    var wellBackground: UIColor { dark ? UIColor(red: 0.09, green: 0.153, blue: 0.224, alpha: 1) : UIColor(red: 0.89, green: 0.933, blue: 0.984, alpha: 1) }
    var wellInk: UIColor { dark ? UIColor(red: 0.663, green: 0.804, blue: 0.961, alpha: 1) : UIColor(red: 0.114, green: 0.31, blue: 0.549, alpha: 1) }
}

/// Key sizes and spacing of the iPhone system keyboard.
///
/// iOS 26+ portrait, measured on Apple's keyboard (iPhone 17, 402pt wide): keys 6.5pt from the edges with
/// 6pt between them (so letters are 33.5pt wide), 43pt tall on a 54pt row, the first row 8pt below the
/// top of the keys area. Shift and delete are a letter pitch + 6 wide; 123 and return 2.5 pitches − 6.
struct KeyboardMetrics {
    let width: CGFloat
    let landscape: Bool
    let modern: Bool

    init(width: CGFloat) {
        self.width = width
        self.landscape = width > 500
        self.modern = isModernKeyboard && width <= 500
    }

    var rowHeight: CGFloat { landscape ? 40 : 54 }
    var verticalGap: CGFloat { landscape ? 6 : (modern ? 11 : 12) }
    var keyHeight: CGFloat { rowHeight - verticalGap }
    /// Top of the first row of keys inside the keys area.
    var firstRowTop: CGFloat { modern ? 8 : verticalGap / 2 }
    var sideInset: CGFloat { modern ? 6.5 : 3 }
    var gap: CGFloat { landscape ? 5 : 6 }
    /// Distance from one letter key to the next.
    var pitch: CGFloat { (width - 2 * sideInset + gap) / 10 }
    var letterWidth: CGFloat { pitch - gap }
    var systemWidth: CGFloat { modern ? pitch + gap : (letterWidth * 1.29).rounded() }
    var returnWidth: CGFloat { modern ? 2.5 * pitch - gap : (letterWidth * 2.65).rounded() }
    /// The suggestion bar. iOS 26+: as tall as makes the keyboard's top line up with Apple's (545pt on an
    /// 874pt screen, with the view ending at 799: 254pt in all, 213 of them keys).
    var topBarHeight: CGFloat { landscape ? 36 : (modern ? 41 : 45) }
    /// iOS 26+: the words' middle sits this far above the bottom of the bar (Apple's are at 570.7pt on an
    /// 874pt screen, measured on the iOS 27.2 simulator).
    var suggestionCentreFromBottom: CGFloat { 15.6 }
    /// The keys area: on iOS 26+ the last row ends at the bottom, right above iOS's globe and mic bar.
    var keysHeight: CGFloat { modern ? firstRowTop + 3 * rowHeight + keyHeight : rowHeight * 4 }
    /// iOS 26+: Apple's rows sit 4pt lower than ours can (its space bar ends at 803 on an 874pt screen,
    /// the view iOS gives a third-party keyboard at 799). Hanging the keys below the view was tried, but
    /// iOS cuts off what's outside it (square-bottomed bottom row), so the keys stay inside: same sizes
    /// and spacing as Apple's, 4pt higher.
    var bottomOverhang: CGFloat { 0 }
    /// Above the keys area where there's no suggestion bar. iOS 26+: 226pt in all, which puts the top line where
    /// Apple's keyboard without suggestions has it, about 24pt above the first row.
    var bareTopHeight: CGFloat { modern ? 13 : topBarHeight }
    /// The height iOS 26+ gives a keyboard from another maker until it asks for its own, where it's been seen (iPhones
    /// up to 402pt wide, upright).
    var usualHeight: CGFloat? { modern && width <= 402 ? 216 : nil }
    var showsCallouts: Bool { !landscape }
}

enum ShiftState {
    case off, on, locked
}
