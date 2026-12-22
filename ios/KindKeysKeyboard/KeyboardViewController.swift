import UIKit

/// Plays the system keyboard click (only when the user has Keyboard Clicks on in Settings).
final class KeyboardRootView: UIView, UIInputViewAudioFeedback {
    var enableInputClicksWhenVisible: Bool { true }
}

/// KindKeys keyboard: looks and types like the iPhone keyboard, checks each message with the
/// on-device model, warns before a hurtful message is sent, and tells the parent when one is sent.
final class KeyboardViewController: UIInputViewController {
    private let store = SharedStore.shared
    private var classifier: ToxicityClassifier?
    private let assist = TextAssist()
    /// Which letters are likely next, and which word a swipe means. Read from the keyboard's files as it first opens.
    private var words: WordModel?

    private let root = KeyboardRootView()
    private let feedback = KeyFeedback()
    private let topBar = TopBarView()
    private let keyboardView = KeyboardView()
    private var emojiPanel: EmojiPanel?
    private var heightConstraint: NSLayoutConstraint?

    private var mode: KeyboardMode = .letters
    private var shift: ShiftState = .off
    private var lastShiftTap: CFTimeInterval = 0
    private var lastSpaceAt: CFTimeInterval = 0
    private var showingEmoji = false
    private var suggestions = TextAssist.Result.empty
    /// The space after a picked suggestion, which punctuation replaces ("word ." → "word.").
    private var autoSpace = false

    private var lastText = ""
    /// The text box lastText came from. Moving to another, empty box is not sending the message.
    private var lastDocument: UUID?
    /// The box the last keyboard left, until this one has seen what is in the box now. iOS can bring a keyboard up
    /// before telling it, and as the globe key moves on to another keyboard it shows a new ReThink keyboard for a
    /// moment that it never tells.
    private var leftBox: (document: UUID?, text: String)?
    /// The app the keyboard is in is going to the background.
    private var hostLeaving = false
    /// Between viewWillAppear and viewWillDisappear.
    private var onScreen = false
    private var laidOutWithSuggestions: Bool?
    private var verdict = Verdict.ok
    private var dismissedLevel: Level? { didSet { if dismissedLevel == nil { Self.hidden = nil } } }
    /// The warning hidden last, and how its message began. Kept while the keyboard is away (switching apps, say),
    /// so coming back to the same message doesn't warn again: only another message, or a worse worry, does.
    private static var hidden: (level: Level, start: String)?
    private static func opening(_ text: String) -> String { String(text.drop(while: \.isWhitespace).prefix(12)).lowercased() }
    private var confirmingSend = false
    private var reportedText: String?
    /// Until then, the text box going empty is our own doing (delete key), not a sent message.
    private var ownEditUntil: CFTimeInterval = 0
    private var classifyWork: DispatchWorkItem?

    // MARK: - Lifecycle

    override func viewDidLoad() {
        super.viewDidLoad()
        view.addSubview(root)
        root.addSubview(topBar)
        root.addSubview(keyboardView) // above the bar, so key balloons can rise over it
        view.accessibilityIdentifier = "rethink.keyboard"

        readHeightMethod()
        debugLog("loaded")
        switch heightMethod {
        case .requiredOnLoad: installHeight(.required)
        case .highOnLoad: installHeight(.defaultHigh)
        case .reassert: installHeight(UILayoutPriority(999))
        case .pinnedInside: installSizer(totalHeight)
        case .ownInputView: installSizer(totalHeight)
        case .tall:
            view.translatesAutoresizingMaskIntoConstraints = false
            installSizer(420)
        default: break
        }

        keyboardView.globeButton.addTarget(self, action: #selector(handleInputModeList(from:with:)), for: .allTouchEvents)
        keyboardView.onCharacter = { [weak self] c in self?.insertCharacter(c) }
        keyboardView.onDelete = { [weak self] word in self?.deleteBackward(wholeWord: word) }
        keyboardView.onSpace = { [weak self] in self?.insertSpace() }
        keyboardView.onReturn = { [weak self] in self?.returnTapped() }
        keyboardView.onEmoji = { [weak self] in self?.showEmoji(true) }
        keyboardView.onShift = { [weak self] in self?.shiftTapped() }
        keyboardView.onMode = { [weak self] m in self?.switchMode(m) }
        keyboardView.onCursorMove = { [weak self] n in self?.textDocumentProxy.adjustTextPosition(byCharacterOffset: n) }
        keyboardView.onClick = { [weak self] kind in self?.click(kind) }
        keyboardView.onSwipe = { [weak self] path, keys, pitch in self?.insertSwiped(path, keys: keys, pitch: pitch) ?? false }

        topBar.onSuggestion = { [weak self] i in self?.pickSuggestion(i) }
        topBar.onHide = { [weak self] in self?.hideBanner() }
        topBar.onDeleteMessage = { [weak self] in self?.deleteWholeMessage() }

        // The app the keyboard is in going away (or the phone being locked) takes the keyboard with it: not a switch.
        for (name, leaving) in [(Notification.Name.NSExtensionHostWillResignActive, true), (.NSExtensionHostDidEnterBackground, true),
                                (.NSExtensionHostWillEnterForeground, false), (.NSExtensionHostDidBecomeActive, false)] {
            NotificationCenter.default.addObserver(forName: name, object: nil, queue: .main) { [weak self] _ in
                self?.hostLeaving = leaving
                self?.debugLog("app \(leaving ? "leaving" : "back")")
            }
        }

        requestSupplementaryLexicon { [weak self] lexicon in self?.assist.setLexicon(lexicon) }

        DispatchQueue.global(qos: .userInitiated).async { [weak self] in
            let loaded = try? ToxicityClassifier.load(from: Bundle.main)
            DispatchQueue.main.async {
                guard let self else { return }
                self.classifier = loaded
                self.classifyNow()
            }
            let words = WordModel.shared
            DispatchQueue.main.async {
                self?.words = words
                self?.refreshKeys()
            }
        }
    }

    override func viewWillAppear(_ animated: Bool) {
        super.viewWillAppear(animated)
        // iOS makes a new keyboard each time it comes back: what the last one saw is in the shared store.
        leftBox = store.takeLeftBox().map { ($0.document.flatMap(UUID.init(uuidString:)), $0.text) }
        onScreen = true
        mode = initialMode
        showingEmoji = false
        lastText = currentText
        lastDocument = documentID
        reportedText = nil
        confirmingSend = false
        checkTypedElsewhere()
        if let h = Self.hidden, !currentText.isEmpty, Self.opening(currentText) == h.start {
            dismissedLevel = h.level
        } else {
            dismissedLevel = nil
        }
        autoSpace = false
        updateShift()
        classifyNow()
        refresh()
        readHeightMethod()
        switch heightMethod {
        case .onceOnAppear:
            if heightConstraint == nil && view.frame.height > 0 { installHeight(UILayoutPriority(999)) }
        case .requiredEachAppear, .selfSizingEachAppear:
            // Replace any height constraint with a fresh one each time the keyboard comes up.
            if heightMethod == .selfSizingEachAppear { inputView?.allowsSelfSizing = true }
            view.constraints.filter { $0.firstAttribute == .height && $0.firstItem === view }
                .forEach { view.removeConstraint($0) }
            heightConstraint = nil
            installHeight(.required)
        case .selfSizingOnce:
            inputView?.allowsSelfSizing = true
            if heightConstraint == nil { installHeight(UILayoutPriority(999)) }
        case .ownConstraintsOnly:
            view.translatesAutoresizingMaskIntoConstraints = false
            if heightConstraint == nil { installHeight(UILayoutPriority(999)) }
        default:
            break
        }
        debugLog("appearing")
        keyboardOpened()
        // Apple's keyboard says its language as it's switched to, not each time it comes up.
        let switchedTo = store.takeSwitchedAway() ?? true
        debugLog("switched to: \(switchedTo)")
        if switchedTo { DispatchQueue.main.async { [weak self] in self?.keyboardView.flashLanguage(Self.languageName) } }
    }

    override func viewDidAppear(_ animated: Bool) {
        super.viewDidAppear(animated)
        switch heightMethod {
        case .onceOnAppear:
            if heightConstraint == nil { installHeight(UILayoutPriority(999)) }
        case .requiredAfterAppear:
            // Apple: a keyboard can only change its height after its view has first been drawn.
            if heightConstraint == nil { installHeight(.required) }
        case .reassert:
            updateHeight()
            view.setNeedsUpdateConstraints()
            if abs(view.bounds.height - totalHeight) > 1, let h = heightConstraint {
                h.constant = totalHeight + 1
                view.layoutIfNeeded()
                DispatchQueue.main.async { [weak self] in self?.updateHeight() }
            }
        default:
            break
        }
        debugLog("appeared")
        #if DEBUG
        DispatchQueue.main.asyncAfter(deadline: .now() + 1) { [weak self] in self?.logHeightRules() }
        #endif
        // iOS holds back touches near the screen's edges while it checks for its own swipes (going home, switching
        // apps), so a quick tap on an edge key could come late, without its pop-up, or not at all. Keys get them now.
        view.window?.gestureRecognizers?.forEach { $0.delaysTouchesBegan = false }
        feedback.prepare(fullAccess: hasFullAccess)
        checkTypedElsewhere()
        if leftBox != nil {
            // Usually textDidChange brings the box's text once iOS sends it; look once more in case it doesn't.
            DispatchQueue.main.asyncAfter(deadline: .now() + 0.5) { [weak self] in self?.checkTypedElsewhere() }
        }
        #if DEBUG
        // UI tests: the gallery started with "-holdKeys f,q,delete" shows those keys held down.
        let held = SharedStore.shared.defaults.string(forKey: "debug.hold_keys") ?? ""
        let emoji = SharedStore.shared.defaults.bool(forKey: "debug.show_emoji")
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.4) { [weak self] in
            self?.keyboardView.holdForTest(held.split(separator: ",").map { "rethink.key.\($0)" })
            if emoji { self?.showEmoji(true) }
        }
        #endif
    }

