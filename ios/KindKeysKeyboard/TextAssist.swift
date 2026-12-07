import UIKit

/// Suggestions and autocorrect, using the iPhone's own dictionary (UITextChecker)
/// plus the user's Text Replacements and contact names (UILexicon).
final class TextAssist {
    struct Slot: Equatable {
        let text: String
        /// Will replace the typed word when space is pressed (drawn with a white background).
        let highlighted: Bool
        /// The word exactly as typed (drawn in “quotes”); picking it keeps it and learns it.
        let isOriginal: Bool
    }

    struct Result {
        var word: String?
        var slots: [Slot]
        var autocorrection: String?
        static let empty = Result(word: nil, slots: [], autocorrection: nil)
    }

    private let checker = UITextChecker()
    private let language: String
    /// Lower-cased shortcut or name → the text to use.
    private var lexicon: [String: String] = [:]

    /// Missing apostrophes the system keyboard always fixes.
    private static let fixes: [String: String] = [
        "i": "I", "im": "I'm", "ive": "I've", "dont": "don't", "cant": "can't", "wont": "won't",
        "didnt": "didn't", "doesnt": "doesn't", "isnt": "isn't", "wasnt": "wasn't", "arent": "aren't",
        "werent": "weren't", "havent": "haven't", "hasnt": "hasn't", "hadnt": "hadn't", "couldnt": "couldn't",
        "shouldnt": "shouldn't", "wouldnt": "wouldn't", "youre": "you're", "youve": "you've", "youll": "you'll",
        "youd": "you'd", "theyre": "they're", "theyve": "they've", "theyll": "they'll", "thats": "that's",
        "whats": "what's", "whos": "who's", "theres": "there's", "heres": "here's", "hes": "he's",
        "shes": "she's", "wouldve": "would've", "couldve": "could've", "shouldve": "should've",
        "aint": "ain't", "wheres": "where's", "hows": "how's", "itll": "it'll", "thatll": "that'll",
    ]

    init() {
        let languages = UITextChecker.availableLanguages
        language = languages.first { $0 == "en_US" } ?? languages.first { $0.hasPrefix("en") } ?? "en_US"
    }

    func setLexicon(_ l: UILexicon) {
        var map = [String: String]()
        for entry in l.entries { map[entry.userInput.lowercased()] = entry.documentText }
        lexicon = map
    }

    func learn(_ word: String) {
        if !UITextChecker.hasLearnedWord(word) { UITextChecker.learnWord(word) }
    }

    /// The letters right before the cursor.
    static func currentWord(in before: String) -> String {
        var chars = [Character]()
        for ch in before.reversed() {
            guard ch.isLetter || ch == "'" || ch == "’" else { break }
            chars.append(ch)
        }
        return String(chars.reversed())
    }

    static func atSentenceStart(_ before: String) -> Bool {
        let trimmed = before.trimmingCharacters(in: .whitespaces)
        guard let last = trimmed.last else { return true }
        return ".!?\n".contains(last)
    }

    func suggest(before: String, autocorrect: Bool) -> Result {
        let word = Self.currentWord(in: before)
        if word.isEmpty {
            if let last = before.last, !last.isWhitespace { return .empty }
            let starters = Self.atSentenceStart(before) ? ["I", "The", "I'm"] : ["I", "the", "and"]
            return Result(word: nil, slots: starters.map { Slot(text: $0, highlighted: false, isOriginal: false) },
                          autocorrection: nil)
        }
        let lower = word.lowercased()
        let range = NSRange(location: 0, length: (word as NSString).length)

        var correction: String?
        var guesses = [String]()
        if let fix = Self.fixes[lower] {
            correction = Self.matchCase(fix, to: word, keepProperCase: true)
        } else if let replacement = lexicon[lower] {
            if replacement.lowercased() != lower { correction = replacement } // a Text Replacement shortcut
        } else if word.count > 1 {
            let missing = checker.rangeOfMisspelledWord(in: word, range: range, startingAt: 0, wrap: false, language: language)
            if missing.location != NSNotFound {
                guesses = (checker.guesses(forWordRange: range, in: word, language: language) ?? [])
                    .filter { !$0.contains(" ") && !$0.contains("-") }
                    .map { Self.matchCase($0, to: word, keepProperCase: true) }
                if let best = Self.likeliest(of: guesses, for: word), Self.plausible(best, for: word) { correction = best }
            }
        }

        let completions = (checker.completions(forPartialWordRange: range, in: word, language: language) ?? [])
            .filter { $0.lowercased() != lower }
            .map { Self.matchCase($0, to: word, keepProperCase: true) }

        var slots = [Slot(text: word, highlighted: false, isOriginal: true)]
        if let correction { slots.append(Slot(text: correction, highlighted: autocorrect, isOriginal: false)) }
        for extra in guesses + completions where slots.count < 3 {
            if !slots.contains(where: { $0.text == extra }) {
                slots.append(Slot(text: extra, highlighted: false, isOriginal: false))
            }
        }
        return Result(word: word, slots: slots, autocorrection: autocorrect ? correction : nil)
    }

    /// UITextChecker's guesses don't know which words are common ("helo" gets "help" before "hello"), so the
    /// typos people make most come first, as Apple's keyboard fixes them: a missed double letter ("helo" →
    /// "hello", "realy" → "really"), then two letters swapped ("teh" → "the"), then the checker's own order.
    static func likeliest(of guesses: [String], for word: String) -> String? {
        let typed = Array(word.lowercased())
        func doubled(_ g: [Character]) -> Bool {
            guard g.count == typed.count + 1 else { return false }
            for i in 1..<g.count where g[i] == g[i - 1] {
                var shorter = g
                shorter.remove(at: i)
                if shorter == typed { return true }
            }
            return false
        }
        func swapped(_ g: [Character]) -> Bool {
            guard g.count == typed.count else { return false }
            let differ = (0..<g.count).filter { g[$0] != typed[$0] }
            guard differ.count == 2, differ[1] == differ[0] + 1 else { return false }
            return g[differ[0]] == typed[differ[1]] && g[differ[1]] == typed[differ[0]]
        }
        let lowered = guesses.map { Array($0.lowercased()) }
        if let i = lowered.firstIndex(where: doubled) { return guesses[i] }
        if let i = lowered.firstIndex(where: swapped) { return guesses[i] }
        return guesses.first
    }

    private static func plausible(_ guess: String, for word: String) -> Bool {
        abs(guess.count - word.count) <= 2 && guess.first?.lowercased() == word.first?.lowercased()
    }

    private static func matchCase(_ s: String, to word: String, keepProperCase: Bool) -> String {
        if word.count > 1 && word == word.uppercased() { return s.uppercased() }
        if let first = word.first, first.isUppercase, let f = s.first {
            return String(f).uppercased() + s.dropFirst()
        }
        return s
    }
}
