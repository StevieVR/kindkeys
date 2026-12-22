import UIKit

/// The line that follows a finger swiping over the letters: widest under the finger, thinning to nothing where it was a
/// moment ago, as on Apple's keyboard. It goes by itself once the finger is lifted.
final class SwipeTrail: UIView {
    private var points: [(at: CGPoint, time: CFTimeInterval)] = []
    private var link: CADisplayLink?
    private var lifted = false
    private let color: UIColor

    /// How long a part of the line lasts, and its width under the finger.
    private static let lasts: CFTimeInterval = 0.36
    private static let width: CGFloat = 20

    init(frame: CGRect, color: UIColor) {
        self.color = color
        super.init(frame: frame)
        isUserInteractionEnabled = false
        isOpaque = false
        backgroundColor = .clear
        contentMode = .redraw
        isAccessibilityElement = false
    }

    required init?(coder: NSCoder) { fatalError("init(coder:) has not been implemented") }

    func add(_ p: CGPoint) {
        points.append((p, CACurrentMediaTime()))
        if link == nil {
            // The display link would keep this view alive: it's stopped when the line has gone.
            let l = CADisplayLink(target: self, selector: #selector(tick))
            l.add(to: .main, forMode: .common)
            link = l
        }
    }

    /// The finger was lifted: what's left of the line thins away.
    func lift() { lifted = true }

    func stop() {
        link?.invalidate()
        link = nil
        removeFromSuperview()
    }

    @objc private func tick() {
        let now = CACurrentMediaTime()
        // The newest point stays while the finger rests on it.
        while points.count > (lifted ? 0 : 1), let first = points.first, now - first.time > Self.lasts { points.removeFirst() }
        if points.isEmpty { stop() } else { setNeedsDisplay() }
    }

    override func draw(_ rect: CGRect) {
        guard points.count > 1, let context = UIGraphicsGetCurrentContext() else { return }
        let now = CACurrentMediaTime()
        // Drawn solid and faded as one, so the pieces don't show where they overlap.
        context.setAlpha(color.cgColor.alpha)
        context.beginTransparencyLayer(auxiliaryInfo: nil)
        context.setStrokeColor(color.withAlphaComponent(1).cgColor)
        context.setLineCap(.round)
        func width(_ i: Int) -> CGFloat { Self.width * max(0, 1 - (now - points[i].time) / Self.lasts) }
        for i in 1..<points.count {
            // In short pieces, each a little wider than the last, or the edges would go in steps.
            let a = points[i - 1].at, b = points[i].at, from = width(i - 1), to = width(i)
            let pieces = max(1, Int((hypot(b.x - a.x, b.y - a.y) / 2).rounded(.up)))
            for n in 1...pieces {
                let s = CGFloat(n - 1) / CGFloat(pieces), e = CGFloat(n) / CGFloat(pieces), w = from + (to - from) * e
                guard w > 0.2 else { continue }
                context.setLineWidth(w)
                context.move(to: CGPoint(x: a.x + (b.x - a.x) * s, y: a.y + (b.y - a.y) * s))
                context.addLine(to: CGPoint(x: a.x + (b.x - a.x) * e, y: a.y + (b.y - a.y) * e))
                context.strokePath()
            }
        }
        context.endTransparencyLayer()
    }
}
