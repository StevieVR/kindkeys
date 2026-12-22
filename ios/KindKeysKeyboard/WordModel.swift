import Foundation

/// How common words are and which follow which (words.txt, made by checks/words.py). Two things use it, both on this
/// iPhone only: the keys, to know which letters are likely next, and swipe typing, to tell which word was drawn.
final class WordModel {
    /// Chances for the next key: a to z, then the word ending there (space).
    typealias Odds = [Float]

    /// Every word as it's written ("the", "Monday", "I'm"), the most common first.
    let forms: [String]
    /// How common each is: log2 of its times per billion words.
    private let scores: [Float]
    /// The same as a share of all words.
    private let shares: [Float]
    /// The words' letters, a to z as 0 to 25 without apostrophes, one word after another; word i is starts[i]..<starts[i + 1].
    private let letters: [UInt8]
    private let starts: [Int32]
    /// The words in order of their letters, to find those with a beginning.
    private let ordered: [Int32]
    /// By lowercase word: the words often found after it, and how often (0 to 1).
    private var followers: [String: [(word: Int32, chance: Float)]] = [:]
    /// Chances for a word's first letter with nothing before it.
    private var firstLetters: Odds = []

    init?(_ data: Data) {
        var forms = [String](), scores = [Float](), letters = [UInt8](), starts: [Int32] = [0]
        forms.reserveCapacity(25000); scores.reserveCapacity(25000); starts.reserveCapacity(25001); letters.reserveCapacity(200_000)
        var pairs = [(Substring, Substring)]()
        guard let text = String(data: data, encoding: .utf8) else { return nil }
        var second = false
        for line in text.split(separator: "\n", omittingEmptySubsequences: false) {
            if line.isEmpty { second = true; continue }
            guard let tab = line.firstIndex(of: "\t") else { return nil }
            let rest = line[line.index(after: tab)...]
            if second {
                pairs.append((line[..<tab], rest))
                continue
            }
            guard let n = Int(rest) else { return nil }
            forms.append(String(line[..<tab]))
            scores.append(Float(n) / 100)
            for b in line[..<tab].utf8 {
                if b >= 97 && b <= 122 { letters.append(b - 97) } else if b >= 65 && b <= 90 { letters.append(b - 65) }
            }
            starts.append(Int32(letters.count))
        }
        guard forms.count > 100 else { return nil }
        self.forms = forms
        self.scores = scores
        shares = scores.map { Float(exp2(Double($0)) / 1e9) }
        self.letters = letters
        self.starts = starts
        ordered = letters.withUnsafeBufferPointer { l in
            starts.withUnsafeBufferPointer { s in
                (0..<Int32(forms.count)).sorted { a, b in
                    var i = Int(s[Int(a)]), j = Int(s[Int(b)])
                    let ie = Int(s[Int(a) + 1]), je = Int(s[Int(b) + 1])
                    while i < ie && j < je {
                        if l[i] != l[j] { return l[i] < l[j] }
                        i += 1; j += 1
                    }
                    return ie - i < je - j
                }
            }
        }
        var index = [String: Int32](minimumCapacity: forms.count)
        for (i, w) in forms.enumerated() { index[w.lowercased()] = Int32(i) }
        for (word, rest) in pairs {
            var list = [(word: Int32, chance: Float)]()
            for item in rest.split(separator: " ") {
                guard let eq = item.firstIndex(of: "="), let n = Int(item[item.index(after: eq)...]),
                      let i = index[String(item[..<eq])] else { continue }
                list.append((i, Float(exp2(Double(n) / 100) / 1e9)))
            }
            followers[String(word)] = list
        }
        firstLetters = odds(within: 0..<ordered.count, at: 0, list: [])
    }

    /// The model in the keyboard's own files, read once however often iOS makes a new keyboard.
    static let shared: WordModel? = Bundle(for: WordModel.self).url(forResource: "words", withExtension: "txt")
        .flatMap { try? Data(contentsOf: $0) }.flatMap(WordModel.init)

    static func codes(_ word: String) -> [UInt8] {
        word.utf8.compactMap { $0 >= 97 && $0 <= 122 ? $0 - 97 : $0 >= 65 && $0 <= 90 ? $0 - 65 : nil }
    }

