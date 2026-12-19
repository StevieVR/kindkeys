import AVFoundation
import SwiftUI

// MARK: - Linking this iPhone to a parent

struct ChildIntroView: View {
    @EnvironmentObject private var model: AppModel
    @State private var agreed = false
    @State private var scanning = false

    var body: some View {
        ScrollView {
            VStack(spacing: 28) {
                PageHeader(symbol: "iphone.gen3.radiowaves.left.and.right",
                           title: "Link to Your Parent",
                           text: "Your parent shows a code on their phone in ReThink: Family › your name › Add Phone.")
                    .padding(.top, 30)
                VStack(alignment: .leading, spacing: 18) {
                    FeatureRow(symbol: "keyboard", title: "ReThink Keyboard",
                               text: "Checks what you type on this iPhone. If a message looks hurtful, it asks “Are you sure?”.")
                    FeatureRow(symbol: "person.2.wave.2", title: "What your parent sees",
                               text: "Messages you send even though ReThink warned you, and messages that suggest you're struggling, so they can help. Nothing else you type leaves this iPhone.")
                    FeatureRow(symbol: "location", title: "Location, if your parent turns it on",
                               text: "iOS will ask you first, and you'll see it in Settings.")
                    FeatureRow(symbol: "sos", title: "SOS, any time",
                               text: "One tap in ReThink tells your parents you need help.")
                }
            }
            .padding(.horizontal, 24)
            .padding(.bottom, 16)
        }
        .bottomButtons {
            VStack(spacing: 12) {
                // Right above the buttons it unlocks, so it's never hidden under them.
                Toggle("I know about ReThink and what it shares", isOn: $agreed)
                    .padding(.horizontal, 16)
                    .padding(.vertical, 12)
                    .glassCard(radius: 20)
                    .accessibilityIdentifier("child.agree")
                Button { scanning = true } label: { WideLabel("Scan Code", symbol: "qrcode.viewfinder") }
                    .prominentButton()
                    .disabled(!agreed)
                    .accessibilityIdentifier("child.scan")
                NavigationLink { CodeEntryView() } label: { WideLabel("Enter Code Instead") }
                    .glassButton()
                    .disabled(!agreed)
                    .accessibilityIdentifier("child.enterCode")
            }
            .padding(.horizontal, 24)
            .padding(.vertical, 12)
        }
        .navigationBarTitleDisplayMode(.inline)
        .sheet(isPresented: $scanning) {
            QRScannerSheet { url in
                scanning = false
                model.pendingLinkURL = url
            }
        }
        .navigationDestination(item: $model.pendingLinkURL) { url in ClaimView(source: .url(url)) }
    }
}

/// Six boxes for a 6-digit code, like Apple's verification codes. complete runs when the sixth digit is typed.
/// With dissolving, the digits blur and fade away (a wrong code going).
struct CodeBoxes: View {
    @Binding var code: String
    var focused: FocusState<Bool>.Binding
    var dissolving = false
    var identifier = "child.code"
    let complete: (String) -> Void

    var body: some View {
        ZStack {
            TextField("", text: $code)
                .keyboardType(.numberPad)
                .textContentType(.oneTimeCode)
                .focused(focused)
                .opacity(0.02)
                .accessibilityIdentifier(identifier)
                .onChange(of: code) { new in
                    let clean = String(new.filter(\.isNumber).prefix(6))
                    if clean != code { code = clean; return }
                    if clean.count == 6 { complete(clean) }
                }
            HStack(spacing: 10) {
                ForEach(0..<6, id: \.self) { i in
                    let chars = Array(code)
                    Text(i < chars.count ? String(chars[i]) : "")
                        .font(.title.monospacedDigit().weight(.semibold))
                        .blur(radius: dissolving ? 5 : 0)
                        .scaleEffect(dissolving ? 1.25 : 1)
                        .opacity(dissolving ? 0 : 1)
                        .frame(width: 46, height: 58)
                        .glassCard(radius: 14)
                        .overlay(RoundedRectangle(cornerRadius: 14, style: .continuous)
                            .stroke(i == chars.count && focused.wrappedValue ? Color.ink : .clear, lineWidth: 2))
                }
            }
            .animation(.snappy(duration: 0.2), value: code)
            .allowsHitTesting(false)
        }
        .onTapGesture { focused.wrappedValue = true }
    }
}

