import UIKit

struct EmojiItem: Decodable {
    let e: String
    let v: String
    let t: [String]?
}

struct EmojiCategory: Decodable {
    let id: String
    let title: String
    let icon: String
    var emoji: [EmojiItem]
}

/// Emoji data (from Unicode's emoji-test.txt, in Apple's category order), recents and chosen skin tones.
enum EmojiData {
    private static let defaults = UserDefaults.standard
    private static let starter = ["😂", "❤️", "😍", "🤣", "😊", "🙏", "💕", "😭", "😘", "👍", "😅", "👏", "😁", "🔥",
                                  "🥰", "💔", "💖", "💙", "😢", "🤔", "😆", "🙄", "💪", "😉", "👌", "🤗", "😎", "✨",
                                  "🎉", "😔"]

    /// The newest emoji this iPhone's font can draw (Apple adds each Unicode emoji release in an x.4 update).
    static var supportedVersion: Double {
        let os = ProcessInfo.processInfo.operatingSystemVersion
        let v = Double(os.majorVersion) + Double(min(os.minorVersion, 9)) / 10
        switch v {
        case ..<16.4: return 14.0
        case ..<17.4: return 15.0
        case ..<18.4: return 15.1
        case ..<26.4: return 16.0
        case ..<27.4: return 17.0
        default: return 18.0
        }
    }

    static func load() -> [EmojiCategory] {
        guard let url = Bundle.main.url(forResource: "emoji", withExtension: "json"),
              let data = try? Data(contentsOf: url),
              var categories = try? JSONDecoder().decode([EmojiCategory].self, from: data) else { return [] }
        let max = supportedVersion
        for i in categories.indices {
            categories[i].emoji = categories[i].emoji.filter { (Double($0.v) ?? 0) <= max }
        }
        return categories
    }

    static func recents() -> [String] {
        let scores = defaults.dictionary(forKey: "emoji_scores") as? [String: Double] ?? [:]
        if scores.isEmpty { return starter }
        let used = scores.sorted { $0.value > $1.value }.map(\.key)
        return Array((used + starter.filter { scores[$0] == nil }).prefix(30))
    }

    static func recordUse(_ emoji: String) {
        var scores = defaults.dictionary(forKey: "emoji_scores") as? [String: Double] ?? [:]
        for (k, v) in scores { scores[k] = v * 0.95 }
        scores[emoji, default: 0] += 1
        if scores.count > 60 {
            for (k, _) in scores.sorted(by: { $0.value < $1.value }).prefix(scores.count - 60) { scores[k] = nil }
        }
        defaults.set(scores, forKey: "emoji_scores")
    }

    static func tone(for base: String) -> String? { defaults.string(forKey: "emoji_tone_" + base) }
    static func setTone(_ choice: String, for base: String) { defaults.set(choice, forKey: "emoji_tone_" + base) }
}

private final class EmojiCell: UICollectionViewCell {
    let label = UILabel()
    private let highlight = UIView()

    override init(frame: CGRect) {
        super.init(frame: frame)
        highlight.layer.cornerRadius = 8
        highlight.isHidden = true
        contentView.addSubview(highlight)
        label.textAlignment = .center
        label.adjustsFontSizeToFitWidth = true
        label.minimumScaleFactor = 0.6
        contentView.addSubview(label)
    }

    required init?(coder: NSCoder) { fatalError("init(coder:) has not been implemented") }

    override func layoutSubviews() {
        super.layoutSubviews()
        label.frame = contentView.bounds
        highlight.frame = contentView.bounds.insetBy(dx: 1, dy: 1)
    }

    func setHighlightColor(_ color: UIColor) { highlight.backgroundColor = color }

    override var isHighlighted: Bool {
        didSet { highlight.isHidden = !isHighlighted }
    }
}

/// The emoji keyboard: a sideways-scrolling grid with the category name above it and
/// ABC, the category icons and delete along the bottom, like the iPhone's.
final class EmojiPanel: UIView, UICollectionViewDataSource, UICollectionViewDelegate {
    var onInsert: ((String) -> Void)?
    var onDelete: (() -> Void)?
    var onABC: (() -> Void)?
    var onClick: ((ClickKind) -> Void)?

