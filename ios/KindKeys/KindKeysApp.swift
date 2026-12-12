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
        let args = ProcessInfo.processInfo.arguments
        if let i = args.firstIndex(of: "-server"), i + 1 < args.count { SharedStore.shared.serverURL = args[i + 1] }
        else { SharedStore.shared.useBuiltInServer() }
        if args.contains("-resetForTests") { SharedStore.shared.clear() }
        BackgroundRefresh.register()
    }

    var body: some Scene {
        WindowGroup {
            RootView()
                .environmentObject(model)
                .tint(.accent)
                .toggleStyle(InkSwitchStyle())
                .onOpenURL { model.open($0) }
                .onReceive(NotificationCenter.default.publisher(for: .rethinkUnlinked)) { _ in model.role = nil }
        }
        .onChange(of: phase) { newPhase in
            switch newPhase {
            case .active: model.becameActive()
            case .background: BackgroundRefresh.schedule()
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

    // A parent's view of the family.
    @Published var family: FamilyReply?
    @Published var alerts: [AlertItem] = []
    @Published var requests: [RequestItem] = []
    @Published var loadError: String?

    init() {
        role = store.role
    }

    var api: Api { store.api }
    var token: String? { store.parentToken }

    func setRole(_ newRole: String?) {
        store.role = newRole
        role = newRole
    }

    func open(_ url: URL) {
        guard url.scheme == "rethink", url.host == "link" else { return }
        if role == nil { pendingLinkURL = url }
    }

    func openSettings() {
        if let url = URL(string: UIApplication.openSettingsURLString) { UIApplication.shared.open(url) }
    }

    func becameActive() {
        activations += 1
        if store.isLinkedChild {
            Task { await ChildSync.shared.run() }
        } else if role == "parent" {
            Task { await refreshAll() }
        }
    }

    // MARK: Parent

    func signedIn(token: String) {
        store.parentToken = token
        setRole("parent")
        Task {
            await refreshAll()
            await askForNotifications()
        }
    }

    func askForNotifications() async {
        let granted = (try? await UNUserNotificationCenter.current().requestAuthorization(options: [.alert, .sound, .badge])) ?? false
        store.parentNotifications = granted
        if granted { await ParentFeed.check() }
    }

    func refreshAll() async {
        await refreshFamily()
        await refreshAlerts()
        await refreshRequests()
    }

    func refreshFamily() async {
        guard let token else { return }
        do {
            family = try await api.get("/v1/family", token: token)
            loadError = nil
        } catch let e as ApiError where e.status == 401 {
            signOut()
        } catch {
            loadError = error.localizedDescription
        }
    }

    func refreshAlerts() async {
        guard let token else { return }
        struct Reply: Codable { let alerts: [AlertItem] }
        if let r: Reply = try? await api.get("/v1/alerts?limit=200", token: token) { alerts = r.alerts }
    }

    func refreshRequests() async {
        guard let token else { return }
        struct Reply: Codable { let requests: [RequestItem] }
        if let r: Reply = try? await api.get("/v1/requests", token: token) { requests = r.requests }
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

    func deleteAlert(_ a: AlertItem) async {
        guard let token else { return }
        alerts.removeAll { $0.id == a.id }
        try? await api.call("DELETE", "/v1/alerts/\(a.id)", token: token)
    }

    func signOut() {
        if let token { let api = self.api; Task { try? await api.call("POST", "/v1/auth/signout", token: token) } }
        store.clear()
        PhotoCache.clear()
        family = nil
        alerts = []
        requests = []
        role = nil
    }

    // MARK: Child

    /// Unlinks this iPhone with an unlink code from the parent's phone or computer. Without the right code the
    /// server refuses, so a child can't just switch ReThink off. Call forgetLink() afterwards.
    func unlinkChild(code: String) async throws {
        guard let token = store.deviceToken else { return }
        try await api.call("POST", "/v1/device/unlink", token: token, json: ["code": code])
    }

    func forgetLink() {
        store.clear()
        role = nil
    }
}

struct RootView: View {
    @EnvironmentObject private var model: AppModel

    var body: some View {
        if ProcessInfo.processInfo.arguments.contains("-keyboardGallery") {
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