/// The 6-digit code, in boxes like Apple's verification codes.
struct CodeEntryView: View {
    @State private var code = ""
    @State private var go = false
    @FocusState private var focused: Bool

    var body: some View {
        VStack(spacing: 28) {
            PageHeader(symbol: "number", title: "Enter Code",
                       text: "Type the 6-digit code shown on your parent's phone.")
            CodeBoxes(code: $code, focused: $focused) { _ in go = true }
            Spacer()
        }
        .padding(24)
        .onAppear { focused = true }
        .navigationBarTitleDisplayMode(.inline)
        .navigationDestination(isPresented: $go) { ClaimView(source: .code(code)) }
    }
}

/// Sends the code to the server, then waits for the parent to approve this iPhone.
struct ClaimView: View {
    enum Source: Hashable { case code(String), url(URL) }
    let source: Source
    @EnvironmentObject private var model: AppModel
    @State private var claim: ClaimReply?
    @State private var error: String?
    @State private var denied = false
    @State private var approved = false

    var body: some View {
        VStack(spacing: 24) {
            Spacer()
            if let error {
                PageHeader(symbol: "exclamationmark.triangle", title: "Couldn't Link", text: error)
            } else if approved {
                // A moment to see it worked, the tick bouncing in, before keyboard setup.
                PageHeader(symbol: "checkmark.circle.fill", title: "Approved",
                           text: "This iPhone is linked. Next, turn on ReThink Keyboard.")
                    .transition(.scale(scale: 0.9).combined(with: .opacity))
            } else if denied {
                PageHeader(symbol: "xmark.circle", title: "Not Approved",
                           text: "Your parent didn't approve this iPhone. Ask them for a new code.")
            } else if let claim {
                PageHeader(symbol: "hourglass", title: "Waiting for Approval",
                           text: "Ask \(claim.parents.first ?? "your parent") to approve “\(UIDevice.current.name)” on their phone. It's for \(claim.child.name ?? "you") in \(claim.family.name ?? "your family").")
                ProgressView().controlSize(.large).tint(Color(.systemGray))
                Text("Waiting for \(claim.parents.first ?? "your parent")…")
                    .font(.footnote.weight(.medium)).foregroundStyle(.secondary)
                    .shimmer()
            } else {
                ProgressView("Checking the code…").controlSize(.large).tint(Color(.systemGray))
            }
            Spacer()
        }
        .padding(24)
        .navigationBarTitleDisplayMode(.inline)
        .animation(.smooth, value: approved)
        .sensoryFeedback(.success, trigger: approved)
        .task { await run() }
    }

    private func run() async {
        let store = SharedStore.shared
        var body: [String: Any] = ["deviceName": UIDevice.current.name, "platform": "ios", "model": deviceModel(),
                                   "osVersion": "iOS " + UIDevice.current.systemVersion]
        switch source {
        case .code(let code): body["code"] = code
        case .url(let url):
            let items = URLComponents(url: url, resolvingAgainstBaseURL: false)?.queryItems ?? []
            let value = { (name: String) in items.first { $0.name == name }?.value }
            guard let secret = value("secret") else { error = "That isn't a ReThink code."; return }
            body["secret"] = secret // the link's own server is ignored: the app always uses ReThink's
        }
        do {
            let reply: ClaimReply = try await store.api.post("/v1/link/claim", token: nil, json: body)
            claim = reply
            store.familyName = reply.family.name
            while !Task.isCancelled {
                try await Task.sleep(nanoseconds: 2_000_000_000)
                let status: ClaimStatus = try await store.api.get("/v1/link/claim/\(reply.claimId)", token: reply.claimToken)
                switch status.status {
                case "approved":
                    guard let token = status.deviceToken else { return }
                    store.deviceToken = token
                    store.deviceName = status.device?.name
                    store.childName = status.child?.name ?? reply.child.name
                    store.childId = status.child?.id
                    approved = true
                    try? await Task.sleep(nanoseconds: 1_300_000_000)
                    model.setRole("child")
                    model.childNeedsSetup = true
                    Task { await ChildSync.shared.run() }
                    return
                case "denied": denied = true; return
                case "expired": error = "The code ran out before your parent approved it. Ask them for a new one."; return
                default: continue
                }
            }
        } catch {
            self.error = error.localizedDescription
        }
    }
}

