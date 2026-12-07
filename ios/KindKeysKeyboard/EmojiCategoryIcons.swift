import CoreText
import UIKit

/// The emoji panel's category icons, drawn to match Apple's iPhone emoji keyboard (iOS 26/27), whose icons
/// aren't SF Symbols. Traced from the iOS 27 simulator at 3x: each sits in a 16 x 16 pt box, in Apple's
/// 1 pt line weight, and is returned as a template image so the panel can tint it grey or black.
enum EmojiCategoryIcons {
    /// The icon for an emoji category ("recent" for Frequently Used), or nil if there's no drawing for it.
    static func image(for category: String) -> UIImage? {
        if let cached = cache[category] { return cached }
        guard let icon = icons[category] else { return nil }
        let format = UIGraphicsImageRendererFormat.preferred()
        // A point of room around the 16 pt box: a few lines reach a little past it, as Apple's do.
        let image = UIGraphicsImageRenderer(size: CGSize(width: 18, height: 18), format: format).image { context in
            let cg = context.cgContext
            cg.translateBy(x: 1 + icon.dx, y: 1)
            UIColor.black.setFill()
            UIColor.black.setStroke()
            for layer in icon.layers { draw(layer, in: cg) }
        }.withRenderingMode(.alwaysTemplate)
        cache[category] = image
        return image
    }

    private static var cache: [String: UIImage] = [:]

    private struct Icon {
        let dx: CGFloat
        let layers: [Layer]
    }

    private enum Layer {
        case stroke(String, width: CGFloat, cap: CGLineCap = .round, join: CGLineJoin = .round)
        case fill(String)
        case fillEvenOdd(String)
        case fillClipped(String, clip: String)
        /// Clears what's drawn so far inside the path (the bear's head over the inside of its ears).
        case erase(String)
        /// Text in the system font (Apple's own), sized and placed so its ink fills left/top/bottom.
        case text(String, left: CGFloat, top: CGFloat, bottom: CGFloat, weight: UIFont.Weight)
    }

    private static func draw(_ layer: Layer, in cg: CGContext) {
        switch layer {
        case let .stroke(d, width, cap, join):
            cg.addPath(path(d))
            cg.setLineWidth(width)
            cg.setLineCap(cap)
            cg.setLineJoin(join)
            cg.strokePath()
        case let .fill(d):
            cg.addPath(path(d))
            cg.fillPath()
        case let .fillEvenOdd(d):
            cg.addPath(path(d))
            cg.fillPath(using: .evenOdd)
        case let .fillClipped(d, clip):
            cg.saveGState()
            cg.addPath(path(clip))
            cg.clip()
            cg.addPath(path(d))
            cg.fillPath()
            cg.restoreGState()
        case let .erase(d):
            cg.saveGState()
            cg.setBlendMode(.clear)
            cg.addPath(path(d))
            cg.fillPath()
            cg.restoreGState()
        case let .text(text, left, top, bottom, weight):
            // Measure the ink at a trial size, then scale the font so the ink is as tall as Apple's.
            func ink(_ size: CGFloat) -> (UIFont, CGRect) {
                let font = UIFont.systemFont(ofSize: size, weight: weight)
                let line = CTLineCreateWithAttributedString(NSAttributedString(string: text, attributes: [.font: font]))
                return (font, CTLineGetImageBounds(line, nil))
            }
            let trial = ink(10)
            guard trial.1.height > 0 else { return }
            let (font, bounds) = ink(10 * (bottom - top) / trial.1.height)
            // Image bounds are measured up from the baseline; UIKit draws text from the top of the line.
            let baseline = top + bounds.maxY
            NSAttributedString(string: text, attributes: [.font: font, .foregroundColor: UIColor.black])
                .draw(at: CGPoint(x: left - bounds.minX, y: baseline - font.ascender))
        }
    }

