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

    static func keys(mode: KeyboardMode, metrics m: KeyboardMetrics, showGlobe: Bool, bottom: BottomRow) -> [Key] {
        let rows: [[String]]
        switch mode {
        case .letters: rows = letters
        case .numbers: rows = numbers
        case .symbols: rows = symbols
        }
        func top(_ row: Int) -> CGFloat { CGFloat(row) * m.rowHeight + m.verticalGap / 2 }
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
}
