import UIKit

/// The iPhone keyboard's key-press balloon, and the press-and-hold picker (accents, skin tones).
/// Frames passed in are in the container's coordinates; the view sizes itself around the shape.
final class CalloutView: UIView {
    static let neck: CGFloat = 8
    /// The shortest time a key's pop-up shows, however quick the tap.
    static let leastShown: CFTimeInterval = 0.1
    /// How long it stays after the finger has lifted.
    static let lingers: CFTimeInterval = 0.065
    /// When it was put on screen.
    let shownAt = CACurrentMediaTime()

    private let shape = CAShapeLayer()
    private let glass = CAGradientLayer()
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
        glass.isHidden = true
        layer.addSublayer(glass)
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
        panelStyle = false
        labels.forEach { $0.removeFromSuperview() }
        labels = []
        highlight.path = nil
        let w = k.width + 23.5
        var h: CGFloat = 65
        var b = CGRect(x: k.midX - w / 2, y: k.minY - 3.3 - h, width: w, height: h)
        b.origin.x = min(max(b.minX, container.minX + 1), container.maxX - 1 - w)
        let pad: CGFloat = 10
        var letterBox = CGRect(x: pad, y: pad + labelOffset, width: w, height: h)
        if b.minY < topLimit {
            let room = k.minY - 3.3 - topLimit
            if room >= 40 {
                // A little short of room (the top row under the full bar, or the second row without it):
                // a shorter bubble, still above the key.
                h = room
                b = CGRect(x: b.minX, y: topLimit, width: w, height: h)
                letterBox.size.height = h
            } else if room >= 25 {
                // The top row under the bar, with iOS's strip above the keyboard (see HostStrip): over the bar as
                // always, and as tall, so its bottom comes down over the top of the key.
                h = 45.7
                b = CGRect(x: b.minX, y: topLimit, width: w, height: h)
                letterBox.size.height = h
            } else {
                // Top row: iOS hides anything drawn above a keyboard from another maker, and gives it no room over
                // the top row, so the bubble grows from the keyboard's top edge down over the key, wider than it,
                // with the letter high up where Apple's would rise to (in the key's middle, it looked like nothing
                // more than the key turning white).
                h = k.maxY + 4 - topLimit
                b = CGRect(x: b.minX, y: topLimit, width: w, height: h)
                letterBox.size.height = max((k.minY - topLimit) + k.height * 0.45, 40)
            }
        }
        frame = b.insetBy(dx: -pad, dy: -pad)
        let path = UIBezierPath(roundedRect: CGRect(x: pad, y: pad, width: w, height: h), cornerRadius: 13)
        showGlass(CGRect(x: pad, y: pad, width: w, height: h), radius: 13)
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
        label.frame = letterBox
        options = [text]
        selectedIndex = nil
    }

    /// iOS 26+ press-and-hold menu: a rounded panel floating just above the key with the plain letter in it,
    /// highlighted in grey to begin with; more rows above it when one row would be too wide. Measured on
    /// Apple's keyboard (iOS 27.2, 402pt wide): cells 37.3pt apart, rows 67.5pt tall with a 47.3pt
    /// highlight, 9.5pt padding at the sides, 3.5pt above the key, kept 8.3pt in from the screen's edges,
    /// shown and hidden without animation. The plain letter's cell sits over the key unless that would push
    /// the panel off the screen. A third-party keyboard can't draw above its own view, so when there isn't
    /// room the rows get shorter and, failing that, the panel comes down over the key.
    func showPanel(_ rows: [[String]], base: (row: Int, col: Int), key k: CGRect, container: CGRect,
                   topLimit: CGFloat, cellWidth: CGFloat, font: UIFont, theme: KeyboardTheme, labelOffset: CGFloat = 0) {
        self.theme = theme
        labels.forEach { $0.removeFromSuperview() }
        labels = []
        let pad: CGFloat = 9.5, edge: CGFloat = 8.3, gap: CGFloat = 3.5
        let cols = rows.map(\.count).max() ?? 1
        let w = CGFloat(cols) * cellWidth + 2 * pad
        var rowH: CGFloat = 67.5
        let room = k.minY - gap - topLimit
        if CGFloat(rows.count) * rowH > room { rowH = max(54, room / CGFloat(rows.count)) }
        let h = CGFloat(rows.count) * rowH
        var x = k.midX - (CGFloat(base.col) + 0.5) * cellWidth - pad
        x = max(container.minX + edge, min(x, container.maxX - edge - w))
        let y = max(k.minY - gap - h, topLimit)
        let panel = CGRect(x: x, y: y, width: w, height: h)

        let margin: CGFloat = 12
        frame = panel.insetBy(dx: -margin, dy: -margin)
        let local = CGRect(x: margin, y: margin, width: w, height: h)
        let path = UIBezierPath(roundedRect: local, cornerRadius: min(20, rowH / 2))
        showGlass(local, radius: min(20, rowH / 2))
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

        // Rows go up from the one nearest the key; a short row lines up on the plain letter's side.
        let cellH = rowH - 20
        let alignRight = base.col > 0 && base.col == rows[base.row].count - 1
        options = []
        cellsInContainer = []
        for (r, row) in rows.enumerated() {
            let top = panel.maxY - CGFloat(r + 1) * rowH + (rowH - cellH) / 2
            let shift = alignRight ? CGFloat(cols - row.count) * cellWidth : 0
            for (c, text) in row.enumerated() {
                let cell = CGRect(x: panel.minX + pad + shift + CGFloat(c) * cellWidth, y: top, width: cellWidth, height: cellH)
                options.append(text)
                cellsInContainer.append(cell)
                let label = makeLabel(text, font: font)
                label.frame = cell.offsetBy(dx: -frame.minX, dy: -frame.minY + labelOffset)
            }
        }
        panelStyle = true
        let start = rows[..<base.row].reduce(0) { $0 + $1.count } + base.col
        select(index: min(start, options.count - 1))
    }

    /// iOS 26+ panel: the highlight is grey and the letters stay dark.
    private var panelStyle = false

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

    /// Picks the option under the finger (in the container's coordinates). With more than one row, the
    /// finger's height picks the row: the bottom row until it is moved up into a row above.
    func select(atX x: CGFloat, y: CGFloat? = nil) {
        guard !cellsInContainer.isEmpty else { return }
        var candidates = Array(cellsInContainer.indices)
        if let y, Set(cellsInContainer.map(\.minY)).count > 1 {
            let rowTops = Set(cellsInContainer.map(\.minY)).sorted()
            let rowH = rowTops.count > 1 ? rowTops[1] - rowTops[0] : 0
            // The row whose band (cell plus its share of the panel) holds the finger; below the panel is the bottom row.
            let row = rowTops.last { y >= $0 - (rowH - cellsInContainer[0].height) / 2 } ?? rowTops[0]
            candidates = candidates.filter { cellsInContainer[$0].minY == row }
        }
        var best = candidates[0]
        var bestDistance = CGFloat.greatestFiniteMagnitude
        for i in candidates {
            let cell = cellsInContainer[i]
            let d = cell.contains(CGPoint(x: x, y: cell.midY)) ? 0 : min(abs(cell.minX - x), abs(cell.maxX - x))
            if d < bestDistance { bestDistance = d; best = i }
        }
        if best != selectedIndex { select(index: best) }
    }

    private func select(index: Int) {
        selectedIndex = index
        if panelStyle {
            // iOS 26+: a grey rounded square behind the letter, which stays dark.
            let cell = cellsInContainer[index].offsetBy(dx: -frame.minX, dy: -frame.minY)
            highlight.path = UIBezierPath(roundedRect: cell, cornerRadius: 10).cgPath
            highlight.fillColor = (theme.dark ? UIColor(white: 1, alpha: 0.11) : KeyboardTheme.rgb(228, 228, 230)).cgColor
            return
        }
        for (i, label) in labels.enumerated() {
            label.textColor = i == index ? .white : theme.textColor
        }
        let cell = labels[index].frame.insetBy(dx: 1, dy: 1)
        highlight.path = UIBezierPath(roundedRect: cell, cornerRadius: min(theme.cornerRadius + 1, cell.height / 2)).cgPath
        highlight.fillColor = theme.blue.cgColor
    }

    /// Dark pop-ups shade from top to bottom, as Apple's do.
    private func showGlass(_ box: CGRect, radius: CGFloat) {
        glass.isHidden = theme.bubbleGlass == nil
        glass.frame = box
        glass.cornerRadius = radius
        glass.masksToBounds = true
        glass.colors = theme.bubbleGlass?.map(\.cgColor)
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
        panelStyle = false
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