func deviceModel() -> String {
    var info = utsname()
    uname(&info)
    let id = withUnsafePointer(to: &info.machine) { $0.withMemoryRebound(to: CChar.self, capacity: 1) { String(cString: $0) } }
    return id.hasPrefix("x86") || id.hasPrefix("arm64") ? "iPhone (Simulator)" : id
}

/// Scans the QR code on the parent's phone.
struct QRScannerSheet: View {
    let found: (URL) -> Void
    @Environment(\.dismiss) private var dismiss
    @State private var denied = false

    var body: some View {
        NavigationStack {
            ZStack {
                if denied || AVCaptureDevice.default(for: .video) == nil {
                    ContentUnavailableView("Camera Not Available", systemImage: "camera",
                                           description: Text("Use “Enter Code Instead”, or allow ReThink to use the camera in Settings."))
                } else {
                    QRScanner(found: found).ignoresSafeArea()
                    RoundedRectangle(cornerRadius: 28, style: .continuous)
                        .stroke(.white.opacity(0.9), lineWidth: 4)
                        .frame(width: 250, height: 250)
                }
            }
            .navigationTitle("Scan Code")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar { ToolbarItem(placement: .cancellationAction) { Button("Cancel") { dismiss() }.tint(Color.ink) } }
            .task {
                if AVCaptureDevice.authorizationStatus(for: .video) == .notDetermined {
                    denied = !(await AVCaptureDevice.requestAccess(for: .video))
                } else {
                    denied = AVCaptureDevice.authorizationStatus(for: .video) != .authorized
                }
            }
        }
    }
}

struct QRScanner: UIViewControllerRepresentable {
    let found: (URL) -> Void

    func makeUIViewController(context: Context) -> ScannerController {
        let c = ScannerController()
        c.found = found
        return c
    }
    func updateUIViewController(_ c: ScannerController, context: Context) {}

    final class ScannerController: UIViewController, AVCaptureMetadataOutputObjectsDelegate {
        var found: ((URL) -> Void)?
        private let session = AVCaptureSession()
        private var done = false

        override func viewDidLoad() {
            super.viewDidLoad()
            guard let camera = AVCaptureDevice.default(for: .video), let input = try? AVCaptureDeviceInput(device: camera),
                  session.canAddInput(input) else { return }
            session.addInput(input)
            let output = AVCaptureMetadataOutput()
            guard session.canAddOutput(output) else { return }
            session.addOutput(output)
            output.setMetadataObjectsDelegate(self, queue: .main)
            output.metadataObjectTypes = [.qr]
            let preview = AVCaptureVideoPreviewLayer(session: session)
            preview.videoGravity = .resizeAspectFill
            preview.frame = view.bounds
            view.layer.addSublayer(preview)
            DispatchQueue.global(qos: .userInitiated).async { [session] in session.startRunning() }
        }

        override func viewDidLayoutSubviews() {
            super.viewDidLayoutSubviews()
            view.layer.sublayers?.first?.frame = view.bounds
        }

        override func viewWillDisappear(_ animated: Bool) {
            super.viewWillDisappear(animated)
            session.stopRunning()
        }

        func metadataOutput(_ output: AVCaptureMetadataOutput, didOutput objects: [AVMetadataObject], from connection: AVCaptureConnection) {
            guard !done, let text = (objects.first as? AVMetadataMachineReadableCodeObject)?.stringValue,
                  let url = URL(string: text), url.scheme == "rethink" else { return }
            done = true
            UINotificationFeedbackGenerator().notificationOccurred(.success)
            found?(url)
        }
    }
}

// MARK: - After linking: turning the keyboard on

/// Whether the ReThink keyboard has opened with Full Access. The keyboard runs in another process: it
/// posts a Darwin notification after writing the shared flag, and the app also looks again whenever a
/// keyboard appears over it or it comes back to the front, so the tick shows as soon as ReThink opens.
final class KeyboardStatus: ObservableObject {
    static let shared = KeyboardStatus()
    @Published private(set) var on = SharedStore.shared.keyboardUsedAt != nil

