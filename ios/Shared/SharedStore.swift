import Foundation

/// Settings shared by the ReThink app and the keyboard through an App Group.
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

    /// "parent", "child" or nil (not set up).
    var role: String? {
        get { defaults.string(forKey: "role") }
        set { defaults.set(newValue, forKey: "role") }
    }

    /// The server: the one built into the app (Info.plist RTServerURL), unless a UI test chose another.
    var serverURL: String {
        get {
            defaults.string(forKey: "server_url")
                ?? (Bundle.main.object(forInfoDictionaryKey: "RTServerURL") as? String) ?? ""
        }
        set { defaults.set(newValue, forKey: "server_url") }
    }

    var api: Api { Api(serverURL) }

    func useBuiltInServer() { defaults.removeObject(forKey: "server_url") }

    // MARK: Parent

    var parentToken: String? {
        get { defaults.string(forKey: "parent_token") }
        set { defaults.set(newValue, forKey: "parent_token") }
    }

    var parentNotifications: Bool {
        get { defaults.bool(forKey: "parent_notifications") }
        set { defaults.set(newValue, forKey: "parent_notifications") }
    }

    /// The server time of the newest thing the parent was notified about.
    var lastFeedAt: Double {
        get { defaults.double(forKey: "last_feed_at") }
        set { defaults.set(newValue, forKey: "last_feed_at") }
    }

    // MARK: Child's phone

    var deviceToken: String? {
        get { defaults.string(forKey: "device_token") }
        set { defaults.set(newValue, forKey: "device_token") }
    }

    var deviceName: String? {
        get { defaults.string(forKey: "device_name") }
        set { defaults.set(newValue, forKey: "device_name") }
    }

    var childName: String? {
        get { defaults.string(forKey: "child_name") }
        set { defaults.set(newValue, forKey: "child_name") }
    }

    /// The child's profile picture: its id on the server.
    var childPhoto: String? {
        get { defaults.string(forKey: "child_photo") }
        set { defaults.set(newValue, forKey: "child_photo") }
    }

    var familyName: String? {
        get { defaults.string(forKey: "family_name") }
        set { defaults.set(newValue, forKey: "family_name") }
    }

    var policyVersion: Int {
        get { defaults.integer(forKey: "policy_version") }
        set { defaults.set(newValue, forKey: "policy_version") }
    }

    /// The rules the parent set, as last received.
    var policy: Policy? {
        get { defaults.data(forKey: "policy").flatMap { try? JSONDecoder().decode(Policy.self, from: $0) } }
        set { defaults.set(newValue.flatMap { try? JSONEncoder().encode($0) }, forKey: "policy") }
    }

    /// Whether a parent is told about hurtful messages (the keyboard says so in its warning).
    var parentIsTold: Bool { policy?.keyboard.alerts ?? true }
    var parentIsToldWellbeing: Bool { policy?.keyboard.wellbeing ?? true }

    /// Posted (as a Darwin notification) by the keyboard after it writes keyboardUsedAt.
    static let keyboardOpenedNotice = "com.kindkeys.keyboard.opened"

    /// Written by the keyboard each time it opens with Full Access, so the app can show setup is done.
    var keyboardUsedAt: Date? {
        get { defaults.object(forKey: "keyboard_used_at") as? Date }
        set { defaults.set(newValue, forKey: "keyboard_used_at") }
    }

    /// When the parent was last told that something was typed with another keyboard (at most every 6 hours).
    var otherKeyboardToldAt: Date? {
        get { defaults.object(forKey: "other_keyboard_told_at") as? Date }
        set { defaults.set(newValue, forKey: "other_keyboard_told_at") }
    }

    /// The text box the keyboard was last in and the text in it, kept when the keyboard goes away so the
    /// next one (iOS makes a new keyboard each time it comes back) can see what was typed without it.
    func leaveBox(document: String?, text: String) {
        defaults.set(document ?? "", forKey: "left_document")
        defaults.set(text.count <= 4000 ? text : nil, forKey: "left_text")
    }

    /// The box the last keyboard left, once (it's forgotten as it's read).
    func takeLeftBox() -> (document: String?, text: String)? {
        guard let text = defaults.string(forKey: "left_text") else { return nil }
        let document = defaults.string(forKey: "left_document")
        defaults.removeObject(forKey: "left_text")
        defaults.removeObject(forKey: "left_document")
        return (document?.isEmpty == false ? document : nil, text)
    }

    /// When the child was last reminded to switch back to ReThink Keyboard.
    var keyboardReminderAt: Date? {
        get { defaults.object(forKey: "keyboard_reminder_at") as? Date }
        set { defaults.set(newValue, forKey: "keyboard_reminder_at") }
    }

    /// ReThink Keyboard hasn't come up for a day: another keyboard is probably in use (iOS doesn't let
    /// the app see which keyboard is on screen, or switch it back).
    static let keyboardIdleAfter: TimeInterval = 86400

    var keyboardIdle: Bool {
        keyboardUsedAt.map { Date().timeIntervalSince($0) > Self.keyboardIdleAfter } ?? false
    }

    var lastCheckin: Date? {
        get { defaults.object(forKey: "last_checkin") as? Date }
        set { defaults.set(newValue, forKey: "last_checkin") }
    }

    var isLinkedChild: Bool { role == "child" && deviceToken != nil }

    /// Forgets everything but a test server.
    func clear() {
        let server = defaults.string(forKey: "server_url")
        for key in defaults.dictionaryRepresentation().keys { defaults.removeObject(forKey: key) }
        if let server { serverURL = server }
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
        save(pending().filter { ($0["clientId"] as? String) != clientID })
    }

    private func save(_ q: [[String: Any]]) {
        if let data = try? JSONSerialization.data(withJSONObject: q) { defaults.set(data, forKey: queueKey) }
    }

    /// Uploads queued alerts. Called by the keyboard when it opens and by the app when it starts.
    func flushQueue() async {
        guard let token = deviceToken else { return }
        for alert in pending() {
            guard let id = alert["clientId"] as? String else { continue }
            do {
                try await api.postAlert(token: token, alert: alert)
                remove(clientID: id)
            } catch let e as ApiError where e.status >= 400 && e.status < 500 && e.status != 429 {
                remove(clientID: id) // refused for good (e.g. this phone was unlinked)
            } catch {
                return // offline: try again later
            }
        }
    }

    /// What this phone tells the parent about itself.
    func checkinBody(protections extra: [String: Bool] = [:], battery: Double? = nil, charging: Bool? = nil) -> [String: Any] {
        var protections: [String: Bool] = ["fullAccess": keyboardUsedAt != nil]
        if let used = keyboardUsedAt {
            protections["keyboard"] = Date().timeIntervalSince(used) < 14 * 86400
            protections["keyboardInUse"] = !keyboardIdle
        }
        protections.merge(extra) { _, new in new }
        var status: [String: Any] = ["protections": protections]
        if let used = keyboardUsedAt { status["keyboardUsedAt"] = (used.timeIntervalSince1970 * 1000).rounded() }
        if let battery, battery >= 0 { status["battery"] = battery }
        if let charging { status["charging"] = charging }
        return [
            "policyVersion": policy == nil ? 0 : policyVersion,
            "timezone": TimeZone.current.identifier,
            "appVersion": Bundle.main.object(forInfoDictionaryKey: "CFBundleShortVersionString") as? String ?? "",
            "osVersion": "iOS " + ProcessInfo.processInfo.operatingSystemVersionString
                .replacingOccurrences(of: "Version ", with: "").components(separatedBy: " ").first!,
            "status": status,
        ]
    }

    /// Remembers what a check-in said.
    func apply(_ reply: CheckinReply) {
        if let p = reply.policy {
            policy = p
            policyVersion = reply.policyVersion
        }
        childName = reply.child.name
        childPhoto = reply.child.photo
        lastCheckin = Date()
    }
}
