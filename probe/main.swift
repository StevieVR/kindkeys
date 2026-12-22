import CoreText
import UIKit

// How big each letter comes out in iOS's own lettering styles, measured the way the keyboard photos are.
let letters = Array("QWERTYUIOPASDFGHJKLZXCVBNMqwertyuiopasdfghjklzxcvbnm1234567890-/:;()$&@\".,?!'[]{}#%^*+=_\\|~<>")

func measure(_ f: UIFont, _ c: Character) -> [Double]? {
    let side = 150, s: CGFloat = 3
    guard let ctx = CGContext(data: nil, width: side, height: side, bitsPerComponent: 8, bytesPerRow: side,
                              space: CGColorSpaceCreateDeviceGray(), bitmapInfo: CGImageAlphaInfo.none.rawValue) else { return nil }
    ctx.setFillColor(gray: 0, alpha: 1); ctx.fill(CGRect(x: 0, y: 0, width: side, height: side))
    ctx.scaleBy(x: s, y: s)
    let line = CTLineCreateWithAttributedString(NSAttributedString(string: String(c), attributes: [.font: f, .foregroundColor: UIColor.white]))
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
    for c in letters { if let m = measure(f, c) { out[String(c)] = m } }
    let info: [String: Any] = ["style": name, "font": f.fontName, "size": Double(f.pointSize), "asc": Double(f.ascender), "line": Double(f.lineHeight), "cap": Double(f.capHeight), "x": Double(f.xHeight), "m": out]
    if let d = try? JSONSerialization.data(withJSONObject: info), let s = String(data: d, encoding: .utf8) { print("JSON " + s) }
}

let sizes: [CGFloat] = [21, 21.5, 22, 22.5, 23, 24, 24.5, 25, 25.5, 26]
// What any app may ask for: the system font at its own weights and widths.
for width in [0, -0.03, -0.06, -0.1] as [CGFloat] {
    for weight in [0, -0.1, -0.2] as [CGFloat] {
        for size in sizes { report("system width \(width) weight \(weight)", UIFont.systemFont(ofSize: size, weight: UIFont.Weight(weight), width: UIFont.Width(rawValue: width))) }
    }
}
// To know what Apple's own keys are drawn with.
for name in ["Compact", "Keycaps", "CompactKeycaps", "KeyCaps", "Phonepad", "PhonepadKeycaps", "Rounded", "CompactRounded"] {
    let design = UIFontDescriptor.SystemDesign(rawValue: "NSCTFontUIFontDesign" + name)
    guard let d = UIFont.systemFont(ofSize: 22).fontDescriptor.withDesign(design) else { print("none:", name); continue }
    let first = UIFont(descriptor: d, size: 22)
    print("found:", name, first.fontName)
    for size in sizes { report("design " + name, UIFont(descriptor: d, size: size)) }
}
