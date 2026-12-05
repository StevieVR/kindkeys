import UIKit

/// Plays the system keyboard click (only when the user has Keyboard Clicks on in Settings).
final class KeyboardRootView: UIView, UIInputViewAudioFeedback {
    var enableInputClicksWhenVisible: Bool { true }
    /// Taps this far above the view count too (the suggestion bar in iOS 26's strip above the keyboard).
    var extraTop: CGFloat = 0

    override func point(inside point: CGPoint, with event: UIEvent?) -> Bool {
        bounds.inset(by: UIEdgeInsets(top: -extraTop, left: 0, bottom: 0, right: 0)).contains(point)
    }
}

/// The keyboard's own view, the same as the one iOS makes except that taps a little above it count:
/// on iOS 26+ the suggestion bar sits in the strip of keyboard background above it (metrics.aboveRoom).
final class KeyboardInputView: UIInputView {
    var extraTop: CGFloat = 0

    override func point(inside point: CGPoint, with event: UIEvent?) -> Bool {
        bounds.inset(by: UIEdgeInsets(top: -extraTop, left: 0, bottom: 0, right: 0)).contains(point)
    }
}

/// KindKeys keyboard: looks and types like the iPhone keyboard, checks each message with the
/// on-device model, warns before a hurtful message is sent, and tells the parent when one is sent.
final class KeyboardViewController: UIInputViewController {
    private let store = SharedStore.shared
    private var classifier: ToxicityClassifier?
    private let assist = TextAssist()

    private let root = KeyboardRootView()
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
    private var laidOutWithSuggestions: Bool?
    private var verdict = Verdict.ok
    private var dismissedLevel: Level?
    private var confirmingSend = false
    private var reportedText: String?
    /// Until then, the text box going empty is our own doing (delete key), not a sent message.
    private var ownEditUntil: CFTimeInterval = 0
    private var classifyWork: DispatchWorkItem?

    // MARK: - Lifecycle

    override func loadView() {
        super.loadView()
        let old = view
        let input = KeyboardInputView(frame: old?.frame ?? .zero,
                                      inputViewStyle: (old as? UIInputView)?.inputViewStyle ?? .keyboard)
        if let old = old as? UIInputView { input.allowsSelfSizing = old.allowsSelfSizing }
        input.autoresizingMask = old?.autoresizingMask ?? []
        input.translatesAutoresizingMaskIntoConstraints = old?.translatesAutoresizingMaskIntoConstraints ?? true
        inputView = input
    }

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
        keyboardView.onClick = { _ in UIDevice.current.playInputClick() }

        topBar.onSuggestion = { [weak self] i in self?.pickSuggestion(i) }
        topBar.onHide = { [weak self] in self?.hideBanner() }
        topBar.onDeleteMessage = { [weak self] in self?.deleteWholeMessage() }

        requestSupplementaryLexicon { [weak self] lexicon in self?.assist.setLexicon(lexicon) }