    private init() {
        CFNotificationCenterAddObserver(CFNotificationCenterGetDarwinNotifyCenter(), nil, { _, _, _, _, _ in
            DispatchQueue.main.async { KeyboardStatus.shared.refresh() }
        }, SharedStore.keyboardOpenedNotice as CFString, nil, .deliverImmediately)
        for name in [UIResponder.keyboardDidShowNotification, UIApplication.didBecomeActiveNotification] {
            NotificationCenter.default.addObserver(forName: name, object: nil, queue: .main) { _ in
                KeyboardStatus.shared.refresh()
            }
        }
    }

    func refresh() {
        guard !on else { return }
        if SharedStore.shared.keyboardUsedAt != nil { withAnimation(.snappy) { on = true }; return }
        // Another process's write can take a moment to reach this one.
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.6) {
            guard !self.on, SharedStore.shared.keyboardUsedAt != nil else { return }
            withAnimation(.snappy) { self.on = true }
        }
    }
}

struct KeyboardSetupView: View {
    @EnvironmentObject private var model: AppModel
    @ObservedObject private var keyboard = KeyboardStatus.shared
    var finish: (() -> Void)?

    var body: some View {
        let added = keyboard.on
        List {
            Section {
                PageHeader(symbol: "keyboard.badge.ellipsis", title: "Turn On ReThink Keyboard",
                           text: "Two switches in Settings, then ReThink checks messages in every app.")
                    .listRowBackground(Color.clear)
            }
            Section {
                step(1, "Open Settings › General › Keyboard › Keyboards, tap Add New Keyboard and choose ReThink.")
                step(2, "Tap ReThink in that list and turn on Allow Full Access, so it can tell your parent.")
                step(3, "In any app, hold the globe key and choose ReThink.")
            } footer: {
                Text("ReThink never shares what you type unless a message is flagged.")
            }
            Section {
                Button { model.openSettings() } label: { Label("Open Settings", systemImage: "gear") }
                    .accessibilityIdentifier("setup.openSettings")
            } footer: {
                if added { Label("ReThink Keyboard is on.", systemImage: "checkmark.circle.fill").foregroundStyle(Color.ink) }
            }
            if let finish {
                Section {
                    Button(action: finish) { WideLabel(added ? "Done" : "I'll Do It Later") }
                        .prominentButton()
                        .listRowBackground(Color.clear)
                        .listRowInsets(EdgeInsets())
                        .accessibilityIdentifier("setup.done")
                }
            }
        }
        .navigationTitle("Keyboard")
        .navigationBarTitleDisplayMode(.inline)
        .id(model.activations)
    }

    private func step(_ n: Int, _ text: String) -> some View {
        HStack(alignment: .top, spacing: 14) {
            Text("\(n)")
                .font(.subheadline.weight(.bold))
                .foregroundStyle(Color.onInk)
                .frame(width: 26, height: 26)
                .background(Circle().fill(Color.ink))
            Text(text)
        }
        .padding(.vertical, 2)
    }
}

// MARK: - The child's home

struct ChildHomeView: View {
    @EnvironmentObject private var model: AppModel
    @ObservedObject private var keyboard = KeyboardStatus.shared
    @State private var unlinking = false
    @State private var asking: AskKind?
    @State private var confirmSOS = false
    @State private var sosSent = false
    @State private var sosError: String?
    @State private var editingProfile = false
    @State private var asked = false
    @State private var photosAllowed = PhotoCheck.allowed
    @Environment(\.openURL) private var openURL
    @Environment(\.scenePhase) private var phase
    enum AskKind: String, Identifiable { case time, site; var id: String { rawValue } }

