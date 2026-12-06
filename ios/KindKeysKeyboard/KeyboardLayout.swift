import UIKit

enum KeyboardMode: Equatable {
    case letters, numbers, symbols
}

enum KeyAction: Equatable {
    case character(String)
    case shift, delete, space, returnKey, globe, emoji
    case mode(KeyboardMode)

    var isCharacter: Bool {
        if case .character = self { return true }
        return false
    }
}

struct Key {
    let action: KeyAction
    let frame: CGRect
}

/// What the bottom row looks like for the text field's keyboard type, as on iPhone.
enum BottomRow: Equatable {
    case standard, email, url, webSearch, twitter

    init(_ type: UIKeyboardType) {
        switch type {
        case .emailAddress: self = .email
        case .URL: self = .url
        case .webSearch: self = .webSearch
        case .twitter: self = .twitter
        default: self = .standard
        }
    }
}

/// The iPhone's English (US) layouts: letters, 123 and #+=.
enum KeyboardLayout {
    private static let letters = [["q", "w", "e", "r", "t", "y", "u", "i", "o", "p"],
                                  ["a", "s", "d", "f", "g", "h", "j", "k", "l"],
                                  ["z", "x", "c", "v", "b", "n", "m"]]
    private static let numbers = [["1", "2", "3", "4", "5", "6", "7", "8", "9", "0"],
                                  ["-", "/", ":", ";", "(", ")", "$", "&", "@", "\""],
                                  [".", ",", "?", "!", "'"]]
    private static let symbols = [["[", "]", "{", "}", "#", "%", "^", "*", "+", "="],
                                  ["_", "\\", "|", "~", "<", ">", "€", "£", "¥", "•"],
                                  [".", ",", "?", "!", "'"]]

    /// Press-and-hold alternatives, as on iPhone.
    static let alternates: [String: [String]] = [
        "a": ["à", "á", "â", "ä", "æ", "ã", "å", "ā"],
        "e": ["è", "é", "ê", "ë", "ē", "ė", "ę"],
        "i": ["î", "ï", "í", "ī", "į", "ì"],
        "o": ["ô", "ö", "ò", "ó", "œ", "ø", "ō", "õ"],
        "u": ["û", "ü", "ù", "ú", "ū"],
        "c": ["ç", "ć", "č"],
        "n": ["ñ", "ń"],
        "s": ["ß", "ś", "š"],
        "y": ["ÿ"],
        "z": ["ž", "ź", "ż"],
        "l": ["ł"],
        "0": ["°"],
        "-": ["–", "—", "•"],
        "/": ["\\"],
        "$": ["₽", "¥", "€", "¢", "£", "₩"],
        "&": ["§"],
        "\"": ["„", "“", "”", "«", "»"],
        ".": ["…"],
        "?": ["¿"],
        "!": ["¡"],
        "'": ["‘", "’", "`"],
        "%": ["‰"],
        ".com": [".net", ".org", ".edu", ".us", ".co.uk"],
    ]

    /// iOS 26+ press-and-hold menus where Apple's own have been seen (iOS 27.2 simulator: a, e; an iPhone on
    /// iOS 27: d, w, y): left to right, the row nearest the key first. They include the plain letter.
    static let modernAccents: [String: [[String]]] = [
        "a": [["a", "à", "á", "â", "ä", "ǎ"], ["æ", "ã", "å", "ā", "ă", "ą"]],
        "e": [["ë", "é", "e", "è", "ê", "ě", "ẽ", "ē", "ė", "ę"]],
        "d": [["d", "ď", "ð"]],
        "w": [["w", "ŵ"]],
        "y": [["ÿ", "ŷ", "ý", "y"]],
    ]