        DispatchQueue.global(qos: .userInitiated).async { [weak self] in
            let loaded = try? ToxicityClassifier.load(from: Bundle.main)
            DispatchQueue.main.async {
                guard let self else { return }
                self.classifier = loaded
                self.classifyNow()
            }
        }
    }

    override func viewWillAppear(_ animated: Bool) {
        super.viewWillAppear(animated)
        mode = initialMode
        showingEmoji = false
        lastText = currentText
        lastDocument = documentID
        reportedText = nil
        confirmingSend = false
        dismissedLevel = nil
        autoSpace = false
        updateShift()
        classifyNow()
        refresh()
        readHeightMethod()
        switch heightMethod {
        case .onceOnAppear:
            if heightConstraint == nil && view.frame.height > 0 { installHeight(UILayoutPriority(999)) }
        case .requiredEachAppear:
            // Replace any height constraint with a fresh one each time the keyboard comes up.
            view.constraints.filter { $0.firstAttribute == .height && $0.firstItem === view }
                .forEach { view.removeConstraint($0) }
            heightConstraint = nil
            installHeight(.required)
        default:
            break
        }
        debugLog("appearing")
        keyboardOpened()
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
        guard let h = heightConstraint else { return }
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
        keyboardView.cancelAllTouches()
        emojiPanel?.stopTimers()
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
    }

    /// Call after every change we make to the text.
    private func afterEdit() {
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
    /// typing on; finished words are checked straight away.
    private func scheduleClassify() {
        classifyWork?.cancel()
        let work = DispatchWorkItem { [weak self] in self?.classifyNow() }
        classifyWork = work
        let midWord = lastText.last.map { $0.isLetter || $0.isNumber } ?? false
        if midWord {
            classifyNow(leavingOutLastWord: true)
            DispatchQueue.main.asyncAfter(deadline: .now() + 1.0, execute: work)
        } else {
            DispatchQueue.main.asyncAfter(deadline: .now() + 0.12, execute: work)
        }
    }

    private func classifyNow(leavingOutLastWord: Bool = false) {
        var text = lastText
        if leavingOutLastWord {
            let end = text.lastIndex { !($0.isLetter || $0.isNumber) }.map { text.index(after: $0) } ?? text.startIndex
            text = String(text[..<end])
        }
        let v = classifier?.classify(text) ?? .ok
        if !v.showWarning {
            confirmingSend = false
            dismissedLevel = nil
        }
        if v != verdict {
            verdict = v
            refresh()
        }
    }

    private var parentWillKnow: Bool {
        verdict.notifyParent && hasFullAccess && store.isLinkedChild
    }

    private func messageSent(_ text: String) {
        guard let v = classifier?.classify(text), v.notifyParent else { return }
        report(text, v)
    }

    private func report(_ raw: String, _ v: Verdict) {
        let text = raw.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !text.isEmpty, v.notifyParent, hasFullAccess, store.isLinkedChild, reportedText != text else { return }
        reportedText = text
        store.enqueue([
            "client_id": UUID().uuidString,
            "level": v.level.rawValue,
            "score": v.score,
            "reason": v.reason,
            "message": String(text.prefix(2000)),
            // iOS doesn't tell keyboards which app or chat they are typing in.
            "app_package": "",
            "app_name": "",
            "recipient": "",
            "occurred_at": ISOTime.now(),
        ])
        let store = self.store
        Task { await store.flushQueue() }
    }

    private func keyboardOpened() {
        guard hasFullAccess else { return }
        store.keyboardUsedAt = Date()
        let store = self.store
        if store.isLinkedChild, let token = store.deviceToken,
           store.lastHeartbeat.map({ Date().timeIntervalSince($0) > 1800 }) ?? true {
            store.lastHeartbeat = Date()
            let status: [String: Any] = [
                "keyboard_used_at": ISOTime.now(),
                "full_access": true,
                "app_version": Bundle.main.object(forInfoDictionaryKey: "CFBundleShortVersionString") as? String ?? "",
                "ios": UIDevice.current.systemVersion,
            ]
            let server = store.serverURL
            Task { try? await Api(server).heartbeat(token: token, status: status) }
        }
        Task { await store.flushQueue() }
    }

    // MARK: - Typing

    private func insertCharacter(_ c: String) {
        var text = c
        if mode == .letters && shift != .off && c.count == 1 && c != "ß" { text = c.uppercased() }
        let punctuation = [".", ",", "?", "!", ";", ":"].contains(c)
        if punctuation {
            if autoSpace, (proxy.documentContextBeforeInput ?? "").hasSuffix(" ") {
                proxy.deleteBackward()
            } else {
                applyAutocorrection()
            }
        }
        proxy.insertText(text)
        autoSpace = false
        if shift == .on { shift = .off }
        if mode != .letters && c == "'" { mode = .letters }
        afterEdit()
    }

    private func insertSpace() {
        let before = proxy.documentContextBeforeInput ?? ""
        let now = CACurrentMediaTime()
        let previous = before.dropLast().last
        if before.hasSuffix(" "), !before.hasSuffix("  "), now - lastSpaceAt < 1.5, !autoSpace,
           let previous, previous.isLetter || previous.isNumber {
            // Double space types a full stop, like the system keyboard.
            proxy.deleteBackward()
            proxy.insertText(". ")
        } else {
            applyAutocorrection()
            proxy.insertText(" ")
        }
        lastSpaceAt = now
        autoSpace = false
        if mode != .letters { mode = .letters }
        afterEdit()
    }

    private func returnTapped() {
        let type = proxy.returnKeyType ?? .default
        if type == .send && verdict.showWarning && !confirmingSend {
            confirmingSend = true
            dismissedLevel = nil
            refresh()
            return
        }
        confirmingSend = false
        let message = lastText
        let v = verdict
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
        UIDevice.current.playInputClick()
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
        guard autocorrectEnabled, suggestionsFit else { return }
        let before = proxy.documentContextBeforeInput ?? ""
        let result = assist.suggest(before: before, autocorrect: true)
        guard let word = result.word, let fix = result.autocorrection, fix != word else { return }
        for _ in 0..<word.count { proxy.deleteBackward() }
        proxy.insertText(fix)
    }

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
                panel.onClick = { _ in UIDevice.current.playInputClick() }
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
    }

    private func hideBanner() {
        if confirmingSend {
            confirmingSend = false
        } else {
            dismissedLevel = verdict.level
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

    private var autocorrectEnabled: Bool {
        if proxy.autocorrectionType == .no { return false }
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
        guard verdict.showWarning, dismissedLevel != verdict.level else { return nil }
        return .init(kind: verdict.level == .wellbeing ? .wellbeing : .warn, parentWillKnow: tell)
    }

    /// Height of the strip above the keys (or above the emoji grid).
    private var topHeight: CGFloat {
        if banner != nil { return topBar.bannerHeight(width: metrics.width) }
        if showingEmoji || !suggestionsFit { return 0 }
        return metrics.topBarHeight
    }

    /// Whether there's room above the keys for the suggestion bar. On iOS 26/27 iOS may keep a third-party
    /// keyboard at 216pt, just enough for Apple-size keys; the bar then goes up into the strip of keyboard
    /// background iOS draws above the view (metrics.aboveRoom). With no room at all there is no bar
    /// (rather than squashed words) and no autocorrection, since there'd be nowhere to show it.
    private var suggestionsFit: Bool {
        let m = metrics
        let room = view.bounds.height - (m.keysHeight - m.bottomOverhang) + m.aboveRoom
        return view.bounds.height == 0 || room >= m.topBarHeight - 4
    }

    private var totalHeight: CGFloat {
        let m = metrics
        return topHeight + (showingEmoji ? m.topBarHeight + m.keysHeight : m.keysHeight)
    }

    private func refresh() {
        let showSuggestions = !showingEmoji && banner == nil && suggestionsFit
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
        // The keys always sit at the bottom, right above iOS's globe bar, whatever height iOS gives us.
        // The strip above them gets what's left; if iOS won't make room for a warning, the warning covers
        // the top of the keys instead of pushing keys off the bottom.
        let lower = showingEmoji ? m.topBarHeight + m.keysHeight : m.keysHeight - m.bottomOverhang
        let keysY = view.bounds.height - lower
        // iOS 26+: the strip of keyboard background above this view can be used too (see aboveRoom).
        let ceiling = -m.aboveRoom
        (view as? KeyboardInputView)?.extraTop = m.aboveRoom
        root.extraTop = m.aboveRoom
        let barHeight = banner != nil ? min(top, view.bounds.height - ceiling) : top
        var barY = keysY - barHeight
        if banner == nil && barY < ceiling {
            // Not quite room above the keys: the bar also takes most of the gap above the first row.
            barY = keysY + m.firstRowTop - 4 - barHeight
        }
        barY = max(ceiling, barY)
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
            let panelY = max(ceiling, keysY)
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
