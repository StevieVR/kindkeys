#if DEBUG
import UIKit

/// Experiment only: what the keyboard can see of the strip and of the keyboard used before it.
final class StripProbe: NSObject {
    static let shared = StripProbe()
    private var tokens: [NSKeyValueObservation] = []
    private var start = CACurrentMediaTime()
    private var listening = false
    func log(_ s: String) { NSLog("ReThink keyboard: probe +%.3f %@", CACurrentMediaTime() - start, String(s.prefix(700))) }
    func begin(_ view: UIView) {
        tokens = []
        start = CACurrentMediaTime()
        log("---- load")
        tokens.append(view.layer.observe(\.bounds, options: [.old, .new]) { [weak self] _, c in
            guard c.oldValue != c.newValue else { return }
            self?.log("view bounds \(c.oldValue ?? .null) -> \(c.newValue ?? .null)")
        })
        if !listening {
            listening = true
            NotificationCenter.default.addObserver(forName: UITextInputMode.currentInputModeDidChangeNotification, object: nil, queue: nil) { [weak self] n in
                self?.log("INPUTMODE changed \(String(describing: n.object)) \(String(describing: n.userInfo))")
            }
        }
    }
}

extension KeyboardViewController {
    func probeModes(_ when: String) {
        let p = StripProbe.shared
        func name(_ m: UITextInputMode?) -> String { m.map { "\($0.primaryLanguage ?? "nil") \($0)" } ?? "none" }
        p.log("MODES \(when): document \(name(textDocumentProxy.documentInputMode)) | own \(name(textInputMode)) | coordinator \(transitionCoordinator != nil) | window \(view.window != nil) | active \(UITextInputMode.activeInputModes.map { $0.primaryLanguage ?? "?" })")
    }
    func probeAppear(_ animated: Bool) {
        probeModes("will appear animated \(animated)")
        for t in [0.3, 1.5] { DispatchQueue.main.asyncAfter(deadline: .now() + t) { [weak self] in self?.probeModes("appeared +\(t)") } }
    }
    func probeDisappear(_ animated: Bool) {
        probeModes("will disappear animated \(animated)")
        for t in [0.1, 0.4, 1.0, 2.0] { DispatchQueue.main.asyncAfter(deadline: .now() + t) { self.probeModes("gone +\(t)") } }
    }
}
#endif