    var body: some View {
        let store = SharedStore.shared
        let policy = store.policy
        NavigationStack {
            List {
                Section {
                    // Their name and picture: they can ask to change them, if their parent lets them ask for things.
                    let canAsk = policy?.phone?.requests ?? true
                    Button { editingProfile = true } label: {
                        HStack(spacing: 14) {
                            Avatar(name: store.childName ?? "?", size: 56, photo: store.childPhoto)
                            VStack(alignment: .leading, spacing: 2) {
                                Text(store.childName ?? "Linked").font(.title2.bold()).foregroundStyle(Color.primary)
                                Text("Linked to \(store.familyName ?? "your family")").foregroundStyle(Color.secondary) // grey: plain .secondary takes the button's blue
                            }
                            Spacer()
                            if canAsk { Image(systemName: "chevron.right").font(.footnote.weight(.semibold)).foregroundStyle(Color(uiColor: .tertiaryLabel)) }
                        }
                        .padding(.vertical, 4)
                        .contentShape(Rectangle())
                    }
                    .disabled(!canAsk)
                    .accessibilityHint(canAsk ? "Ask your parent to change your name or picture" : "")
                } footer: {
                    if asked { Text("You asked your parent to change your name or picture.") }
                }
                if policy?.phone?.sos ?? true { Section {
                    Button(role: .destructive) { confirmSOS = true } label: {
                        Label { Text("SOS").font(.headline).foregroundStyle(.red) } icon: { Image(systemName: "sos.circle.fill").foregroundStyle(.red) }
                    }
                    .accessibilityIdentifier("child.sos")
                } footer: {
                    Text("Tells your parents where you are. In an emergency, call 112 or 999.")
                } }
                if policy?.keyboard.photos ?? false, !photosAllowed {
                    Section {
                        Button { Task { await allowPhotos() } } label: { SettingsRow(symbol: "photo.fill", title: "Allow Photo Checks") }
                            .accessibilityIdentifier("child.allowPhotos")
                    } footer: {
                        Text("Your parent turned on photo checks. ReThink checks new pictures here, on this iPhone, and tells your parent only if one may show nudity. Pictures never leave this iPhone. Choose “Allow Full Access”.")
                    }
                }
                Section("ReThink Keyboard") {
                    statusRow("Keyboard turned on", ok: keyboard.on)
                    NavigationLink { KeyboardSetupView() } label: { Text("Keyboard Setup") }
                }
                if let policy {
                    Section {
                        if policy.screenTime.downtime.enabled {
                            SettingsRow(symbol: "moon.fill", title: "Downtime",
                                        value: "\(policy.screenTime.downtime.start)–\(policy.screenTime.downtime.end)")
                        }
                        if policy.screenTime.enabled, let m = policy.screenTime.dailyMinutes[Calendar.current.component(.weekday, from: Date()) - 1] {
                            SettingsRow(symbol: "hourglass", title: "Today's Limit", value: minutesText(m))
                        }
                        SettingsRow(symbol: "location.fill", title: "Location Sharing",
                                    value: policy.location.enabled ? "On" : "Off")
                        if policy.keyboard.photos ?? false {
                            SettingsRow(symbol: "photo.fill", title: "New Pictures Checked", value: "On")
                        }
                        SettingsRow(symbol: "exclamationmark.bubble.fill", title: "Message Warnings",
                                    value: policy.keyboard.warn ?? true ? "On" : "Off")
                        SettingsRow(symbol: "bell.fill", title: "Parent Told About Flagged Messages",
                                    value: policy.keyboard.alerts ? "Yes" : "No")
                    } header: {
                        Text("Your Family's Rules")
                    }
                }
                if policy?.phone?.requests ?? true {
                    Section("Ask Your Parent") {
                        Button { asking = .time } label: { SettingsRow(symbol: "hourglass.badge.plus", title: "Ask for More Time") }
                        Button { asking = .site } label: { SettingsRow(symbol: "safari.fill", title: "Ask to Visit a Website") }
                    }
                }
                PasscodeSection()
                Section {
                    Button("Unlink This iPhone", role: .destructive) { unlinking = true }
                }
            }
            .navigationTitle("ReThink")
            .refreshable { await ChildSync.shared.run(force: true) }
            .onChange(of: phase) { p in if p == .active { photosAllowed = PhotoCheck.allowed } }
            .sheet(item: $asking) { kind in AskView(kind: kind) }
            .navigationDestination(isPresented: $editingProfile) {
                ProfileEditor(title: "Your Profile", name: store.childName ?? "", photo: store.childPhoto, maxName: 40,
                              footer: "Your parent will be asked.", saveLabel: "Ask", pushed: true) { c in
                    try await askForProfile(c)
                    withAnimation(.smooth) { asked = true }
                }
            }
            .sheet(isPresented: $unlinking) { UnlinkView() }
            .confirmationDialog("Send SOS?", isPresented: $confirmSOS, titleVisibility: .visible) {
                Button("Send SOS", role: .destructive) { Task { await sendSOS() } }
                Button("Call 112") { if let url = URL(string: "tel://112") { openURL(url) } }
                Button("Cancel", role: .cancel) {}
            } message: {
                Text("Your parents will be told right away, with where this iPhone is. If you're in danger, call 112 or 999 too.")
            }
            .alert("SOS Sent", isPresented: $sosSent) {
                Button("OK") {}
            } message: {
                Text("Your parents have been told. If you're in danger, call 112 or 999.")
            }
            .alert("Couldn't Send SOS", isPresented: Binding(get: { sosError != nil }, set: { if !$0 { sosError = nil } })) {
                Button("OK") {}
            } message: {
                Text((sosError ?? "") + " Call your parent, or 112 or 999 if you're in danger.")
            }
            .id(model.activations)
        }
    }

