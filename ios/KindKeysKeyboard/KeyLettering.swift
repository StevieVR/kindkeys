import CoreText
import UIKit

/// The letters on the keys. Apple's iOS 26+ keyboard is lettered in SF Compact, whose round letters are narrower than
/// the system font's at the same height. The sizes here were found by drawing every letter on the simulator and setting
/// it against photos of Apple's keyboard (iOS 27.2): capitals, digits, small letters and nearly every sign come out the
/// same width and height, to the pixel.
enum KeyLettering {
    /// A character on its key. Small letters are 25pt and a touch thinner than Regular (which is 458 on the font's own
    /// scale), everything else 23pt with signs raised to stand beside capitals, apart from a few small signs Apple draws
    /// bigger.
    static func font(for character: String, lower: Bool) -> UIFont {
        if lower { return font(25, thickness: 422) }
        switch character {
        case ".", ":", "_": return font(27)
        case ",", "#": return font(26.5)
        default: return font(23, raised: true)
        }
    }

    /// The line a character stands on, below the key's middle: the same for all but those bigger signs.
    static func line(for character: String) -> CGFloat {
        switch character {
        case ".", ",", "_": return 9.57
        case ":", "#": return 7.57
        default: return 6.57
        }
    }

    /// 123 and ABC on the bottom row, and the smaller 123 and #+= where shift usually is; and the line they stand on.
    static func label(_ mode: KeyboardMode, narrow: Bool) -> (font: UIFont, line: CGFloat) {
        guard narrow else { return (font(19), 5.56) }
        return mode == .symbols ? (font(15, raised: true), 4.57) : (font(16), 5.56)
    }

    private static var made: [String: UIFont] = [:]

    /// SF Compact comes with iOS, but there's no name for it in the headers. If an iOS ever has none by this name, the
    /// keys are lettered in the system font, as they were before.
    static func font(_ size: CGFloat, thickness: Int? = nil, raised: Bool = false) -> UIFont {
        let name = "\(size) \(thickness ?? 0) \(raised)"
        if let font = made[name] { return font }
        let system = UIFont.systemFont(ofSize: size)
        var look = system.fontDescriptor.withDesign(UIFontDescriptor.SystemDesign(rawValue: "NSCTFontUIFontDesignCompact"))
            ?? system.fontDescriptor
        if raised {
            // Brackets, dashes and slashes at the height of capitals, not of small letters.
            look = look.addingAttributes([.featureSettings: [[
                UIFontDescriptor.FeatureKey.type: kCaseSensitiveLayoutType,
                UIFontDescriptor.FeatureKey.selector: kCaseSensitiveLayoutOnSelector,
            ]]])
        }
        if let thickness {
            // Weights between the named ones are only had by asking for them on the font's "wght" axis.
            look = look.addingAttributes([UIFontDescriptor.AttributeName(rawValue: kCTFontVariationAttribute as String):
                [NSNumber(value: 0x7767_6874): NSNumber(value: thickness)]])
        }
        let font = UIFont(descriptor: look, size: size)
        made[name] = font
        return font
    }

    /// How far to move a label that's centred on its key for its letters to stand on this line.
    static func offset(_ font: UIFont, line: CGFloat) -> CGFloat {
        line - (font.ascender - font.lineHeight / 2)
    }
}
