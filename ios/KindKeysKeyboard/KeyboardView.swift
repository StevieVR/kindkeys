import UIKit

enum ClickKind {
    case character, delete, modifier
}

/// The four rows of keys. Handles touches itself (like the system keyboard) so that:
/// a touch goes to the nearest key, several fingers can type at once, letters are typed
/// when the finger lifts, and press-and-hold, delete repeat and the space-bar trackpad work.
final class KeyboardView: UIView {
    struct Config: Equatable {
        var width: CGFloat
        var mode: KeyboardMode
        var shift: ShiftState
        var bottom: BottomRow
        var showGlobe: Bool
        var dark: Bool
        var returnTitle: String
        var returnSymbol: String?
        var returnPrimary: Bool
        var returnEnabled: Bool
    }

    var onCharacter: ((String) -> Void)?
    var onDelete: ((_ wholeWord: Bool) -> Void)?
    var onSpace: (() -> Void)?
    var onReturn: (() -> Void)?
    var onEmoji: (() -> Void)?
    var onShift: (() -> Void)?
    var onMode: ((KeyboardMode) -> Void)?
    var onCursorMove: ((Int) -> Void)?
    var onClick: ((ClickKind) -> Void)?
    /// A finger swiped over the letters: where it went, the middle of each letter's key (a to z), and the distance from
    /// one key to the next. Says whether that was a word.
    var onSwipe: ((_ path: [CGPoint], _ keys: [CGPoint], _ pitch: CGFloat) -> Bool)?

    /// How likely each letter is next (a to z, then the end of the word), or nil if none is likelier than another. The
    /// likely ones get a bigger touch area and the ones around them a smaller one; the keys look the same.
    var odds: WordModel.Odds?

    /// The globe key must be a control so the system can show its keyboard list on long press.
    let globeButton = UIButton(type: .custom)

    private(set) var config: Config?
    private var keyViews: [KeyView] = []
    private var theme = KeyboardTheme(dark: false)
    private var metrics = KeyboardMetrics(width: 320)
    private var states: [UITouch: TouchState] = [:]

    private final class TouchState {
        var keyView: KeyView?
        let start: CGPoint
        let startedAt = CACurrentMediaTime()
        var last: CGPoint
        var timer: Timer?
        var repeats = 0
        /// Set when this finger pressed 123/ABC: sliding onto a key and letting go types it and switches back.
        var slideReturnMode: KeyboardMode?
        var accent = false
        var trackpad = false
        var trackX: CGFloat = 0
        var done = false
        var callout: CalloutView?
        /// The finger has moved far enough to mean it: until then it's still on the key it went down on.
        var slid = false
        /// Started on a letter, alone: moving on over other letters swipes a word.
        var canGlide = false
        var gliding = false
        var path: [CGPoint]

        init(_ p: CGPoint) {
            start = p
            last = p
            path = [p]
        }
        var action: KeyAction? { keyView?.key.action }
    }