    @MainActor private func sendSOS() async {
        let store = SharedStore.shared
        guard let token = store.deviceToken else { return }
        var body: [String: Any] = [:]
        if let l = ChildSync.shared.lastKnown, l.horizontalAccuracy >= 0 {
            body = ["lat": l.coordinate.latitude, "lon": l.coordinate.longitude, "accuracy": l.horizontalAccuracy]
        }
        do {
            try await store.api.call("POST", "/v1/device/sos", token: token, json: body)
            UINotificationFeedbackGenerator().notificationOccurred(.success)
            sosSent = true
            ChildSync.shared.locateNow()
        } catch {
            sosError = error.localizedDescription
        }
    }

    private func statusRow(_ title: String, ok: Bool) -> some View {
        HStack {
            Text(title)
            Spacer()
            Image(systemName: ok ? "checkmark.circle.fill" : "exclamationmark.circle.fill")
                .foregroundStyle(ok ? Color.ink : Color.red)
                .contentTransition(.symbolEffect(.replace))
        }
    }
}

/// Unlinking this iPhone: only with an unlink code from the parent's phone or computer, so ReThink can't just
/// be switched off. A wrong code shakes and fades away; the right one shows a tick, then the welcome screen.
extension ChildHomeView {
    /// Asks iOS for photo access the first time; after that, iOS only lets the child change it in Settings.
    func allowPhotos() async {
        if PhotoCheck.undecided {
            await PhotoCheck.ask()
            photosAllowed = PhotoCheck.allowed
            await ChildSync.shared.run(force: true)
        } else if let url = URL(string: UIApplication.openSettingsURLString) {
            openURL(url)
        }
    }
}

struct UnlinkView: View {
    @EnvironmentObject private var model: AppModel
    @Environment(\.dismiss) private var dismiss
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @State private var code = ""
    @State private var error: String?
    @State private var busy = false
    @State private var dissolving = false
    @State private var shakes = 0
    @State private var done = false
    @FocusState private var focused: Bool