    override func updateViewConstraints() {
        if heightMethod == .reassert { updateHeight() }
        super.updateViewConstraints()
    }

    // MARK: - Height

    /// How the keyboard asks iOS for its height. iOS 26 and 27 don't always take a custom keyboard's
    /// height, so test builds can try each way (the simulator workflow sets it through the App Group).
    enum HeightMethod: Int {
        /// One constraint at priority 999, made when the keyboard first comes up; later only its constant changes.
        case onceOnAppear = 1
        /// One required constraint made when the view loads.
        case requiredOnLoad = 2
        /// A fresh required constraint every time the keyboard comes up.
        case requiredEachAppear = 3
        /// One constraint at default-high priority made when the view loads.
        case highOnLoad = 4
        /// Priority 999 made on load, re-applied in updateViewConstraints and nudged once on screen.
        case reassert = 5
        /// One required constraint made once the keyboard is on screen.
        case requiredAfterAppear = 6
        /// UIInputView's own self-sizing (allowsSelfSizing), with a fresh required constraint each time.
        case selfSizingEachAppear = 7
        /// Self-sizing, with one priority-999 constraint made when the keyboard first comes up.
        case selfSizingOnce = 8
        /// The height on a view of ours pinned to all four edges, made when the view loads.
        case pinnedInside = 9
        /// As 1, with the view's own translatesAutoresizingMaskIntoConstraints off.
        case ownConstraintsOnly = 10
        /// As 9 and 10, in an input view of our own that sizes itself.
        case ownInputView = 11
        /// As 9 and 10, asking for far more than needed: whether iOS has a limit or just isn't listening.
        case tall = 12
    }

    private var heightMethod = HeightMethod.onceOnAppear

    private func readHeightMethod() {
        #if DEBUG
        let raw = SharedStore.shared.defaults.integer(forKey: "debug.height_method")
        let method = HeightMethod(rawValue: raw) ?? .onceOnAppear
        if method != heightMethod {
            heightConstraint?.isActive = false
            heightConstraint = nil
            heightMethod = method
        }
        #endif
    }

    /// Methods 9, 11 and 12: a view of ours, pinned to the edges, with the height on it.
    private var sizer: UIView?

    private func installSizer(_ height: CGFloat) {
        guard sizer == nil else { return }
        let v = UIView()
        v.isUserInteractionEnabled = false
        v.translatesAutoresizingMaskIntoConstraints = false
        view.insertSubview(v, at: 0)
        let h = v.heightAnchor.constraint(equalToConstant: height)
        h.priority = UILayoutPriority(999)
        NSLayoutConstraint.activate([v.leadingAnchor.constraint(equalTo: view.leadingAnchor), v.trailingAnchor.constraint(equalTo: view.trailingAnchor),
                                     v.topAnchor.constraint(equalTo: view.topAnchor), v.bottomAnchor.constraint(equalTo: view.bottomAnchor), h])
        sizer = v
        heightConstraint = h
    }

    #if DEBUG
    override func loadView() {
        super.loadView()
        readHeightMethod()
        guard heightMethod == .ownInputView else { return }
        let own = UIInputView(frame: CGRect(x: 0, y: 0, width: UIScreen.main.bounds.width, height: 254), inputViewStyle: .keyboard)
        own.allowsSelfSizing = true
        own.translatesAutoresizingMaskIntoConstraints = false
        inputView = own
    }