    /// Reads the subset of SVG path data the icons use: absolute M, L, Q, C and Z.
    private static func path(_ d: String) -> CGPath {
        let path = CGMutablePath()
        var tokens = d.replacingOccurrences(of: ",", with: " ").split(separator: " ").map(String.init)[...]
        var command = "M"
        func number() -> CGFloat { CGFloat(Double(tokens.popFirst() ?? "0") ?? 0) }
        func point() -> CGPoint { let x = number(); return CGPoint(x: x, y: number()) }
        while var token = tokens.first {
            if let letter = token.first, letter.isLetter {
                command = String(letter)
                token.removeFirst()
                tokens.removeFirst()
                if !token.isEmpty { tokens.insert(token, at: tokens.startIndex) }
                if command == "Z" { path.closeSubpath(); continue }
            }
            switch command {
            case "M": path.move(to: point()); command = "L"
            case "L": path.addLine(to: point())
            case "Q": let c = point(); path.addQuadCurve(to: point(), control: c)
            case "C": let c1 = point(), c2 = point(); path.addCurve(to: point(), control1: c1, control2: c2)
            default: tokens.removeFirst()
            }
        }
        return path
    }

    private static let icons: [String: Icon] = [
        // Frequently Used: a clock at nine.
        "recent": Icon(dx: 0, layers: [
            .stroke("M0.5 8 C0.5 3.858 3.858 0.5 8 0.5 C12.142 0.5 15.5 3.858 15.5 8 C15.5 12.142 12.142 15.5 8 15.5 C3.858 15.5 0.5 12.142 0.5 8 Z", width: 1),
            .stroke("M8.17 2 L8.17 8.17 L4 8.17", width: 1, cap: .butt, join: .miter),
        ]),
        // Smileys & People: an open grin.
        "people": Icon(dx: -0.133, layers: [
            .stroke("M0.6 8 C0.6 3.869 3.949 0.52 8.08 0.52 C12.211 0.52 15.56 3.869 15.56 8 C15.56 12.131 12.211 15.48 8.08 15.48 C3.949 15.48 0.6 12.131 0.6 8 Z", width: 1),
            .fill("M5.13 6.08 C5.13 5.544 5.443 5.11 5.83 5.11 C6.217 5.11 6.53 5.544 6.53 6.08 C6.53 6.616 6.217 7.05 5.83 7.05 C5.443 7.05 5.13 6.616 5.13 6.08 Z"),
            .fill("M9.8 6.08 C9.8 5.544 10.113 5.11 10.5 5.11 C10.887 5.11 11.2 5.544 11.2 6.08 C11.2 6.616 10.887 7.05 10.5 7.05 C10.113 7.05 9.8 6.616 9.8 6.08 Z"),
            .stroke("M3.71 9.4 Q8.16 10.88 12.61 9.4 C12.61 11.72 10.62 13.6 8.16 13.6 C5.7 13.6 3.71 11.72 3.71 9.4 Z", width: 1),
            .fillClipped("M2 11.3 Q8.16 12.9 14.3 11.3 L14.3 16 L2 16 Z", clip: "M3.71 9.4 Q8.16 10.88 12.61 9.4 C12.61 11.72 10.62 13.6 8.16 13.6 C5.7 13.6 3.71 11.72 3.71 9.4 Z"),
        ]),
        // Animals & Nature: a bear's face.
        "nature": Icon(dx: -0.267, layers: [
            .stroke("M1.23 3.3 C1.23 1.781 2.461 0.55 3.98 0.55 C5.499 0.55 6.73 1.781 6.73 3.3 C6.73 4.819 5.499 6.05 3.98 6.05 C2.461 6.05 1.23 4.819 1.23 3.3 Z", width: 1),
            .stroke("M9.93 3.3 C9.93 1.781 11.161 0.55 12.68 0.55 C14.199 0.55 15.43 1.781 15.43 3.3 C15.43 4.819 14.199 6.05 12.68 6.05 C11.161 6.05 9.93 4.819 9.93 3.3 Z", width: 1),
            .erase("M8.33 1.83 C7.2 1.83 6.1 1.95 5.3 2.7 C4.6 3.4 3.3 4.9 2.6 6.2 C1.9 7.4 1 8.6 0.85 9.85 C0.75 11 1.3 12.2 2.2 12.95 C3 13.6 4.3 13.85 5.1 14.05 C5.9 14.3 6.6 15.5 8.33 15.5 C10.06 15.5 10.76 14.3 11.56 14.05 C12.36 13.85 13.66 13.6 14.46 12.95 C15.36 12.2 15.91 11 15.81 9.85 C15.66 8.6 14.76 7.4 14.06 6.2 C13.36 4.9 12.06 3.4 11.36 2.7 C10.56 1.95 9.46 1.83 8.33 1.83 Z"),
            .stroke("M8.33 1.83 C7.2 1.83 6.1 1.95 5.3 2.7 C4.6 3.4 3.3 4.9 2.6 6.2 C1.9 7.4 1 8.6 0.85 9.85 C0.75 11 1.3 12.2 2.2 12.95 C3 13.6 4.3 13.85 5.1 14.05 C5.9 14.3 6.6 15.5 8.33 15.5 C10.06 15.5 10.76 14.3 11.56 14.05 C12.36 13.85 13.66 13.6 14.46 12.95 C15.36 12.2 15.91 11 15.81 9.85 C15.66 8.6 14.76 7.4 14.06 6.2 C13.36 4.9 12.06 3.4 11.36 2.7 C10.56 1.95 9.46 1.83 8.33 1.83 Z", width: 1),
            .fill("M4.66 8.33 C4.66 7.778 4.96 7.33 5.33 7.33 C5.7 7.33 6 7.778 6 8.33 C6 8.882 5.7 9.33 5.33 9.33 C4.96 9.33 4.66 8.882 4.66 8.33 Z"),
            .fill("M10.66 8.33 C10.66 7.778 10.96 7.33 11.33 7.33 C11.7 7.33 12 7.778 12 8.33 C12 8.882 11.7 9.33 11.33 9.33 C10.96 9.33 10.66 8.882 10.66 8.33 Z"),
            .fill("M7.05 10.33 L9.61 10.33 Q10.05 10.33 9.8 10.75 L8.62 12.2 Q8.33 12.5 8.04 12.2 L6.86 10.75 Q6.61 10.33 7.05 10.33 Z"),
            .stroke("M8.33 12.2 L8.33 13.6", width: 0.67, cap: .butt),
            .stroke("M6.75 13.15 Q8.33 14.1 9.91 13.15", width: 0.75),
        ]),
        // Food & Drink: a burger in front of a cup with a straw.
        "food": Icon(dx: -0.067, layers: [
            .stroke("M7.85 7.2 L7.88 4.17 L0.64 4.17 L1.72 15.5 L3.6 15.5", width: 1, cap: .butt, join: .miter),
            .stroke("M6.8 4.1 L6.8 0.4 L10.35 1.55", width: 1, cap: .butt, join: .miter),
            .stroke("M3.75 10.5 L14.8 10.5 C15.4 10.5 15.4 10.1 15.35 9.6 C15.1 7.9 12.5 7.17 9.28 7.17 C6.05 7.17 3.45 7.9 3.21 9.6 C3.16 10.1 3.16 10.5 3.75 10.5 Z", width: 1),
            .fill("M3.6 11.0 L9.3 12.95 L15.0 11.0 C15.6 11.0 16.0 11.6 16.0 12.3 C16.0 13.0 15.6 13.66 15.0 13.66 L3.5 13.66 C2.9 13.66 2.6 13.0 2.6 12.3 C2.6 11.7 2.9 11.0 3.6 11.0 Z"),
            .stroke("M3.56 13.6 L3.56 14.6 Q3.56 15.5 4.4 15.5 L14.25 15.5 Q15.1 15.5 15.1 14.6 L15.1 13.6", width: 1),
        ]),
        // Activity: a football.
        "activity": Icon(dx: -0.2, layers: [
            .stroke("M0.83 8 C0.83 3.858 4.188 0.5 8.33 0.5 C12.472 0.5 15.83 3.858 15.83 8 C15.83 12.142 12.472 15.5 8.33 15.5 C4.188 15.5 0.83 12.142 0.83 8 Z", width: 1),
            .fillClipped("M4.05 2.75 L7.45 2.95 L7.4 6.4 L4.15 7.75 L2.5 5.35 Z", clip: "M0.73 8 C0.73 3.803 4.133 0.4 8.33 0.4 C12.527 0.4 15.93 3.803 15.93 8 C15.93 12.197 12.527 15.6 8.33 15.6 C4.133 15.6 0.73 12.197 0.73 8 Z"),
            .fillClipped("M8.3 2.05 L12.15 3.65 L15 2.6 L14 -0.6 L9.6 0.3 Z", clip: "M0.73 8 C0.73 3.803 4.133 0.4 8.33 0.4 C12.527 0.4 15.93 3.803 15.93 8 C15.93 12.197 12.527 15.6 8.33 15.6 C4.133 15.6 0.73 12.197 0.73 8 Z"),
            .fillClipped("M11.85 6.4 L13.8 8.7 L11.8 11.6 L8.7 10.8 L9.2 7.4 Z", clip: "M0.73 8 C0.73 3.803 4.133 0.4 8.33 0.4 C12.527 0.4 15.93 3.803 15.93 8 C15.93 12.197 12.527 15.6 8.33 15.6 C4.133 15.6 0.73 12.197 0.73 8 Z"),
            .fillClipped("M4.17 10.25 L7.45 11.55 L7.7 14.05 L4.75 14.25 L2.55 11.55 Z", clip: "M0.73 8 C0.73 3.803 4.133 0.4 8.33 0.4 C12.527 0.4 15.93 3.803 15.93 8 C15.93 12.197 12.527 15.6 8.33 15.6 C4.133 15.6 0.73 12.197 0.73 8 Z"),
            .fillClipped("M11.85 13.1 L14.3 12.4 L15 17 L9.5 17 L10.15 14.55 Z", clip: "M0.73 8 C0.73 3.803 4.133 0.4 8.33 0.4 C12.527 0.4 15.93 3.803 15.93 8 C15.93 12.197 12.527 15.6 8.33 15.6 C4.133 15.6 0.73 12.197 0.73 8 Z"),
            .fillClipped("M14.5 8.1 L16.5 6.9 L16.5 9.4 Z", clip: "M0.73 8 C0.73 3.803 4.133 0.4 8.33 0.4 C12.527 0.4 15.93 3.803 15.93 8 C15.93 12.197 12.527 15.6 8.33 15.6 C4.133 15.6 0.73 12.197 0.73 8 Z"),
            .stroke("M2.5 5.4 L0.8 5.8 M7.45 2.95 L8.3 2.05 M7.4 6.4 L9.2 7.4 M4.15 7.75 L4.17 10.25 M12.15 3.65 L11.85 6.4 M13.8 8.7 L14.6 8.2 M11.8 11.6 L11.85 13.1 M8.7 10.8 L7.45 11.55 M7.7 14.05 L10.15 14.55 M2.55 11.55 L0.9 11.6", width: 0.7),
        ]),
        // Travel & Places: buildings behind a car.
        "travel": Icon(dx: 0, layers: [
            .fill("M3.333 0 L10.333 0 L10.333 1 L3.333 1 Z M3.333 0 L4.333 0 L4.333 7 L3.333 7 Z M9.333 0 L10.333 0 L10.333 6 L9.333 6 Z M5.333 2 L6.333 2 L6.333 3 L5.333 3 Z M7.333 2 L8.333 2 L8.333 3 L7.333 3 Z M5.333 4 L6.333 4 L6.333 5 L5.333 5 Z M7.333 4 L8.333 4 L8.333 5 L7.333 5 Z M9.333 4 L16 4 L16 5 L9.333 5 Z M15 4 L16 4 L16 15 L15 15 Z M13 6 L14 6 L14 7 L13 7 Z M13 8 L14 8 L14 9 L13 9 Z M0 6 L4.333 6 L4.333 7 L0 7 Z M0 6 L1 6 L1 15 L0 15 Z M2 8 L3 8 L3 9 L2 9 Z"),
            .stroke("M4.5 10.67 L4.5 9.8 C4.5 8.0 6.0 7.17 8.0 7.17 C10.0 7.17 11.5 8.0 11.5 9.8 L11.5 10.67", width: 1, cap: .butt),
            .fillEvenOdd("M2.83 10.67 L13.17 10.67 Q13.67 10.67 13.67 11.17 L13.67 14.17 Q13.67 14.67 13.17 14.67 L2.83 14.67 Q2.33 14.67 2.33 14.17 L2.33 11.17 Q2.33 10.67 2.83 10.67 Z M4.17 11.33 C3.8 11.33 3.5 11.63 3.5 12 C3.5 12.37 3.8 12.67 4.17 12.67 C4.54 12.67 4.84 12.37 4.84 12 C4.84 11.63 4.54 11.33 4.17 11.33 Z M11.83 11.33 C11.46 11.33 11.16 11.63 11.16 12 C11.16 12.37 11.46 12.67 11.83 12.67 C12.2 12.67 12.5 12.37 12.5 12 C12.5 11.63 12.2 11.33 11.83 11.33 Z M5.67 13 L5.67 13.33 L3 13.33 L3 14 L13 14 L13 13.33 L10.33 13.33 L10.33 13 Z"),
            .fill("M3 14.67 L5 14.67 L5 16.003 L3 16.003 Z M11 14.67 L13 14.67 L13 16.003 L11 16.003 Z"),
        ]),
        // Objects: a light bulb.
        "objects": Icon(dx: -0.133, layers: [
            .stroke("M6.25 12.5 L6.25 11.9 C6.25 10.6 3.09 7.6 3.09 5.66 C3.09 2.81 5.4 0.5 8.25 0.5 C11.1 0.5 13.41 2.81 13.41 5.66 C13.41 7.6 10.25 10.6 10.25 11.9 L10.25 12.5", width: 1),
            .stroke("M6.25 12.5 L10.25 12.5 M6.42 12.5 L6.42 14.6 Q6.42 15.5 7.32 15.5 L9.19 15.5 Q10.09 15.5 10.09 14.6 L10.09 12.5", width: 1),
            .stroke("M6.42 14 L8.3 14", width: 0.67, cap: .butt),
            .stroke("M8.25 11.35 L8.25 8.7 L6.94 7.35 M8.25 8.7 L9.6 7.35", width: 0.7),
        ]),
        // Symbols: a postal mark and a note above & and %.
        "symbols": Icon(dx: -0.267, layers: [
            .fill("M1 0.667 L8 0.667 L8 1.667 L1 1.667 Z M1 2.667 L8 2.667 L8 3.667 L1 3.667 Z M4 3.667 L5 3.667 L5 7.667 L4 7.667 Z"),
            .fill("M11.667 0 L12.667 0 L12.667 6.4 L11.667 6.4 Z"),
            .fill("M9.206 6.999 C8.969 6.35 9.514 5.556 10.422 5.225 C11.331 4.895 12.258 5.153 12.494 5.801 C12.731 6.45 12.186 7.244 11.278 7.575 C10.369 7.905 9.442 7.647 9.206 6.999 Z"),
            .fill("M12.6 0.0 C12.9 0.6 13.6 1.0 14.2 1.6 C14.85 2.25 15.05 3.1 14.95 3.9 C14.85 4.6 14.4 5.1 13.8 5.45 C14.1 4.9 14.2 4.5 14.18 3.9 C14.15 3.0 13.6 2.3 12.95 1.85 L12.6 1.6 Z"),
            .text("&", left: 1.52, top: 9.1, bottom: 16, weight: .semibold),
            .text("%", left: 8.8, top: 9.04, bottom: 15.96, weight: .semibold),
        ]),
        // Flags: a waving flag.
        "flags": Icon(dx: -0.4, layers: [
            .stroke("M3.33 1.35 L3.33 15.67", width: 1, cap: .butt),
            .stroke("M3.33 1.6 C4.47 2.3 5.27 2.75 6.27 2.75 C8.07 2.75 9.27 1.5 11.07 1.5 C12.37 1.5 13.27 1.75 13.84 2.1 L13.84 9.1 C13.27 8.75 12.37 8.5 11.07 8.5 C9.27 8.5 8.07 9.75 6.27 9.75 C5.27 9.75 4.47 9.3 3.33 8.6", width: 1),
        ]),
    ]
}
