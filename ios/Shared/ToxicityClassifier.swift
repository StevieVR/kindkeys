import Foundation

/// What the keyboard should do with the current message.
enum Level: String {
    case ok, warn, alert, wellbeing
}

struct Verdict: Equatable {
    let level: Level
    let score: Double
    let reason: String
    /// What it's about, when the keyboard knows (Topics), for the parent's alert; nil lets the server decide.
    var category: String? = nil

    var showWarning: Bool { level != .ok }
    /// Only confident "hurtful" and "wellbeing" messages are reported to the parent when sent.
    var notifyParent: Bool { level == .alert || level == .wellbeing }

    static let ok = Verdict(level: .ok, score: 0, reason: "")

    /// More serious than another verdict: a higher level (wellbeing above alert above warn), or the same
    /// level with a higher score.
    func outranks(_ other: Verdict) -> Bool {
        func rank(_ l: Level) -> Int {
            switch l { case .ok: return 0; case .warn: return 1; case .alert: return 2; case .wellbeing: return 3 }
        }
        return rank(level) != rank(other.level) ? rank(level) > rank(other.level) : score > other.score
    }
}

enum ModelError: Error {
    case missingFile(String)
    case badMetadata
    case badSize
}

/// On-device "inappropriate / hurtful message" classifier.
/// A port of checks/features.py (the spec), checked against checks/out/parity_vectors.json in CI.
final class ToxicityClassifier {
    let warnThreshold: Double
    let alertThreshold: Double
    private let weights: [Float]
    private let bias: Double
    private let wellbeingPhrases: [String]
    private let alertPhrases: [String]
    private let warnPhrases: [String]
    private let maxWords: Int
    private let charGramCap: Int
    /// Everyday exaggerations ("want to die of embarrassment") taken out before looking for wellbeing phrases.
    private let wellbeingExcept: [String]

    init(modelBin: Data, modelJSON: Data) throws {
        guard let meta = try JSONSerialization.jsonObject(with: modelJSON) as? [String: Any],
              let dim = meta["dim"] as? Int,
              let bias = meta["bias"] as? Double,
              let warn = meta["warn_threshold"] as? Double,
              let alert = meta["alert_threshold"] as? Double,
              let wellbeing = meta["wellbeing_phrases"] as? [String],
              let alertPhrases = meta["alert_phrases"] as? [String],
              let warnPhrases = meta["warn_phrases"] as? [String]
        else { throw ModelError.badMetadata }
        guard modelBin.count == dim * 4 else { throw ModelError.badSize }
        var w = [Float](repeating: 0, count: dim)
        _ = w.withUnsafeMutableBytes { modelBin.copyBytes(to: $0) } // little-endian float32, same as every iPhone
        self.weights = w
        self.bias = bias
        self.warnThreshold = warn
        self.alertThreshold = alert
        self.wellbeingPhrases = wellbeing
        self.alertPhrases = alertPhrases
        self.warnPhrases = warnPhrases
        self.maxWords = meta["max_words"] as? Int ?? 200
        self.charGramCap = meta["char_gram_word_cap"] as? Int ?? 20
        self.wellbeingExcept = meta["wellbeing_except"] as? [String] ?? []
    }

    static func load(from bundle: Bundle) throws -> ToxicityClassifier {
        guard let bin = bundle.url(forResource: "model", withExtension: "bin") else { throw ModelError.missingFile("model.bin") }
        guard let json = bundle.url(forResource: "model", withExtension: "json") else { throw ModelError.missingFile("model.json") }
        return try ToxicityClassifier(modelBin: Data(contentsOf: bin), modelJSON: Data(contentsOf: json))
    }

    func classify(_ text: String) -> Verdict {
        let words = Self.normalizeWords(text, maxWords: maxWords)
        if words.isEmpty { return .ok }
        let kept = Self.stripPhrases(words, wellbeingExcept)
        if let p = Self.phraseMatch(kept, wellbeingPhrases) {
            return Verdict(level: .wellbeing, score: 1, reason: p)
        }
        // An exaggeration ("dying of embarrassment") is left out of the score too, so the model's "die" doesn't warn.
        var s = score(words: kept == words ? words : kept.filter { $0 != "|" })
        var reason = Self.phraseMatch(words, alertPhrases)
        if reason != nil {
            s = max(s, alertThreshold)
        } else {
            reason = Self.phraseMatch(words, warnPhrases)
            if reason != nil { s = max(s, warnThreshold) }
        }
        if s >= alertThreshold { return Verdict(level: .alert, score: s, reason: reason ?? "") }
        if s >= warnThreshold { return Verdict(level: .warn, score: s, reason: reason ?? "") }
        return Verdict(level: .ok, score: s, reason: "")
    }

    func score(_ text: String) -> Double {
        score(words: Self.normalizeWords(text, maxWords: maxWords))
    }

