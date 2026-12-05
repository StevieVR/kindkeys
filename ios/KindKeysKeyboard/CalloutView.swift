import UIKit

/// The iPhone keyboard's key-press balloon, and the press-and-hold picker (accents, skin tones).
/// Frames passed in are in the container's coordinates; the view sizes itself around the shape.
final class CalloutView: UIView {
    static let neck: CGFloat = 8

    private let shape = CAShapeLayer()
    private let highlight = CAShapeLayer()
    private var labels: [UILabel] = []
    private var cellsInContainer: [CGRect] = []
    private var options: [String] = []
    private var theme = KeyboardTheme(dark: false)
    private(set) var selectedIndex: Int?

    var selectedText: String? { selectedIndex.map { options[$0] } }

    override init(frame: CGRect) {
        super.init(frame: frame)
        isUserInteractionEnabled = false
        layer.addSublayer(shape)
        layer.addSublayer(highlight)
        shape.shadowColor = UIColor.black.cgColor
        shape.shadowOpacity = 0.3
        shape.shadowRadius = 3
        shape.shadowOffset = CGSize(width: 0, height: 1.5)
    }

    required init?(coder: NSCoder) { fatalError("init(coder:) has not been implemented") }

    /// The balloon that pops up over a pressed letter.
    func showKey(_ text: String, font: UIFont, key k: CGRect, container: CGRect, balloonHeight h: CGFloat,
                 theme: KeyboardTheme, labelOffset: CGFloat = 0) {
        self.theme = theme
        let expand = (k.width * 0.32).rounded()
        var b = CGRect(x: k.minX - expand, y: k.minY - Self.neck - h, width: k.width + 2 * expand, height: h)
        b.origin.x = min(max(b.minX, container.minX + 1), container.maxX - 1 - b.width)
        b = b.union(CGRect(x: k.minX, y: b.minY, width: k.width, height: h))
        let origin = draw(key: k, balloon: b, below: false)
        let label = makeLabel(text, font: font)
        label.textColor = theme.textColor
        label.frame = b.offsetBy(dx: -origin.x, dy: -origin.y + labelOffset - 1)
        options = [text]
        selectedIndex = nil
    }

    /// iOS 26+ key preview: a separate rounded bubble floating just above the pressed key, no neck.
    /// Measured from a screen recording of Apple's keyboard: 23.5pt wider than the key, 65pt tall,
    /// its bottom 3.3pt above the key, shown and hidden without animation.
    /// A third-party keyboard can't draw above its own view, so near the top the bubble slides down
    /// over the key instead of being cut off.
    func showBubble(_ text: String, font: UIFont, key k: CGRect, container: CGRect, topLimit: CGFloat,
                    theme: KeyboardTheme, labelOffset: CGFloat = 0) {
        self.theme = theme
        labels.forEach { $0.removeFromSuperview() }
        labels = []
        highlight.path = nil
        let w = k.width + 23.5
        var h: CGFloat = 65
        var b = CGRect(x: k.midX - w / 2, y: k.minY - 3.3 - h, width: w, height: h)
        b.origin.x = min(max(b.minX, container.minX + 1), container.maxX - 1 - w)
        if b.minY < topLimit {
            let room = k.minY - 3.3 - topLimit
            if room >= 52 {
                // A little short of room (second row): a slightly shorter bubble, still above the key.
                h = room
                b = CGRect(x: b.minX, y: topLimit, width: w, height: h)
            } else {
                // Top row: no room above, so it slides down over the key.
                b.origin.y = topLimit
            }
        }
        let pad: CGFloat = 10
        frame = b.insetBy(dx: -pad, dy: -pad)
        let path = UIBezierPath(roundedRect: CGRect(x: pad, y: pad, width: w, height: h), cornerRadius: 13)
        shape.frame = bounds
        highlight.frame = bounds
        shape.path = path.cgPath
        shape.shadowPath = path.cgPath
        shape.fillColor = theme.bubbleColor.cgColor
        shape.strokeColor = nil
        shape.lineWidth = 0
        shape.shadowOpacity = theme.dark ? 0.35 : 0.16
        shape.shadowRadius = 6
        shape.shadowOffset = CGSize(width: 0, height: 2)
        let label = makeLabel(text, font: font)
        label.adjustsFontSizeToFitWidth = false
        label.frame = CGRect(x: pad, y: pad + labelOffset, width: w, height: h)
        options = [text]
        selectedIndex = nil
    }

    /// The row of alternatives shown after holding a key. Slide to choose; the one under the finger is blue.
    func showOptions(_ opts: [String], key k: CGRect, container: CGRect, topLimit: CGFloat, balloonHeight h: CGFloat,
                     cellWidth: CGFloat, font: UIFont, theme: KeyboardTheme) {
        self.theme = theme
        let pad: CGFloat = 5
        let width = CGFloat(opts.count) * cellWidth + 2 * pad
        let leftToRight = k.midX < container.midX
        var x = leftToRight ? k.minX - pad : k.maxX + pad - width
        x = min(max(x, container.minX + 1), container.maxX - 1 - width)
        var b = CGRect(x: x, y: k.minY - Self.neck - h, width: width, height: h)
        let below = b.minY < topLimit
        if below { b.origin.y = k.maxY + Self.neck }
        b = b.union(CGRect(x: k.minX, y: b.minY, width: k.width, height: h))
        let origin = draw(key: k, balloon: b, below: below)

        options = leftToRight ? opts : opts.reversed()
        cellsInContainer = options.indices.map { i in
            CGRect(x: x + pad + CGFloat(i) * cellWidth, y: b.minY + 4, width: cellWidth, height: h - 8)
        }
        for (i, text) in options.enumerated() {
            let label = makeLabel(text, font: font)
            label.frame = cellsInContainer[i].offsetBy(dx: -origin.x, dy: -origin.y)
        }
        select(index: leftToRight ? 0 : options.count - 1)
    }