    /// What decides the view's height, for the test log.
    private func logHeightRules() {
        var up: UIView? = view, chain = [String]()
        while let v = up { chain.append("\(type(of: v)) \(Int(v.frame.height))"); up = v.superview }
        NSLog("ReThink keyboard: views %@; own constraints only %@", chain.joined(separator: " < "), view.translatesAutoresizingMaskIntoConstraints ? "no" : "yes")
        for c in view.constraintsAffectingLayout(for: .vertical) { NSLog("ReThink keyboard: rule %@", String("\(c)".prefix(400))) }
    }
    #endif

    private func installHeight(_ priority: UILayoutPriority) {
        heightConstraint?.isActive = false
        let h = view.heightAnchor.constraint(equalToConstant: totalHeight)
        h.priority = priority
        h.identifier = "rethink-keyboard-height"
        h.isActive = true
        heightConstraint = h
        view.setNeedsLayout()
    }

    /// Asks for the height the keyboard needs now (taller while a warning shows).
    private func updateHeight() {
        guard let h = heightConstraint, heightMethod != .tall else { return }
        if h.constant != totalHeight {
            h.constant = totalHeight
            view.setNeedsLayout()
        }
        if !h.isActive { h.isActive = true }
    }

    private func debugLog(_ event: String) {
        #if DEBUG
        NSLog("ReThink keyboard: %@, method %ld, height %.1f, wanted %.1f, constraint %@",
              event, heightMethod.rawValue, view.bounds.height, totalHeight,
              heightConstraint.map { "\($0.constant)@\($0.priority.rawValue)\($0.isActive ? "" : " (off)")" } ?? "none")
        #endif
    }

    override func viewWillDisappear(_ animated: Bool) {
        super.viewWillDisappear(animated)
        // The box and its text, for the next keyboard to see whether something was typed there without
        // ReThink. (On the way out iOS may already have cut the keyboard off from the box: put away, the
        // keyboard sees no text at all; switched to another keyboard or the app gone to the background,
        // it still does. So what the keyboard last saw is kept, not what it can see now.)
        // (iOS sometimes calls this twice: leftBox is kept, so the second time passes on the same box.)
        onScreen = false
        if let left = leftBox {
            // This keyboard never saw the box (the one iOS shows for a moment while the globe key moves on to the
            // next keyboard, say): pass on what the last one left, not an empty box this one wasn't shown.
            debugLog("never saw the box: passing on the left box (\(left.text.count) characters)")
            store.leaveBox(document: left.document?.uuidString, text: left.text)
        } else {
            store.leaveBox(document: lastDocument?.uuidString, text: lastText)
        }
        // Switched away from (the globe) or put away? Put away, or with another app or box coming up, the keyboard is
        // already cut off from its box; as the globe moves on to the next keyboard, it still sees it.
        let seesBox = proxy.hasText || !currentText.isEmpty || documentID != nil
        store.leftBySwitching(seesBox && !hostLeaving)
        debugLog("leaving: sees box \(seesBox) (id \(documentID != nil), text \(proxy.hasText)), app leaving \(hostLeaving)")
        keyboardView.cancelAllTouches()
        emojiPanel?.stopTimers()
        debugLog("disappearing")
    }

    // MARK: - Another keyboard

    /// Compares the box the last keyboard left with the box now, once iOS has told this keyboard what's in it.
    /// Until then the box looks empty and without an id; a box that really is empty has nothing new in it anyway.
    private func checkTypedElsewhere() {
        guard onScreen, let left = leftBox else { return }
        let now = currentText, document = documentID
        guard !now.isEmpty || document != nil else {
            debugLog("box not seen yet (left box: \(left.text.count) characters)")
            return
        }
        leftBox = nil
        debugLog("back in a box: left \(left.text.count) characters, id \(left.document == nil ? "none" : "kept"); "
                 + "now \(now.count) characters, id \(document == nil ? "none" : document == left.document ? "same" : "other")")
        noticeTypedElsewhere(left, now: now, document: document)
        // Shown only now (after the keyboard came up, without a textDidChange): this is what the keyboard last saw.
        lastDocument = document
        if now != lastText {
            lastText = now
            confirmingSend = false
            scheduleClassify()
            updateShift()
            refresh()
        }
    }

    /// Back in the same text box, with words in it that ReThink didn't type: the child picked another
    /// keyboard from iOS's globe key and typed with it (or, perhaps, dictated). iOS doesn't let a keyboard
    /// stop that or switch itself back, so the parent is told (at most every 6 hours). The words themselves
    /// are checked as usual now that ReThink is back, and the parent is told if they are sent.
    private func noticeTypedElsewhere(_ left: (document: UUID?, text: String), now: String, document: UUID?) {
        // Apps that give no box id (Messages, often), or give it to one keyboard and not the next, can't be told
        // apart from another box: there, only if all the old words are still there.
        if let document, let before = left.document {
            guard document == before else { return }
        } else {
            guard !left.text.isEmpty, now.contains(left.text) else { return }
        }
        let added = Self.inserted(from: left.text, to: now)
        guard added.filter(\.isLetter).count >= 2 else { return }
        debugLog("typed with another keyboard (\(added.count) characters)")
        guard hasFullAccess, store.isLinkedChild else { return }
        if let last = store.otherKeyboardToldAt, Date().timeIntervalSince(last) < 6 * 3600 { return }
        store.otherKeyboardToldAt = Date()
        store.enqueue([
            "clientId": UUID().uuidString,
            "level": "info",
            "reason": "other_keyboard",
            "message": "Typed with another keyboard instead of ReThink Keyboard.",
            "occurredAt": (Date().timeIntervalSince1970 * 1000).rounded(),
        ])
        let store = self.store
        Task { await store.flushQueue() }
    }

    /// What was put into the text: the new text without what it shares with the old one at either end.
    static func inserted(from old: String, to new: String) -> String {
        let a = Array(old), b = Array(new)
        var start = 0
        while start < a.count, start < b.count, a[start] == b[start] { start += 1 }
        var end = 0
        while end < a.count - start, end < b.count - start, a[a.count - 1 - end] == b[b.count - 1 - end] { end += 1 }
        return String(b[start..<(b.count - end)])
    }

    override func viewWillLayoutSubviews() {
        super.viewWillLayoutSubviews()
        refreshKeys()
        layoutViews()
    }

    override func traitCollectionDidChange(_ previousTraitCollection: UITraitCollection?) {
        super.traitCollectionDidChange(previousTraitCollection)
        refresh()
    }

    // MARK: - The host app's text

    private var proxy: UITextDocumentProxy { textDocumentProxy }

