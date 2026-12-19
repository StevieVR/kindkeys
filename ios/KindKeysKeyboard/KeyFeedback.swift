import AudioToolbox
import UIKit

/// Each key's click and tap, as on Apple's keyboard: its three clicks (letters, delete, and the other keys such as
/// space, return and shift) and a light tap under the finger, as the key goes down.
///
/// iOS lets a keyboard from another maker play sounds and taps only when it has Full Access (Settings › General ›
/// Keyboard › Keyboards › ReThink). Without it, iOS's own input click is asked for, which iOS may also keep quiet.
/// Like Apple's, the clicks are silent while the iPhone is on silent.
final class KeyFeedback {
    private let tap = UIImpactFeedbackGenerator(style: .light)

    /// iOS's sounds for Apple's keyboard: a letter, delete, and the other keys.
    private static func sound(_ kind: ClickKind) -> SystemSoundID {
        switch kind {
        case .character: return 1104
        case .delete: return 1155
        case .modifier: return 1156
        }
    }

    /// Readies the tap so the first one isn't late.
    func prepare(fullAccess: Bool) {
        if fullAccess { tap.prepare() }
    }

    func play(_ kind: ClickKind, fullAccess: Bool) {
        guard fullAccess else {
            UIDevice.current.playInputClick()
            return
        }
        AudioServicesPlaySystemSound(Self.sound(kind))
        tap.impactOccurred()
        tap.prepare()
    }
}
