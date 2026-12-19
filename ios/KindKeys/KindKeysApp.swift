import Combine
import SwiftUI
import UIKit
import UserNotifications

@main
struct KindKeysApp: App {
    @StateObject private var model = AppModel()
    @Environment(\.scenePhase) private var phase

    init() {
        // UI tests can point the app at a test server: -server http://127.0.0.1:8787. Otherwise it always uses
        // the server built into the app (a server saved by an older version is forgotten).
        if let server = TestSwitches.value("-server") { SharedStore.shared.serverURL = server }
        else { SharedStore.shared.useBuiltInServer() }
        SharedStore.shared.forgetKeychainFromEarlierInstall()
        if TestSwitches.has("-resetForTests") {
            SharedStore.shared.clear()
            UserDefaults.standard.removeObject(forKey: Appearance.key) // a test's Dark doesn't carry into the next
        }
        BackgroundRefresh.register()
        RobotCheckSheet.register()
        UNUserNotificationCenter.current().delegate = ForegroundNotifications.shared
    }

    var body: some Scene {
        WindowGroup {
            RootView()
                .coveredWhileLocked()
                .environmentObject(model)
                .tint(.accent)
                .toggleStyle(InkSwitchStyle())
                .onOpenURL { model.open($0) }
                .onAppear { Appearance.apply() } // light or dark, as chosen in Settings
                .onReceive(NotificationCenter.default.publisher(for: .rethinkUnlinked)) { _ in
                    model.role = nil
                    LockWindow.shared.hide(animated: false)
                }
        }
        .onChange(of: phase) { newPhase in
            switch newPhase {
            case .active: model.becameActive()
            case .background:
                model.wentToBackground()
                BackgroundRefresh.schedule()
            default: break
            }
        }
    }
}

@MainActor
final class AppModel: ObservableObject {
    let store = SharedStore.shared
    @Published var role: String?
    /// Bumped when the app comes back to the front, so screens re-read the shared settings.
    @Published var activations = 0
    /// A rethink://link address opened from the Camera app or scanned in ReThink.
    @Published var pendingLinkURL: URL?
    /// Shows the keyboard setup steps once, right after linking.
    @Published var childNeedsSetup = false
    /// Locked until the passcode, Face ID or Touch ID opens it: it is when ReThink starts, and when it comes back
    /// after being left for a while.
    @Published var locked = true
    /// How long ReThink may be left before it asks again: a moment, or longer when it sent the person to Settings.
    var allowAway: TimeInterval = 30
    private var leftAt: Date?
    /// A new parent is asked about notifications once they've created their passcode, not over it.
    private var notificationsAfterPasscode = false

    /// The parent's tab: search can take them to Settings.
    enum ParentTab: Hashable { case family, map, alerts, settings }
    @Published var parentTab = ParentTab.family

    // A parent's view of the family.
    @Published var family: FamilyReply?
    @Published var alerts: [AlertItem] = []
    @Published var requests: [RequestItem] = []
    @Published var loadError: String?

    /// Alerts no parent has opened yet (the "info" ones, such as a phone not checking in, aside).
    var newAlerts: Int { alerts.filter { $0.seen != true && !$0.isInfo }.count }

    init() {
        role = store.role
    }

    var api: Api { store.api }
    var token: String? { store.parentToken }

    func setRole(_ newRole: String?) {
        store.role = newRole
        role = newRole
        updateLock(animated: true)
    }

    func open(_ url: URL) {
        guard url.scheme == "rethink", url.host == "link" else { return }
        if role == nil { pendingLinkURL = url }
    }

    func openSettings() {
        allowAway = 300
        if let url = URL(string: UIApplication.openSettingsURLString) { UIApplication.shared.open(url) }
    }

    // MARK: Passcode

    /// Shows the passcode screen when ReThink is locked, or asks for a new passcode when there's none yet
    /// (every parent's and child's iPhone needs one); hides it otherwise.
    func updateLock(animated: Bool = false) {
        if TestSwitches.has("-keyboardGallery") { return }
        guard store.needsPasscode else { LockWindow.shared.hide(animated: false); return }
        if store.role == "parent" && store.passcodeFails >= Passcode.parentLimit { signOutForPasscode(); return }
        if !Passcode.isSet {
            // The account's passcode if it has one (made on another phone), else a new one.
            LockWindow.shared.show(PasscodeSync.waiting ? .adopt : .create, model: self, animated: animated)
        } else if locked {
            LockWindow.shared.show(.unlock, model: self, animated: false)
        } else if LockWindow.shared.kind == .cover || LockWindow.shared.kind == .unlock {
            LockWindow.shared.hide(animated: false)
        }
    }

    /// Leaving ReThink: what's on screen is covered at once, so the app switcher doesn't show it.
    func wentToBackground() {
        leftAt = Date()
        guard store.needsPasscode, Passcode.isSet else { return }
        if LockWindow.shared.kind == .change { LockWindow.shared.hide(animated: false) }
        if LockWindow.shared.kind == nil { LockWindow.shared.show(.cover, model: self, animated: false) }
    }