    // MARK: - The next letter

    /// How likely each letter (and the end of the word) is after `typed`, the letters of this word so far, with
    /// `previous` the word before it. Nil when no word starts that way: then no key is likelier than another.
    func next(after typed: String, previous: String?) -> Odds? {
        let start = Self.codes(typed)
        let list = previous.flatMap { followers[$0.lowercased()] } ?? []
        if start.isEmpty && list.isEmpty { return firstLetters }
        let range = words(startingWith: start)
        guard !range.isEmpty else { return nil }
        return odds(within: range, at: start.count, list: list.filter { begins(Int($0.word), with: start) })
    }

    private func begins(_ word: Int, with start: [UInt8]) -> Bool {
        let a = Int(starts[word]), n = Int(starts[word + 1]) - a
        guard n >= start.count else { return false }
        for i in 0..<start.count where letters[a + i] != start[i] { return false }
        return true
    }

    /// Where in `ordered` the words with this beginning are.
    private func words(startingWith start: [UInt8]) -> Range<Int> {
        /// Where the word stands against the beginning: before it, among those that have it, or after.
        func side(_ word: Int) -> Int {
            let a = Int(starts[word]), n = Int(starts[word + 1]) - a
            for i in 0..<start.count {
                if i >= n { return -1 }
                if letters[a + i] != start[i] { return letters[a + i] < start[i] ? -1 : 1 }
            }
            return 0
        }
        func first(_ past: (Int) -> Bool) -> Int {
            var lo = 0, hi = ordered.count
            while lo < hi {
                let mid = (lo + hi) / 2
                if past(side(Int(ordered[mid]))) { hi = mid } else { lo = mid + 1 }
            }
            return lo
        }
        let from = first { $0 >= 0 }
        return from..<max(from, first { $0 > 0 })
    }

    private func odds(within range: Range<Int>, at place: Int, list: [(word: Int32, chance: Float)]) -> Odds {
        var out = Odds(repeating: 0, count: 27)
        func add(_ word: Int, _ share: Float) {
            let at = Int(starts[word]) + place
            out[at < Int(starts[word + 1]) ? Int(letters[at]) : 26] += share
        }
        for i in range { add(Int(ordered[i]), shares[Int(ordered[i])]) }
        for f in list { add(Int(f.word), f.chance) }
        let total = out.reduce(0, +)
        guard total > 0 else { return out }
        return out.map { $0 / total }
    }

    // MARK: - Swipe typing

    /// How the drawn path is compared with a word's, tuned on simulated swipes: from neat ones to ones that miss
    /// each key by a third of a key.
    private enum Weight {
        static let points = 32
        static let near: Float = 1.6      // a word's first and last keys are at most this many keys from the ends
        static let place: Float = 10      // how far apart the two paths are
        static let shape: Float = 4       // the same with both centred and scaled alike
        static let ends: Float = 4        // how far the ends are from the first and last keys
        static let length: Float = 0.5    // how different their lengths are
        static let common: Float = 0.33   // how common the word is
    }

