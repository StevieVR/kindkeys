import CoreText
import UIKit

/// One of the suggestion bar's words. It changes letter by letter, as on Apple's keyboard (measured from recordings of
/// it on an iPhone with iOS 27, 60 pictures a second): letters that are in both words stay and glide to their new
/// places, the others fade, and new ones grow in from the line they stand on, each a moment after the one before it.
final class SuggestionWord: UIView {
    private let label = UILabel()
    private let font: UIFont
    private var color = UIColor.black
    private(set) var text = ""
    /// The word's letters, each by itself, while it changes.
    private var letters: [Letter] = []
    private var turn = 0

    private enum Pace {
        /// The spring Apple's letters come in and move on: halfway after 0.05s, there after about 0.22s.
        static let speed: CGFloat = 32
        static let settled: CFTimeInterval = 0.22
        /// From one letter to the next, when one only comes, and when one goes or makes way for another. Long words
        /// don't take longer: from the first letter to the last is never more than `most`.
        static let coming: CFTimeInterval = 0.033
        static let going: CFTimeInterval = 0.05
        static let most: CFTimeInterval = 0.15
        static let fade: CFTimeInterval = 0.07
        static let smallest: CGFloat = 0.7
    }

    init(font: UIFont) {
        self.font = font
        super.init(frame: .zero)
        isUserInteractionEnabled = false
        accessibilityElementsHidden = true
        label.font = font
        label.textAlignment = .center
        label.lineBreakMode = .byTruncatingMiddle
        addSubview(label)
    }

    required init?(coder: NSCoder) { fatalError("init(coder:) has not been implemented") }

    override func layoutSubviews() {
        super.layoutSubviews()
        guard label.frame != bounds else { return }
        label.frame = bounds
        finish() // the letters' places have changed
    }

    /// Shows a word as it is.
    func show(_ new: String, color: UIColor) {
        text = new
        self.color = color
        label.text = new
        label.textColor = color
        finish()
    }

    /// The word's colour is changed at once, also while its letters move.
    func recolor(_ new: UIColor) {
        guard new != color else { return }
        color = new
        label.textColor = new
        letters.forEach { $0.color = new }
    }

    /// Changes to another word letter by letter. Returns how long that takes.
    func change(to new: String, color: UIColor) -> CFTimeInterval {
        let old = Array(text), next = Array(new)
        let from = places(old), to = places(next)
        guard new != text, window != nil, !isHidden, bounds.width > 0, from.width <= bounds.width, to.width <= bounds.width else {
            show(new, color: color)
            return 0
        }
        show(new, color: color)
        label.isHidden = true
        turn += 1

        // Side by side, letter by letter: what stays, and between that what goes and what comes in its place.
        var gone = Set<Int>(), come = Set<Int>()
        for change in next.difference(from: old) {
            switch change {
            case .remove(let i, _, _): gone.insert(i)
            case .insert(let i, _, _): come.insert(i)
            }
        }
        struct Step { var out: Letter?, new: Letter? }
        var steps = [Step](), i = 0, j = 0
        /// How far to the right of its new place the letter before was: what's beside it moves along with it.
        var shift: CGFloat?
        var waiting = [Letter]()
        func letter(_ c: Character, _ x: CGFloat) -> Letter {
            let l = Letter(c, font: font, color: color)
            l.stand(at: CGPoint(x: x, y: baseline))
            addSubview(l)
            letters.append(l)
            return l
        }
        while i < old.count || j < next.count {
            var outs = [Int](), ins = [Int]()
            while i < old.count, gone.contains(i) { outs.append(i); i += 1 }
            while j < next.count, come.contains(j) { ins.append(j); j += 1 }
            for k in 0..<max(outs.count, ins.count) {
                var step = Step()
                if k < outs.count {
                    // On its way out it's where it was, less what the letters beside it have moved.
                    let l = letter(old[outs[k]], from.x[outs[k]] - (shift ?? 0))
                    if let shift { l.glide(from: shift, speed: Pace.speed) } else { waiting.append(l) }
                    step.out = l
                }
                if k < ins.count {
                    let l = letter(next[ins[k]], to.x[ins[k]])
                    if let shift { l.glide(from: shift, speed: Pace.speed) } else { waiting.append(l) }
                    step.new = l
                }
                steps.append(step)
            }
            guard i < old.count, j < next.count else { continue }
            let l = letter(next[j], to.x[j]), moved = from.x[i] - to.x[j]
            l.glide(from: moved, speed: Pace.speed)
            if shift == nil {
                // Before the first letter that stays: they move along with that one.
                for (n, step) in steps.enumerated() where step.out != nil {
                    steps[n].out?.stand(at: CGPoint(x: from.x[n] - moved, y: baseline))
                }
                waiting.forEach { $0.glide(from: moved, speed: Pace.speed) }
                waiting = []
            }
            shift = moved
            i += 1
            j += 1
        }

        // A longer word changes from its first letter to its last, a shorter one from its last to its first.
        if next.count < old.count { steps.reverse() }
        var starts = [CFTimeInterval](), at: CFTimeInterval = 0
        for step in steps {
            starts.append(at)
            at += step.out == nil ? Pace.coming : Pace.going
        }
        let last = starts.last ?? 0, squeeze = last > Pace.most ? Pace.most / last : 1
        for (step, start) in zip(steps, starts) {
            step.out?.leave(after: start * squeeze, over: Pace.fade)
            step.new?.arrive(after: start * squeeze + (step.out == nil ? 0 : Pace.coming), speed: Pace.speed, from: Pace.smallest)
        }
        let takes = last * squeeze + Pace.coming + Pace.settled
        let turn = self.turn
        DispatchQueue.main.asyncAfter(deadline: .now() + takes + 0.08) { [weak self] in
            guard let self, self.turn == turn else { return }
            self.finish()
        }
        return takes
    }