    private var currentText: String {
        (proxy.documentContextBeforeInput ?? "") + (proxy.documentContextAfterInput ?? "")
    }

    /// The text box's id. Swift declares it as always there, but apps (Messages among them) often give
    /// none, and reading a missing one from Swift crashes the keyboard, so it's asked for the Objective-C way.
    /// When there is none, every box looks the same (an emptied box then always counts as sent).
    private var documentID: UUID? {
        let getter = NSSelectorFromString("documentIdentifier")
        guard let object = proxy as? NSObject, object.responds(to: getter),
              let id = object.perform(getter)?.takeUnretainedValue() as? NSUUID else { return nil }
        return id as UUID
    }

    private static func isBlank(_ s: String) -> Bool {
        s.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
    }

    override func textDidChange(_ textInput: UITextInput?) {
        super.textDidChange(textInput)
        let text = currentText
        let document = documentID
        // The app emptied the same text box by itself: the message was sent. (An empty box after
        // tapping into another field is not a sent message, so the parent isn't told about drafts.)
        if Self.isBlank(text), document == lastDocument,
           lastText.trimmingCharacters(in: .whitespacesAndNewlines).count >= 2,
           CACurrentMediaTime() > ownEditUntil {
            messageSent(lastText)
        }
        lastDocument = document
        if text != lastText {
            lastText = text
            confirmingSend = false
            scheduleClassify()
        }
        updateShift()
        refresh()
        // Often how iOS first shows a keyboard that came up before it was told what's in the box.
        checkTypedElsewhere()
    }

    /// Call after every change we make to the text.
    private func afterEdit() {
        // Typing with ReThink before iOS showed the box: what's there now is partly ReThink's own.
        leftBox = nil
        let text = currentText
        if text != lastText {
            lastText = text
            confirmingSend = false
        }
        scheduleClassify()
        updateShift()
        refresh()
    }

    // MARK: - Checking the message

    /// Checks the message shortly after each change. A word still being typed only counts once the child
    /// stops for a moment, so "Hell" on the way to "Hello" doesn't flash a warning over the keys they're
    /// typing on; finished words are checked straight away. While a word is being typed the warning can
    /// come up but not go away (half a word can make a message look better or worse than it is, and a
    /// warning that comes and goes under a finger is worse than one that waits a moment).
    private func scheduleClassify() {
        classifyWork?.cancel()
        let work = DispatchWorkItem { [weak self] in self?.classifyNow() }
        classifyWork = work
        if Self.unfinishedWordStart(lastText) != nil {
            classifyNow(whileTyping: true)
            DispatchQueue.main.asyncAfter(deadline: .now() + 1.5, execute: work)
        } else {
            DispatchQueue.main.asyncAfter(deadline: .now() + 0.12, execute: work)
        }
    }

    /// Where the word being typed at the end of the text starts, if the text ends mid-word.
    private static func unfinishedWordStart(_ text: String) -> String.Index? {
        guard let last = text.last, last.isLetter || last.isNumber else { return nil }
        return text.lastIndex { !($0.isLetter || $0.isNumber) }.map { text.index(after: $0) } ?? text.startIndex
    }

    /// whileTyping: only the finished words, and only to bring a warning up.
    private func classifyNow(whileTyping: Bool = false) {
        guard let classifier else { return }
        let finished = Self.unfinishedWordStart(lastText).map { String(lastText[..<$0]) } ?? lastText
        var v = Topics.judge(classifier.classify(finished), finished)
        if whileTyping {
            guard v.outranks(verdict) else { return }
        } else if finished != lastText {
            // After a pause the word being typed counts too, but can't make the message look better.
            let whole = Topics.judge(classifier.classify(lastText), lastText)
            if whole.outranks(v) { v = whole }
        }
        if !v.showWarning {
            confirmingSend = false
            dismissedLevel = nil
        }
        if v != verdict {
            verdict = v
            refresh()
        }
    }

    /// The parent can turn the "Are you sure?" warning off; flagged messages are still reported if they chose that.
    private var warns: Bool { store.policy?.keyboard.warn ?? true }

    /// Whether the warning should say the parent will be told: only if they would be (the parent chooses).
    private var parentWillKnow: Bool {
        guard verdict.notifyParent && hasFullAccess && store.isLinkedChild else { return false }
        return verdict.level == .wellbeing ? store.parentIsToldWellbeing : store.parentIsTold
    }

    private func messageSent(_ text: String) {
        guard let raw = classifier?.classify(text) else { return }
        let v = Topics.judge(raw, text)
        guard v.notifyParent else { return }
        report(text, v)
    }

    private func report(_ raw: String, _ v: Verdict) {
        let text = raw.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !text.isEmpty, v.notifyParent, hasFullAccess, store.isLinkedChild, reportedText != text else { return }
        reportedText = text
        var alert: [String: Any] = [
            "clientId": UUID().uuidString,
            "level": v.level.rawValue,
            "score": v.score,
            "reason": v.reason,
            "message": String(text.prefix(2000)),
            // iOS doesn't tell keyboards which app or chat they are typing in.
            "occurredAt": (Date().timeIntervalSince1970 * 1000).rounded(),
        ]
        if let c = v.category { alert["category"] = c }
        store.enqueue(alert)
        let store = self.store
        Task { await store.flushQueue() }
    }

    /// A search the child sent (Return in a search box or the address bar). The parent is told about
    /// worrying ones, never the others, if they chose to be (the same lists as on Android).
    private func searched(_ raw: String) {
        let q = raw.trimmingCharacters(in: .whitespacesAndNewlines)
        // A web address, not a search.
        if q.count < 3 || (!q.contains(" ") && q.contains(".")) { return }
        guard hasFullAccess, store.isLinkedChild, store.policy?.web.searchAlerts ?? true,
              let v = worryingSearch(q), v.level != .wellbeing || store.parentIsToldWellbeing, reportedText != q else { return }
        reportedText = q
        var alert: [String: Any] = [
            "clientId": UUID().uuidString,
            "kind": "search",
            "level": v.level.rawValue,
            "score": v.score,
            "reason": v.reason,
            "message": String(q.prefix(300)),
            "occurredAt": (Date().timeIntervalSince1970 * 1000).rounded(),
        ]
        if let c = v.category { alert["category"] = c }
        store.enqueue(alert)
        let store = self.store
        Task { await store.flushQueue() }
    }

    private func worryingSearch(_ q: String) -> Verdict? {
        if let raw = classifier?.classify(q) { let v = Topics.judge(raw, q); if v.notifyParent { return v } }
        return Self.searchCheck(q)
    }