    /// The words a swipe most likely means, best first. `path` is where the finger went and `keys` the middle of each
    /// letter's key, a to z, both in points; `pitch` is the distance from one key to the next.
    func swiped(_ path: [CGPoint], keys: [CGPoint], pitch: CGFloat, previous: String?, count: Int = 4) -> [String] {
        guard path.count >= 2, keys.count == 26, pitch > 0 else { return [] }
        let n = Weight.points
        let kx = keys.map { Float($0.x / pitch) }, ky = keys.map { Float($0.y / pitch) }
        var ux = [Float](repeating: 0, count: n), uy = ux
        let drawn = Self.spread(path.map { Float($0.x / pitch) }, path.map { Float($0.y / pitch) }, path.count, &ux, &uy)
        guard drawn > 0.5 else { return [] }
        let sx = Float(path[0].x / pitch), sy = Float(path[0].y / pitch)
        let ex = Float(path[path.count - 1].x / pitch), ey = Float(path[path.count - 1].y / pitch)
        // Which keys the swipe may have started and ended on.
        let startFar = (0..<26).map { hypotf(kx[$0] - sx, ky[$0] - sy) }
        let endFar = (0..<26).map { hypotf(kx[$0] - ex, ky[$0] - ey) }
        let (ucx, ucy, us) = Self.centre(ux, uy)
        var likely = [Int32: Float]()
        for f in previous.flatMap({ followers[$0.lowercased()] }) ?? [] { likely[f.word] = f.chance }

        var best = [(cost: Float, word: Int)]()
        var px = [Float](repeating: 0, count: 32), py = px, tx = ux, ty = uy
        for w in 0..<forms.count {
            let a = Int(starts[w]), b = Int(starts[w + 1])
            guard b - a >= 2, startFar[Int(letters[a])] < Weight.near, endFar[Int(letters[b - 1])] < Weight.near else { continue }
            // The keys in turn, a double letter once.
            var m = 0, length: Float = 0
            for i in a..<b where i == a || letters[i] != letters[i - 1] {
                guard m < 32 else { break }
                px[m] = kx[Int(letters[i])]; py[m] = ky[Int(letters[i])]
                if m > 0 { length += hypotf(px[m] - px[m - 1], py[m] - py[m - 1]) }
                m += 1
            }
            guard m >= 2, abs(length - drawn) < 1.5 + 0.3 * drawn else { continue }
            _ = Self.spread(px, py, m, &tx, &ty)
            var place: Float = 0, weights: Float = 0
            for i in 0..<n {
                let weight: Float = i < 3 || i >= n - 3 ? 2 : 1 // the ends are where a finger is most careful
                place += weight * hypotf(tx[i] - ux[i], ty[i] - uy[i])
                weights += weight
            }
            let (cx, cy, s) = Self.centre(tx, ty)
            var shape: Float = 0
            for i in 0..<n { shape += hypotf((tx[i] - cx) / s - (ux[i] - ucx) / us, (ty[i] - cy) / s - (uy[i] - ucy) / us) }
            var common = scores[w]
            // After the word before it, some are far likelier than they are on their own.
            if let c = likely[Int32(w)] { common = max(common, 0.2 * common + 0.8 * log2f(c * 1e9)) }
            let cost = Weight.place * place / weights + Weight.shape * shape / Float(n)
                + Weight.ends * (startFar[Int(letters[a])] + endFar[Int(letters[b - 1])])
                + Weight.length * abs(length - drawn) - Weight.common * common
            if best.count < count || cost < best[best.count - 1].cost {
                best.insert((cost, w), at: best.firstIndex { cost < $0.cost } ?? best.count)
                if best.count > count { best.removeLast() }
            }
        }
        return best.map { forms[$0.word] }
    }

    /// The path as evenly spaced points along it. Returns its length.
    private static func spread(_ x: [Float], _ y: [Float], _ count: Int, _ ox: inout [Float], _ oy: inout [Float]) -> Float {
        var total: Float = 0
        for i in 1..<count { total += hypotf(x[i] - x[i - 1], y[i] - y[i - 1]) }
        let n = ox.count, step = total / Float(n - 1)
        ox[0] = x[0]; oy[0] = y[0]
        var out = 1, walked: Float = 0
        for i in 1..<count {
            let d = hypotf(x[i] - x[i - 1], y[i] - y[i - 1])
            guard d > 0 else { continue }
            while out < n - 1, Float(out) * step <= walked + d {
                let t = (Float(out) * step - walked) / d
                ox[out] = x[i - 1] + (x[i] - x[i - 1]) * t
                oy[out] = y[i - 1] + (y[i] - y[i - 1]) * t
                out += 1
            }
            walked += d
        }
        while out < n { ox[out] = x[count - 1]; oy[out] = y[count - 1]; out += 1 }
        return total
    }

    /// The points' middle, and how spread out they are around it.
    private static func centre(_ x: [Float], _ y: [Float]) -> (Float, Float, Float) {
        let n = Float(x.count)
        let cx = x.reduce(0, +) / n, cy = y.reduce(0, +) / n
        var s: Float = 0
        for i in 0..<x.count { s += (x[i] - cx) * (x[i] - cx) + (y[i] - cy) * (y[i] - cy) }
        return (cx, cy, max((s / n).squareRoot(), 0.35))
    }
}
