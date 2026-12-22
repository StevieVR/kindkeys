import Foundation
import Security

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
    /// Where [defaults] saves: the App Group's settings.
    private let domain: String

    init() {
        if let group = UserDefaults(suiteName: SharedStore.appGroup) {
            defaults = group
            domain = SharedStore.appGroup
        } else {
            defaults = .standard
            domain = Bundle.main.bundleIdentifier ?? ""
        }
    }

    // MARK: Reading what ReThink saved

    /// Names given with "-" when ReThink was started. iOS lets "-name value" override the saved setting "name"
    /// for everything that reads settings, this shared store included, and nothing takes it back out: started
    /// from a computer with "-role parent" or "-server_url ...", ReThink would skip its passcode or talk to
    /// another server. ReThink saves its own settings and never takes them that way, so for these names it reads
    /// only what it saved. (The UI tests' own switches: TestSwitches.)
    private let namedAtLaunch: Set<String> = {
        let args = ProcessInfo.processInfo.arguments
        return Set(args.dropFirst().filter { $0.count > 1 && $0.hasPrefix("-") }.map { String($0.dropFirst()) })
    }()

    private func value(_ key: String) -> Any? {
        guard namedAtLaunch.contains(key) else { return defaults.object(forKey: key) }
        return defaults.persistentDomain(forName: domain)?[key]
    }

    private func string(_ key: String) -> String? { value(key) as? String }
    private func bool(_ key: String) -> Bool { (value(key) as? NSNumber)?.boolValue ?? false }
    private func integer(_ key: String) -> Int { (value(key) as? NSNumber)?.intValue ?? 0 }
    private func double(_ key: String) -> Double { (value(key) as? NSNumber)?.doubleValue ?? 0 }
    private func data(_ key: String) -> Data? { value(key) as? Data }
    private func date(_ key: String) -> Date? { value(key) as? Date }

    /// "parent", "child" or nil (not set up).
    var role: String? {
        get { string("role") }
        set { defaults.set(newValue, forKey: "role") }
    }

    /// The server: the one built into the app (Info.plist RTServerURL), unless a UI test chose another.
    var serverURL: String {
        get {
            string("server_url")
                ?? (Bundle.main.object(forInfoDictionaryKey: "RTServerURL") as? String) ?? ""
        }
        set { defaults.set(newValue, forKey: "server_url") }
    }

    var api: Api { Api(serverURL) }

    func useBuiltInServer() { defaults.removeObject(forKey: "server_url") }

    // MARK: Parent

    /// The parent's sign-in, kept in the Keychain (encrypted, on this iPhone only), not in the shared settings file
    /// the keyboard can read. A sign-in an older version kept there moves across the first time it's needed.
    var parentToken: String? {
        get {
            if let t = Keychain.get("parent_token") { return t }
            guard let old = string("parent_token") else { return nil }
            Keychain.set("parent_token", old)
            defaults.removeObject(forKey: "parent_token")
            return old
        }
        set {
            Keychain.set("parent_token", newValue)
            defaults.removeObject(forKey: "parent_token")
        }
    }

    var parentNotifications: Bool {
        get { bool("parent_notifications") }
        set { defaults.set(newValue, forKey: "parent_notifications") }
    }

    /// The server time of the newest thing the parent was notified about.
    var lastFeedAt: Double {
        get { double("last_feed_at") }
        set { defaults.set(newValue, forKey: "last_feed_at") }
    }

    /// The parent's own name and profile picture (its id), for the greeting when ReThink is opened.
    var myName: String? {
        get { string("my_name") }
        set { defaults.set(newValue, forKey: "my_name") }
    }

    var myPhoto: String? {
        get { string("my_photo") }
        set { defaults.set(newValue, forKey: "my_photo") }
    }

    // MARK: Child's phone

    var deviceToken: String? {
        get { string("device_token") }
        set { defaults.set(newValue, forKey: "device_token") }
    }

    var deviceName: String? {
        get { string("device_name") }
        set { defaults.set(newValue, forKey: "device_name") }
    }

    var childName: String? {
        get { string("child_name") }
        set { defaults.set(newValue, forKey: "child_name") }
    }

    /// The child's profile picture: its id on the server.
    var childPhoto: String? {
        get { string("child_photo") }
        set { defaults.set(newValue, forKey: "child_photo") }
    }

    var familyName: String? {
        get { string("family_name") }
        set { defaults.set(newValue, forKey: "family_name") }
    }

    var policyVersion: Int {
        get { integer("policy_version") }
        set { defaults.set(newValue, forKey: "policy_version") }
    }

    /// The rules the parent set, as last received.
    var policy: Policy? {
        get { data("policy").flatMap { try? JSONDecoder().decode(Policy.self, from: $0) } }
        set { defaults.set(newValue.flatMap { try? JSONEncoder().encode($0) }, forKey: "policy") }
    }

    /// Whether a parent is told about hurtful messages (the keyboard says so in its warning).
    var parentIsTold: Bool { policy?.keyboard.alerts ?? true }
    var parentIsToldWellbeing: Bool { policy?.keyboard.wellbeing ?? true }

    /// Posted (as a Darwin notification) by the keyboard after it writes keyboardUsedAt.
    static let keyboardOpenedNotice = "com.kindkeys.keyboard.opened"

    /// Written by the keyboard each time it opens with Full Access, so the app can show setup is done.
    var keyboardUsedAt: Date? {
        get { date("keyboard_used_at") }
        set { defaults.set(newValue, forKey: "keyboard_used_at") }
    }

    /// When the parent was last told that something was typed with another keyboard (at most every 6 hours).
    var otherKeyboardToldAt: Date? {
        get { date("other_keyboard_told_at") }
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
        guard let text = string("left_text") else { return nil }
        let document = string("left_document")
        defaults.removeObject(forKey: "left_text")
        defaults.removeObject(forKey: "left_document")
        return (document?.isEmpty == false ? document : nil, text)
    }

    /// Whether the last ReThink keyboard went because the child switched to another with the globe, not because it was
    /// put away: if so, the next one is being switched to.
    func leftBySwitching(_ switched: Bool) { defaults.set(switched, forKey: "left_by_switching") }

    /// How the last ReThink keyboard went, once. Nil if none was ever up: it must have just been switched to. (If the
    /// next one goes without a word, stopped by iOS say, it counts as put away.)
    func takeSwitchedAway() -> Bool? {
        guard defaults.object(forKey: "left_by_switching") != nil else {
            defaults.set(false, forKey: "left_by_switching")
            return nil
        }
        let switched = defaults.bool(forKey: "left_by_switching")
        defaults.set(false, forKey: "left_by_switching")
        return switched
    }

    /// When the child was last reminded to switch back to ReThink Keyboard.
    var keyboardReminderAt: Date? {
        get { date("keyboard_reminder_at") }
        set { defaults.set(newValue, forKey: "keyboard_reminder_at") }
    }

    /// ReThink Keyboard hasn't come up for a day: another keyboard is probably in use (iOS doesn't let
    /// the app see which keyboard is on screen, or switch it back).
    static let keyboardIdleAfter: TimeInterval = 86400

    var keyboardIdle: Bool {
        keyboardUsedAt.map { Date().timeIntervalSince($0) > Self.keyboardIdleAfter } ?? false
    }

    var lastCheckin: Date? {
        get { date("last_checkin") }
        set { defaults.set(newValue, forKey: "last_checkin") }
    }

    var isLinkedChild: Bool { role == "child" && deviceToken != nil }

    /// The child this iPhone belongs to: its id on the server, to check that a parent helping here is theirs.
    var childId: String? {
        get { string("child_id") }
        set { defaults.set(newValue, forKey: "child_id") }
    }

    // MARK: - This iPhone's passcode for opening ReThink
    // Only a salted hash is kept here, in the Keychain. A parent's passcode also goes to the server (over HTTPS, kept
    // there only as a keyed hash) so it carries over to each phone they sign in on; a child's never leaves the iPhone.

    var passcodeHash: String? {
        get { Keychain.get("passcode_hash") }
        set { Keychain.set("passcode_hash", newValue) }
    }

    var passcodeSalt: String? {
        get { Keychain.get("passcode_salt") }
        set { Keychain.set("passcode_salt", newValue) }
    }

    /// A parent's passcode: which version on the server the one kept here is (0: not sent, or not carried over), and
    /// the newest version the server has (0: none there yet). Newer there: it was changed on another phone.
    var passcodeVersion: Int {
        get { integer("passcode_version") }
        set { defaults.set(newValue, forKey: "passcode_version") }
    }

    var serverPasscodeVersion: Int {
        get { integer("server_passcode_version") }
        set { defaults.set(newValue, forKey: "server_passcode_version") }
    }

    /// Wrong passcodes in a row, and when the next try is allowed after too many.
    var passcodeFails: Int {
        get { integer("passcode_fails") }
        set { defaults.set(newValue, forKey: "passcode_fails") }
    }

    var passcodeWaitUntil: Date? {
        get { date("passcode_wait_until") }
        set { defaults.set(newValue, forKey: "passcode_wait_until") }
    }

    /// Face ID or Touch ID instead of typing the passcode.
    var biometricUnlock: Bool {
        get { bool("biometric_unlock") }
        set { defaults.set(newValue, forKey: "biometric_unlock") }
    }

    /// A parent is signed in here, or this is a linked child's iPhone: either way it needs a passcode.
    var needsPasscode: Bool { (role == "parent" && parentToken != nil) || isLinkedChild }

    /// Forgets everything but a test server: the settings, and the sign-in and passcode in the Keychain.
    func clear() {
        let server = string("server_url")
        for key in defaults.dictionaryRepresentation().keys { defaults.removeObject(forKey: key) }
        Keychain.removeAll()
        defaults.set(true, forKey: "keychain_owned")
        if let server { serverURL = server }
    }

    /// iOS keeps Keychain items when an app is deleted, but not its settings: after ReThink is installed again,
    /// forget a sign-in or passcode left from before. (A sign-in an older version kept in the settings still
    /// moves across afterwards.)
    func forgetKeychainFromEarlierInstall() {
        guard !bool("keychain_owned") else { return }
        Keychain.removeAll()
        defaults.set(true, forKey: "keychain_owned")
    }

    // MARK: - Alerts waiting to be uploaded

    private let queueKey = "alert_queue"

    func enqueue(_ alert: [String: Any]) {
        var q = pending()
        q.append(alert)
        if q.count > 200 { q.removeFirst(q.count - 200) }
        save(q)
    }

    /// Alerts are kept on the server for 30 days: one that couldn't be sent in that time is dropped here too.
    func pending() -> [[String: Any]] {
        guard let saved = data(queueKey),
              let arr = try? JSONSerialization.jsonObject(with: saved) as? [[String: Any]] else { return [] }
        let now = Date().timeIntervalSince1970 * 1000
        let keep = arr.filter { now - (($0["occurredAt"] as? Double) ?? now) < 30 * 86_400_000 }
        if keep.count != arr.count { save(keep) }
        return keep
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
        childId = reply.child.id
        childPhoto = reply.child.photo
        lastCheckin = Date()
    }
}

