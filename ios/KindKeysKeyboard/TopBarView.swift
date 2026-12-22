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
                    + "or call or text 988 (US) any time."
                    + (parentWillKnow ? " If you send this, your parent will be told so they can check in on you." : "")
            case .confirm:
                return "It may be hurtful to the person who reads it. Tap send again to send it anyway."
                    + (parentWillKnow ? " If you send it, your parent will be notified." : "")
            }
        }
    }

    var onSuggestion: ((Int) -> Void)?
    var onHide: (() -> Void)?
    var onDeleteMessage: (() -> Void)?

    private var slots: [TextAssist.Slot] = []
    private var theme = KeyboardTheme(dark: false)
    private var banner: Banner?

    private let slotButtons: [UIButton] = (0..<3).map { _ in UIButton(type: .custom) }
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

    private static let pad: CGFloat = 14
    private static let iconSize: CGFloat = 22
    private static let buttonHeight: CGFloat = 36

    override init(frame: CGRect) {
        super.init(frame: frame)
        for (i, button) in slotButtons.enumerated() {
            slotBackgrounds[i].isUserInteractionEnabled = false
            slotBackgrounds[i].layer.cornerRadius = 7
            addSubview(slotBackgrounds[i])
            button.titleLabel?.font = .systemFont(ofSize: isModernKeyboard ? 17 : 16.5)
            button.titleLabel?.lineBreakMode = .byTruncatingMiddle
            button.tag = i
            button.accessibilityIdentifier = "rethink.suggestion.\(i)"
            button.addTarget(self, action: #selector(slotTapped(_:)), for: .touchUpInside)
            addSubview(button)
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
    func apply(slots: [TextAssist.Slot], banner: Banner?, theme: KeyboardTheme, curly: Bool = false) {
        self.slots = slots
        if banner != nil && banner != self.banner { bannerShownAt = CACurrentMediaTime() }
        self.banner = banner
        self.theme = theme
        let showBanner = banner != nil
        card.isHidden = !showBanner
        slotButtons.forEach { $0.isHidden = showBanner }
        slotBackgrounds.forEach { $0.isHidden = showBanner }
        dividers.forEach { $0.isHidden = showBanner }

        for i in 0..<3 {
            let slot = i < slots.count ? slots[i] : nil
            let title = slot.map { slot -> String in
                let word = curly ? slot.text.replacingOccurrences(of: "'", with: "’") : slot.text
                return slot.isOriginal ? "“\(word)”" : word
            }
            slotButtons[i].setTitle(title, for: .normal)
            // iOS 26+: the word in the pill is darker (white in dark mode); the others are grey.
            let picked = theme.modern && slot?.highlighted == true
            slotButtons[i].setTitleColor(picked ? theme.suggestionPicked : theme.suggestionText, for: .normal)
            slotButtons[i].isEnabled = slot != nil
            slotBackgrounds[i].backgroundColor = slot?.highlighted == true ? theme.suggestionHighlight : .clear
        }
        // iOS 26+: a word that's new in its slot wipes in from the left.
        let titles = slotButtons.map { $0.title(for: .normal) }
        let changed = (0..<3).filter { titles[$0] != nil && titles[$0] != shownTitles[$0] }
        shownTitles = titles
        if theme.modern && !showBanner && !changed.isEmpty {
            layoutIfNeeded()
            changed.forEach { reveal(slotButtons[$0]) }
        }
        for (i, divider) in dividers.enumerated() {
            divider.backgroundColor = theme.divider
            let nextToHighlight = slots.indices.contains(i) && slots[i].highlighted
                || slots.indices.contains(i + 1) && slots[i + 1].highlighted
            divider.alpha = slots.isEmpty || nextToHighlight ? 0 : 1
        }

        if let banner {
            card.overrideUserInterfaceStyle = theme.dark ? .dark : .light
            iconView.image = UIImage(systemName: banner.symbol)
            iconView.tintColor = .systemRed
            titleLabel.text = banner.title
            titleLabel.textColor = theme.textColor
            messageLabel.text = banner.message
            messageLabel.textColor = theme.dark ? UIColor(white: 1, alpha: 0.72) : UIColor(white: 0, alpha: 0.62)
            deleteButton.isHidden = banner.kind == .wellbeing
            styleButtons(hideTitle: banner.kind == .confirm ? "Keep Editing" : "Hide")
        }
        setNeedsLayout()
    }

    private var shownTitles: [String?] = [nil, nil, nil]

    /// Apple's suggestion words appear with a soft edge sweeping left to right, about 0.17s per word
    /// (measured at 60fps on an iPhone with iOS 27).
    private func reveal(_ button: UIButton) {
        guard UIView.areAnimationsEnabled, !UIAccessibility.isReduceMotionEnabled, let label = button.titleLabel else { return }
        button.layoutIfNeeded()
        let b = label.bounds
        guard b.width > 0, b.height > 0 else { return }
        let soft = max(b.width * 0.6, 12)
        let total = b.width * 2 + soft
        let mask = CAGradientLayer()
        mask.startPoint = CGPoint(x: 0, y: 0.5)
        mask.endPoint = CGPoint(x: 1, y: 0.5)
        mask.colors = [UIColor.black.cgColor, UIColor.black.cgColor, UIColor.clear.cgColor, UIColor.clear.cgColor]
        mask.locations = [0, NSNumber(value: Double(b.width / total)), NSNumber(value: Double((b.width + soft) / total)), 1]
        mask.anchorPoint = .zero
        mask.frame = CGRect(x: 0, y: 0, width: total, height: b.height)
        CATransaction.begin()
        CATransaction.setCompletionBlock { [weak label, weak mask] in
            if let label, label.layer.mask === mask { label.layer.mask = nil }
        }
        let sweep = CABasicAnimation(keyPath: "position.x")
        sweep.fromValue = -(b.width + soft)
        sweep.toValue = 0
        sweep.duration = 0.17
        sweep.timingFunction = CAMediaTimingFunction(name: .easeOut)
        mask.add(sweep, forKey: "reveal")
        label.layer.mask = mask
        CATransaction.commit()
    }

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
        let font = UIFont.systemFont(ofSize: 15, weight: .semibold)
        hide.title = hideTitle
        delete.title = "Delete message"
        hide.cornerStyle = .capsule
        delete.cornerStyle = .capsule
        hide.baseForegroundColor = theme.textColor
        delete.baseForegroundColor = .white
        delete.baseBackgroundColor = .systemRed
        hide.titleTextAttributesTransformer = UIConfigurationTextAttributesTransformer { var a = $0; a.font = font; return a }
        delete.titleTextAttributesTransformer = UIConfigurationTextAttributesTransformer { var a = $0; a.font = font; return a }
        hideButton.configuration = hide
        deleteButton.configuration = delete
        deleteButton.tintColor = .systemRed
    }

    /// Width the title and message get inside a card this wide (the symbol sits to their left).
    private static func textWidth(cardWidth: CGFloat) -> CGFloat { cardWidth - pad * 2 - iconSize - 10 }

    /// Height the banner needs at this width (the suggestion bar has a fixed height).
    func bannerHeight(width: CGFloat) -> CGFloat {
        let textW = Self.textWidth(cardWidth: width - 16)
        let titleHeight = titleLabel.sizeThatFits(CGSize(width: textW, height: .greatestFiniteMagnitude)).height
        let messageHeight = messageLabel.sizeThatFits(CGSize(width: textW, height: .greatestFiniteMagnitude)).height
        return 6 + Self.pad + titleHeight + 3 + messageHeight + 12 + Self.buttonHeight + Self.pad + 4
    }

    override func layoutSubviews() {
        super.layoutSubviews()
        let w = bounds.width
        let slotWidth = w / 3
        // iOS 26+: the words sit at a fixed height above the keys, as on Apple's keyboard, wherever the
        // bar's top ends up; before, they're in the middle of the bar.
        let centreY = isModernKeyboard ? max(bounds.height / 2, bounds.height - 15.1) : bounds.height / 2
        let band = 2 * min(centreY, bounds.height - centreY)
        for i in 0..<3 {
            let f = CGRect(x: CGFloat(i) * slotWidth, y: centreY - band / 2, width: slotWidth, height: band)
            slotButtons[i].frame = f.insetBy(dx: 4, dy: 0)
            if isModernKeyboard {
                // iOS 27.2: a capsule filling the whole slot, 37.5pt tall (its bottom is just above the keys).
                let pill = min(37.5, 2 * centreY)
                slotBackgrounds[i].frame = CGRect(x: f.minX, y: centreY - pill / 2, width: f.width, height: pill)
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

    @objc private func slotTapped(_ sender: UIButton) { onSuggestion?(sender.tag) }
    /// The warning can appear under a finger that is still typing (when iOS keeps the keyboard short it
    /// covers the top rows), so its buttons ignore taps for a moment: a key press must never delete the message.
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