    /// The iOS 26+ menu for a held key: Apple's where known, otherwise the plain key followed by its
    /// alternatives, running away from the nearer screen edge, in as many rows as the width needs.
    static func accentRows(for c: String, keyMidX: CGFloat, width: CGFloat, cellWidth: CGFloat)
        -> (rows: [[String]], base: (row: Int, col: Int))? {
        let plain = c.lowercased()
        if let rows = modernAccents[plain] {
            return (rows, (0, rows[0].firstIndex(of: plain) ?? 0))
        }
        guard let alts = alternates[plain], !alts.isEmpty else { return nil }
        let all = [c] + alts
        let maxCols = max(2, Int((width - 2 * 8.3 - 19) / cellWidth))
        let rowCount = (all.count + maxCols - 1) / maxCols
        let perRow = (all.count + rowCount - 1) / rowCount
        var rows = stride(from: 0, to: all.count, by: perRow).map { Array(all[$0..<min($0 + perRow, all.count)]) }
        let rightSide = keyMidX > width / 2
        if rightSide { rows = rows.map { $0.reversed() } }
        return (rows, (0, rightSide ? rows[0].count - 1 : 0))
    }

    static func keys(mode: KeyboardMode, metrics m: KeyboardMetrics, showGlobe: Bool, bottom: BottomRow) -> [Key] {
        let rows: [[String]]
        switch mode {
        case .letters: rows = letters
        case .numbers: rows = numbers
        case .symbols: rows = symbols
        }
        func top(_ row: Int) -> CGFloat { m.firstRowTop + CGFloat(row) * m.rowHeight }
        func centered(_ chars: [String], row: Int, width: CGFloat) -> [Key] {
            let total = CGFloat(chars.count) * width + CGFloat(chars.count - 1) * m.gap
            var x = (m.width - total) / 2
            var out = [Key]()
            for c in chars {
                out.append(Key(action: .character(c), frame: CGRect(x: x, y: top(row), width: width, height: m.keyHeight)))
                x += width + m.gap
            }
            return out
        }

        var keys = [Key]()
        keys += centered(rows[0], row: 0, width: m.letterWidth)
        keys += centered(rows[1], row: 1, width: m.letterWidth)

        // Row 3: shift (or #+= / 123), the middle keys, delete.
        let leftAction: KeyAction = mode == .letters ? .shift : .mode(mode == .numbers ? .symbols : .numbers)
        keys.append(Key(action: leftAction, frame: CGRect(x: m.sideInset, y: top(2), width: m.systemWidth, height: m.keyHeight)))
        if mode == .letters {
            keys += centered(rows[2], row: 2, width: m.letterWidth)
        } else {
            let lettersBlock = 7 * m.letterWidth + 6 * m.gap
            let bigGap = (m.width - lettersBlock) / 2 - (m.sideInset + m.systemWidth)
            let available = m.width - 2 * (m.sideInset + m.systemWidth + bigGap) - 4 * m.gap
            keys += centered(rows[2], row: 2, width: available / 5)
        }
        keys.append(Key(action: .delete, frame: CGRect(x: m.width - m.sideInset - m.systemWidth, y: top(2),
                                                       width: m.systemWidth, height: m.keyHeight)))

        // Row 4: 123/ABC, (globe), emoji, space (and extras), return.
        var x = m.sideInset
        func add(_ a: KeyAction, _ w: CGFloat) {
            keys.append(Key(action: a, frame: CGRect(x: x, y: top(3), width: w, height: m.keyHeight)))
            x += w + m.gap
        }
        if m.modern {
            keys += modernBottomRow(mode: mode, metrics: m, y: top(3), showGlobe: showGlobe, bottom: bottom)
            return keys
        }
        add(.mode(mode == .letters ? .numbers : .letters), m.systemWidth)
        if showGlobe { add(.globe, m.systemWidth) }
        add(.emoji, m.systemWidth)

        let extras: [String]
        var hasSpace = true
        switch bottom {
        case .standard: extras = []
        case .email: extras = ["@", "."]
        case .webSearch: extras = ["."]
        case .twitter: extras = ["@", "#"]
        case .url: extras = [".", "/", ".com"]; hasSpace = false
        }
        let returnX = m.width - m.sideInset - m.returnWidth
        if hasSpace {
            let extrasWidth = CGFloat(extras.count) * (m.letterWidth + m.gap)
            add(.space, returnX - m.gap - extrasWidth - x)
            for e in extras { add(.character(e), m.letterWidth) }
        } else {
            // URL keyboard: ". / .com" instead of a space bar
            add(.character("."), m.letterWidth * 1.4)
            add(.character("/"), m.letterWidth * 1.4)
            add(.character(".com"), returnX - m.gap - x)
        }
        add(.returnKey, m.returnWidth)
        return keys
    }