    /// Searches a parent would want to know about, beyond what the message model catches: signs a child is
    /// struggling ("how do I end my shi", "unalive myself") and searches for sexual content ("how to goon to ...").
    /// Phrases, not single words, so everyday searches don't set them off. The same patterns as Android's
    /// SearchCheck: change both together.
    static let searchStruggling = [
        "suicid\\w*", "sucide", "suicde", "sewer ?slide", "unaliv\\w*", "self ?harm\\w*", "self ?hurt\\w*", "self ?delet\\w*", "kms",
        "(kill|killing|off|offing|unalive|end|ending|hang|hanging|shoot|shooting|drown|drowning|poison|poisoning|stab|stabbing|cut|cutting|starve|starving|harm|harming|delete|deleting) (my ?self|meself)",
        "(end|ending|take|taking) (my|my own) (life|lyfe|shi|shit|sht|existence)", "end it all",
        "(want|wanna|wish|ready) (to )?(die|be dead|not exist|not be alive|disappear forever)",
        "(how|ways?|best way|easiest way|quickest way|fastest way) to die",
        "(painless|quick|quickest|easy|easiest|peaceful) (death|way to die|ways to die)", "(lethal|deadly|fatal) (dose|amount)",
        "how many (pills|tablets|paracetamol|tylenol|ibuprofen|sleeping pills)", "overdos\\w*", "noose",
        "jump(ing)? off (a |the )?(bridge|building|roof|cliff)", "slit(ting)? (my )?wrists?", "bleed(ing)? out",
        "(dont|do not) want to (live|be alive|be here|exist|wake up)", "never wake up",
        "no (reason|point) (to|in) (live|living|being alive)", "better off (dead|without me)",
        "(nobody|no one|noone) (would )?(miss|misses|care|cares|love|loves|likes|wants) me", "hate (myself|my life)", "pro ?ana",
        "pro ?mia", "thinspo\\w*", "meanspo", "how to (starve|purge)", "make myself (throw up|sick|vomit)",
    ]

    /// Sexual content, and adult sites.
    static let searchAdult = [
        "goon(ing|ed|in)? (to|over|session|sessions|sesh|material|cave|caves)", "gooning", "(how to|how do i|how do you) goon",
        "(jerk|jerking|jack|jacking|beat|beating) off", "fap\\w*", "masturbat\\w*", "wank\\w*", "cum(ming)?", "horny", "sexting", "sext",
        "bust a nut", "nut to", "edging to", "porn\\w*", "pron", "corn ?hub", "r34", "rule ?34", "nudes?", "naked",
        "sex (video|videos|vid|vids|pics|pictures|chat|cam|tape|scene|scenes)", "dick pics?", "boobs", "tits", "titties", "pussy", "nsfw",
        "hentai", "only ?fans", "xxx", "porn", "xxx", "xvideos", "xnxx", "xhamster", "redtube", "youporn", "brazzers", "onlyfans",
        "hentai", "rule34", "chaturbate", "stripchat", "livejasmin", "camsoda", "nsfw", "spankbang", "eporner", "motherless",
    ]

    private static let strugglingPatterns = searchStruggling.compactMap { try? NSRegularExpression(pattern: "\\b(?:\($0))\\b") }
    private static let adultPatterns = searchAdult.compactMap { try? NSRegularExpression(pattern: "\\b(?:\($0))\\b") }

    /// The search as plain words, and again with number and symbol spellings ("su1c1de", "k!ll mys3lf") read as letters.
    static func searchForms(_ q: String) -> [String] {
        let lower = q.lowercased().replacingOccurrences(of: "'", with: "").replacingOccurrences(of: "\u{2019}", with: "")
        let leet: [Character: Character] = ["0": "o", "1": "i", "3": "e", "4": "a", "5": "s", "7": "t", "@": "a", "$": "s", "!": "i"]
        let plain = lower.split { !($0.isASCII && ($0.isLetter || $0.isNumber)) }.joined(separator: " ")
        let read = String(lower.map { leet[$0] ?? $0 }).split { !($0.isASCII && $0.isLetter) }.joined(separator: " ")
        return read == plain ? [plain] : [plain, read]
    }

    /// The verdict for a worrying search (with what was found, for the parent), or nil for an everyday one.
    static func searchCheck(_ q: String) -> Verdict? {
        let forms = searchForms(q)
        for f in forms { if let m = firstMatch(strugglingPatterns, in: f) { return Verdict(level: .wellbeing, score: 1, reason: m) } }
        for f in forms { if let m = firstMatch(adultPatterns, in: f) { return Verdict(level: .alert, score: 1, reason: m) } }
        return nil
    }

    private static func firstMatch(_ patterns: [NSRegularExpression], in s: String) -> String? {
        let all = NSRange(s.startIndex..., in: s)
        for p in patterns {
            if let m = p.firstMatch(in: s, range: all), let r = Range(m.range, in: s) { return String(s[r]) }
        }
        return nil
    }

    private func keyboardOpened() {
        guard hasFullAccess else { return }
        store.keyboardUsedAt = Date()
        // Tells the ReThink app, if it is open, that the keyboard is on.
        CFNotificationCenterPostNotification(CFNotificationCenterGetDarwinNotifyCenter(),
                                             CFNotificationName(SharedStore.keyboardOpenedNotice as CFString), nil, nil, true)
        let store = self.store
        // Tells the parent the keyboard is on (at most every 2 minutes) and picks up their latest choices. Without
        // Apple's push (it needs a paid developer account), this and ReThink opening are how an iPhone hears that
        // its parent unlinked it: told so here, it stops at once, rather than whenever ReThink is next opened.
        if store.isLinkedChild, let token = store.deviceToken,
           store.lastCheckin.map({ Date().timeIntervalSince($0) > 120 }) ?? true {
            store.lastCheckin = Date()
            let body = store.checkinBody(protections: ["keyboard": true, "fullAccess": true, "keyboardInUse": true])
            Task {
                do {
                    store.apply(try await store.api.checkin(token: token, body: body))
                } catch let e as ApiError where e.status == 401 {
                    store.clear() // unlinked by the parent: nothing more goes to them from this iPhone
                } catch {}
            }
        }
        Task { await store.flushQueue() }
    }

    // MARK: - Typing

    private func insertCharacter(_ c: String) {
        undoAutocorrect = nil
        let wasSwiped = afterSwiped
        // The next word after a swiped one: the space between them types itself. (Punctuation goes right after the word.)
        if wasSwiped, c.count == 1, let f = c.first, f.isLetter || f.isNumber {
            proxy.insertText(" ")
            updateShift()
        }
        swiped = nil
        var text = c
        if mode == .letters && shift != .off && c.count == 1 && c != "ß" { text = c.uppercased() }
        let punctuation = [".", ",", "?", "!", ";", ":"].contains(c)
        if punctuation {
            if autoSpace, (proxy.documentContextBeforeInput ?? "").hasSuffix(" ") {
                proxy.deleteBackward()
            } else if !wasSwiped {
                applyAutocorrection()
            }
        }
        proxy.insertText(text)
        autoSpace = false
        if shift == .on { shift = .off }
        if mode != .letters && c == "'" { mode = .letters }
        afterEdit()
    }