    /// Picks the option under the finger (x in the container's coordinates).
    func select(atX x: CGFloat) {
        guard !cellsInContainer.isEmpty else { return }
        var best = 0
        var bestDistance = CGFloat.greatestFiniteMagnitude
        for (i, cell) in cellsInContainer.enumerated() {
            let d = cell.contains(CGPoint(x: x, y: cell.midY)) ? 0 : min(abs(cell.minX - x), abs(cell.maxX - x))
            if d < bestDistance { bestDistance = d; best = i }
        }
        if best != selectedIndex { select(index: best) }
    }

    private func select(index: Int) {
        selectedIndex = index
        for (i, label) in labels.enumerated() {
            label.textColor = i == index ? .white : theme.textColor
        }
        let cell = labels[index].frame.insetBy(dx: 1, dy: 1)
        highlight.path = UIBezierPath(roundedRect: cell, cornerRadius: min(theme.cornerRadius + 1, cell.height / 2)).cgPath
        highlight.fillColor = theme.blue.cgColor
    }

    private func makeLabel(_ text: String, font: UIFont) -> UILabel {
        let label = UILabel()
        label.text = text
        label.font = font
        label.textAlignment = .center
        label.adjustsFontSizeToFitWidth = true
        label.minimumScaleFactor = 0.4
        label.baselineAdjustment = .alignCenters
        label.textColor = theme.textColor
        addSubview(label)
        labels.append(label)
        return label
    }

    /// Draws the shape and moves this view over it. Returns this view's origin in container coordinates.
    private func draw(key k: CGRect, balloon b: CGRect, below: Bool) -> CGPoint {
        labels.forEach { $0.removeFromSuperview() }
        labels = []
        highlight.path = nil
        let path: UIBezierPath
        if below {
            // Build it as if it pointed up, then mirror it around the key's middle.
            let mirrored = CGRect(x: b.minX, y: 2 * k.midY - b.maxY, width: b.width, height: b.height)
            path = Self.balloonPath(key: k, balloon: mirrored, keyRadius: theme.cornerRadius, balloonRadius: theme.calloutRadius)
            path.apply(CGAffineTransform(translationX: 0, y: 2 * k.midY).scaledBy(x: 1, y: -1))
        } else {
            path = Self.balloonPath(key: k, balloon: b, keyRadius: theme.cornerRadius, balloonRadius: theme.calloutRadius)
        }
        let box = path.bounds.insetBy(dx: -6, dy: -6)
        frame = box
        path.apply(CGAffineTransform(translationX: -box.minX, y: -box.minY))
        shape.frame = bounds
        highlight.frame = bounds
        shape.path = path.cgPath
        shape.shadowPath = path.cgPath
        shape.fillColor = theme.keyColor.cgColor
        shape.strokeColor = theme.dark ? nil : UIColor(white: 0, alpha: 0.12).cgColor
        shape.lineWidth = theme.dark ? 0 : 0.5
        return box.origin
    }

    /// Key shape at the bottom, a curved neck, and a wider rounded balloon on top.
    static func balloonPath(key k: CGRect, balloon b: CGRect, keyRadius r: CGFloat, balloonRadius R: CGFloat) -> UIBezierPath {
        let neck = max(k.minY - b.maxY, 0)
        let p = UIBezierPath()
        p.move(to: CGPoint(x: k.minX, y: k.maxY - r))
        p.addLine(to: CGPoint(x: k.minX, y: k.minY))
        p.addCurve(to: CGPoint(x: b.minX, y: b.maxY),
                   controlPoint1: CGPoint(x: k.minX, y: k.minY - neck * 0.6),
                   controlPoint2: CGPoint(x: b.minX, y: b.maxY + neck * 0.4))
        p.addLine(to: CGPoint(x: b.minX, y: b.minY + R))
        p.addArc(withCenter: CGPoint(x: b.minX + R, y: b.minY + R), radius: R, startAngle: .pi, endAngle: .pi * 1.5, clockwise: true)
        p.addLine(to: CGPoint(x: b.maxX - R, y: b.minY))
        p.addArc(withCenter: CGPoint(x: b.maxX - R, y: b.minY + R), radius: R, startAngle: .pi * 1.5, endAngle: .pi * 2, clockwise: true)
        p.addLine(to: CGPoint(x: b.maxX, y: b.maxY))
        p.addCurve(to: CGPoint(x: k.maxX, y: k.minY),
                   controlPoint1: CGPoint(x: b.maxX, y: b.maxY + neck * 0.4),
                   controlPoint2: CGPoint(x: k.maxX, y: k.minY - neck * 0.6))
        p.addLine(to: CGPoint(x: k.maxX, y: k.maxY - r))
        p.addArc(withCenter: CGPoint(x: k.maxX - r, y: k.maxY - r), radius: r, startAngle: 0, endAngle: .pi / 2, clockwise: true)
        p.addLine(to: CGPoint(x: k.minX + r, y: k.maxY))
        p.addArc(withCenter: CGPoint(x: k.minX + r, y: k.maxY - r), radius: r, startAngle: .pi / 2, endAngle: .pi, clockwise: true)
        p.close()
        return p
    }
}