    private struct Section {
        let id: String
        let title: String
        let icon: String
        let items: [EmojiItem]
    }

    private var sections: [Section] = []
    private var sectionStarts: [CGFloat] = []
    private var theme = KeyboardTheme(dark: false)
    private let layout: UICollectionViewFlowLayout
    private let collection: UICollectionView
    private let titleLabel = UILabel()
    private let abcButton = UIButton(type: .custom)
    private let deleteButton = UIButton(type: .custom)
    private var categoryButtons: [UIButton] = []
    private let categoryHighlight = UIView()
    private var currentSection = 0
    private var deleteTimer: Timer?
    private var toneCallout: CalloutView?
    private var toneItem: EmojiItem?
    private var landscape = false

    override init(frame: CGRect) {
        let flow = UICollectionViewFlowLayout()
        layout = flow
        collection = UICollectionView(frame: .zero, collectionViewLayout: flow)
        super.init(frame: frame)
        accessibilityIdentifier = "rethink.emoji"
        layout.scrollDirection = .horizontal
        layout.minimumLineSpacing = 0
        layout.minimumInteritemSpacing = 0
        collection.backgroundColor = .clear
        collection.showsHorizontalScrollIndicator = false
        collection.dataSource = self
        collection.delegate = self
        collection.register(EmojiCell.self, forCellWithReuseIdentifier: "e")
        if #available(iOS 26.0, *) {
            // iOS 26 blurs a scroll view's edges by default; Apple's emoji keyboard shows every row sharp.
            collection.topEdgeEffect.isHidden = true
            collection.bottomEdgeEffect.isHidden = true
            collection.leftEdgeEffect.isHidden = true
            collection.rightEdgeEffect.isHidden = true
        }
        collection.delaysContentTouches = false
        addSubview(collection)

        titleLabel.font = .systemFont(ofSize: 12, weight: .semibold)
        addSubview(titleLabel)

