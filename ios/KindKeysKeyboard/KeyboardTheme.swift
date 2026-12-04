import UIKit

/// Colours of the iPhone system keyboard (light and dark).
struct KeyboardTheme {
    let dark: Bool
    /// iOS 26 and later draw rounder keys.
    let modern: Bool

    init(dark: Bool) {
        self.dark = dark
        self.modern = ProcessInfo.processInfo.operatingSystemVersion.majorVersion >= 26
    }

    var keyColor: UIColor { dark ? UIColor(white: 0.42, alpha: 1) : .white }
    /// Shift, delete, 123 and return: a darker shade before iOS 26, the same colour as letters since.
    var systemKeyColor: UIColor { modern ? keyColor : pressedKeyColor }
    /// A key while it is held down (keys without a balloon).
    var pressedKeyColor: UIColor {
        dark ? UIColor(white: 0.28, alpha: 1) : UIColor(red: 171 / 255, green: 176 / 255, blue: 186 / 255, alpha: 1)
    }
    /// iOS 26 keys are flat; earlier ones have a 1pt shadow underneath.
    var keyShadow: Bool { !modern }
    var shadowColor: UIColor {
        dark ? UIColor(white: 0, alpha: 0.45) : UIColor(red: 137 / 255, green: 138 / 255, blue: 141 / 255, alpha: 1)
    }
    var textColor: UIColor { dark ? .white : .black }
    var secondaryText: UIColor { dark ? UIColor(white: 1, alpha: 0.55) : UIColor(white: 0, alpha: 0.45) }
    var blue: UIColor { UIColor(red: 0, green: 122 / 255, blue: 1, alpha: 1) }
    var divider: UIColor { dark ? UIColor(white: 1, alpha: 0.18) : UIColor(white: 0, alpha: 0.16) }
    var suggestionHighlight: UIColor { dark ? UIColor(white: 1, alpha: 0.22) : .white }
    var cornerRadius: CGFloat { modern ? 8.5 : 5 }
    var calloutRadius: CGFloat { modern ? 12 : 9 }

    // KindKeys warning colours (same as the Android app and dashboard)
    var warnBackground: UIColor { dark ? UIColor(red: 0.227, green: 0.169, blue: 0.078, alpha: 1) : UIColor(red: 1, green: 0.945, blue: 0.839, alpha: 1) }
    var warnInk: UIColor { dark ? UIColor(red: 1, green: 0.812, blue: 0.541, alpha: 1) : UIColor(red: 0.478, green: 0.263, blue: 0, alpha: 1) }
    var wellBackground: UIColor { dark ? UIColor(red: 0.09, green: 0.153, blue: 0.224, alpha: 1) : UIColor(red: 0.89, green: 0.933, blue: 0.984, alpha: 1) }
    var wellInk: UIColor { dark ? UIColor(red: 0.663, green: 0.804, blue: 0.961, alpha: 1) : UIColor(red: 0.114, green: 0.31, blue: 0.549, alpha: 1) }
}

/// Key sizes and spacing of the iPhone system keyboard.
struct KeyboardMetrics {
    let width: CGFloat
    let landscape: Bool

    init(width: CGFloat) {
        self.width = width
        self.landscape = width > 500
    }

    var rowHeight: CGFloat { landscape ? 40 : 54 }
    var verticalGap: CGFloat { landscape ? 6 : 12 }
    var keyHeight: CGFloat { rowHeight - verticalGap }
    var sideInset: CGFloat { 3 }
    var gap: CGFloat { landscape ? 5 : 6 }
    var letterWidth: CGFloat { (width - 2 * sideInset - 9 * gap) / 10 }
    var systemWidth: CGFloat { (letterWidth * 1.29).rounded() }
    var returnWidth: CGFloat { (letterWidth * 2.65).rounded() }
    var topBarHeight: CGFloat { landscape ? 36 : 45 }
    var keysHeight: CGFloat { rowHeight * 4 }
    var showsCallouts: Bool { !landscape }
}

enum ShiftState {
    case off, on, locked
}
