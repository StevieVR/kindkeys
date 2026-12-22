import UIKit

/// The strip above the keys: the three-word suggestion bar, or the KindKeys warning when a message looks hurtful.
final class TopBarView: UIView {
    struct Banner: Equatable {
        enum Kind { case warn, wellbeing, confirm }
        let kind: Kind
        let parentWillKnow: Bool

        var title: String {
            switch kind {
            case .warn: return "This message may be inappropriate or hurtful"
            case .wellbeing: return "Are you okay?"
            case .confirm: return "Are you sure you want to send this?"
            }
        }

        /// An outline SF Symbol, like the system's own warnings (not a coloured emoji), red like the Delete button.
        var symbol: String { kind == .wellbeing ? "heart" : "exclamationmark.triangle" }

        var message: String {
            switch kind {
            case .warn:
                return "Are you sure you want to send it?" + (parentWillKnow ? " If you send it, your parent will be notified." : "")
            case .wellbeing:
                return "It sounds like things might be really hard right now. You're not alone. Talk to someone you trust, "
                    + Helpline.here
                    + (parentWillKnow ? " If you send this, your parent will be told so they can check in on you." : "")
            case .confirm:
                return "It may be hurtful to the person who reads it. Tap send again to send it anyway."
                    + (parentWillKnow ? " If you send it, your parent will be notified." : "")
            }
        }

        /// The same in a line or two, for the slim warning (see TopBarView.slim).
        var short: (title: String, message: String) {
            switch kind {
            case .warn:
                return ("This may be hurtful", parentWillKnow ? "If you send it, your parent will be told." : "Are you sure you want to send it?")
            case .wellbeing:
                return ("Are you okay?", "Talk to someone you trust, " + Helpline.here)
            case .confirm:
                return ("Send it anyway?", "Tap send again to send it." + (parentWillKnow ? " Your parent will be told." : ""))
            }
        }
    }

    var onSuggestion: ((Int) -> Void)?
    var onHide: (() -> Void)?
    var onDeleteMessage: (() -> Void)?

    private var theme = KeyboardTheme(dark: false)
    private var banner: Banner?

    private let slotButtons: [UIButton] = (0..<3).map { _ in UIButton(type: .custom) }
    private let words: [SuggestionWord] = (0..<3).map { _ in SuggestionWord(font: .systemFont(ofSize: isModernKeyboard ? 17 : 16.5)) }
    private let slotBackgrounds: [UIView] = (0..<3).map { _ in UIView() }
    private let dividers: [UIView] = (0..<2).map { _ in UIView() }