    func unlocked() {
        locked = false
        LockWindow.shared.hide(animated: true)
    }

    func passcodeCreated() {
        locked = false
        LockWindow.shared.hide(animated: true)
        if notificationsAfterPasscode {
            notificationsAfterPasscode = false
            Task { await askForNotifications() }
        }
    }

    func changePasscode() { LockWindow.shared.show(.change, model: self, animated: true) }
    func closePasscode() { LockWindow.shared.hide(animated: true) }

    /// A parent who forgot their passcode, or got it wrong too often: signed out, to sign in again.
    func signOutForPasscode() {
        LockWindow.shared.hide(animated: false)
        signOut()
    }

    func becameActive() {
        // Unlinked while ReThink was away (ReThink Keyboard heard it from the server): back to the start.
        if role == "child" && !store.isLinkedChild {
            role = nil
            LockWindow.shared.hide(animated: false)
            return
        }
        if let leftAt, Date().timeIntervalSince(leftAt) > allowAway { locked = true }
        leftAt = nil
        allowAway = 30
        updateLock()
        activations += 1
        if store.isLinkedChild {
            Task { await ChildSync.shared.run() }
        } else if role == "parent" {
            Task { await refreshAll() }
        }
    }

    // MARK: Parent

    func signedIn(token: String) async {
        store.parentToken = token
        locked = false
        // Whether the account has a passcode already, made on another phone: this one takes it rather than making one.
        struct MeReply: Codable { let me: Me }
        if let r: MeReply = try? await api.get("/v1/me", token: token) { PasscodeSync.heard(r.me.passcodeVersion) }
        // Creating a passcode for opening ReThink comes next (setRole shows it), then notifications.
        notificationsAfterPasscode = !Passcode.isSet
        setRole("parent")
        Task {
            await refreshAll()
            if !notificationsAfterPasscode { await askForNotifications() }
        }
    }

    func askForNotifications() async {
        let granted = (try? await UNUserNotificationCenter.current().requestAuthorization(options: [.alert, .sound, .badge])) ?? false
        store.parentNotifications = granted
        if granted { await ParentFeed.check() }
    }

    /// [animated]: a live update while the parent watches, so new alerts and requests slide into the lists and
    /// numbers roll to their new values, rather than appearing all at once.
    func refreshAll(animated: Bool = false) async {
        lastFull = Date()
        await refreshFamily(animated: animated)
        await refreshAlerts(animated: animated)
        await refreshRequests(animated: animated)
    }

    /// The family's pulse as last seen: a short fingerprint of what's changed (GET /v1/family/pulse).
    private var pulseSeen: String?
    private var lastFull = Date.distantPast

    /// While the app is open, every few seconds: has anything changed in the family (a new alert or request, a phone
    /// checking in with new screen time)? Then everything is fetched and shows up, moving into place. Once a minute
    /// it's all fetched anyway, for what the pulse doesn't cover (another parent reading or deleting an alert).
    func pulse() async {
        guard let token, family != nil else { return }
        struct Reply: Codable { let v: String }
        guard let r: Reply = try? await api.get("/v1/family/pulse", token: token) else { return }
        let changed = pulseSeen != nil && r.v != pulseSeen
        pulseSeen = r.v
        if changed || Date().timeIntervalSince(lastFull) > 60 { await refreshAll(animated: true) }
    }

    func refreshFamily(animated: Bool = false) async {
        guard let token else { return }
        do {
            let got: FamilyReply = try await api.get("/v1/family", token: token)
            // Only when something changed: setting it anew redraws every tab, which made scrolling stutter each minute.
            if got != family { withAnimation(animated ? .smooth : nil) { family = got } }
            prefetchChildPages(got.children)
            // For the greeting when ReThink is opened with Face ID or Touch ID.
            store.myName = got.me.name
            store.myPhoto = got.me.photo
            PasscodeSync.heard(got.me.passcodeVersion) // changed on another phone? It's checked with the server next time
            loadError = nil
        } catch let e as ApiError where e.status == 401 {
            signOut()
        } catch {
            loadError = error.localizedDescription
        }
    }

    func refreshAlerts(animated: Bool = false) async {
        guard let token else { return }
        struct Reply: Codable { let alerts: [AlertItem] }
        if let r: Reply = try? await api.get("/v1/alerts?limit=200", token: token) {
            if r.alerts != alerts { withAnimation(animated ? .smooth : nil) { alerts = r.alerts } }
        }
    }

    func refreshRequests(animated: Bool = false) async {
        guard let token else { return }
        struct Reply: Codable { let requests: [RequestItem] }
        if let r: Reply = try? await api.get("/v1/requests", token: token) {
            if r.requests != requests { withAnimation(animated ? .smooth : nil) { requests = r.requests } }
        }
    }

