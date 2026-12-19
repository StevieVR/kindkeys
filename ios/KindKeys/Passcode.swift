import CommonCrypto
import LocalAuthentication
import SwiftUI
import UIKit

/// The passcode for opening ReThink: checking it, keeping it (only a salted hash, in the Keychain), and refusing
/// ones that are easy to guess.
enum Passcode {
    static let length = 4
    /// A parent who gets it wrong this many times in a row is signed out, to sign in again.
    static let parentLimit = 10
    private static let rounds: UInt32 = 20_000

    static var isSet: Bool { SharedStore.shared.passcodeHash != nil && SharedStore.shared.passcodeSalt != nil }

    static func save(_ code: String) {
        var salt = [UInt8](repeating: 0, count: 16)
        _ = SecRandomCopyBytes(kSecRandomDefault, salt.count, &salt)
        let store = SharedStore.shared
        store.passcodeSalt = Data(salt).base64EncodedString()
        store.passcodeHash = hash(code, salt: salt)
        store.passcodeFails = 0
        store.passcodeWaitUntil = nil
    }

    static func matches(_ code: String) -> Bool {
        let store = SharedStore.shared
        guard let saltText = store.passcodeSalt, let salt = Data(base64Encoded: saltText), let want = store.passcodeHash else { return false }
        return hash(code, salt: [UInt8](salt)) == want
    }

    private static func hash(_ code: String, salt: [UInt8]) -> String {
        var key = [UInt8](repeating: 0, count: 32)
        let password = Array(code.utf8).map { CChar(bitPattern: $0) }
        _ = CCKeyDerivationPBKDF(CCPBKDFAlgorithm(kCCPBKDF2), password, password.count, salt, salt.count,
                                 CCPseudoRandomAlgorithm(kCCPRFHmacAlgSHA256), rounds, &key, key.count)
        return Data(key).base64EncodedString()
    }

    /// One digit over and over, a run like 1234 or 9876, or one of the best-known ones.
    static func easy(_ code: String) -> Bool {
        let digits = code.compactMap { $0.wholeNumberValue }
        if Set(digits).count == 1 { return true }
        let steps = Set(zip(digits, digits.dropFirst()).map { $1 - $0 })
        if steps == [1] || steps == [-1] { return true }
        return ["1212", "2580", "0852", "1122", "6969", "1010", "2000", "1004"].contains(code)
    }

    /// How long to wait before trying again, after this many wrong tries in a row.
    static func wait(after fails: Int) -> TimeInterval {
        switch fails {
        case ..<5: return 0
        case 5: return 30
        case 6: return 60
        case 7: return 5 * 60
        case 8: return 15 * 60
        default: return 60 * 60
        }
    }

    static func duration(_ t: TimeInterval) -> String {
        let s = Int(t.rounded(.up))
        if s < 60 { return s == 1 ? "1 second" : "\(s) seconds" }
        let m = (s + 59) / 60
        return m == 1 ? "1 minute" : "\(m) minutes"
    }
}

/// Face ID, Touch ID or Optic ID, through iOS's own prompt. ReThink only learns yes or no.
enum Biometrics {
    struct Kind { let name: String; let symbol: String }

    static var kind: Kind? {
        let context = LAContext()
        guard context.canEvaluatePolicy(.deviceOwnerAuthenticationWithBiometrics, error: nil) else { return nil }
        switch context.biometryType {
        case .faceID: return Kind(name: "Face ID", symbol: "faceid")
        case .touchID: return Kind(name: "Touch ID", symbol: "touchid")
        case .opticID: return Kind(name: "Optic ID", symbol: "opticid")
        default: return nil
        }
    }

    static func ask(reason: String) async -> Bool {
        let context = LAContext()
        context.localizedFallbackTitle = "Use Passcode"
        return (try? await context.evaluatePolicy(.deviceOwnerAuthenticationWithBiometrics, localizedReason: reason)) ?? false
    }
}

/// What the unlock screen says: hello for the time of day, now and then something else, with their first name.
enum Greeting {
    static func line(name: String?, at date: Date = Date()) -> String {
        let hour = Calendar.current.component(.hour, from: date)
        let time = hour < 5 ? "Hello" : hour < 12 ? "Good morning" : hour < 17 ? "Good afternoon" : "Good evening"
        let hello = [time, time, time, "Welcome back", "Hi", "Nice to see you"].randomElement()!
        guard let first = name?.split(separator: " ").first else { return hello }
        return "\(hello), \(first)"
    }
}