    var body: some View {
        let name = SharedStore.shared.childName.map { "\($0)'s" } ?? "your"
        NavigationStack {
            VStack(spacing: 24) {
                if done {
                    PageHeader(symbol: "checkmark.circle.fill", title: "Unlinked", text: "This iPhone is no longer linked to your family.")
                        .transition(.scale(scale: 0.9).combined(with: .opacity))
                } else {
                    Text("Ask your parent for an unlink code. They'll find it in ReThink on their phone or computer, on \(name) page under Phones.")
                        .foregroundStyle(.secondary)
                        .multilineTextAlignment(.center)
                    CodeBoxes(code: $code, focused: $focused, dissolving: dissolving, identifier: "child.unlinkCode") { c in
                        Task { await unlink(c) }
                    }
                    .keyframeAnimator(initialValue: 0.0, trigger: shakes) { content, x in
                        content.offset(x: x)
                    } keyframes: { _ in
                        KeyframeTrack {
                            CubicKeyframe(-10, duration: 0.07)
                            CubicKeyframe(9, duration: 0.07)
                            CubicKeyframe(-6, duration: 0.07)
                            CubicKeyframe(3, duration: 0.07)
                            CubicKeyframe(0, duration: 0.08)
                        }
                    }
                    if busy { ProgressView().tint(Color(.systemGray)) }
                    ErrorText(message: error)
                        .contentTransition(.opacity)
                }
                Spacer()
            }
            .padding(24)
            .animation(.smooth, value: done)
            .animation(.smooth, value: error)
            .sensoryFeedback(.error, trigger: shakes)
            .sensoryFeedback(.success, trigger: done)
            .navigationTitle("Unlink This iPhone")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                if !done { ToolbarItem(placement: .cancellationAction) { Button("Cancel") { dismiss() }.tint(Color.ink) } }
            }
            .onAppear { focused = true }
        }
        .presentationDetents([.medium, .large])
        .interactiveDismissDisabled(busy || done)
    }

    private func unlink(_ c: String) async {
        busy = true
        defer { busy = false }
        do {
            try await model.unlinkChild(code: c)
            focused = false
            done = true
            try? await Task.sleep(nanoseconds: 1_400_000_000)
            model.forgetLink()
        } catch {
            self.error = error.localizedDescription
            if !reduceMotion { shakes += 1 }
            // The wrong code blurs away, ready for another try.
            withAnimation(.easeIn(duration: 0.22)) { dissolving = true }
            try? await Task.sleep(nanoseconds: 260_000_000)
            code = ""
            dissolving = false
        }
    }
}

/// Asking a parent for more time or a website.
struct AskView: View {
    let kind: ChildHomeView.AskKind
    @Environment(\.dismiss) private var dismiss
    @State private var minutes = 15
    @State private var site = ""
    @State private var note = ""
    @State private var sent = false
    @State private var error: String?

    var body: some View {
        NavigationStack {
            Form {
                if kind == .time {
                    Section {
                        // How much, large, changing as the ruler moves; 5 minutes to 2 hours.
                        VStack(spacing: 8) {
                            Text(minutesText(minutes))
                                .font(.system(size: 44, weight: .semibold, design: .rounded))
                                .monospacedDigit()
                                .contentTransition(.numericText())
                                .animation(.snappy, value: minutes)
                                .frame(maxWidth: .infinity)
                                .accessibilityHidden(true)
                            TimeRuler(title: "Extra Time", values: minuteSteps(5, 120, by: 5),
                                      picked: Binding(get: { minutes }, set: { if let m = $0 { minutes = m } }))
                        }
                        .padding(.vertical, 6)
                    }
                } else {
                    TextField("Website (e.g. wikipedia.org)", text: $site)
                        .keyboardType(.URL).textInputAutocapitalization(.never).autocorrectionDisabled()
                }
                Section {
                    TextField("Why? (optional)", text: $note, axis: .vertical)
                } footer: {
                    if sent {
                        Label("Sent. You'll see the answer when your parent replies.", systemImage: "checkmark.circle.fill")
                            .foregroundStyle(Color.ink)
                            .symbolEffect(.bounce, value: sent)
                            .transition(.opacity.combined(with: .move(edge: .top)))
                    }
                    ErrorText(message: error)
                }
            }
            .animation(.smooth, value: sent)
            .sensoryFeedback(.success, trigger: sent)
            .navigationTitle(kind == .time ? "More Time" : "Website")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) { Button(sent ? "Done" : "Cancel") { dismiss() }.tint(Color.ink) }
                ToolbarItem(placement: .confirmationAction) {
                    Button("Send") { Task { await send() } }.disabled(sent || (kind == .site && !site.contains(".")))
                }
            }
        }
        .presentationDetents([.medium, .large])
    }

    private func send() async {
        let store = SharedStore.shared
        guard let token = store.deviceToken else { return }
        let detail: [String: Any] = kind == .time ? ["minutes": minutes] : ["host": site]
        do {
            try await store.api.call("POST", "/v1/device/requests", token: token,
                                     json: ["kind": kind.rawValue, "detail": detail, "note": note])
            sent = true
        } catch {
            self.error = error.localizedDescription
        }
    }
}
