import SwiftUI
import UIKit

@main
struct KindKeysApp: App {
    @StateObject private var model = AppModel()
    @Environment(\.scenePhase) private var phase

    init() {
        ParentRefresh.register()
    }

    var body: some Scene {
        WindowGroup {
            RootView()
                .environmentObject(model)
                .tint(Color(red: 0.184, green: 0.435, blue: 0.369))
        }
        .onChange(of: phase) { newPhase in
            switch newPhase {
            case .active: model.becameActive()
            case .background: ParentRefresh.schedule()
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

    init() {
        role = store.role
    }

    var api: Api { Api(store.serverURL) }

    func setRole(_ newRole: String?) {
        store.role = newRole
        role = newRole
    }

    func becameActive() {
        activations += 1
        let store = self.store
        guard store.isLinkedChild, let token = store.deviceToken else { return }
        var status: [String: Any] = [
            "full_access": store.keyboardUsedAt != nil,
            "app_version": Bundle.main.object(forInfoDictionaryKey: "CFBundleShortVersionString") as? String ?? "",
            "ios": UIDevice.current.systemVersion,
        ]
        if let used = store.keyboardUsedAt { status["keyboard_used_at"] = ISOTime.string(used) }
        let server = store.serverURL
        Task {
            await store.flushQueue()
            try? await Api(server).heartbeat(token: token, status: status)
        }
    }

    func unlinkChild() async {
        if let token = store.deviceToken {
            _ = try? await api.postAlert(token: token, alert: [
                "client_id": UUID().uuidString,
                "level": "info",
                "score": 0,
                "reason": "unlinked",
                "message": "ReThink was unlinked on this iPhone.",
                "app_package": "",
                "app_name": "ReThink",
                "recipient": "",
                "occurred_at": ISOTime.now(),
            ])
        }
        store.clear()
        role = nil
    }

    func signOut() {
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
            home
        }
    }

    @ViewBuilder private var home: some View {
        switch model.role {
        case "child": ChildHomeView()
        case "parent": ParentHomeView()
        default: WelcomeView()
        }
    }
}