    /// The warning: a Liquid Glass card (iOS 26+) or a frosted one (earlier), with an outline symbol and
    /// iOS-style capsule buttons, like the system's own cards over the keyboard.
    private let card: UIVisualEffectView = {
        if #available(iOS 26.0, *) {
            let glass = UIVisualEffectView(effect: UIGlassEffect(style: .regular))
            glass.cornerConfiguration = .corners(radius: 24)
            return glass
        }
        let frosted = UIVisualEffectView(effect: UIBlurEffect(style: .systemMaterial))
        frosted.layer.cornerRadius = 14
        frosted.layer.cornerCurve = .continuous
        frosted.clipsToBounds = true
        return frosted
    }()
    private let iconView = UIImageView()
    private let titleLabel = UILabel()
    private let messageLabel = UILabel()
    private let hideButton = UIButton(configuration: .plain())
    private let deleteButton = UIButton(configuration: .plain())

    /// The warning in the suggestion bar's own place, for when iOS won't make the keyboard any taller: the keys are
    /// never under it.
    var slim = false {
        didSet {
            guard slim != oldValue else { return }
            fillBanner()
            setNeedsLayout()
        }
    }
    static let slimHeight: CGFloat = 44

    private static let pad: CGFloat = 14
    private static let iconSize: CGFloat = 22
    private static let buttonHeight: CGFloat = 36

    override init(frame: CGRect) {
        super.init(frame: frame)
        for (i, button) in slotButtons.enumerated() {
            slotBackgrounds[i].isUserInteractionEnabled = false
            slotBackgrounds[i].layer.cornerRadius = 7
            addSubview(slotBackgrounds[i])
            button.tag = i
            button.accessibilityIdentifier = "rethink.suggestion.\(i)"
            button.addTarget(self, action: #selector(slotTapped(_:)), for: .touchUpInside)
            addSubview(button)
            addSubview(words[i])
        }
        dividers.forEach { addSubview($0) }

        addSubview(card)
        iconView.contentMode = .scaleAspectFit
        iconView.preferredSymbolConfiguration = UIImage.SymbolConfiguration(pointSize: 18, weight: .semibold)
        titleLabel.font = .systemFont(ofSize: 15, weight: .semibold)
        titleLabel.numberOfLines = 0
        messageLabel.font = .systemFont(ofSize: 13.5)
        messageLabel.numberOfLines = 0
        for v in [iconView, titleLabel, messageLabel, hideButton, deleteButton] as [UIView] { card.contentView.addSubview(v) }
        hideButton.addTarget(self, action: #selector(hideTapped), for: .touchUpInside)
        deleteButton.addTarget(self, action: #selector(deleteTapped), for: .touchUpInside)
        iconView.isAccessibilityElement = false
        titleLabel.accessibilityIdentifier = "rethink.banner.title"
        hideButton.accessibilityIdentifier = "rethink.banner.hide"
        deleteButton.accessibilityIdentifier = "rethink.banner.delete"
    }

    required init?(coder: NSCoder) { fatalError("init(coder:) has not been implemented") }

    /// curly: words are shown with curly apostrophes, as Apple's bar does except in web and email address boxes.
    /// moving: words change letter by letter, rather than at once.
    func apply(slots: [TextAssist.Slot], banner: Banner?, theme: KeyboardTheme, curly: Bool = false, moving: Bool = false) {
        if banner != nil && banner != self.banner { bannerShownAt = CACurrentMediaTime() }
        self.banner = banner
        self.theme = theme
        let showBanner = banner != nil
        card.isHidden = !showBanner
        slotButtons.forEach { $0.isHidden = showBanner }
        words.forEach { $0.isHidden = showBanner }
        slotBackgrounds.forEach { $0.isHidden = showBanner }
        dividers.forEach { $0.isHidden = showBanner }

        let letterByLetter = moving && theme.modern && !showBanner && UIView.areAnimationsEnabled && !UIAccessibility.isReduceMotionEnabled
        if letterByLetter { layoutIfNeeded() }
        for i in 0..<3 {
            let slot = i < slots.count ? slots[i] : nil
            let title = slot.map { slot -> String in
                let word = curly ? slot.text.replacingOccurrences(of: "'", with: "’") : slot.text
                return slot.isOriginal ? "“\(word)”" : word
            } ?? ""
            // iOS 26+: the word in the pill is darker (white in dark mode); the others are grey. The pill and the
            // colour change at once, the letters one after another.
            let color = theme.modern && slot?.highlighted == true ? theme.suggestionPicked : theme.suggestionText
            if words[i].text == title {
                words[i].recolor(color)
            } else if letterByLetter {
                changesUntil = max(changesUntil, CACurrentMediaTime() + words[i].change(to: title, color: color))
            } else {
                words[i].show(title, color: color)
            }
            slotButtons[i].accessibilityLabel = title
            slotButtons[i].isEnabled = slot != nil
            slotBackgrounds[i].backgroundColor = slot?.highlighted == true ? theme.suggestionHighlight : .clear
        }
        for (i, divider) in dividers.enumerated() {
            divider.backgroundColor = theme.divider
            let nextToHighlight = slots.indices.contains(i) && slots[i].highlighted
                || slots.indices.contains(i + 1) && slots[i + 1].highlighted
            // Apple's stay when there are no words to offer.
            divider.alpha = nextToHighlight || (slots.isEmpty && !theme.modern) ? 0 : 1
        }

        fillBanner()
        setNeedsLayout()
    }

    private func fillBanner() {
        guard let banner else { return }
        card.overrideUserInterfaceStyle = theme.dark ? .dark : .light
        iconView.image = UIImage(systemName: banner.symbol)
        iconView.tintColor = .systemRed
        titleLabel.text = slim ? banner.short.title : banner.title
        titleLabel.textColor = theme.textColor
        titleLabel.font = .systemFont(ofSize: slim ? 14 : 15, weight: .semibold)
        messageLabel.text = slim ? banner.short.message : banner.message
        messageLabel.textColor = theme.dark ? UIColor(white: 1, alpha: 0.72) : UIColor(white: 0, alpha: 0.62)
        messageLabel.font = .systemFont(ofSize: slim ? 11.5 : 13.5)
        messageLabel.numberOfLines = slim ? 2 : 0
        deleteButton.isHidden = banner.kind == .wellbeing
        styleButtons(hideTitle: banner.kind == .confirm ? "Keep Editing" : "Hide")
    }

    /// Until then the words are still changing. Apple's keyboard lets them finish before it changes them again.
    private var changesUntil: CFTimeInterval = 0
    var changing: CFTimeInterval { max(0, changesUntil - CACurrentMediaTime()) }

    /// iOS-style capsule buttons: glass "Hide" and a red prominent-glass "Delete message" on iOS 26+,
    /// grey and red filled capsules before.
    private func styleButtons(hideTitle: String) {
        var hide: UIButton.Configuration
        var delete: UIButton.Configuration
        if #available(iOS 26.0, *) {
            hide = .glass()
            delete = .prominentGlass()
        } else {
            hide = .gray()
            delete = .filled()
        }
        let font = UIFont.systemFont(ofSize: slim ? 14 : 15, weight: .semibold)
        if slim {
            hide.image = UIImage(systemName: "xmark", withConfiguration: UIImage.SymbolConfiguration(pointSize: 12, weight: .semibold))
            hide.contentInsets = .zero
            delete.title = "Delete"
            delete.contentInsets = .zero
        } else {
            hide.title = hideTitle
            delete.title = "Delete message"
        }
        hide.cornerStyle = .capsule
        delete.cornerStyle = .capsule
        hide.baseForegroundColor = theme.textColor
        delete.baseForegroundColor = .white
        delete.baseBackgroundColor = .systemRed
        hide.titleTextAttributesTransformer = UIConfigurationTextAttributesTransformer { var a = $0; a.font = font; return a }
        delete.titleTextAttributesTransformer = UIConfigurationTextAttributesTransformer { var a = $0; a.font = font; return a }
        hideButton.configuration = hide
        deleteButton.configuration = delete
        hideButton.accessibilityLabel = hideTitle
        deleteButton.accessibilityLabel = "Delete message"
        deleteButton.tintColor = .systemRed
    }

    /// Width the title and message get inside a card this wide (the symbol sits to their left).
    private static func textWidth(cardWidth: CGFloat) -> CGFloat { cardWidth - pad * 2 - iconSize - 10 }

    /// Height the banner needs at this width (the suggestion bar has a fixed height).
    func bannerHeight(_ banner: Banner, width: CGFloat) -> CGFloat {
        let room = CGSize(width: Self.textWidth(cardWidth: width - 16), height: .greatestFiniteMagnitude)
        func height(_ text: String, _ font: UIFont) -> CGFloat {
            (text as NSString).boundingRect(with: room, options: [.usesLineFragmentOrigin, .usesFontLeading],
                                            attributes: [.font: font], context: nil).height.rounded(.up)
        }
        let titleHeight = height(banner.title, .systemFont(ofSize: 15, weight: .semibold))
        let messageHeight = height(banner.message, .systemFont(ofSize: 13.5))
        return 6 + Self.pad + titleHeight + 3 + messageHeight + 12 + Self.buttonHeight + Self.pad + 4
    }

    override func layoutSubviews() {
        super.layoutSubviews()
        let w = bounds.width
        let slotWidth = w / 3
        // iOS 26+: the words sit at a fixed height above the keys, as on Apple's keyboard, wherever the
        // bar's top ends up; before, they're in the middle of the bar.
        let centreY = isModernKeyboard ? max(bounds.height - 15.1, 8) : bounds.height / 2
        let band = 2 * min(centreY, max(bounds.height - centreY, 8))
        for i in 0..<3 {
            let f = CGRect(x: CGFloat(i) * slotWidth, y: centreY - band / 2, width: slotWidth, height: band)
            slotButtons[i].frame = f.insetBy(dx: 4, dy: 0)
            // Tall enough for the letters, also when the bar is short (see HostStrip).
            words[i].frame = slotButtons[i].frame.insetBy(dx: 0, dy: min(0, (band - 22) / 2))
            if isModernKeyboard {
                // iOS 27.2: a capsule filling the whole slot, 37.5pt tall (its bottom is just above the keys).
                // In a short bar it starts at the top, and is a little lower than the word, as its letters are.
                let pill = centreY >= 18.75 ? 37.5 : 2 * centreY + 3.7
                slotBackgrounds[i].frame = CGRect(x: f.minX, y: max(0, centreY - pill / 2), width: f.width, height: pill)
                slotBackgrounds[i].layer.cornerRadius = pill / 2
            } else {
                slotBackgrounds[i].frame = f.insetBy(dx: 4, dy: 6)
            }
        }
        for (i, divider) in dividers.enumerated() {
            // iOS 26+: a 1pt line, 24pt tall, centred on the words.
            let h = isModernKeyboard ? min(24, band) : min(24, bounds.height - 16)
            let w: CGFloat = isModernKeyboard ? 1 : 0.5
            divider.frame = CGRect(x: slotWidth * CGFloat(i + 1) - (isModernKeyboard ? w : w / 2), y: centreY - h / 2, width: w, height: h)
        }

        guard !slim else { layoutSlim(); return }
        card.frame = CGRect(x: 8, y: 6, width: w - 16, height: bounds.height - 10)
        let pad = Self.pad, icon = Self.iconSize
        let textX = pad + icon + 10
        let textW = Self.textWidth(cardWidth: card.bounds.width)
        let titleHeight = titleLabel.sizeThatFits(CGSize(width: textW, height: .greatestFiniteMagnitude)).height
        titleLabel.frame = CGRect(x: textX, y: pad, width: textW, height: titleHeight)
        // The symbol is centred on the title's first line.
        iconView.frame = CGRect(x: pad, y: pad + (titleLabel.font.lineHeight - icon) / 2, width: icon, height: icon)
        let messageHeight = messageLabel.sizeThatFits(CGSize(width: textW, height: .greatestFiniteMagnitude)).height
        messageLabel.frame = CGRect(x: textX, y: titleLabel.frame.maxY + 3, width: textW, height: messageHeight)
        // Side by side and equally wide, like the buttons of an iOS alert.
        let buttons = [hideButton, deleteButton].filter { !$0.isHidden }
        let rowY = messageLabel.frame.maxY + 12
        let rowW = card.bounds.width - pad * 2
        let bw = (rowW - CGFloat(buttons.count - 1) * 10) / CGFloat(max(buttons.count, 1))
        for (i, b) in buttons.enumerated() {
            b.frame = CGRect(x: pad + CGFloat(i) * (bw + 10), y: rowY, width: bw, height: Self.buttonHeight)
        }
    }

    /// One row: the symbol, the words over each other, and the buttons at the end.
    private func layoutSlim() {
        card.frame = CGRect(x: 6, y: 0, width: bounds.width - 12, height: bounds.height)
        let h = card.bounds.height, button = min(30, h - 10)
        var right = card.bounds.width - 8
        hideButton.frame = CGRect(x: right - button, y: (h - button) / 2, width: button, height: button)
        right = hideButton.frame.minX - 6
        if !deleteButton.isHidden {
            deleteButton.frame = CGRect(x: right - 72, y: (h - button) / 2, width: 72, height: button)
            right = deleteButton.frame.minX - 6
        }
        iconView.frame = CGRect(x: 12, y: (h - 18) / 2, width: 20, height: 18)
        let textX: CGFloat = 40, textW = right - textX
        let messageHeight = min(messageLabel.sizeThatFits(CGSize(width: textW, height: .greatestFiniteMagnitude)).height, h - 18)
        let y = (h - 17 - messageHeight) / 2
        titleLabel.frame = CGRect(x: textX, y: y, width: textW, height: 17)
        messageLabel.frame = CGRect(x: textX, y: y + 17, width: textW, height: messageHeight)
    }

    @objc private func slotTapped(_ sender: UIButton) { onSuggestion?(sender.tag) }
    /// The warning can appear under a finger that is still typing, so its buttons ignore taps for a moment: a key press must never delete the message.
    private var bannerShownAt: CFTimeInterval = 0
    private var bannerSettled: Bool { CACurrentMediaTime() - bannerShownAt > 0.8 }

    /// For that moment the whole card lets touches through to the key underneath, so a letter typed just
    /// as the warning appears still goes in rather than being lost.
    override func hitTest(_ point: CGPoint, with event: UIEvent?) -> UIView? {
        if banner != nil && !bannerSettled { return nil }
        let hit = super.hitTest(point, with: event)
        guard banner == nil, hit === self, bounds.width > 0 else { return hit }
        // Beside, above or below a word still means that word, as on Apple's bar.
        let word = slotButtons[min(2, max(0, Int(point.x / bounds.width * 3)))]
        return word.isEnabled ? word : hit
    }

    @objc private func hideTapped() { if bannerSettled { onHide?() } }
    @objc private func deleteTapped() { if bannerSettled { onDeleteMessage?() } }
}