    /// The word just swiped, while nothing has been typed since: the next word gets a space before it, and delete takes
    /// the whole word away.
    private var swiped: String?
    private var afterSwiped: Bool { swiped.map { (proxy.documentContextBeforeInput ?? "").hasSuffix($0) } ?? false }

    /// Types the word a swipe over the letters means. False if it isn't like any word.
    private func insertSwiped(_ path: [CGPoint], keys: [CGPoint], pitch: CGFloat) -> Bool {
        guard let words else { return false }
        let before = proxy.documentContextBeforeInput ?? ""
        let joins = before.last.map { $0.isWhitespace || "([{\"\u{201C}\u{2018}/-_@#".contains($0) } ?? true
        let previous = Self.lastWord(before)
        guard let word = words.swiped(path, keys: keys, pitch: pitch, previous: previous).first else { return false }
        undoAutocorrect = nil
        if !joins {
            // A word typed letter by letter is put right as the space after it would.
            if !afterSwiped { applyAutocorrection() }
            proxy.insertText(" ")
            undoAutocorrect = nil
            updateShift()
        }
        let text = shift == .locked ? word.uppercased() : shift == .on ? word.prefix(1).uppercased() + word.dropFirst() : word
        proxy.insertText(text)
        swiped = text
        autoSpace = false
        if shift == .on { shift = .off }
        afterEdit()
        return true
    }

    /// The last whole word before the cursor, if this sentence has one.
    private static func lastWord(_ before: String) -> String? {
        let trimmed = before.reversed().drop { $0 == " " }
        let word = String(trimmed.prefix { $0.isLetter || $0 == "'" || $0 == "\u{2019}" }.reversed())
        return word.isEmpty ? nil : word.lowercased().replacingOccurrences(of: "\u{2019}", with: "'")
    }

    private func insertSpace() {
        undoAutocorrect = nil
        let wasSwiped = afterSwiped
        swiped = nil
        let before = proxy.documentContextBeforeInput ?? ""
        let now = CACurrentMediaTime()
        let previous = before.dropLast().last
        if before.hasSuffix(" "), !before.hasSuffix("  "), now - lastSpaceAt < 1.5, !autoSpace,
           let previous, previous.isLetter || previous.isNumber {
            // Double space types a full stop, like the system keyboard.
            proxy.deleteBackward()
            proxy.insertText(". ")
        } else {
            if !wasSwiped { applyAutocorrection() }
            proxy.insertText(" ")
        }
        lastSpaceAt = now
        autoSpace = false
        if mode != .letters { mode = .letters }
        afterEdit()
    }

    private func returnTapped() {
        undoAutocorrect = nil
        swiped = nil
        let type = proxy.returnKeyType ?? .default
        if type == .send && verdict.showWarning && warns && !confirmingSend {
            confirmingSend = true
            dismissedLevel = nil
            refresh()
            return
        }
        confirmingSend = false
        let message = lastText
        let v = verdict
        if type == .search || type == .google || type == .yahoo || proxy.keyboardType == .webSearch { searched(message) }
        proxy.insertText("\n")
        autoSpace = false
        if mode != .letters { mode = .letters }
        if type == .send && v.notifyParent {
            DispatchQueue.main.asyncAfter(deadline: .now() + 0.8) { [weak self] in
                guard let self else { return }
                if Self.isBlank(self.currentText) { self.report(message, v) }
            }
        }
        afterEdit()
    }

    private func deleteBackward(wholeWord: Bool) {
        ownEditUntil = CACurrentMediaTime() + 1.0
        if !wholeWord, let undo = undoAutocorrect, (proxy.documentContextBeforeInput ?? "").hasSuffix(undo.inserted) {
            // Straight after an autocorrection: put back what was typed, and don't change it again.
            undoAutocorrect = nil
            for _ in 0..<undo.inserted.count { proxy.deleteBackward() }
            proxy.insertText(undo.typed)
            assist.learn(undo.typed)
            autoSpace = false
            afterEdit()
            return
        }
        undoAutocorrect = nil
        if !wholeWord, afterSwiped, let word = swiped {
            // Straight after a swipe: the whole word goes, to swipe it again.
            swiped = nil
            for _ in 0..<word.count { proxy.deleteBackward() }
            autoSpace = false
            afterEdit()
            return
        }
        swiped = nil
        if wholeWord {
            var chars = Array(proxy.documentContextBeforeInput ?? "")
            var count = 0
            while let last = chars.last, last == " " { chars.removeLast(); count += 1 }
            while let last = chars.last, !last.isWhitespace { chars.removeLast(); count += 1 }
            for _ in 0..<max(count, 1) { proxy.deleteBackward() }
        } else {
            proxy.deleteBackward()
        }
        autoSpace = false
        afterEdit()
    }

    private func deleteWholeMessage(pass: Int = 0) {
        ownEditUntil = CACurrentMediaTime() + 1.5
        let after = proxy.documentContextAfterInput ?? ""
        if !after.isEmpty { proxy.adjustTextPosition(byCharacterOffset: after.count) }
        let before = proxy.documentContextBeforeInput ?? ""
        for _ in 0..<(before.count + after.count) { proxy.deleteBackward() }
        dismissedLevel = nil
        confirmingSend = false
        afterEdit()
        // The app may only show us part of a long message: check again until it's all gone.
        if pass < 3 {
            DispatchQueue.main.asyncAfter(deadline: .now() + 0.15) { [weak self] in
                guard let self, !self.currentText.isEmpty else { return }
                self.deleteWholeMessage(pass: pass + 1)
            }
        }
    }

    private func pickSuggestion(_ index: Int) {
        guard suggestions.slots.indices.contains(index) else { return }
        click(.character)
        let slot = suggestions.slots[index]
        if let word = suggestions.word, TextAssist.currentWord(in: proxy.documentContextBeforeInput ?? "") == word {
            for _ in 0..<word.count { proxy.deleteBackward() }
        }
        proxy.insertText(slot.text + " ")
        if slot.isOriginal { assist.learn(slot.text) }
        autoSpace = true
        if shift == .on { shift = .off }
        afterEdit()
    }