    /// The word in one piece again.
    private func finish() {
        turn += 1
        letters.forEach { $0.removeFromSuperview() }
        letters = []
        label.isHidden = false
    }

    /// The line the letters stand on.
    private var baseline: CGFloat {
        let scale = max(traitCollection.displayScale, 1)
        return (((bounds.height - font.lineHeight) / 2) * scale).rounded() / scale + font.ascender
    }

    /// Where each letter of the word in the middle of the view starts, and how wide the word is.
    private func places(_ word: [Character]) -> (x: [CGFloat], width: CGFloat) {
        let line = CTLineCreateWithAttributedString(NSAttributedString(string: String(word), attributes: [.font: font]))
        let width = CGFloat(CTLineGetTypographicBounds(line, nil, nil, nil))
        var x = [CGFloat](), at = 0
        for c in word {
            x.append((bounds.width - width) / 2 + CTLineGetOffsetForStringIndex(line, at, nil))
            at += c.utf16.count
        }
        return (x, width)
    }
}

/// A letter of a word that's changing.
private final class Letter: UIView {
    private let text: NSString
    private let font: UIFont
    var color: UIColor { didSet { setNeedsDisplay() } }
    /// Room at the sides for what reaches out of a letter's own width.
    private static let edge: CGFloat = 3

    init(_ c: Character, font: UIFont, color: UIColor) {
        text = String(c) as NSString
        self.font = font
        self.color = color
        let width = text.size(withAttributes: [.font: font]).width.rounded(.up) + 2 * Self.edge
        super.init(frame: CGRect(x: 0, y: 0, width: width, height: font.lineHeight.rounded(.up)))
        isOpaque = false
        backgroundColor = .clear
        // It grows from where it stands on the line.
        layer.anchorPoint = CGPoint(x: Self.edge / width, y: font.ascender / bounds.height)
    }

    required init?(coder: NSCoder) { fatalError("init(coder:) has not been implemented") }

    override func draw(_ rect: CGRect) {
        text.draw(at: CGPoint(x: Self.edge, y: 0), withAttributes: [.font: font, .foregroundColor: color])
    }

    func stand(at p: CGPoint) { layer.position = p }

    /// Glides to its place from `offset` to the right of it.
    func glide(from offset: CGFloat, speed: CGFloat) {
        guard abs(offset) > 0.05 else { return }
        let a = Self.spring("transform.translation.x", speed)
        a.fromValue = offset
        a.toValue = 0
        layer.add(a, forKey: "glide")
    }

    func arrive(after delay: CFTimeInterval, speed: CGFloat, from smallest: CGFloat) {
        let begin = layer.convertTime(CACurrentMediaTime(), from: nil) + delay
        for (path, from) in [("opacity", CGFloat(0)), ("transform.scale", smallest)] {
            let a = Self.spring(path, speed)
            a.fromValue = from
            a.toValue = 1
            a.beginTime = begin
            a.fillMode = .backwards
            layer.add(a, forKey: path)
        }
    }

    func leave(after delay: CFTimeInterval, over time: CFTimeInterval) {
        let a = CABasicAnimation(keyPath: "opacity")
        a.fromValue = 1
        a.toValue = 0
        a.duration = time
        a.timingFunction = CAMediaTimingFunction(name: .easeInEaseOut)
        a.beginTime = layer.convertTime(CACurrentMediaTime(), from: nil) + delay
        a.fillMode = .backwards
        layer.opacity = 0
        layer.add(a, forKey: "opacity")
    }

    /// A spring that comes to rest without swinging past.
    private static func spring(_ path: String, _ speed: CGFloat) -> CASpringAnimation {
        let a = CASpringAnimation(keyPath: path)
        a.mass = 1
        a.stiffness = speed * speed
        a.damping = 2 * speed
        a.duration = a.settlingDuration
        return a
    }
}
