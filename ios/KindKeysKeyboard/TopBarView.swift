import UIKit

/// The strip above the keys: the three-word suggestion bar, or the KindKeys warning when a message looks hurtful.
final class TopBarView: UIView {
    struct Banner: Equatable {
        enum Kind { case warn, wellbeing, confirm }
        let kind: Kind
        let parentWillKnow: Bool

        var title: String {
            switch kind {
            case .warn: return "⚠️  This message may be inappropriate or hurtful"
            case .wellbeing: return "💙  Are you okay?"
            case .confirm: return "Are you sure you want to send this?"
            }
        }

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

    private let card = UIView()
    private let titleLabel = UILabel()
    private let messageLabel = UILabel()
    private let hideButton = UIButton(type: .system)
    private let deleteButton = UIButton(type: .system)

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

        card.layer.cornerRadius = 12
        addSubview(card)
        titleLabel.font = .systemFont(ofSize: 14.5, weight: .semibold)
        titleLabel.numberOfLines = 0
        messageLabel.font = .systemFont(ofSize: 13)
        messageLabel.numberOfLines = 0
        card.addSubview(titleLabel)
        card.addSubview(messageLabel)
        for b in [hideButton, deleteButton] {
            b.titleLabel?.font = .systemFont(ofSize: 13.5, weight: .semibold)
            b.layer.cornerRadius = 8
            b.contentEdgeInsets = UIEdgeInsets(top: 0, left: 12, bottom: 0, right: 12)
            card.addSubview(b)
        }
        hideButton.addTarget(self, action: #selector(hideTapped), for: .touchUpInside)
        deleteButton.setTitle("Delete message", for: .normal)
        deleteButton.addTarget(self, action: #selector(deleteTapped), for: .touchUpInside)
        titleLabel.accessibilityIdentifier = "rethink.banner.title"
        hideButton.accessibilityIdentifier = "rethink.banner.hide"
        deleteButton.accessibilityIdentifier = "rethink.banner.delete"
    }

    required init?(coder: NSCoder) { fatalError("init(coder:) has not been implemented") }

    func apply(slots: [TextAssist.Slot], banner: Banner?, theme: KeyboardTheme) {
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
            let title = slot.map { $0.isOriginal ? "“\($0.text)”" : $0.text }
            slotButtons[i].setTitle(title, for: .normal)
            // iOS 26+: the word in the pill is full black or white; the others are grey.
            let picked = theme.modern && slot?.highlighted == true
            slotButtons[i].setTitleColor(picked ? theme.textColor : theme.suggestionText, for: .normal)
            slotButtons[i].isEnabled = slot != nil
            slotBackgrounds[i].backgroundColor = slot?.highlighted == true ? theme.suggestionHighlight : .clear
        }
        for (i, divider) in dividers.enumerated() {
            divider.backgroundColor = theme.divider
            let nextToHighlight = slots.indices.contains(i) && slots[i].highlighted
                || slots.indices.contains(i + 1) && slots[i + 1].highlighted
            divider.alpha = slots.isEmpty || nextToHighlight ? 0 : 1
        }

        if let banner {
            let wellbeing = banner.kind == .wellbeing
            let ink = wellbeing ? theme.wellInk : theme.warnInk
            let background = wellbeing ? theme.wellBackground : theme.warnBackground
            card.backgroundColor = background
            titleLabel.text = banner.title
            titleLabel.textColor = ink
            messageLabel.text = banner.message
            messageLabel.textColor = ink
            hideButton.setTitle(banner.kind == .confirm ? "Keep editing" : "Hide", for: .normal)
            hideButton.setTitleColor(ink, for: .normal)
            hideButton.layer.borderColor = ink.withAlphaComponent(0.4).cgColor
            hideButton.layer.borderWidth = 1
            deleteButton.isHidden = wellbeing
            deleteButton.backgroundColor = ink
            deleteButton.setTitleColor(background, for: .normal)
        }
        setNeedsLayout()
    }

    /// Height the banner needs at this width (the suggestion bar has a fixed height).
    func bannerHeight(width: CGFloat) -> CGFloat {
        let inner = width - 12 - 24
        let titleHeight = titleLabel.sizeThatFits(CGSize(width: inner, height: .greatestFiniteMagnitude)).height
        let messageHeight = messageLabel.sizeThatFits(CGSize(width: inner, height: .greatestFiniteMagnitude)).height
        return 6 + 10 + titleHeight + 3 + messageHeight + 8 + 30 + 10 + 4
    }

    override func layoutSubviews() {
        super.layoutSubviews()
        let w = bounds.width
        let slotWidth = w / 3
        for i in 0..<3 {
            let f = CGRect(x: CGFloat(i) * slotWidth, y: 0, width: slotWidth, height: bounds.height)
            slotButtons[i].frame = f.insetBy(dx: 4, dy: 0)
            if isModernKeyboard {
                // iOS 26+: a capsule filling the whole slot (measured 133pt of a 134pt slot).
                slotBackgrounds[i].frame = f.insetBy(dx: 1, dy: 1)
                slotBackgrounds[i].layer.cornerRadius = slotBackgrounds[i].frame.height / 2
            } else {
                slotBackgrounds[i].frame = f.insetBy(dx: 4, dy: 6)
            }
        }
        for (i, divider) in dividers.enumerated() {
            // iOS 26+: a 1pt line, 24pt tall, centred on the words.
            let h = isModernKeyboard ? min(24, bounds.height) : min(24, bounds.height - 16)
            let w: CGFloat = isModernKeyboard ? 1 : 0.5
            divider.frame = CGRect(x: slotWidth * CGFloat(i + 1) - w / 2, y: (bounds.height - h) / 2, width: w, height: h)
        }

        card.frame = CGRect(x: 6, y: 6, width: w - 12, height: bounds.height - 10)
        let inner = card.bounds.width - 24
        let titleHeight = titleLabel.sizeThatFits(CGSize(width: inner, height: .greatestFiniteMagnitude)).height
        titleLabel.frame = CGRect(x: 12, y: 10, width: inner, height: titleHeight)
        let messageHeight = messageLabel.sizeThatFits(CGSize(width: inner, height: .greatestFiniteMagnitude)).height
        messageLabel.frame = CGRect(x: 12, y: titleLabel.frame.maxY + 3, width: inner, height: messageHeight)
        var x = card.bounds.width - 12
        for b in [deleteButton, hideButton] where !b.isHidden {
            let bw = b.sizeThatFits(CGSize(width: 300, height: 30)).width
            x -= bw
            b.frame = CGRect(x: x, y: messageLabel.frame.maxY + 8, width: bw, height: 30)
            x -= 8
        }
    }

    @objc private func slotTapped(_ sender: UIButton) { onSuggestion?(sender.tag) }
    /// The warning can appear under a finger that is still typing (when iOS keeps the keyboard short it
    /// covers the top rows), so its buttons ignore taps for a moment: a key press must never delete the message.
    private var bannerShownAt: CFTimeInterval = 0
    private var bannerSettled: Bool { CACurrentMediaTime() - bannerShownAt > 0.8 }

    @objc private func hideTapped() { if bannerSettled { onHide?() } }
    @objc private func deleteTapped() { if bannerSettled { onDeleteMessage?() } }
}
