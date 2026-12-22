import CoreText
import UIKit

// How big each letter comes out in iOS's own lettering styles, measured the way the keyboard photos are.
let letters = Array("QWERTYUIOPASDFGHJKLZXCVBNMqwertyuiopasdfghjklzxcvbnm1234567890-/:;()$&@\".,?!'[]{}#%^*+=_\\|~<>€£¥•”’").map(String.init) + ["123", "ABC", "#+="]

func measure(_ f: UIFont, _ c: String) -> [Double]? {
    let side = 150, s: CGFloat = 3
    guard let ctx = CGContext(data: nil, width: side, height: side, bitsPerComponent: 8, bytesPerRow: side,
                              space: CGColorSpaceCreateDeviceGray(), bitmapInfo: CGImageAlphaInfo.none.rawValue) else { return nil }
    ctx.setFillColor(gray: 0, alpha: 1); ctx.fill(CGRect(x: 0, y: 0, width: side, height: side))
    ctx.scaleBy(x: s, y: s)
    let line = CTLineCreateWithAttributedString(NSAttributedString(string: c, attributes: [.font: f, .foregroundColor: UIColor.white]))
    ctx.textPosition = CGPoint(x: 12, y: 16)
    CTLineDraw(line, ctx)
    guard let data = ctx.data else { return nil }
    let p = data.bindMemory(to: UInt8.self, capacity: side * side)
    var top = 0, ink = 0.0
    for i in 0..<(side * side) { top = max(top, Int(p[i])); ink += Double(p[i]) }
    guard top > 0 else { return nil }
    var x0 = side, x1 = -1, y0 = side, y1 = -1
    for y in 0..<side { for x in 0..<side where Double(p[y * side + x]) > 0.35 * Double(top) {
        x0 = min(x0, x); x1 = max(x1, x); y0 = min(y0, y); y1 = max(y1, y)
    } }
    let advance = CTLineGetTypographicBounds(line, nil, nil, nil)
    let bottom = Double(side - 1 - y1) / 3 - 16            // above the baseline
    let left = Double(x0) / 3 - 12
    return [Double(x1 - x0 + 1) / 3, Double(y1 - y0 + 1) / 3, ink / Double(top) / 9, bottom, left, advance].map { ($0 * 1000).rounded() / 1000 }
}

func report(_ name: String, _ f: UIFont) {
    var out: [String: [Double]] = [:]
    for c in letters { if let m = measure(f, c) { out[c] = m } }
    let info: [String: Any] = ["style": name, "font": f.fontName, "size": Double(f.pointSize), "asc": Double(f.ascender), "line": Double(f.lineHeight), "cap": Double(f.capHeight), "x": Double(f.xHeight), "m": out]
    if let d = try? JSONSerialization.data(withJSONObject: info), let s = String(data: d, encoding: .utf8) { print("JSON " + s) }
}

func compact(_ size: CGFloat, _ weight: CGFloat, capitalsForms: Bool) -> UIFont? {
    guard var d = UIFont.systemFont(ofSize: size, weight: UIFont.Weight(weight)).fontDescriptor
        .withDesign(UIFontDescriptor.SystemDesign(rawValue: "NSCTFontUIFontDesignCompact")) else { return nil }
    // Brackets, dashes and colons raised to stand beside capitals.
    if capitalsForms { d = d.addingAttributes([.featureSettings: [[UIFontDescriptor.FeatureKey.type: kCaseSensitiveLayoutType, UIFontDescriptor.FeatureKey.selector: kCaseSensitiveLayoutOnSelector]]]) }
    return UIFont(descriptor: d, size: size)
}
print("iOS", UIDevice.current.systemVersion)
// The same for symbols: width, height and ink, and how far the drawing's middle is below the image's.
let format = UIGraphicsImageRendererFormat(); format.scale = 3; format.opaque = true; format.preferredRange = .standard
func symbol(_ name: String, _ size: CGFloat, _ weight: UIImage.SymbolWeight, _ called: String) {
    guard let image = UIImage(systemName: name, withConfiguration: UIImage.SymbolConfiguration(pointSize: size, weight: weight))?.withTintColor(.black, renderingMode: .alwaysOriginal) else { print("none", name); return }
    let drawn = UIGraphicsImageRenderer(size: CGSize(width: 50, height: 50), format: format).image { c in
        UIColor.white.setFill(); c.fill(CGRect(x: 0, y: 0, width: 50, height: 50))
        image.draw(at: CGPoint(x: ((50 - image.size.width) / 2 * 3).rounded() / 3, y: ((50 - image.size.height) / 2 * 3).rounded() / 3))
    }
    guard let cg = drawn.cgImage else { return }
    let side = 150
    var p = [UInt8](repeating: 0, count: side * side)
    let ctx = CGContext(data: &p, width: side, height: side, bitsPerComponent: 8, bytesPerRow: side, space: CGColorSpaceCreateDeviceGray(), bitmapInfo: CGImageAlphaInfo.none.rawValue)!
    ctx.draw(cg, in: CGRect(x: 0, y: 0, width: side, height: side))
    var x0 = side, x1 = -1, y0 = side, y1 = -1, ink = 0.0
    for y in 0..<side { for x in 0..<side { let v = 255 - Double(p[y * side + x]); if v > 20 { ink += v / 255 }; if v > 100 { x0 = min(x0, x); x1 = max(x1, x); y0 = min(y0, y); y1 = max(y1, y) } } }
    print(String(format: "%@ %.1f %@: %.2f x %.2f ink %.0f, middle %.2f, box %.1f x %.1f", name, Double(size), called, Double(x1 - x0 + 1) / 3, Double(y1 - y0 + 1) / 3, ink, Double(y0 + y1 + 1) / 6 - 25, Double(image.size.width), Double(image.size.height)))
}
for (w, called) in [(UIImage.SymbolWeight.light, "light"), (.regular, "regular"), (.medium, "medium")] {
    for size in stride(from: 15.0, through: 24, by: 1) { symbol("chevron.compact.right", size, w, called) }
    for name in ["chevron.right", "phone", "arrow.up", "arrow.right", "checkmark", "return", "return.left"] { symbol(name, 19, w, called) }
    for size in [17.0, 18, 20, 21] { symbol("phone", size, w, called) }
}