/// The passcode screen gets a window of its own, above ReThink's: it covers sheets and pop-ups that were open
/// too, and they're still there afterwards.
@MainActor
final class LockWindow {
    static let shared = LockWindow()
    enum Kind { case cover, unlock, create, change }
    private(set) var kind: Kind?
    private var window: UIWindow?

    func show(_ k: Kind, model: AppModel, animated: Bool) {
        guard kind != k,
              let scene = UIApplication.shared.connectedScenes.compactMap({ $0 as? UIWindowScene }).first else { return }
        let fresh = window == nil
        let w = window ?? UIWindow(windowScene: scene)
        w.windowLevel = .normal + 1
        w.overrideUserInterfaceStyle = Appearance.style
        let root: AnyView
        switch k {
        case .cover: root = AnyView(LockCover())
        case .unlock: root = AnyView(PasscodeView(mode: .unlock, model: model))
        case .create: root = AnyView(PasscodeView(mode: .create, model: model))
        case .change: root = AnyView(PasscodeView(mode: .change, model: model))
        }
        let host = UIHostingController(rootView: root.tint(.accent))
        host.view.backgroundColor = .systemBackground
        host.view.accessibilityViewIsModal = true
        w.rootViewController = host
        window = w
        kind = k
        // The keyboard stays up over a new window: put it away first, so taps on the keypad don't land on its keys.
        if fresh { UIApplication.shared.sendAction(#selector(UIResponder.resignFirstResponder), to: nil, from: nil, for: nil) }
        w.makeKeyAndVisible()
        if animated && fresh && !UIAccessibility.isReduceMotionEnabled {
            host.view.alpha = 0
            host.view.transform = CGAffineTransform(translationX: 0, y: 28)
            UIView.animate(withDuration: 0.45, delay: 0, usingSpringWithDamping: 1, initialSpringVelocity: 0) {
                host.view.alpha = 1
                host.view.transform = .identity
            }
        }
    }

    func hide(animated: Bool) {
        guard let w = window else { kind = nil; return }
        window = nil
        kind = nil
        let done = {
            w.isHidden = true
            w.rootViewController = nil
            w.windowScene?.windows.first { $0 !== w && $0.windowLevel == .normal }?.makeKey()
        }
        guard animated, !UIAccessibility.isReduceMotionEnabled, let v = w.rootViewController?.view else { done(); return }
        // It lifts away, growing a touch as it fades, onto ReThink underneath.
        UIView.animate(withDuration: 0.28, delay: 0, options: [.curveEaseOut]) {
            v.alpha = 0
            v.transform = CGAffineTransform(scaleX: 1.06, y: 1.06)
        } completion: { _ in done() }
    }
}

/// What shows in the app switcher, and under the passcode screen: ReThink's mark, nothing else.
struct LockCover: View {
    var body: some View {
        ZStack {
            Color(uiColor: .systemBackground).ignoresSafeArea()
            LogoMark().fill(Color.ink).frame(width: 35, height: 36).accessibilityHidden(true)
        }
    }
}

/// Like the iPhone's own passcode screen: four dots and a round keypad. Opening ReThink with Face ID or Touch ID
/// on, it first shows their picture and a hello while iOS asks, as banking apps do; if that doesn't work, the
/// keypad, whose bottom-left key tries Face ID or Touch ID again. Also creates the passcode (after signing in or
/// linking, and for anyone who hasn't one yet) and changes it, from Settings.
@MainActor
struct PasscodeView: View {
    enum Mode { case unlock, create, change }
    fileprivate enum Step { case enter, current, new, confirm }

    let mode: Mode
    let model: AppModel
    @State private var step: Step
    @State private var entered = ""
    @State private var first = ""
    @State private var words: String
    @State private var isError = false
    @State private var shakes: CGFloat = 0
    @State private var busy = false
    @State private var now = Date()
    @State private var forgotParent = false
    @State private var askParent = false
    @State private var parentEmail = ""
    @State private var parentPassword = ""
    @State private var problem: (title: String, message: String)?
    @State private var offerBiometrics = false
    @State private var tooMany = false
    /// Their picture and a hello, while Face ID or Touch ID is asked for: the keypad comes once it doesn't work.
    @State private var greeting: Bool
    @State private var hello: String
    private let store = SharedStore.shared
    private let bio = Biometrics.kind
    private let small = UIScreen.main.bounds.height < 700
    private let tick = Timer.publish(every: 1, on: .main, in: .common).autoconnect()

    init(mode: Mode, model: AppModel) {
        self.mode = mode
        self.model = model
        let start: Step = mode == .unlock ? .enter : mode == .create ? .new : .current
        _step = State(initialValue: start)
        _words = State(initialValue: Self.words(for: start, mode: mode, parent: SharedStore.shared.role == "parent"))
        _greeting = State(initialValue: mode == .unlock && SharedStore.shared.biometricUnlock && Biometrics.kind != nil)
        let store = SharedStore.shared
        _hello = State(initialValue: Greeting.line(name: store.role == "parent" ? store.myName : store.childName))
    }

    private var isParent: Bool { store.role == "parent" }
    /// Whose ReThink this is: the parent, or the child on their own iPhone.
    private var who: (name: String, photo: String?) {
        isParent ? (store.myName ?? "", store.myPhoto) : (store.childName ?? "", store.childPhoto)
    }
    private var bioOn: Bool { step == .enter && store.biometricUnlock && bio != nil }
    private var keySize: CGFloat { small ? 72 : 78 }

    private var waitLeft: TimeInterval {
        guard step == .enter || step == .current, let until = store.passcodeWaitUntil else { return 0 }
        return max(0, until.timeIntervalSince(now))
    }

    private var title: String {
        switch step {
        case .enter: return "Enter Your Passcode"
        case .current: return "Enter Your Current Passcode"
        case .new: return mode == .create ? "Create a Passcode" : "Choose a New Passcode"
        case .confirm: return "Confirm Your Passcode"
        }
    }

    private static func words(for step: Step, mode: Mode, parent: Bool) -> String {
        switch step {
        case .enter, .current: return ""
        case .new: return "You'll use it to open ReThink on this iPhone." + (parent ? "" : " If you forget it, a parent can help.")
        case .confirm: return "Enter it again."
        }
    }

    private var shownWords: String {
        let left = waitLeft
        guard left > 0 else { return words }
        return "Too many tries. Try again in \(Passcode.duration(left))."
            + (isParent ? " After \(Passcode.parentLimit) wrong tries, you'll need to sign in again." : "")
    }

    var body: some View {
        ZStack {
            if greeting {
                greetingScreen.transition(.opacity)
            } else {
                passcodeScreen.transition(.opacity.combined(with: .offset(y: 24)))
            }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .background(Color(uiColor: .systemBackground).ignoresSafeArea())
        .onReceive(tick) { now = $0 }
        .task {
            // Face ID or Touch ID first, as banking apps do; the keypad if that doesn't work.
            guard bioOn else { return }
            try? await Task.sleep(nanoseconds: 350_000_000)
            await biometric()
        }
        .alert("Forgot Your Passcode?", isPresented: $forgotParent) {
            Button("Cancel", role: .cancel) {}
            Button("Sign Out", role: .destructive) { model.signOutForPasscode() }
        } message: {
            Text("Sign out, then sign in again with your email and password to choose a new passcode.")
        }
        .alert("Ask a Parent", isPresented: $askParent) {
            TextField("Parent's Email", text: $parentEmail)
                .textContentType(.username)
                .keyboardType(.emailAddress)
                .textInputAutocapitalization(.never)
                .autocorrectionDisabled()
            SecureField("Password", text: $parentPassword)
                .textContentType(.password)
            Button("Cancel", role: .cancel) { parentPassword = "" }
            Button("Sign In") { Task { await checkParent() } }
        } message: {
            Text("A parent can sign in here so you can choose a new passcode. They won't stay signed in on this iPhone.")
        }
        .alert(problem?.title ?? "", isPresented: Binding(get: { problem != nil }, set: { if !$0 { problem = nil } })) {
            Button("OK", role: .cancel) {}
        } message: {
            Text(problem?.message ?? "")
        }
        .alert("Too Many Tries", isPresented: $tooMany) {
            Button("OK") { model.signOutForPasscode() }
        } message: {
            Text("For your safety, you've been signed out. Sign in again with your email and password to choose a new passcode.")
        }
        .alert("Unlock with \(bio?.name ?? "Face ID")?", isPresented: $offerBiometrics) {
            Button("Not Now", role: .cancel) { finish() }
            Button("Turn On") {
                // The passcode screen goes first and Face ID asks over ReThink: asked here, the screen came back for
                // the moment Face ID took, then faded away a second time.
                let reason = "Turn on \(bio?.name ?? "Face ID") for ReThink"
                finish()
                Task {
                    try? await Task.sleep(for: .milliseconds(300))
                    if await Biometrics.ask(reason: reason) { SharedStore.shared.biometricUnlock = true }
                }
            }
        } message: {
            Text("Open ReThink with \(bio?.name ?? "Face ID") instead of typing your passcode.")
        }
    }

    /// Opening ReThink with Face ID or Touch ID on: their picture and a hello, high enough to stay clear of iOS's
    /// Face ID box in the middle of the screen.
    private var greetingScreen: some View {
        VStack(spacing: 0) {
            Spacer().frame(height: small ? 64 : 120)
            Avatar(name: who.name, size: 96, photo: who.photo)
            Text(hello)
                .font(.title2.weight(.semibold))
                .multilineTextAlignment(.center)
                .padding(.top, 20)
                .padding(.horizontal, 32)
                .accessibilityAddTraits(.isHeader)
            Spacer()
            Button("Use Passcode") { showKeypad() }
                .frame(height: 44)
                .padding(.bottom, 8)
                .accessibilityIdentifier("passcode.usePasscode")
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
    }

    private var passcodeScreen: some View {
        VStack(spacing: 0) {
            HStack {
                if mode == .change { Button("Cancel") { model.closePasscode() } }
                Spacer()
            }
            .padding(.horizontal, 20)
            .frame(height: 44)
            Spacer(minLength: 8)
            if !small {
                if mode == .unlock {
                    Avatar(name: who.name, size: 64, photo: who.photo).padding(.bottom, 20)
                } else {
                    LogoMark().fill(Color.ink).frame(width: 35, height: 36).accessibilityHidden(true).padding(.bottom, 24)
                }
            }
            VStack(spacing: 10) {
                Text(title)
                    .font(.title3.weight(.semibold))
                    .multilineTextAlignment(.center)
                    .accessibilityAddTraits(.isHeader)
                Text(shownWords)
                    .font(.subheadline)
                    .foregroundStyle(isError || waitLeft > 0 ? Color.red : Color.secondary)
                    .multilineTextAlignment(.center)
                    .frame(minHeight: 38, alignment: .top)
                    .padding(.horizontal, 36)
                dots.padding(.top, 6)
            }
            .id(step)
            .transition(.asymmetric(insertion: .offset(x: 40).combined(with: .opacity), removal: .offset(x: -40).combined(with: .opacity)))
            Spacer(minLength: 8)
            keypad
            Button("Forgot Passcode?") { forgot() }
                .opacity(step == .enter || step == .current ? 1 : 0)
                .disabled(!(step == .enter || step == .current))
                .frame(height: 44)
                .padding(.top, small ? 6 : 14)
                .padding(.bottom, 8)
        }
    }

    private var dots: some View {
        HStack(spacing: 22) {
            ForEach(0..<Passcode.length, id: \.self) { i in
                Circle()
                    .fill(i < entered.count ? Color.ink : Color.clear)
                    .overlay(Circle().strokeBorder(Color.ink, lineWidth: 1.5))
                    .frame(width: 13, height: 13)
                    .scaleEffect(i < entered.count ? 1 : 0.9)
                    .animation(.spring(response: 0.25, dampingFraction: 0.5), value: entered.count)
            }
        }
        .modifier(Shake(travel: shakes))
        .accessibilityElement()
        .accessibilityLabel("\(entered.count) of \(Passcode.length) digits entered")
    }

    private static let letters = ["2": "ABC", "3": "DEF", "4": "GHI", "5": "JKL", "6": "MNO", "7": "PQRS", "8": "TUV", "9": "WXYZ"]

    private var keypad: some View {
        VStack(spacing: small ? 12 : 16) {
            ForEach([["1", "2", "3"], ["4", "5", "6"], ["7", "8", "9"]], id: \.self) { row in
                HStack(spacing: 26) {
                    ForEach(row, id: \.self) { digitKey($0) }
                }
            }
            HStack(spacing: 26) {
                Button { Task { await biometric() } } label: {
                    Image(systemName: bio?.symbol ?? "faceid")
                        .font(.system(size: 30))
                        .frame(width: keySize, height: keySize)
                        .contentShape(Circle())
                }
                .buttonStyle(.plain)
                .foregroundStyle(Color.ink)
                .opacity(bioOn ? 1 : 0)
                .disabled(!bioOn)
                .accessibilityLabel("Use \(bio?.name ?? "Face ID")")
                .accessibilityHidden(!bioOn)
                digitKey("0")
                Button { delete() } label: {
                    Image(systemName: "delete.left")
                        .font(.system(size: 24))
                        .frame(width: keySize, height: keySize)
                        .contentShape(Circle())
                }
                .buttonStyle(.plain)
                .foregroundStyle(Color.ink)
                .accessibilityLabel("Delete")
                .accessibilityIdentifier("passcode.delete")
            }
        }
    }

    private func digitKey(_ d: String) -> some View {
        Button { press(d) } label: {
            VStack(spacing: -1) {
                Text(d).font(.system(size: 34))
                if let l = Self.letters[d] {
                    Text(l).font(.system(size: 10, weight: .bold)).tracking(1.6)
                }
            }
            .frame(width: keySize, height: keySize)
        }
        .buttonStyle(KeyStyle())
        .disabled(waitLeft > 0)
        .accessibilityLabel(d)
        .accessibilityIdentifier("passcode.key.\(d)")
    }

    // MARK: What the keys do

    private func press(_ d: String) {
        guard !busy, waitLeft == 0, entered.count < Passcode.length else { return }
        UIImpactFeedbackGenerator(style: .light).impactOccurred()
        entered += d
        guard entered.count == Passcode.length else { return }
        busy = true
        Task {
            try? await Task.sleep(nanoseconds: 150_000_000)
            busy = false
            complete()
        }
    }

    private func delete() {
        guard !busy, !entered.isEmpty else { return }
        entered.removeLast()
    }

    private func complete() {
        let code = entered
        switch step {
        case .enter:
            if Passcode.matches(code) { unlocked() } else { wrong() }
        case .current:
            if Passcode.matches(code) {
                store.passcodeFails = 0
                store.passcodeWaitUntil = nil
                go(.new)
            } else { wrong() }
        case .new:
            if Passcode.easy(code) { reject("That one's easy to guess. Try a different passcode.") } else { first = code; go(.confirm) }
        case .confirm:
            if code == first { created(code) } else { first = ""; go(.new, error: "Those didn't match. Try again.") }
        }
    }

    /// On to another step: the old words and dots slide away to the left as the new ones come in from the right.
    private func go(_ next: Step, error: String? = nil) {
        if error != nil { UINotificationFeedbackGenerator().notificationOccurred(.error) }
        withAnimation(.smooth(duration: 0.35)) {
            step = next
            entered = ""
            words = error ?? Self.words(for: next, mode: mode, parent: isParent)
            isError = error != nil
        }
    }

    /// A "no": the dots shake, then empty.
    private func reject(_ message: String?) {
        busy = true
        UINotificationFeedbackGenerator().notificationOccurred(.error)
        if let message {
            withAnimation(.easeOut(duration: 0.2)) { words = message; isError = true }
        }
        withAnimation(.linear(duration: 0.4)) { shakes += 1 }
        Task {
            try? await Task.sleep(nanoseconds: 420_000_000)
            withAnimation(.easeOut(duration: 0.15)) { entered = "" }
            busy = false
        }
    }

    private func wrong() {
        let fails = store.passcodeFails + 1
        store.passcodeFails = fails
        if isParent && fails >= Passcode.parentLimit {
            reject(nil)
            tooMany = true
            return
        }
        let w = Passcode.wait(after: fails)
        if w > 0 {
            store.passcodeWaitUntil = Date().addingTimeInterval(w)
            now = Date()
        }
        reject(w > 0 ? nil : "Wrong passcode. Try again.")
    }

    private func unlocked() {
        store.passcodeFails = 0
        store.passcodeWaitUntil = nil
        UINotificationFeedbackGenerator().notificationOccurred(.success)
        entered = String(repeating: "0", count: Passcode.length)
        busy = true
        Task {
            try? await Task.sleep(nanoseconds: 160_000_000)
            finish()
        }
    }

    private func created(_ code: String) {
        Passcode.save(code)
        UINotificationFeedbackGenerator().notificationOccurred(.success)
        // Offered once, right after creating it, as banking apps do.
        if mode == .create && bio != nil && !store.biometricUnlock {
            offerBiometrics = true
        } else {
            busy = true
            Task {
                try? await Task.sleep(nanoseconds: 160_000_000)
                finish()
            }
        }
    }

    private func finish() {
        switch mode {
        case .unlock: model.unlocked()
        case .create: model.passcodeCreated()
        case .change: model.closePasscode()
        }
    }

    private func biometric() async {
        guard bioOn else { return }
        if await Biometrics.ask(reason: "Unlock ReThink") { unlocked() } else { showKeypad() }
    }

    /// From the greeting on to the keypad.
    private func showKeypad() {
        guard greeting else { return }
        withAnimation(.smooth(duration: 0.4)) { greeting = false }
        UIAccessibility.post(notification: .screenChanged, argument: nil)
    }

    private func forgot() {
        if isParent { forgotParent = true } else { askParent = true }
    }

    /// A parent signs in on the child's iPhone: if they're this child's parent, the child chooses a new passcode.
    private func checkParent() async {
        let email = parentEmail.trimmingCharacters(in: .whitespaces), password = parentPassword
        parentPassword = ""
        guard !email.isEmpty, !password.isEmpty else { return }
        struct SignIn: Decodable { let token: String }
        let api = store.api
        do {
            let r: SignIn = try await api.post("/v1/auth/signin", token: nil, json: ["email": email, "password": password])
            var theirs = false
            var failure: Error?
            do {
                if store.childId == nil { await ChildSync.shared.run(force: true) }
                let family: FamilyReply = try await api.get("/v1/family", token: r.token)
                if let id = store.childId { theirs = family.children.contains { $0.id == id } }
            } catch { failure = error }
            try? await api.call("POST", "/v1/auth/signout", token: r.token) // a parent's sign-in never stays on a child's iPhone
            if let failure { throw failure }
            if theirs {
                store.passcodeFails = 0
                store.passcodeWaitUntil = nil
                go(.new)
            } else {
                problem = ("Not Your Parent's Account", "That account isn't a parent in this iPhone's family. Ask a parent in your family to sign in.")
            }
        } catch {
            problem = ("Couldn't Sign In", error.localizedDescription)
        }
    }
}

/// A key on the keypad: a soft grey circle that lights up under a finger, as the iPhone's own do.
private struct KeyStyle: ButtonStyle {
    @Environment(\.isEnabled) private var enabled

    func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .foregroundStyle(Color.ink)
            .background(Circle().fill(Color(uiColor: configuration.isPressed ? .systemFill : .tertiarySystemFill)))
            .opacity(enabled ? 1 : 0.4)
            .animation(.easeOut(duration: configuration.isPressed ? 0.05 : 0.3), value: configuration.isPressed)
    }
}

/// Side to side, settling: one full shake each time [travel] goes up by 1. (A wrong passcode; a sign-in that didn't work.)
struct Shake: GeometryEffect {
    var travel: CGFloat
    var animatableData: CGFloat {
        get { travel }
        set { travel = newValue }
    }

    func effectValue(size: CGSize) -> ProjectionTransform {
        let settle = 1 - (travel - travel.rounded(.down))
        return ProjectionTransform(CGAffineTransform(translationX: 10 * settle * sin(travel * .pi * 6), y: 0))
    }
}

/// Settings' Passcode section: change it, and Face ID or Touch ID instead of typing it.
struct PasscodeSection: View {
    @EnvironmentObject private var model: AppModel
    @State private var biometricOn = SharedStore.shared.biometricUnlock
    private let bio = Biometrics.kind

    var body: some View {
        Section {
            Button { model.changePasscode() } label: { SettingsRow(symbol: "lock.fill", title: "Change Passcode") }
            if let bio {
                Toggle(isOn: $biometricOn) { SettingsRow(symbol: bio.symbol, title: "Unlock with \(bio.name)") }
                    .onChange(of: biometricOn) { on in
                        guard on != SharedStore.shared.biometricUnlock else { return }
                        guard on else { SharedStore.shared.biometricUnlock = false; return }
                        Task {
                            if await Biometrics.ask(reason: "Turn on \(bio.name) for ReThink") { SharedStore.shared.biometricUnlock = true }
                            else { biometricOn = false }
                        }
                    }
            }
        } header: {
            Text("Passcode")
        }
    }
}
