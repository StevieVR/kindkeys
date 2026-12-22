import UIKit

enum KeyStyle {
    /// White letter key (and the space bar).
    case character
    /// Grey key: shift, delete, 123, emoji, globe, return.
    case system
    /// Shift while it is on: white background.
    case systemActive
    /// Blue return key ("send", "go", "search" …).
    case primary
    /// Return key while the text field is empty and wants text first.
    case disabled
}

/// One key, drawn like the iPhone keyboard: a rounded rectangle with a 1pt hard shadow underneath.
final class KeyView: UIView {
    let key: Key
    private let label = UILabel()
    private let icon = UIImageView()
    private var theme: KeyboardTheme
    private var symbolName: String?
    private var pressedSymbolName: String?
    private var labelOffset: CGFloat = 0
    private var spoken: String?

    private(set) var style: KeyStyle = .character
    private(set) var title: String?
    /// A pressed letter key is hidden under its callout, so it keeps its colour.
    var keepsColorWhenPressed = false

    var isPressed = false {
        didSet { if isPressed != oldValue { applyColors() } }
    }

    init(key: Key, theme: KeyboardTheme) {
        self.key = key
        self.theme = theme
        super.init(frame: key.frame)
        isUserInteractionEnabled = false
        layer.shadowOffset = CGSize(width: 0, height: 1)
        layer.shadowRadius = 0
        layer.shadowOpacity = 1
        label.textAlignment = .center
        label.adjustsFontSizeToFitWidth = true
        label.minimumScaleFactor = 0.5
        label.baselineAdjustment = .alignCenters
        addSubview(label)
        icon.contentMode = .center
        addSubview(icon)
        // VoiceOver (and UI tests) see each key; the globe button on top speaks for the globe key.
        isAccessibilityElement = key.action != .globe
        accessibilityTraits = .keyboardKey
        accessibilityIdentifier = Self.identifier(for: key.action)
    }

    static func identifier(for action: KeyAction) -> String {
        switch action {
        case .character(let s): return "rethink.key." + s.lowercased()
        case .shift: return "rethink.key.shift"
        case .delete: return "rethink.key.delete"
        case .space: return "rethink.key.space"
        case .returnKey: return "rethink.key.return"
        case .globe: return "rethink.key.globe"
        case .emoji: return "rethink.key.emoji"
        case .mode(let m): return m == .letters ? "rethink.key.letters" : (m == .numbers ? "rethink.key.numbers" : "rethink.key.symbols")
        }
    }

    private var spokenName: String {
        switch key.action {
        case .character: return title ?? ""
        case .shift: return "shift"
        case .delete: return "delete"
        case .space: return "space"
        case .returnKey: return spoken ?? title ?? "return"
        case .globe: return "Next keyboard"
        case .emoji: return "emoji"
        case .mode(let m): return m == .letters ? "letters" : (m == .numbers ? "numbers" : "more symbols")
        }
    }

    required init?(coder: NSCoder) { fatalError("init(coder:) has not been implemented") }

    func configure(title: String? = nil, symbol: String? = nil, pressedSymbol: String? = nil, font: UIFont,
                   style: KeyStyle, theme: KeyboardTheme, labelOffset: CGFloat = 0, spoken: String? = nil) {
        self.spoken = spoken
        self.title = title
        self.symbolName = symbol
        self.pressedSymbolName = pressedSymbol
        self.style = style
        self.theme = theme
        self.labelOffset = labelOffset
        label.text = title
        label.font = font
        label.isHidden = title == nil
        icon.isHidden = symbol == nil
        accessibilityLabel = spokenName
        layer.cornerRadius = theme.cornerRadius
        setNeedsLayout()
        applyColors()
    }

    private var flashLabel: UILabel?

    /// Shows words on the key for a moment and fades them out (the space bar's language name on iOS 26+).
    func flash(_ text: String, font: UIFont, hold: TimeInterval, fade: TimeInterval) {
        flashLabel?.removeFromSuperview()
        let l = UILabel()
        l.text = text
        l.font = font
        l.textColor = theme.textColor
        l.textAlignment = .center
        l.adjustsFontSizeToFitWidth = true
        l.minimumScaleFactor = 0.6
        l.frame = bounds.insetBy(dx: 6, dy: 0)
        l.autoresizingMask = [.flexibleWidth, .flexibleHeight]
        l.isAccessibilityElement = false
        addSubview(l)
        flashLabel = l
        UIView.animate(withDuration: fade, delay: hold, options: [.allowUserInteraction, .curveEaseInOut]) {
            l.alpha = 0
        } completion: { [weak self] _ in
            l.removeFromSuperview()
            if self?.flashLabel === l { self?.flashLabel = nil }
        }
    }