    private func score(words: [String]) -> Double {
        let feats = Self.featureStrings(words, charGramCap: charGramCap)
        if feats.isEmpty { return Self.sigmoid(bias) }
        let dim = UInt32(weights.count)
        var sum = 0.0
        for f in feats {
            sum += Double(weights[Int(CRC32.checksum(Array(f.utf8)) % dim)])
        }
        return Self.sigmoid(bias + sum * (1.0 / Double(feats.count).squareRoot()))
    }

    // MARK: - The shared spec (checks/features.py)

    private static let leet: [UInt8: UInt8] = [
        48: 111, // 0 -> o
        49: 105, // 1 -> i
        51: 101, // 3 -> e
        52: 97,  // 4 -> a
        53: 115, // 5 -> s
        55: 116, // 7 -> t
        64: 97,  // @ -> a
        36: 115, // $ -> s
    ]
    private static let http = Array("http".utf8)
    private static let www = Array("www.".utf8)

    private static func sigmoid(_ z: Double) -> Double { 1.0 / (1.0 + exp(-z)) }

    static func normalizeWords(_ text: String, maxWords: Int = 200) -> [String] {
        var bytes = [UInt8]()
        bytes.reserveCapacity(text.utf8.count)
        for scalar in text.unicodeScalars {
            let v = scalar.value
            if v >= 65 && v <= 90 {
                bytes.append(UInt8(v + 32))
            } else if v >= 33 && v <= 126 {
                bytes.append(UInt8(v))
            } else {
                bytes.append(32)
            }
        }
        var words = [String]()
        for rawSlice in bytes.split(separator: 32) {
            let raw = Array(rawSlice)
            if raw.starts(with: http) || raw.starts(with: www) || raw.first == 64 { continue }
            let hasAlpha = raw.contains { $0 >= 97 && $0 <= 122 }
            var buf = [UInt8]()
            buf.reserveCapacity(raw.count)
            for c0 in raw {
                let c = hasAlpha ? (leet[c0] ?? c0) : c0
                if (c >= 97 && c <= 122) || (c >= 48 && c <= 57) {
                    buf.append(c)
                } else if c == 39 || c == 42 { // ' and *
                    continue
                } else {
                    buf.append(32)
                }
            }
            for part in buf.split(separator: 32) {
                words.append(collapse(Array(part)))
                if words.count >= maxWords { return words }
            }
        }
        return words
    }

    private static func collapse(_ word: [UInt8]) -> String {
        var out = [UInt8]()
        out.reserveCapacity(word.count)
        var prev: UInt8 = 0
        var run = 0
        for c in word {
            if c == prev { run += 1 } else { prev = c; run = 1 }
            if run <= 2 { out.append(c) }
        }
        return String(decoding: out, as: UTF8.self)
    }

    static func featureStrings(_ words: [String], charGramCap: Int = 20) -> Set<String> {
        var feats = Set<String>()
        for w in words { feats.insert("w|" + w) }
        if words.count > 1 {
            for i in 0..<(words.count - 1) { feats.insert("b|" + words[i] + " " + words[i + 1]) }
        }
        for w in words {
            let p = Array(("#" + String(w.prefix(charGramCap)) + "#").utf8)
            for n in 3...5 where p.count >= n {
                for i in 0...(p.count - n) {
                    feats.insert("c|" + String(decoding: p[i..<(i + n)], as: UTF8.self))
                }
            }
        }
        return feats
    }

    /// The words with each of `phrases` (whole words, the first listed that fits wins) replaced by "|".
    static func stripPhrases(_ words: [String], _ phrases: [String]) -> [String] {
        if phrases.isEmpty { return words }
        let split = phrases.map { $0.split(separator: " ").map(String.init) }
        var out = [String]()
        var i = 0
        while i < words.count {
            if let p = split.first(where: { p in i + p.count <= words.count && Array(words[i..<(i + p.count)]) == p }) {
                out.append("|")
                i += p.count
            } else {
                out.append(words[i])
                i += 1
            }
        }
        return out
    }

    /// The first phrase found as whole words. One ending in "$" only counts at the very end of the message.
    static func phraseMatch(_ words: [String], _ phrases: [String]) -> String? {
        let hay = " " + words.joined(separator: " ") + " "
        for p in phrases {
            if p.hasSuffix("$") {
                let body = String(p.dropLast())
                if hay.hasSuffix(" " + body + " ") { return body }
            } else if hay.contains(" " + p + " ") {
                return p
            }
        }
        return nil
    }
}

/// Standard CRC-32 (the same one Python's zlib.crc32 and Java's CRC32 use).
enum CRC32 {
    private static let table: [UInt32] = (0..<256).map { i -> UInt32 in
        var c = UInt32(i)
        for _ in 0..<8 {
            c = (c & 1) != 0 ? (0xEDB8_8320 ^ (c >> 1)) : (c >> 1)
        }
        return c
    }

    static func checksum(_ bytes: [UInt8]) -> UInt32 {
        var crc: UInt32 = 0xFFFF_FFFF
        for b in bytes {
            crc = table[Int((crc ^ UInt32(b)) & 0xFF)] ^ (crc >> 8)
        }
        return crc ^ 0xFFFF_FFFF
    }
}