    override init(frame: CGRect) {
        super.init(frame: frame)
        isMultipleTouchEnabled = true
        isExclusiveTouch = false
        addSubview(globeButton)
        globeButton.accessibilityLabel = "Next keyboard"
        globeButton.accessibilityIdentifier = "rethink.key.globe"
        globeButton.addTarget(self, action: #selector(globeDown), for: .touchDown)
        globeButton.addTarget(self, action: #selector(globeUp), for: [.touchUpInside, .touchUpOutside, .touchCancel])
    }

    required init?(coder: NSCoder) { fatalError("init(coder:) has not been implemented") }

    func apply(_ c: Config) {
        // Asked after every letter typed: nothing to do when nothing about the keys changed.
        if c == config { return }
        let relayout = config == nil || config!.width != c.width || config!.mode != c.mode
            || config!.bottom != c.bottom || config!.showGlobe != c.showGlobe || config!.dark != c.dark
        config = c
        theme = KeyboardTheme(dark: c.dark)
        metrics = KeyboardMetrics(width: c.width)
        if relayout { rebuild() }
        keyViews.forEach { style($0) }
    }

    private func rebuild() {
        guard let c = config else { return }
        keyViews.forEach { $0.removeFromSuperview() }
        keyViews = KeyboardLayout.keys(mode: c.mode, metrics: metrics, showGlobe: c.showGlobe, bottom: c.bottom)
            .map { KeyView(key: $0, theme: theme) }
        for kv in keyViews { insertSubview(kv, belowSubview: globeButton) }
        if let globe = keyViews.first(where: { $0.key.action == .globe }) {
            globeButton.frame = slot(globe.key.frame)
            globeButton.isHidden = false
        } else {
            globeButton.isHidden = true
        }
        // Fingers that are still down now point at the keys of the new layout.
        for (touch, s) in states where !s.done && !s.trackpad && !s.accent {
            s.keyView = keyView(at: touch.location(in: self))
        }
    }

    private func style(_ kv: KeyView) {
        guard let c = config else { return }
        // iOS 26+: Apple's lettering (see KeyLettering), small letters 25pt and the rest 23pt, all on one line.
        let modern = metrics.modern
        let systemFont = UIFont.systemFont(ofSize: modern ? 19 : 16)
        switch kv.key.action {
        case .character(let s):
            let isLetter = c.mode == .letters && s.count == 1 && (s.first?.isLetter ?? false)
            let upper = isLetter && c.shift != .off
            let lower = isLetter && !upper
            let look = KeyLettering.look(for: s, lower: lower, bySpace: c.mode == .letters && c.bottom != .url)
            let font: UIFont = modern ? look.font
                : s.count > 1 ? systemFont : lower ? .systemFont(ofSize: 25, weight: .light) : .systemFont(ofSize: 23)
            kv.keepsColorWhenPressed = showsCallout(for: kv)
            // iOS 26+ shows the quote keys as curly marks (they still type straight quotes).
            let shown = modern ? (s == "\"" ? "”" : (s == "'" ? "’" : s)) : s
            kv.configure(title: upper ? s.uppercased() : shown, font: font, style: .character, theme: theme,
                         labelOffset: modern ? KeyLettering.offset(font, line: look.line) : (lower ? -1.5 : 0))
        case .shift:
            let symbol = c.shift == .locked ? "capslock.fill" : (c.shift == .on ? "shift.fill" : "shift")
            kv.configure(symbol: symbol, font: systemFont, style: c.shift == .off ? .system : .systemActive, theme: theme)
        case .delete:
            kv.configure(symbol: "delete.left", pressedSymbol: "delete.left.fill", font: systemFont, style: .system, theme: theme)
        case .mode(let m):
            let title = m == .letters ? "ABC" : (m == .numbers ? "123" : "#+=")
            guard modern else {
                kv.configure(title: title, font: systemFont, style: .system, theme: theme)
                break
            }
            let look = KeyLettering.label(m, narrow: kv.key.frame.width < 2 * metrics.pitch)
            kv.configure(title: title, font: look.font, style: .system, theme: theme,
                         labelOffset: KeyLettering.offset(look.font, line: look.line))
        case .space:
            kv.configure(title: nil, font: systemFont, style: .character, theme: theme) // blank, as on iOS 26
        case .returnKey:
            let style: KeyStyle = !c.returnEnabled ? .disabled : (c.returnPrimary ? .primary : .system)
            kv.configure(title: c.returnSymbol == nil ? c.returnTitle : nil, symbol: c.returnSymbol,
                         font: systemFont, style: style, theme: theme, spoken: c.returnTitle)
        case .globe:
            kv.configure(symbol: "globe", font: systemFont, style: .system, theme: theme)
        case .emoji:
            kv.configure(symbol: "face.smiling", font: systemFont, style: .system, theme: theme)
        }
    }

    private func showsCallout(for kv: KeyView) -> Bool {
        guard metrics.showsCallouts, case .character(let s) = kv.key.action, s.count == 1 else { return false }
        return kv.key.frame.width < metrics.letterWidth * 1.6
    }

    // MARK: - Hit testing

    /// The key's touch area: the key plus half the gap around it.
    private func slot(_ frame: CGRect) -> CGRect {
        frame.insetBy(dx: -metrics.gap / 2, dy: -metrics.verticalGap / 2)
    }

    private func keyView(at p: CGPoint) -> KeyView? {
        var best: KeyView?
        var bestDistance = CGFloat.greatestFiniteMagnitude
        for kv in keyViews where kv.key.action != .globe {
            let f = slot(kv.key.frame)
            if f.contains(p) { return kv }
            let dx = max(f.minX - p.x, 0, p.x - f.maxX)
            let dy = max(f.minY - p.y, 0, p.y - f.maxY)
            let d = dx * dx + dy * dy
            if d < bestDistance {
                bestDistance = d
                best = kv
            }
        }
        return best
    }

    /// How far above itself this view takes touches. 0 under the suggestion bar: a tap there is for a word.
    var reachUp: CGFloat = 40

    /// The keyboard takes touches a little beyond its keys too: just above the top row, a tap still means the key below.
    override func point(inside point: CGPoint, with event: UIEvent?) -> Bool {
        bounds.inset(by: UIEdgeInsets(top: -reachUp, left: -10, bottom: -40, right: -10)).contains(point)
    }

    /// The key a finger going down here means. Near the edge between two keys, that's the one with the likelier letter:
    /// after "th", the E's touch area reaches a little into W and R. The middle of a key always types that key.
    private func intendedKey(at p: CGPoint) -> KeyView? {
        guard let nearest = keyView(at: p), odds != nil, config?.mode == .letters, chance(nearest) != nil else { return keyView(at: p) }
        let reachX = metrics.pitch * 0.18, reachY = metrics.rowHeight * 0.16
        if slot(nearest.key.frame).insetBy(dx: reachX, dy: reachY).contains(p) { return nearest }
        // How far off each key a finger usually lands, against how likely its letter is.
        let sx = metrics.pitch * 0.25, sy = metrics.rowHeight * 0.2
        func cost(_ kv: KeyView) -> CGFloat? {
            guard let chance = chance(kv) else { return nil }
            let f = kv.key.frame, area = slot(f).insetBy(dx: -reachX, dy: -reachY)
            // A letter's area can take the gap above the space bar, but not the space bar itself.
            guard area.contains(p), kv.key.action == .space || nearest.key.action != .space || p.y < nearest.key.frame.minY else { return nil }
            let half = metrics.letterWidth / 2 // the space bar is wide: anywhere along it is as good
            let dx = max(f.minX + half - p.x, 0, p.x - (f.maxX - half)), dy = p.y - f.midY
            return dx * dx / (2 * sx * sx) + dy * dy / (2 * sy * sy) - log(chance)
        }
        var best = nearest, least = cost(nearest) ?? 0
        for kv in keyViews where kv !== nearest {
            if let c = cost(kv), c < least { best = kv; least = c }
        }
        return best
    }

    /// How likely a key is next. Nil for keys that aren't letters or space: those keep the area they have.
    private func chance(_ kv: KeyView) -> CGFloat? {
        guard let odds, odds.count == 27 else { return nil }
        let i: Int
        switch kv.key.action {
        case .character(let c):
            guard let b = c.utf8.first, c.utf8.count == 1, b >= 97, b <= 122 else { return nil }
            i = Int(b) - 97
        case .space: i = 26
        default: return nil
        }
        return 0.92 * CGFloat(odds[i]) + 0.08 / 27 // never none: people type names and made-up words too
    }

    // MARK: - Touches

    override func touchesBegan(_ touches: Set<UITouch>, with event: UIEvent?) {
        for touch in touches {
            // A second finger types the letter the first one is still holding (fast two-thumb typing), or ends its swipe.
            for s in states.values where !s.done && !s.accent && !s.trackpad && (s.action?.isCharacter ?? false) {
                if s.gliding {
                    s.done = true
                    endGlide(s)
                } else {
                    commit(s)
                }
            }
            let p = touch.location(in: self)
            let s = TouchState(p)
            states[touch] = s
            s.keyView = intendedKey(at: p)
            s.canGlide = config?.mode == .letters && Self.letter(s.keyView) != nil
                && !states.values.contains { $0 !== s && !$0.done }
            began(s)
        }
    }

    private func began(_ s: TouchState) {
        guard let action = s.action else { return }
        switch action {
        case .character(let c):
            onClick?(.character)
            press(s)
            scheduleAccents(s, for: c)
        case .delete:
            onClick?(.delete)
            press(s)
            onDelete?(false)
            s.timer = Timer.scheduledTimer(withTimeInterval: 0.5, repeats: false) { [weak self, weak s] _ in
                guard let self, let s else { return }
                self.startDeleteRepeat(s)
            }
        case .shift:
            onClick?(.modifier)
            onShift?()
        case .mode(let m):
            onClick?(.modifier)
            s.slideReturnMode = config?.mode
            onMode?(m)
        case .space:
            onClick?(.modifier) // Apple's space bar has the deeper click, as return and shift do
            press(s)
            s.timer = Timer.scheduledTimer(withTimeInterval: 0.5, repeats: false) { [weak self, weak s] _ in
                guard let self, let s else { return }
                self.startTrackpad(s)
            }
        case .returnKey, .emoji:
            onClick?(.modifier)
            press(s)
        case .globe:
            break
        }
    }

    override func touchesMoved(_ touches: Set<UITouch>, with event: UIEvent?) {
        for touch in touches {
            guard let s = states[touch], !s.done else { continue }
            let p = touch.location(in: self)
            if s.trackpad {
                s.trackX += p.x - s.last.x
                s.last = p
                let step: CGFloat = 9
                while s.trackX >= step { onCursorMove?(1); s.trackX -= step }
                while s.trackX <= -step { onCursorMove?(-1); s.trackX += step }
                continue
            }
            s.last = p
            if s.accent {
                s.callout?.select(atX: p.x, y: p.y)
                continue
            }
            guard let action = s.action else { continue }
            if s.canGlide {
                s.path += (event?.coalescedTouches(for: touch) ?? [touch]).map { $0.location(in: self) }
                if s.gliding {
                    trail?.add(p)
                    continue
                }
                if startGlide(s, at: p) { continue }
                // On its way somewhere: not holding the key for its accents.
                if hypot(p.x - s.start.x, p.y - s.start.y) > 10 { s.timer?.invalidate() }
            }
            let slides = action.isCharacter || s.slideReturnMode != nil
            // A fingertip rolls a little as it presses: that isn't sliding to the next key.
            if !s.slid && s.slideReturnMode == nil && hypot(p.x - s.start.x, p.y - s.start.y) < 9 { continue }
            s.slid = true
            guard slides, let kv = keyView(at: p), kv !== s.keyView else { continue }
            // The finger slid onto another key: that one is typed on release instead.
            unpress(s)
            s.timer?.invalidate()
            s.keyView = kv
            if case .character(let c) = kv.key.action {
                press(s)
                scheduleAccents(s, for: c)
            }
        }
    }

    override func touchesEnded(_ touches: Set<UITouch>, with event: UIEvent?) {
        for touch in touches {
            guard let s = states.removeValue(forKey: touch) else { continue }
            s.timer?.invalidate()
            defer { unpress(s, lifted: true) }
            if s.done { continue }
            if s.trackpad {
                keyViews.forEach { $0.setContentHidden(false) }
                continue
            }
            if s.accent {
                if let text = s.callout?.selectedText { onCharacter?(text) }
                continue
            }
            if s.gliding {
                s.path.append(touch.location(in: self))
                endGlide(s)
                continue
            }
            guard let kv = s.keyView else { continue }
            let inside = slot(kv.key.frame).insetBy(dx: -12, dy: -12).contains(touch.location(in: self))
            switch kv.key.action {
            case .character(let c):
                let back = s.slideReturnMode
                onCharacter?(c)
                if let back, config?.mode != back { onMode?(back) }
            case .space:
                if inside { onSpace?() }
            case .returnKey:
                if inside { onReturn?() }
            case .emoji:
                if inside { onEmoji?() }
            default:
                break
            }
        }
    }

    override func touchesCancelled(_ touches: Set<UITouch>, with event: UIEvent?) {
        for touch in touches {
            guard let s = states.removeValue(forKey: touch) else { continue }
            s.timer?.invalidate()
            if s.trackpad { keyViews.forEach { $0.setContentHidden(false) } }
            if s.gliding {
                // The same goes for a swipe that ran near the edge: it had its letters by then.
                if !s.done { endGlide(s) }
                continue
            }
            // iOS can take a touch away for one of its own swipes as a quick tap ends (most of all near the screen's
            // edges): a short tap that hardly moved is still a letter typed, not a tap lost.
            if !s.done, !s.trackpad, !s.accent, case .character(let c)? = s.action,
               CACurrentMediaTime() - s.startedAt < 0.3, hypot(s.last.x - s.start.x, s.last.y - s.start.y) < 12 {
                onCharacter?(c)
            }
            unpress(s)
        }
    }

    /// Drops all fingers (e.g. when the keyboard goes away).
    func cancelAllTouches() {
        for s in states.values {
            s.timer?.invalidate()
            unpress(s)
        }
        states.removeAll()
        trail?.stop()
        trail = nil
        keyViews.forEach { $0.setContentHidden(false) }
    }

    private func commit(_ s: TouchState) {
        s.timer?.invalidate()
        if case .character(let c)? = s.action { onCharacter?(c) }
        s.done = true
        unpress(s)
    }

    // MARK: - Swipe typing

    private var trail: SwipeTrail?

    /// The letter on a key, as a small one, if that's what the key types.
    private static func letter(_ kv: KeyView?) -> UInt8? {
        guard case .character(let c)? = kv?.key.action, c.utf8.count == 1, let b = c.utf8.first, b >= 97, b <= 122 else { return nil }
        return b
    }

    /// Once a finger has gone most of a key's width and onto another letter, it's swiping a word: no pop-ups and no
    /// accents, only the line behind it.
    private func startGlide(_ s: TouchState, at p: CGPoint) -> Bool {
        guard hypot(p.x - s.start.x, p.y - s.start.y) > metrics.pitch * 0.8,
              let kv = keyView(at: p), Self.letter(kv) != nil, kv !== keyView(at: s.start) else { return false }
        s.gliding = true
        s.timer?.invalidate()
        unpress(s)
        trail?.stop()
        let line = SwipeTrail(frame: bounds, color: theme.trailColor)
        addSubview(line)
        s.path.forEach(line.add)
        trail = line
        return true
    }

    private func endGlide(_ s: TouchState) {
        trail?.lift()
        trail = nil
        var middles = [CGPoint](repeating: .zero, count: 26), found = 0
        for kv in keyViews {
            guard let b = Self.letter(kv) else { continue }
            middles[Int(b) - 97] = CGPoint(x: kv.key.frame.midX, y: kv.key.frame.midY)
            found += 1
        }
        if found == 26, onSwipe?(s.path, middles, metrics.pitch) == true { return }
        // Not a word, and not far: the finger slid over to the key it's on.
        let end = s.path[s.path.count - 1]
        if hypot(end.x - s.start.x, end.y - s.start.y) < metrics.pitch * 2, let kv = keyView(at: end), case .character(let c) = kv.key.action {
            onCharacter?(c)
        }
    }

    // MARK: - Press feedback

    private func press(_ s: TouchState) {
        guard let kv = s.keyView else { return }
        kv.isPressed = true
        guard showsCallout(for: kv), let title = kv.title else { return }
        let callout = CalloutView()
        let lower = title == title.lowercased() && (title.first?.isLetter ?? false)
        if metrics.modern {
            // iOS 26+: a bubble above the key.
            let font = KeyLettering.font(38, raised: !lower)
            callout.showBubble(title, font: font, key: kv.key.frame,
                               container: bounds, topLimit: -frame.minY, theme: theme,
                               labelOffset: KeyLettering.offset(font, line: 13.2))
            addSubview(callout)
            s.callout = callout
            return
        }
        let size = min(lower ? 38 : 34, balloonHeight + 2)
        callout.showKey(title,
                        font: lower ? .systemFont(ofSize: size, weight: .light) : .systemFont(ofSize: size),
                        key: kv.key.frame, container: bounds, balloonHeight: balloonHeight,
                        theme: theme, labelOffset: lower ? -2 : 0)
        addSubview(callout)
        s.callout = callout
    }

    #if DEBUG
    private var heldForTest: [TouchState] = []

    /// UI tests: holds these keys down (by accessibility id, e.g. "rethink.key.f") as if a finger were
    /// on them, so a screenshot shows their pop-ups and pressed colours. An empty list lets go.
    func holdForTest(_ ids: [String]) {
        heldForTest.forEach { unpress($0) }
        heldForTest = ids.compactMap { id in
            guard let kv = keyViews.first(where: { $0.accessibilityIdentifier == id }) else { return nil }
            let s = TouchState(CGPoint(x: kv.key.frame.midX, y: kv.key.frame.midY))
            s.keyView = kv
            press(s)
            return s
        }
    }
    #endif

    private func unpress(_ s: TouchState, lifted: Bool = false) {
        if let kv = s.keyView, !states.values.contains(where: { $0 !== s && $0.keyView === kv && !$0.done }) {
            kv.isPressed = false
        }
        if let callout = s.callout {
            // A quick tap still shows its pop-up for a moment: taken away at once, it could go before it was ever drawn.
            // Apple's stay until the letter has been in the text for about 0.05s, too.
            let left = max(CalloutView.leastShown - (CACurrentMediaTime() - callout.shownAt), lifted ? CalloutView.lingers : 0)
            if left > 0 && !s.accent {
                DispatchQueue.main.asyncAfter(deadline: .now() + left) { [weak callout] in callout?.removeFromSuperview() }
            } else {
                callout.removeFromSuperview()
            }
        }
        s.callout = nil
    }

    /// Balloons are the same height on every row: as tall as fits above the top row.
    private var balloonHeight: CGFloat {
        min(52, metrics.firstRowTop + metrics.topBarHeight - CalloutView.neck - 1)
    }

    private func scheduleAccents(_ s: TouchState, for c: String) {
        let plain = c.lowercased()
        guard KeyboardLayout.alternates[plain] != nil || KeyboardLayout.modernAccents[plain] != nil else { return }
        // Apple's menu opens 0.36-0.41s into a hold (measured at 60fps on an iPhone with iOS 27).
        s.timer = Timer.scheduledTimer(withTimeInterval: metrics.modern ? 0.39 : 0.42, repeats: false) { [weak self, weak s] _ in
            guard let self, let s, !s.done, let kv = s.keyView else { return }
            let upper = (self.config.map { $0.mode == .letters && $0.shift != .off }) ?? false
            func cased(_ t: String) -> String { upper && t != "ß" ? t.uppercased() : t }
            s.callout?.removeFromSuperview()
            let callout = CalloutView()
            let wide = c.count > 1
            if self.metrics.modern {
                let cellWidth: CGFloat = wide ? 56 : 37.3
                guard let menu = KeyboardLayout.accentRows(for: c, keyMidX: kv.key.frame.midX,
                                                           width: self.bounds.width, cellWidth: cellWidth) else { return }
                // Apple's menu letters are a little smaller than the keys'.
                let font = KeyLettering.font(wide ? 17 : 22)
                callout.showPanel(menu.rows.map { $0.map(cased) }, base: menu.base, key: kv.key.frame,
                                  container: self.bounds, topLimit: -self.frame.minY, cellWidth: cellWidth,
                                  font: font, theme: self.theme, labelOffset: KeyLettering.offset(font, line: wide ? 5.7 : 7.2))
                self.addSubview(callout)
                s.callout = callout
                s.accent = true
                kv.isPressed = true
                return
            }
            guard let alternates = KeyboardLayout.alternates[plain] else { return }
            let options = alternates.map(cased)
            // Above the key if it fits inside the keyboard's view (iOS cuts off anything outside it),
            // otherwise below it. iOS 26+ has no bar above the keys when iOS keeps the keyboard at 216pt.
            callout.showOptions(options, key: kv.key.frame, container: self.bounds,
                                topLimit: -self.frame.minY,
                                balloonHeight: self.metrics.modern ? 52 : self.balloonHeight,
                                cellWidth: wide ? 56 : max(kv.key.frame.width, 28),
                                font: wide ? .systemFont(ofSize: 17) : .systemFont(ofSize: 27),
                                theme: self.theme)
            self.addSubview(callout)
            s.callout = callout
            s.accent = true
            kv.isPressed = true
        }
    }

    private func startDeleteRepeat(_ s: TouchState) {
        guard !s.done else { return }
        // As on Apple's keyboard (filmed on iOS 27): 22 letters one after another, then two words every 0.35s.
        let words = s.repeats >= 21
        s.timer = Timer.scheduledTimer(withTimeInterval: words && s.repeats > 21 ? 0.35 : 0.1, repeats: false) { [weak self, weak s] _ in
            guard let self, let s, !s.done else { return }
            s.repeats += 1
            self.onClick?(.delete)
            self.onDelete?(words)
            self.startDeleteRepeat(s)
        }
    }

    private func startTrackpad(_ s: TouchState) {
        guard !s.done else { return }
        s.trackpad = true
        s.trackX = 0
        unpress(s)
        keyViews.forEach { $0.setContentHidden(true) }
    }

    /// iOS 26+ puts the keyboard's language on the space bar for a moment when it's switched to and when emoji
    /// closes: shown about 0.8s, then a 0.25s fade (measured on an iPhone with iOS 27), in SF Compact at 18pt.
    func flashLanguage(_ name: String) {
        guard metrics.modern, let space = keyViews.first(where: { $0.key.action == .space }) else { return }
        space.flash(name, font: KeyLettering.font(18), hold: 0.8, fade: 0.25)
    }

    // MARK: - Globe

    @objc private func globeDown() {
        onClick?(.modifier)
        keyViews.first { $0.key.action == .globe }?.isPressed = true
    }

    @objc private func globeUp() {
        keyViews.first { $0.key.action == .globe }?.isPressed = false
    }
}