    func setContentHidden(_ hidden: Bool) {
        UIView.animate(withDuration: 0.15) {
            self.label.alpha = hidden ? 0 : 1
            self.icon.alpha = hidden ? 0 : 1
        }
    }

    override func layoutSubviews() {
        super.layoutSubviews()
        layer.shadowPath = UIBezierPath(roundedRect: bounds, cornerRadius: layer.cornerRadius).cgPath
        // On whole pixels of the screen, or the letter would come out a little soft.
        let scale = max(traitCollection.displayScale, 1)
        let snap = { (at: CGFloat, start: CGFloat) in ((start + at) * scale).rounded() / scale - start }
        label.frame = CGRect(x: snap(3, frame.minX), y: snap(labelOffset, frame.minY), width: bounds.width - 6, height: bounds.height)
        let nudge = Self.nudges[symbolName ?? ""] ?? .zero
        icon.frame = theme.modern ? bounds.offsetBy(dx: nudge.x, dy: nudge.y) : bounds
    }

    /// Where Apple's symbols are from the middle of their keys, as photographed on iOS 27.2.
    private static let nudges: [String: CGPoint] = [
        "return.left": CGPoint(x: 0, y: -0.67), "arrow.up": CGPoint(x: 0, y: -1.67),
        "arrow.right": CGPoint(x: 0.33, y: -1.67), "checkmark": CGPoint(x: 0.33, y: -1.67),
        "chevron.right": CGPoint(x: 1, y: 0), "delete.left": CGPoint(x: 0.5, y: 0.33),
        "shift": CGPoint(x: 0, y: 0.33), "shift.fill": CGPoint(x: 0, y: 0.33),
    ]

    /// Apple's arrow for Next and Continue is narrower and thinner than the symbol: 6.7 x 16pt, and it sits a point left
    /// of the key's middle and a point and a half above it (hence the empty space on the other sides).
    private static let nextArrow: UIImage = UIGraphicsImageRenderer(size: CGSize(width: 8.67, height: 19)).image { _ in
        let arrow = UIBezierPath()
        arrow.move(to: CGPoint(x: 0.73, y: 0.73))
        arrow.addLine(to: CGPoint(x: 5.9, y: 8))
        arrow.addLine(to: CGPoint(x: 0.73, y: 15.27))
        arrow.lineWidth = 1.46
        arrow.lineCapStyle = .round
        arrow.lineJoinStyle = .round
        UIColor.black.setStroke()
        arrow.stroke()
    }.withRenderingMode(.alwaysTemplate)

    private func applyColors() {
        let background: UIColor
        var text = theme.textColor
        switch style {
        case .character:
            // A letter with a pop-up: before iOS 26 the balloon hides it, so it keeps its colour;
            // since, it turns a paler grey under the bubble. Keys without one darken like delete.
            if !isPressed { background = theme.keyColor }
            else if keepsColorWhenPressed { background = theme.modern ? theme.pressedCharacterColor : theme.keyColor }
            else { background = theme.pressedKeyColor }
        case .system:
            // Before iOS 26 grey keys go white when pressed; since, every key darkens.
            background = isPressed ? (theme.modern ? theme.pressedKeyColor : theme.keyColor) : theme.systemKeyColor
        case .systemActive:
            background = theme.keyColor
        case .primary:
            if theme.modern {
                background = isPressed ? theme.pressedBlue : theme.blue
                text = .white
            } else {
                background = isPressed ? theme.keyColor : theme.blue
                text = isPressed ? theme.textColor : .white
            }
        case .disabled:
            background = theme.disabledKeyColor
            text = theme.disabledText
        }
        // The plain key colour is glass on iOS 26+; pressed, blue and greyed-out keys stay solid.
        let glass = theme.glassKeys && background == theme.keyColor
        backgroundColor = glass ? theme.glassColor : background
        layer.shadowColor = theme.shadowColor.cgColor
        layer.shadowOpacity = theme.keyShadow ? 1 : 0
        label.textColor = text
        icon.tintColor = text
        if let name = (isPressed ? pressedSymbolName : nil) ?? symbolName {
            // iOS 26+: shift, delete and the return symbols measure as 19pt regular.
            let config = UIImage.SymbolConfiguration(pointSize: theme.modern ? 19 : 20, weight: theme.modern ? .regular : .light)
            icon.image = theme.modern && name == "chevron.right" ? Self.nextArrow : UIImage(systemName: name, withConfiguration: config)
        } else {
            icon.image = nil
        }
    }
}