        abcButton.setTitle("ABC", for: .normal)
        abcButton.titleLabel?.font = .systemFont(ofSize: 16)
        abcButton.addTarget(self, action: #selector(abcTapped), for: .touchUpInside)
        addSubview(abcButton)

        // Apple's emoji delete key is 21.3 x 18 pt with 1.3 pt lines.
        deleteButton.setImage(UIImage(systemName: "delete.left", withConfiguration: UIImage.SymbolConfiguration(pointSize: 20.5, weight: .regular)), for: .normal)
        deleteButton.setImage(UIImage(systemName: "delete.left.fill", withConfiguration: UIImage.SymbolConfiguration(pointSize: 20.5, weight: .regular)), for: .highlighted)
        deleteButton.addTarget(self, action: #selector(deleteDown), for: .touchDown)
        deleteButton.addTarget(self, action: #selector(deleteUp), for: [.touchUpInside, .touchUpOutside, .touchCancel])
        addSubview(deleteButton)

        categoryHighlight.isUserInteractionEnabled = false
        addSubview(categoryHighlight)

        let press = UILongPressGestureRecognizer(target: self, action: #selector(longPress(_:)))
        press.minimumPressDuration = 0.35
        collection.addGestureRecognizer(press)

        reload()
    }

    required init?(coder: NSCoder) { fatalError("init(coder:) has not been implemented") }

    /// Rebuilds the sections; "Frequently Used" is refreshed each time the panel opens.
    func reload() {
        let categories = EmojiData.load()
        let recents = EmojiData.recents().map { e in
            categories.lazy.flatMap(\.emoji).first { $0.e == e } ?? EmojiItem(e: e, v: "0", t: nil)
        }
        sections = [Section(id: "recent", title: "Frequently Used", icon: "clock", items: recents)]
            + categories.map { Section(id: $0.id, title: $0.title, icon: $0.icon, items: $0.emoji) }
        categoryButtons.forEach { $0.removeFromSuperview() }
        categoryButtons = sections.enumerated().map { i, s in
            let b = UIButton(type: .custom)
            // Apple's own category drawings; an SF Symbol for any category without one.
            b.setImage(EmojiCategoryIcons.image(for: s.id)
                ?? UIImage(systemName: s.icon, withConfiguration: UIImage.SymbolConfiguration(pointSize: 15, weight: .regular)), for: .normal)
            b.tag = i
            b.addTarget(self, action: #selector(categoryTapped(_:)), for: .touchUpInside)
            addSubview(b)
            return b
        }
        collection.reloadData()
        collection.contentOffset = .zero
        currentSection = 0
        setNeedsLayout()
    }

    func apply(theme: KeyboardTheme) {
        self.theme = theme
        titleLabel.textColor = theme.secondaryText
        abcButton.setTitleColor(theme.textColor, for: .normal)
        deleteButton.tintColor = theme.textColor
        categoryHighlight.backgroundColor = theme.divider
        updateCategoryButtons()
        collection.reloadData()
    }

    override func layoutSubviews() {
        super.layoutSubviews()
        let w = bounds.width
        let h = bounds.height
        landscape = w > 500
        let titleHeight: CGFloat = landscape ? 22 : 28
        let barHeight: CGFloat = landscape ? 34 : 40
        let gridHeight = h - titleHeight - barHeight
        // Apple's emoji sit about 38.5 pt apart: as many rows of that size as fit (5 at Apple's own height,
        // 4 in the height iOS gives other keyboards), rather than more rows of smaller emoji.
        let rows: CGFloat = landscape ? 3 : max(3, min(5, (gridHeight / 38.5).rounded()))
        let cellHeight = floor(gridHeight / rows)
        let cellWidth = floor(min(w / (landscape ? 14.5 : 8.6), cellHeight * 1.2))
        layout.itemSize = CGSize(width: cellWidth, height: cellHeight)
        layout.sectionInset = UIEdgeInsets(top: 0, left: 8, bottom: 0, right: 8)
        titleLabel.frame = CGRect(x: 16, y: 0, width: w - 32, height: titleHeight)
        collection.frame = CGRect(x: 0, y: titleHeight, width: w, height: cellHeight * rows)
        layout.invalidateLayout()
        collection.layoutIfNeeded()
        sectionStarts = sections.indices.map { s -> CGFloat in
            guard !sections[s].items.isEmpty,
                  let a = layout.layoutAttributesForItem(at: IndexPath(item: 0, section: s)) else { return .greatestFiniteMagnitude }
            return a.frame.minX - 8
        }

        // Apple's bar: icons 37.8 pt apart from 29.3 pt in, delete 24.7 pt from the right edge, 1.21 steps after
        // the last icon. ABC (which Apple moves into the bar when there's a globe key) takes the first place.
        let barY = h - barHeight
        let first: CGFloat = 29.33, deleteCentre = w - 24.65
        let step = (deleteCentre - first) / (CGFloat(categoryButtons.count) + 1.21)
        abcButton.frame = CGRect(x: first - 26, y: barY, width: 52, height: barHeight)
        deleteButton.frame = CGRect(x: deleteCentre - 25, y: barY, width: 50, height: barHeight)
        for (i, b) in categoryButtons.enumerated() {
            let centre = first + CGFloat(i + 1) * step
            b.frame = CGRect(x: centre - step / 2, y: barY, width: step, height: barHeight)
        }
        updateCategoryButtons()
        updateTitle()
    }

    private func updateCategoryButtons() {
        // Apple's other categories are black at 50% (light) and white at 30% (dark), measured on iOS 27.
        let other = theme.dark ? UIColor(white: 1, alpha: 0.3) : UIColor(white: 0, alpha: 0.5)
        for (i, b) in categoryButtons.enumerated() {
            b.tintColor = i == currentSection ? theme.textColor : other
        }
        if categoryButtons.indices.contains(currentSection) {
            let b = categoryButtons[currentSection].frame
            // Apple's circle behind the chosen category is 30 pt across.
            let d = min(30, b.height - 4)
            categoryHighlight.frame = CGRect(x: b.midX - d / 2, y: b.midY - d / 2, width: d, height: d)
            categoryHighlight.layer.cornerRadius = d / 2
        }
    }

    private func updateTitle() {
        let x = collection.contentOffset.x + 1
        var current = 0
        for (i, start) in sectionStarts.enumerated() where start <= x { current = i }
        if current != currentSection {
            currentSection = current
            updateCategoryButtons()
        }
        titleLabel.text = sections.indices.contains(current) ? sections[current].title.uppercased() : nil
    }

    // MARK: - Collection

    func numberOfSections(in collectionView: UICollectionView) -> Int { sections.count }

    func collectionView(_ collectionView: UICollectionView, numberOfItemsInSection section: Int) -> Int {
        sections[section].items.count
    }

    func collectionView(_ collectionView: UICollectionView, cellForItemAt indexPath: IndexPath) -> UICollectionViewCell {
        let cell = collectionView.dequeueReusableCell(withReuseIdentifier: "e", for: indexPath) as! EmojiCell
        let item = sections[indexPath.section].items[indexPath.item]
        cell.label.text = displayed(item)
        cell.label.font = .systemFont(ofSize: floor(layout.itemSize.height * 0.78))
        cell.setHighlightColor(theme.divider)
        return cell
    }

    func collectionView(_ collectionView: UICollectionView, didSelectItemAt indexPath: IndexPath) {
        let item = sections[indexPath.section].items[indexPath.item]
        insert(displayed(item))
    }

    func scrollViewDidScroll(_ scrollView: UIScrollView) { updateTitle() }

    private func displayed(_ item: EmojiItem) -> String {
        guard item.t != nil else { return item.e }
        return EmojiData.tone(for: item.e) ?? item.e
    }

    private func insert(_ emoji: String) {
        onClick?(.character)
        onInsert?(emoji)
        EmojiData.recordUse(emoji)
    }

    // MARK: - Skin tones

    @objc private func longPress(_ g: UILongPressGestureRecognizer) {
        let p = g.location(in: self)
        switch g.state {
        case .began:
            guard let path = collection.indexPathForItem(at: g.location(in: collection)),
                  let cell = collection.cellForItem(at: path) else { return }
            let item = sections[path.section].items[path.item]
            guard let tones = item.t, !tones.isEmpty else {
                insert(displayed(item))
                return
            }
            toneItem = item
            let callout = CalloutView()
            let key = cell.convert(cell.bounds, to: self).insetBy(dx: 2, dy: 2)
            callout.showOptions([item.e] + tones, key: key, container: bounds, topLimit: 0,
                                balloonHeight: min(56, layout.itemSize.height + 12),
                                cellWidth: layout.itemSize.width,
                                font: .systemFont(ofSize: floor(layout.itemSize.height * 0.72)),
                                theme: theme)
            addSubview(callout)
            toneCallout = callout
        case .changed:
            toneCallout?.select(atX: p.x)
        case .ended:
            if let choice = toneCallout?.selectedText, let item = toneItem {
                EmojiData.setTone(choice, for: item.e)
                insert(choice)
                collection.reloadData()
            }
            fallthrough
        default:
            toneCallout?.removeFromSuperview()
            toneCallout = nil
            toneItem = nil
        }
    }

    // MARK: - Buttons

    @objc private func abcTapped() {
        onClick?(.modifier)
        onABC?()
    }

    @objc private func categoryTapped(_ sender: UIButton) {
        onClick?(.modifier)
        guard sectionStarts.indices.contains(sender.tag), sectionStarts[sender.tag] != .greatestFiniteMagnitude else { return }
        let maxX = max(collection.contentSize.width - collection.bounds.width, 0)
        collection.setContentOffset(CGPoint(x: min(sectionStarts[sender.tag], maxX), y: 0), animated: false)
        currentSection = sender.tag
        updateCategoryButtons()
        titleLabel.text = sections[sender.tag].title.uppercased()
    }

    @objc private func deleteDown() {
        onClick?(.delete)
        onDelete?()
        deleteTimer?.invalidate()
        deleteTimer = Timer.scheduledTimer(withTimeInterval: 0.5, repeats: false) { [weak self] _ in
            self?.deleteTimer = Timer.scheduledTimer(withTimeInterval: 0.1, repeats: true) { [weak self] _ in
                self?.onClick?(.delete)
                self?.onDelete?()
            }
        }
    }

    @objc private func deleteUp() {
        deleteTimer?.invalidate()
        deleteTimer = nil
    }

    func stopTimers() { deleteUp() }
}