    /// Each child's page as last loaded, so it opens with everything already in place (then brings it up to date),
    /// rather than grey shapes, then the page, then the week's chart pushing it all down.
    struct ChildPage {
        var detail: ChildDetail
        var week: [UsageDay]
    }
    var childPages: [String: ChildPage] = [:]

    func loadChildPage(_ id: String) async throws -> ChildPage {
        guard let token else { throw CancellationError() }
        struct Week: Codable { let days: [UsageDay] }
        let api = self.api // fetched side by side, away from the main thread
        async let detail: ChildDetail = api.get("/v1/children/\(id)", token: token)
        async let week: Week? = try? api.get("/v1/children/\(id)/usage?days=7", token: token)
        let page = ChildPage(detail: try await detail, week: await week?.days ?? [])
        childPages[id] = page
        return page
    }

    /// Children whose page hasn't been loaded yet: loaded now, quietly, ready for when one is opened.
    private func prefetchChildPages(_ children: [Child]) {
        let missing = children.map(\.id).filter { childPages[$0] == nil }
        guard !missing.isEmpty else { return }
        Task { for id in missing { _ = try? await loadChildPage(id) } }
    }

    func decide(_ r: RequestItem, approve: Bool, minutes: Int? = nil) async {
        guard let token else { return }
        var body: [String: Any] = ["decision": approve ? "approve" : "deny"]
        if let minutes { body["minutes"] = minutes }
        try? await api.call("POST", "/v1/requests/\(r.id)", token: token, json: body)
        UINotificationFeedbackGenerator().notificationOccurred(.success)
        withAnimation(.smooth) { requests.removeAll { $0.id == r.id } } // its row slides away
        await refreshFamily()
    }

    /// Saves what a parent did with an alert: opened it, saved it, or said whether it helped (nil: no answer).
    /// Shown at once (the bookmark fills, the answer lights up), then saved; put back if saving fails.
    func reviewAlert(_ id: Int, _ body: [String: Any]) async {
        guard let token else { return }
        let before = alerts.first { $0.id == id }
        if let i = alerts.firstIndex(where: { $0.id == id }) {
            withAnimation(.smooth(duration: 0.3)) {
                if let saved = body["saved"] as? Bool { alerts[i].saved = saved }
                if let seen = body["seen"] as? Bool { alerts[i].seen = seen }
                if body.keys.contains("helpful") { alerts[i].helpful = body["helpful"] as? Bool }
            }
        }
        struct Reply: Codable { let alert: AlertItem }
        let r: Reply? = try? await api.post("/v1/alerts/\(id)", method: "PATCH", token: token, json: body)
        guard let i = alerts.firstIndex(where: { $0.id == id }) else { return }
        if let r { alerts[i] = r.alert }
        else if let before { withAnimation(.smooth(duration: 0.3)) { alerts[i] = before } }
    }

    /// An alert opened: it's no longer new, here at once and for the family's other parents.
    func markSeen(_ a: AlertItem) {
        guard a.seen != true, let i = alerts.firstIndex(where: { $0.id == a.id }) else { return }
        alerts[i].seen = true
        Task { await reviewAlert(a.id, ["seen": true]) }
    }

    func deleteAlert(_ a: AlertItem) async {
        guard let token else { return }
        alerts.removeAll { $0.id == a.id }
        try? await api.call("DELETE", "/v1/alerts/\(a.id)", token: token)
    }

    func signOut() {
        if let token { let api = self.api; Task { try? await api.call("POST", "/v1/auth/signout", token: token) } }
        store.clear()
        PasscodeSync.forget()
        PhotoCache.clear()
        family = nil
        childPages = [:]
        alerts = []
        requests = []
        role = nil
        LockWindow.shared.hide(animated: false)
    }

    // MARK: Child

    func forgetLink() {
        store.clear()
        role = nil
        LockWindow.shared.hide(animated: false)
    }
}

struct RootView: View {
    @EnvironmentObject private var model: AppModel

    var body: some View {
        if TestSwitches.has("-keyboardGallery") {
            KeyboardGalleryView()
        } else {
            switch model.role {
            case "child":
                if model.childNeedsSetup {
                    NavigationStack { KeyboardSetupView { model.childNeedsSetup = false } }
                } else {
                    ChildHomeView()
                }
            case "parent": ParentRootView()
            default: WelcomeView()
            }
        }
    }
}

/// While ReThink is locked, nothing of it shows under the passcode screen, even for a moment as it starts.
private struct LockedCover: ViewModifier {
    @EnvironmentObject private var model: AppModel

    func body(content: Content) -> some View {
        content
            .overlay {
                if model.locked && model.store.needsPasscode && !TestSwitches.has("-keyboardGallery") {
                    LockCover()
                }
            }
            .onAppear { model.updateLock() }
    }
}

extension View {
    func coveredWhileLocked() -> some View { modifier(LockedCover()) }
}