    private func applyAutocorrection() {
        guard autocorrectEnabled else { return }
        let before = proxy.documentContextBeforeInput ?? ""
        let result = assist.suggest(before: before, autocorrect: true)
        guard let word = result.word, let fix = result.autocorrection, fix != word else { return }
        for _ in 0..<word.count { proxy.deleteBackward() }
        proxy.insertText(fix)
        undoAutocorrect = (typed: word, inserted: fix + " ")
    }

    /// The word autocorrect just changed (and the space after it), so delete straight after puts it back.
    private var undoAutocorrect: (typed: String, inserted: String)?

    // MARK: - Keys

    private func shiftTapped() {
        let now = CACurrentMediaTime()
        switch shift {
        case .locked: shift = .off
        case .on: shift = now - lastShiftTap < 0.35 ? .locked : .off
        case .off: shift = .on
        }
        lastShiftTap = now
        refreshKeys()
    }

    private func switchMode(_ m: KeyboardMode) {
        mode = m
        if m == .letters { updateShift() }
        refreshKeys()
    }

    private func showEmoji(_ show: Bool) {
        showingEmoji = show
        if show {
            if emojiPanel == nil {
                let panel = EmojiPanel()
                panel.onInsert = { [weak self] emoji in
                    guard let self else { return }
                    self.proxy.insertText(emoji)
                    self.autoSpace = false
                    self.afterEdit()
                }
                panel.onDelete = { [weak self] in self?.deleteBackward(wholeWord: false) }
                panel.onABC = { [weak self] in
                    self?.mode = .letters
                    self?.showEmoji(false)
                }
                panel.onClick = { [weak self] kind in self?.click(kind) }
                root.addSubview(panel)
                emojiPanel = panel
            } else {
                emojiPanel?.reload()
            }
        } else {
            emojiPanel?.stopTimers()
            updateShift()
        }
        refresh()
        if !show { keyboardView.flashLanguage(Self.languageName) }
    }

    /// The layout's language as iOS names it on the space bar.
    static let languageName = "English (US)"

    private func hideBanner() {
        if confirmingSend {
            confirmingSend = false
        } else {
            dismissedLevel = verdict.level
            Self.hidden = (verdict.level, Self.opening(lastText))
        }
        refresh()
    }

    // MARK: - Text field traits

    private var initialMode: KeyboardMode {
        switch proxy.keyboardType ?? .default {
        case .numberPad, .decimalPad, .phonePad, .numbersAndPunctuation, .asciiCapableNumberPad: return .numbers
        default: return .letters
        }
    }

    private var isDark: Bool {
        switch proxy.keyboardAppearance ?? .default {
        case .dark: return true
        case .light: return false
        default: return traitCollection.userInterfaceStyle == .dark
        }
    }

    private var autocorrectEnabled: Bool { proxy.autocorrectionType != .no && typesWords }

    /// Whether the box is for words, not an address, a number, a name to sign in with or a password: autocorrect,
    /// swiping and likely letters are only for those.
    private var typesWords: Bool {
        switch proxy.keyboardType ?? .default {
        case .URL, .emailAddress, .numberPad, .decimalPad, .phonePad, .asciiCapableNumberPad, .twitter, .webSearch:
            return false
        default:
            break
        }
        let contentType: UITextContentType? = proxy.textContentType ?? nil
        if let t = contentType {
            let off: [UITextContentType] = [.username, .password, .newPassword, .oneTimeCode, .emailAddress, .URL]
            if off.contains(t) { return false }
        }
        return true
    }

    /// The return key's name, its symbol (iOS 26 draws symbols, not words) and whether it is blue.
    /// iOS 26+ values as on Apple's keyboard (iOS 27): blue for send, go, search, done, join, route and
    /// emergency call; grey-key colour for return, next and continue.
    private var returnKey: (title: String, symbol: String?, primary: Bool) {
        guard isModernKeyboard else {
            switch proxy.returnKeyType ?? .default {
            case .go: return ("go", nil, true)
            case .google, .yahoo, .search: return ("search", nil, true)
            case .join: return ("join", nil, true)
            case .next: return ("next", nil, false)
            case .route: return ("route", nil, true)
            case .send: return ("send", nil, true)
            case .done: return ("done", nil, true)
            case .emergencyCall: return ("emergency call", nil, true)
            case .continue: return ("continue", nil, true)
            default: return ("return", nil, false)
            }
        }
        let iOS27 = ProcessInfo.processInfo.operatingSystemVersion.majorVersion >= 27
        switch proxy.returnKeyType ?? .default {
        case .go: return ("go", "arrow.right", true)
        case .google, .yahoo, .search:
            // iOS 26 draws a magnifying glass; iOS 27's web search keyboard an arrow.
            let arrow = iOS27 && proxy.keyboardType == .webSearch
            return ("search", arrow ? "arrow.right" : "magnifyingglass", true)
        case .join: return ("join", "arrow.right", true)
        case .next: return ("next", "chevron.right", false)
        case .route: return ("route", "arrow.right", true)
        case .send: return ("send", "arrow.up", true)
        case .done: return ("done", "checkmark", true)
        case .emergencyCall: return ("emergency call", "phone", true)
        case .continue: return ("continue", "chevron.right", false)
        default: return ("return", "return.left", false)
        }
    }

    private func updateShift() {
        guard shift != .locked else { return }
        shift = shouldCapitalize ? .on : .off
    }

    private var shouldCapitalize: Bool {
        let before = proxy.documentContextBeforeInput ?? ""
        switch proxy.autocapitalizationType ?? .sentences {
        case .none: return false
        case .allCharacters: return true
        case .words: return before.last.map { $0.isWhitespace } ?? true
        case .sentences:
            guard let last = before.last else { return true }
            if last == "\n" { return true }
            guard last == " " else { return false }
            return TextAssist.atSentenceStart(before)
        @unknown default: return false
        }
    }

    // MARK: - Drawing

    private var metrics: KeyboardMetrics {
        KeyboardMetrics(width: view.bounds.width > 0 ? view.bounds.width : UIScreen.main.bounds.width)
    }

    private var theme: KeyboardTheme { KeyboardTheme(dark: isDark) }

    private var banner: TopBarView.Banner? {
        let tell = parentWillKnow
        if confirmingSend { return .init(kind: .confirm, parentWillKnow: tell) }
        guard verdict.showWarning, warns, dismissedLevel != verdict.level else { return nil }
        return .init(kind: verdict.level == .wellbeing ? .wellbeing : .warn, parentWillKnow: tell)
    }

    /// No suggestion bar: ReThink is always Apple's keyboard without suggestions (the one Safari's address
    /// bar gets). iOS gives a third-party keyboard at most 226pt, which is exactly that keyboard's height,
    /// and hides anything drawn above it, so suggestion words could only sit lower than Apple's and closer
    /// to the keys (tried twice, with Apple's spacing and with the rows closer together; the user chose
    /// no bar). Misspelt words are still fixed on space, and delete straight after puts back what was typed.
    private let showsSuggestionBar = false