    /// The bottom row of Apple's iOS 26+ keyboard: 123 · space · return, all on one grid. Emoji and the
    /// globe live in iOS's own bar under the keyboard. Measured on iOS 27 for each keyboard type:
    /// 123 and return are 2.5 letter pitches − 6 wide; email splits the right half of the space bar into
    /// @ and .; URL turns the space bar into . / .com; web search adds a . key and a narrower return;
    /// Twitter puts @ and # where return would be.
    private static func modernBottomRow(mode: KeyboardMode, metrics m: KeyboardMetrics, y: CGFloat,
                                        showGlobe: Bool, bottom: BottomRow) -> [Key] {
        let p = m.pitch, g = m.gap
        let left = m.sideInset, right = m.width - m.sideInset
        func key(_ a: KeyAction, _ x0: CGFloat, _ x1: CGFloat) -> Key {
            Key(action: a, frame: CGRect(x: x0, y: y, width: x1 - x0, height: m.keyHeight))
        }
        /// n keys filling x0...x1 with the usual gaps.
        func split(_ actions: [KeyAction], _ x0: CGFloat, _ x1: CGFloat) -> [Key] {
            let w = (x1 - x0 - CGFloat(actions.count - 1) * g) / CGFloat(actions.count)
            return actions.enumerated().map { i, a in
                let start = x0 + CGFloat(i) * (w + g)
                return key(a, start, start + w)
            }
        }

        var keys = [Key]()
        let modeKey = KeyAction.mode(mode == .letters ? .numbers : .letters)
        var spaceStart = left + 2.5 * p
        if showGlobe {
            // Phones with a Home button: iOS draws no globe bar, so the keyboard has its own globe key.
            keys.append(key(modeKey, left, left + m.systemWidth))
            keys.append(key(.globe, left + m.systemWidth + g, left + 2 * m.systemWidth + g))
            spaceStart = left + 2 * (m.systemWidth + g)
        } else {
            keys.append(key(modeKey, left, left + 2.5 * p - g))
        }
        let spaceEnd = right - 2.5 * p      // where the return key's slot begins, less the gap
        let returnStart = spaceEnd + g

        switch bottom {
        case .standard:
            keys.append(key(.space, spaceStart, spaceEnd))
            keys.append(key(.returnKey, returnStart, right))
        case .email:
            let atStart = max(spaceStart + 2.5 * p, left + 5 * p)
            keys.append(key(.space, spaceStart, atStart - g))
            keys += split([.character("@"), .character(".")], atStart, spaceEnd)
            keys.append(key(.returnKey, returnStart, right))
        case .url:
            keys += split([.character("."), .character("/"), .character(".com")], spaceStart, spaceEnd)
            keys.append(key(.returnKey, returnStart, right))
        case .webSearch:
            let dot = left + 7.25 * p
            keys.append(key(.space, spaceStart, dot - g))
            keys.append(key(.character("."), dot, dot + m.letterWidth))
            keys.append(key(.returnKey, dot + p, right))
        case .twitter:
            keys.append(key(.space, spaceStart, spaceEnd))
            keys += split([.character("@"), .character("#")], returnStart, right)
        }
        return keys
    }
}