/// Secrets kept in the iPhone's Keychain: encrypted, readable once the iPhone has been unlocked after it starts
/// (so background checks still work), and never copied to another device.
enum Keychain {
    private static let service = "com.kindkeys.app"

    private static func query(_ key: String) -> [String: Any] {
        [kSecClass as String: kSecClassGenericPassword, kSecAttrService as String: service, kSecAttrAccount as String: key]
    }

    static func get(_ key: String) -> String? {
        var q = query(key)
        q[kSecReturnData as String] = true
        q[kSecMatchLimit as String] = kSecMatchLimitOne
        var out: AnyObject?
        guard SecItemCopyMatching(q as CFDictionary, &out) == errSecSuccess, let data = out as? Data else { return nil }
        return String(data: data, encoding: .utf8)
    }

    /// Forgets everything ReThink keeps in the Keychain.
    static func removeAll() {
        SecItemDelete([kSecClass as String: kSecClassGenericPassword, kSecAttrService as String: service] as CFDictionary)
    }

    /// Keeps [value] under [key], or forgets it when nil.
    static func set(_ key: String, _ value: String?) {
        SecItemDelete(query(key) as CFDictionary)
        guard let value else { return }
        var add = query(key)
        add[kSecValueData as String] = Data(value.utf8)
        add[kSecAttrAccessible as String] = kSecAttrAccessibleAfterFirstUnlockThisDeviceOnly
        SecItemAdd(add as CFDictionary, nil)
    }
}
