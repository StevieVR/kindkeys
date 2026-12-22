import UIKit

/// The letters on the keys. Apple's iOS 26+ keyboard is lettered in SF Compact, whose round letters are narrower than
/// the system font's at the same height. Measured letter by letter on the iOS 27.2 simulator against photos of Apple's
/// keyboard: every capital, digit and small letter came out the same width and height, to the pixel.
enum KeyLettering {
    /// Apple's letters all stand on one line, this far below the key's middle.
    static let baseline: CGFloat = 6.57

    private static var made: [String: UIFont] = [:]

    /// SF Compact comes with iOS, but there's no name for it in the headers. If an iOS ever has none by this name, the
    /// keys are lettered in the system font, as they were before.
    static func font(_ size: CGFloat, weight: UIFont.Weight = .regular, raised: Bool = false) -> UIFont {
        let name = "\(size) \(weight.rawValue) \(raised)"
        if let font = made[name] { return font }
        let system = UIFont.systemFont(ofSize: size, weight: weight)
        var look = system.fontDescriptor.withDesign(UIFontDescriptor.SystemDesign(rawValue: "NSCTFontUIFontDesignCompact"))
            ?? system.fontDescriptor
        if raised {
            // Brackets, dashes and slashes at the height of capitals, not of small letters.
            look = look.addingAttributes([.featureSettings: [[
                UIFontDescriptor.FeatureKey.type: kCaseSensitiveLayoutType,
                UIFontDescriptor.FeatureKey.selector: kCaseSensitiveLayoutOnSelector,
            ]]])
        }
        let font = UIFont(descriptor: look, size: size)
        made[name] = font
        return font
    }

    /// How far to move a label that's centred on its key for its letters to stand on this line.
    static func offset(_ font: UIFont, baseline: CGFloat = baseline) -> CGFloat {
        baseline - (font.ascender - font.lineHeight / 2)
    }
}
