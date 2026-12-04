import Foundation

/// Settings shared by the KindKeys app and the keyboard through an App Group.
/// (The keyboard can only read these after "Allow Full Access" is switched on.)
final class SharedStore {
    /// AltStore renames App Groups when it signs an app and lists the new names in ALTAppGroups.
    static let appGroup: String = {
        if let groups = Bundle.main.object(forInfoDictionaryKey: "ALTAppGroups") as? [String], let first = groups.first {
            return first
        }
        return "group.com.kindkeys.app"
    }()
    static let shared = SharedStore()

    let defaults: UserDefaults

    init() {
        defaults = UserDefaults(suiteName: SharedStore.appGroup) ?? .standard
    }

    var role: String? {
        get { defaults.string(forKey: "role") }
        set { defaults.set(newValue, forKey: "role") }
    }

    var serverURL: String {
        get { defaults.string(forKey: "server_url") ?? "" }
        set { defaults.set(newValue, forKey: "server_url") }
    }

    var deviceToken: String? {
        get { defaults.string(forKey: "device_token") }
        set { defaults.set(newValue, forKey: "device_token") }
    }

    var deviceName: String? {
        get { defaults.string(forKey: "device_name") }
        set { defaults.set(newValue, forKey: "device_name") }
    }

    var parentKey: String? {
        get { defaults.string(forKey: "parent_key") }
        set { defaults.set(newValue, forKey: "parent_key") }
    }

    var lastSeenAlertID: Int {
        get { defaults.integer(forKey: "last_seen_alert") }
        set { defaults.set(newValue, forKey: "last_seen_alert") }
    }

    var parentNotifications: Bool {
        get { defaults.bool(forKey: "parent_notifications") }
        set { defaults.set(newValue, forKey: "parent_notifications") }
    }

    /// Written by the keyboard each time it opens with Full Access, so the app can show setup is done.
    var keyboardUsedAt: Date? {
        get { defaults.object(forKey: "keyboard_used_at") as? Date }
        set { defaults.set(newValue, forKey: "keyboard_used_at") }
    }

    var lastHeartbeat: Date? {
        get { defaults.object(forKey: "last_heartbeat") as? Date }
        set { defaults.set(newValue, forKey: "last_heartbeat") }
    }

    var isLinkedChild: Bool { role == "child" && deviceToken != nil }

    func clear() {
        let server = serverURL
        for key in defaults.dictionaryRepresentation().keys { defaults.removeObject(forKey: key) }
        serverURL = server
    }

    // MARK: - Alerts waiting to be uploaded

    private let queueKey = "alert_queue"

    func enqueue(_ alert: [String: Any]) {
        var q = pending()
        q.append(alert)
        if q.count > 200 { q.removeFirst(q.count - 200) }
        save(q)
    }

    func pending() -> [[String: Any]] {
        guard let data = defaults.data(forKey: queueKey),
              let arr = try? JSONSerialization.jsonObject(with: data) as? [[String: Any]] else { return [] }
        return arr
    }

    func remove(clientID: String) {
        save(pending().filter { ($0["client_id"] as? String) != clientID })
    }

    private func save(_ q: [[String: Any]]) {
        if let data = try? JSONSerialization.data(withJSONObject: q) { defaults.set(data, forKey: queueKey) }
    }

    /// Uploads queued alerts. Called by the keyboard when it opens and by the app when it starts.
    func flushQueue() async {
        guard let token = deviceToken else { return }
        let api = Api(serverURL)
        for alert in pending() {
            guard let id = alert["client_id"] as? String else { continue }
            do {
                _ = try await api.postAlert(token: token, alert: alert)
                remove(clientID: id)
            } catch let e as ApiError where e.status >= 400 && e.status < 500 && e.status != 429 {
                remove(clientID: id) // rejected for good (e.g. this phone was unlinked)
            } catch {
                return // offline: try again later
            }
        }
    }
}

enum ISOTime {
    static func now() -> String { string(Date()) }

    static func string(_ date: Date) -> String {
        let f = ISO8601DateFormatter()
        f.formatOptions = [.withInternetDateTime]
        return f.string(from: date)
    }

    static func parse(_ s: String?) -> Date? {
        guard let s else { return nil }
        return ISO8601DateFormatter().date(from: s)
    }
}
