// Checks the Swift classifier against the Python reference (run in CI on a Mac):
//   swiftc -O ios/Shared/ToxicityClassifier.swift ios/Tests/main.swift -o parity
//   ./parity ios/Shared/Resources/model.bin ios/Shared/Resources/model.json ios/Tests/parity_vectors.json
import Foundation

let args = CommandLine.arguments
guard args.count == 4 else {
    print("usage: parity model.bin model.json parity_vectors.json")
    exit(2)
}
let clf = try ToxicityClassifier(
    modelBin: Data(contentsOf: URL(fileURLWithPath: args[1])),
    modelJSON: Data(contentsOf: URL(fileURLWithPath: args[2]))
)
let vectors = try JSONSerialization.jsonObject(with: Data(contentsOf: URL(fileURLWithPath: args[3]))) as! [[String: Any]]
var failures = 0
for v in vectors {
    let text = v["text"] as! String
    let words = ToxicityClassifier.normalizeWords(text)
    let verdict = clf.classify(text)
    let expectedScore = v["score"] as! Double
    let expectedFinal = v["final_score"] as! Double
    var problems = [String]()
    if words != v["words"] as! [String] { problems.append("words \(words) != \(v["words"]!)") }
    if abs(clf.score(text) - expectedScore) > 1e-6 { problems.append("score \(clf.score(text)) != \(expectedScore)") }
    if verdict.level.rawValue != v["level"] as! String { problems.append("level \(verdict.level) != \(v["level"]!)") }
    if abs(verdict.score - expectedFinal) > 1e-6 { problems.append("final \(verdict.score) != \(expectedFinal)") }
    if verdict.reason != v["reason"] as! String { problems.append("reason \(verdict.reason) != \(v["reason"]!)") }
    if !problems.isEmpty {
        failures += 1
        print("FAIL \(text.debugDescription): \(problems.joined(separator: "; "))")
    }
}
print("\(vectors.count - failures)/\(vectors.count) parity vectors match the Python reference")
exit(failures == 0 ? 0 : 1)
