// Checks the keyboard's word model by itself (no iPhone needed):
//   swiftc -O ios/KindKeysKeyboard/WordModel.swift ios/Tests/words/main.swift -o words && ./words ios/KindKeysKeyboard/words.txt
// Likely next letters for some beginnings, then swipes drawn the way fingers draw them: near each key rather than on it,
// with round corners. Every run draws the same ones.
#if canImport(CoreGraphics)
import CoreGraphics // on a Mac, some of CGPoint is only here
#endif
import Foundation

var failures = 0
func check(_ ok: Bool, _ what: String) {
    print(ok ? "ok    \(what)" : "FAIL  \(what)")
    if !ok { failures += 1 }
}

var clock = Date()
guard CommandLine.arguments.count == 2, let model = WordModel(try Data(contentsOf: URL(fileURLWithPath: CommandLine.arguments[1]))) else {
    print("usage: words words.txt")
    exit(2)
}
print(String(format: "%d words read in %.0f ms", model.forms.count, Date().timeIntervalSince(clock) * 1000))

let bad = ["fuck", "shit", "bitch", "sex", "porn", "nigger", "faggot", "cunt", "rape", "slut"]
check(!model.forms.contains { bad.contains($0.lowercased()) }, "no swear words, slurs or sexual words to offer")

func top(_ typed: String, _ previous: String? = nil, _ n: Int = 3) -> String {
    guard let odds = model.next(after: typed, previous: previous) else { return "-" }
    return String(odds.enumerated().sorted { $0.element > $1.element }.prefix(n).map { $0.offset == 26 ? "_" : Character(UnicodeScalar(UInt8(97 + $0.offset))) })
}
for (typed, previous, wanted) in [("th", nil, "e"), ("q", nil, "u"), ("hel", nil, "l"), ("yo", nil, "u"), ("wha", nil, "t"),
                                  ("tomorro", nil, "w"), ("the", nil, "_"), ("", "thank", "y"), ("n", "good", "i")] as [(String, String?, Character)] {
    check(top(typed, previous).contains(wanted), "after \"\(previous.map { $0 + " " } ?? "")\(typed)\" likely: \(top(typed, previous))")
}
check(model.next(after: "zxqj", previous: nil) == nil, "no odds after letters no word starts with")
for typed in ["", "s", "do"] {
    let sum = model.next(after: typed, previous: "how")!.reduce(0, +)
    check(abs(sum - 1) < 0.001, "chances after \"\(typed)\" add up to 1")
}

// An iPhone 17's keys (KeyboardLayout, KeyboardMetrics).
let width = 402.0, pitch = (width - 13 + 6) / 10
var keys = [CGPoint](repeating: .zero, count: 26)
for (r, row) in ["qwertyuiop", "asdfghjkl", "zxcvbnm"].enumerated() {
    let x0 = (width - (Double(row.count) * pitch - 6)) / 2
    for (i, c) in row.utf8.enumerated() { keys[Int(c) - 97] = CGPoint(x: x0 + Double(i) * pitch + (pitch - 6) / 2, y: 8 + 54 * Double(r) + 21.5) }
}

struct Random { // the same numbers every run
    var state: UInt64
    mutating func unit() -> Double {
        state = state &* 6364136223846793005 &+ 1442695040888963407
        return Double(state >> 11) / Double(1 << 53)
    }
    mutating func bell() -> Double { (-2 * log(max(unit(), 1e-12))).squareRoot() * cos(2 * .pi * unit()) }
}
var random = Random(state: 20261222)

func draw(_ word: String, miss: Double) -> [CGPoint] {
    var targets = [CGPoint]()
    for c in WordModel.codes(word) where targets.isEmpty || targets.last! != keys[Int(c)] { targets.append(keys[Int(c)]) }
    let drift = CGPoint(x: random.bell() * miss * 0.35 * pitch, y: (random.bell() * miss * 0.35 + 0.06) * pitch)
    targets = targets.map { CGPoint(x: $0.x + drift.x + random.bell() * miss * pitch, y: $0.y + drift.y + random.bell() * miss * pitch) }
    var path = [targets[0]]
    for i in 1..<targets.count {
        let a = targets[i - 1], b = targets[i]
        let steps = max(4, Int(hypot(b.x - a.x, b.y - a.y) / pitch * 7)), bend = random.bell() * 0.1
        for s in 1...steps {
            let t = Double(s) / Double(steps), e = t * t * (3 - 2 * t), o = bend * 4 * t * (1 - t)
            path.append(CGPoint(x: a.x + (b.x - a.x) * e - (b.y - a.y) * o, y: a.y + (b.y - a.y) * e + (b.x - a.x) * o))
        }
    }
    // Corners are cut, as a moving finger cuts them.
    return path.indices.map { i in
        guard i > 1, i < path.count - 2 else { return path[i] }
        let w = [1.0, 2, 3, 2, 1]
        return CGPoint(x: (0..<5).reduce(0) { $0 + w[$1] * path[i + $1 - 2].x } / 9, y: (0..<5).reduce(0) { $0 + w[$1] * path[i + $1 - 2].y } / 9)
    }
}

for word in ["hello", "the", "you", "tomorrow", "school", "homework", "friend", "don't", "what's", "pizza", "Monday", "good"] {
    let got = model.swiped(draw(word, miss: 0.1), keys: keys, pitch: pitch, previous: nil)
    check(got.first == word, "swiped \"\(word)\": \(got.joined(separator: ", "))")
}
// "pan" and "plan" are drawn alike: the word before says which.
print("after \"good\", luck:", model.swiped(draw("luck", miss: 0.2), keys: keys, pitch: pitch, previous: "good"))

// Words picked as often as they're used (evened out a little, or half would be "the"), neat to careless.
let weights = model.forms.indices.map { 1 / pow(Double($0) + 3, 0.75) }
var sums = [Double](); var sum = 0.0
for (i, w) in weights.enumerated() { sum += Set(WordModel.codes(model.forms[i])).count >= 2 ? w : 0; sums.append(sum) }
for (miss, least) in [(0.15, 0.90), (0.25, 0.84), (0.35, 0.74)] {
    var first = 0, listed = 0, worst = 0.0
    let tries = 1500
    clock = Date()
    for _ in 0..<tries {
        let at = random.unit() * sum
        var lo = 0, hi = sums.count - 1
        while lo < hi { let m = (lo + hi) / 2; if sums[m] > at { hi = m } else { lo = m + 1 } }
        let path = draw(model.forms[lo], miss: miss)
        let t = Date()
        let got = model.swiped(path, keys: keys, pitch: pitch, previous: nil)
        worst = max(worst, Date().timeIntervalSince(t) * 1000)
        // The same letters in the same order are drawn the same way: "Mark" and "mark", "well" and "we'll".
        func same(_ s: String) -> Bool { WordModel.codes(s) == WordModel.codes(model.forms[lo]) }
        if let g = got.first, same(g) { first += 1 }
        if got.contains(where: same) { listed += 1 }
    }
    let share = Double(first) / Double(tries)
    check(share >= least, String(format: "missing keys by %.2f of a key: %.1f%% right first time, %.1f%% in the first 4 (%.1f ms each, slowest %.1f)",
                                 miss, share * 100, Double(listed) / Double(tries) * 100, Date().timeIntervalSince(clock) * 1000 / Double(tries), worst))
}
print(failures == 0 ? "all good" : "\(failures) failed")
exit(failures == 0 ? 0 : 1)