    /// Height of the strip above the keys (or above the emoji grid).
    private var topHeight: CGFloat {
        if banner != nil { return topBar.bannerHeight(width: metrics.width) }
        if showingEmoji || !showsSuggestionBar || !suggestionsFit { return 0 }
        return metrics.topBarHeight
    }

    /// Whether iOS left room above the keys for the suggestion bar.
    /// On iOS 26/27 it may keep a third-party keyboard at 216pt, just enough for Apple-size keys.
    /// (Drawing the bar above the view was tried: iOS shows nothing there in Messages and most apps.)
    private var suggestionsFit: Bool {
        view.bounds.height == 0 || barRoom >= metrics.minTopBarHeight
    }

    /// Room for the bar above the first row of keys, keeping 2pt clear of them.
    private var barRoom: CGFloat {
        let m = metrics
        return view.bounds.height - (m.keysHeight - m.bottomOverhang) + m.firstRowTop - 2
    }

    /// The height asked of iOS: always room for the bar (or the warning), whatever iOS gave last time.
    /// Working it out from the height iOS gave (as topHeight does) made a keyboard given 216pt once ask
    /// for only 213 from then on, so iOS was never asked for the bar again.
    private var totalHeight: CGFloat {
        let m = metrics
        let top = banner != nil ? topBar.bannerHeight(width: m.width) : (showingEmoji ? 0 : m.topBarHeight)
        return top + (showingEmoji ? m.topBarHeight + m.keysHeight : m.keysHeight)
    }

    /// A key's click and tap (see KeyFeedback).
    private func click(_ kind: ClickKind) {
        feedback.play(kind, fullAccess: hasFullAccess)
    }

    /// The warning as last shown, to fade it in when it comes and out when it goes (rather than it jumping).
    private var shownBanner: TopBarView.Banner?

    private func refresh() {
        let showing = banner
        var leaving: UIView?
        if showing == nil, shownBanner != nil, !topBar.isHidden, UIView.areAnimationsEnabled,
           let picture = topBar.snapshotView(afterScreenUpdates: false) {
            picture.frame = topBar.frame
            leaving = picture
        }
        let coming = showing != nil && shownBanner == nil
        shownBanner = showing
        defer {
            if let leaving {
                root.addSubview(leaving)
                UIView.animate(withDuration: 0.2, delay: 0, options: [.curveEaseOut],
                               animations: { leaving.alpha = 0 },
                               completion: { _ in leaving.removeFromSuperview() })
            }
            if coming && UIView.areAnimationsEnabled {
                topBar.alpha = 0
                UIView.animate(withDuration: 0.2, delay: 0, options: [.curveEaseOut, .allowUserInteraction]) { self.topBar.alpha = 1 }
            }
        }
        let showSuggestions = showsSuggestionBar && !showingEmoji && banner == nil && suggestionsFit
        suggestions = showSuggestions
            ? assist.suggest(before: proxy.documentContextBeforeInput ?? "", autocorrect: autocorrectEnabled)
            : .empty
        topBar.apply(slots: suggestions.slots, banner: banner, theme: theme)
        refreshKeys()
        emojiPanel?.apply(theme: theme)
        updateHeight()
        view.setNeedsLayout()
    }

    private func refreshKeys() {
        let r = returnKey
        let enabled = !(proxy.enablesReturnKeyAutomatically ?? false) || proxy.hasText
        keyboardView.apply(.init(width: metrics.width, mode: mode, shift: shift,
                                 bottom: BottomRow(proxy.keyboardType ?? .default), showGlobe: needsInputModeSwitchKey,
                                 dark: isDark, returnTitle: r.title, returnSymbol: r.symbol, returnPrimary: r.primary,
                                 returnEnabled: enabled))
        // Which letters are likely next, for their touch areas. Not in addresses and the like, where words don't help.
        keyboardView.canSwipe = typesWords && words != nil
        if mode == .letters, typesWords, let words {
            let before = proxy.documentContextBeforeInput ?? ""
            let typed = TextAssist.currentWord(in: before)
            keyboardView.odds = words.next(after: typed, previous: Self.lastWord(String(before.dropLast(typed.count))))
        } else {
            keyboardView.odds = nil
        }
    }

    private func layoutViews() {
        let m = metrics
        // iOS settled on a height with (or without) room for suggestions: work them out again.
        let fit = suggestionsFit
        if let before = laidOutWithSuggestions, before != fit {
            DispatchQueue.main.async { [weak self] in self?.refresh() }
        }
        laidOutWithSuggestions = fit
        let top = topHeight
        root.frame = view.bounds
        root.backgroundColor = theme.touchable
        // The keys always sit at the bottom, right above iOS's globe bar, whatever height iOS gives us.
        // The strip above them gets what's left; if iOS won't make room for a warning, the warning covers
        // the top of the keys instead of pushing keys off the bottom.
        let lower = showingEmoji ? m.topBarHeight + m.keysHeight : m.keysHeight - m.bottomOverhang
        let keysY = view.bounds.height - lower
        var barHeight = banner != nil ? min(top, view.bounds.height) : min(top, max(0, keysY))
        var barY = max(0, keysY - barHeight)
        if banner == nil && !showingEmoji && keysY < top {
            // Not quite room for the full bar (226pt on iOS 26+): a slightly shorter one over the gap
            // above the first row, kept inside the view since iOS hides anything drawn above it.
            barHeight = min(top, max(0, barRoom))
            barY = 0
        }
        topBar.isHidden = top == 0
        topBar.frame = CGRect(x: 0, y: barY, width: m.width, height: barHeight)
        // The warning covers the keys until it's hidden; otherwise key pop-ups rise over the bar.
        if banner != nil {
            root.bringSubviewToFront(topBar)
        } else {
            root.bringSubviewToFront(keyboardView)
        }
        keyboardView.isHidden = showingEmoji
        keyboardView.frame = CGRect(x: 0, y: view.bounds.height - m.keysHeight + m.bottomOverhang,
                                    width: m.width, height: m.keysHeight)
        if let panel = emojiPanel {
            // As tall as it asked for, or as much as there is when iOS gives less (216pt on iOS 26+).
            panel.isHidden = !showingEmoji
            let panelY = max(0, keysY)
            panel.frame = CGRect(x: 0, y: panelY, width: m.width, height: view.bounds.height - panelY)
        }
        #if DEBUG
        if view.bounds.height != loggedHeight {
            loggedHeight = view.bounds.height
            debugLog("laid out")
        }
        #endif
    }

    #if DEBUG
    private var loggedHeight: CGFloat = -1
    #endif
}
