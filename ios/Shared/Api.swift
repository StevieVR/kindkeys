import Foundation

struct ApiError: LocalizedError {
    let status: Int
    let message: String
    var errorDescription: String? { message }
}

/// Cloudflare's "not a robot" check, which the server asks for after a few wrong passwords or codes. The app sets
/// `ask` to show it (the keyboard can't); a request waiting for it is sent again with the answer.
enum RobotCheck {
    /// Shows the check for this site key and message; the answer, or nil if it was cancelled.
    static var ask: ((_ siteKey: String, _ message: String) async -> String?)?
}

// MARK: - What the server sends (see server/src/app.ts). Times are milliseconds since 1970.

/// emailAlerts: an email for each alert; weeklyEmail: each child's week on Sundays (nil from an older server).
struct Me: Codable, Hashable {
    let id: String; let email: String; let name: String; let role: String?; let photo: String?
    var emailAlerts: Bool?; var weeklyEmail: Bool?
    /// Which version of their passcode the server has (0: none; nil: an older server).
    var passcodeVersion: Int?
}
struct AuthReply: Codable { let token: String; let me: Me }

struct FamilyReply: Codable, Equatable {
    struct Info: Codable, Equatable { let id: String?; let name: String? }
    let family: Info
    let me: Me
    let parents: [ParentInfo]
    let children: [Child]
}

struct ParentInfo: Codable, Identifiable, Hashable { let id: String; let name: String; let email: String; let role: String; let photo: String? }

struct Child: Codable, Identifiable, Hashable {
    let id: String
    var name: String
    var birthYear: Int?
    /// Their whole date of birth, "YYYY-MM-DD", when their parent gave it.
    var birthDate: String?
    var color: String
    /// Their profile picture's id, if they have one.
    var photo: String?
    var devices: [Device]?
    var todayMinutes: Int?
    var alertsToday: Int?
    var pendingRequests: Int?
    var policy: Policy?
}

extension Child {
    /// Their age in years, from their date of birth (or only the year, which older versions gave).
    var age: Int? {
        if let s = birthDate, let d = Child.birthFormat.date(from: s) {
            return Calendar.current.dateComponents([.year], from: d, to: Date()).year
        }
        if let y = birthYear { return Calendar.current.component(.year, from: Date()) - y }
        return nil
    }

    /// Dates of birth as the server keeps them: "2017-03-09", on the day as it is here.
    static let birthFormat: DateFormatter = {
        let f = DateFormatter()
        f.calendar = Calendar(identifier: .gregorian)
        f.locale = Locale(identifier: "en_US_POSIX")
        f.timeZone = .current
        f.dateFormat = "yyyy-MM-dd"
        return f
    }()
}

struct DeviceStatus: Codable, Hashable {
    var battery: Double?
    var charging: Bool?
    var protections: [String: Bool]?
    /// iPhone: when ReThink Keyboard last came up (ms since 1970).
    var keyboardUsedAt: Double?
}

struct Device: Codable, Identifiable, Hashable {
    let id: String
    var childId: String
    var name: String
    var platform: String
    var model: String?
    var osVersion: String?
    var appVersion: String?
    var timezone: String?
    var status: DeviceStatus?
    var locked: Bool
    var createdAt: Double
    var lastSeen: Double
    var isIPhone: Bool { platform == "ios" }
    /// ReThink for Computers, which checks a child's iPhone from its backups.
    var isComputer: Bool { platform == "computer" }
}

struct Schedule: Codable, Hashable { var enabled: Bool; var start: String; var end: String; var days: [Int] }

/// The family's rules for one child. Settings added later are optional, so rules saved by an older
/// server or app still read; left out (nil) when saving, the server keeps what it has.
struct Policy: Codable, Hashable {
    /// warn: ask "Are you sure?" before a hurtful message is sent. incoming: check messages the child receives (Android).
    /// photos: check new pictures on the child's phone for nudity, on the phone; the parent only gets an alert.
    struct Keyboard: Codable, Hashable { var warn: Bool?; var alerts: Bool; var shareText: Bool; var wellbeing: Bool; var incoming: Bool?; var photos: Bool? }
    struct ScreenTime: Codable, Hashable { var enabled: Bool; var dailyMinutes: [Int?]; var downtime: Schedule; var schoolTime: Schedule; var routines: [Routine]? }
    /// The parent's own times, like homework or dinner (Android): kinds of apps paused (block), or every app when it's empty.
    struct Routine: Codable, Hashable, Identifiable {
        var id: String; var name: String; var icon: String; var enabled: Bool; var start: String; var end: String; var days: [Int]; var block: [String]
        var schedule: Schedule {
            get { Schedule(enabled: enabled, start: start, end: end, days: days) }
            set { enabled = newValue.enabled; start = newValue.start; end = newValue.end; days = newValue.days }
        }
    }
    /// categoryLimits: minutes a day for all the apps in a category together, like "game" (Android).
    struct Apps: Codable, Hashable {
        var limits: [String: Int]; var blocked: [String]; var alwaysAllowed: [String]; var approveNew: Bool; var categoryLimits: [String: Int]?
    }
    /// searchAlerts: the parent is told about worrying searches.
    struct Web: Codable, Hashable {
        var safeSearch: Bool; var blockAdult: Bool; var allowListOnly: Bool; var allowed: [String]; var blocked: [String]; var searchAlerts: Bool?
        /// Android: keep the websites, YouTube videos and searches for the parent to see.
        var history: Bool?
    }
    /// A place the parent is told about the child arriving at or leaving. radius is in metres.
    struct SavedPlace: Codable, Hashable, Identifiable { var id: String; var name: String; var lat: Double; var lon: Double; var radius: Double }
    struct Location: Codable, Hashable { var enabled: Bool; var places: [SavedPlace]?; var placeAlerts: Bool? }
    /// What's on the child's phone: an SOS button, asking the parent, and (Android) uninstall protection.
    struct Phone: Codable, Hashable { var sos: Bool?; var requests: Bool?; var uninstallProtection: Bool? }
    var keyboard: Keyboard
    var screenTime: ScreenTime
    var apps: Apps
    var web: Web
    var location: Location
    var phone: Phone?
}

/// Switches that older servers may not send yet, with the server's own defaults.
extension Policy {
    var warns: Bool { get { keyboard.warn ?? true } set { keyboard.warn = newValue } }
    var incomingOn: Bool { get { keyboard.incoming ?? false } set { keyboard.incoming = newValue } }
    var photosOn: Bool { get { keyboard.photos ?? false } set { keyboard.photos = newValue } }
    var searchAlertsOn: Bool { get { web.searchAlerts ?? true } set { web.searchAlerts = newValue } }
    var placeAlertsOn: Bool { get { location.placeAlerts ?? true } set { location.placeAlerts = newValue } }
    var sosButton: Bool { get { phone?.sos ?? true } set { var p = phone ?? Phone(); p.sos = newValue; phone = p } }
    var requestsOn: Bool { get { phone?.requests ?? true } set { var p = phone ?? Phone(); p.requests = newValue; phone = p } }
    var uninstallProtection: Bool {
        get { phone?.uninstallProtection ?? true }
        set { var p = phone ?? Phone(); p.uninstallProtection = newValue; phone = p }
    }
    /// Daily limits being turned on with no hours chosen yet start at 2 hours on school days and 3 at weekends.
    var dailyLimitsOn: Bool {
        get { screenTime.enabled }
        set {
            screenTime.enabled = newValue
            if newValue && screenTime.dailyMinutes.allSatisfy({ $0 == nil }) { screenTime.dailyMinutes = [180, 120, 120, 120, 120, 120, 180] }
        }
    }
}

struct Today: Codable, Hashable { let day: String; let minutes: Int; let bonusMinutes: Int? }
struct Place: Codable, Hashable { let lat: Double; let lon: Double; let accuracy: Double?; let at: Double; let deviceName: String? }

struct ChildDetail: Codable {
    var child: Child
    let today: Today
    let location: Place?
    let requests: [RequestItem]
}

struct AlertItem: Codable, Identifiable, Hashable {
    let id: Int
    let level: String
    let score: Double?
    let reason: String?
    let message: String
    let appName: String?
    /// The app's package on an Android phone; its icon is at /v1/icons/<package> when appIcon is true.
    let appPackage: String?
    let appIcon: Bool?
    let recipient: String?
    let occurredAt: Double?
    let receivedAt: Double
    let childId: String?
    let childName: String?
    let childPhoto: String?
    let deviceName: String?
    /// What it's about: bullying, mental_health, eating, sexual, drugs, violence, grooming, nudity, sos, places or notice.
    let category: String?
    /// Opened by a parent; saved to look at again; whether a parent found it helpful.
    var seen: Bool?
    var saved: Bool?
    var helpful: Bool?
    /// nil for a message sent, or "incoming", "search", "place", "photo" or "sos".
    let kind: String?
    /// Where the phone was, for SOS.
    let lat: Double?
    let lon: Double?
    var isWellbeing: Bool { level == "wellbeing" }
    var isInfo: Bool { level == "info" }
    var isSOS: Bool { level == "sos" }
}

struct RequestItem: Codable, Identifiable, Hashable {
    struct Detail: Codable, Hashable {
        let minutes: Int?; let package: String?; let name: String?; let host: String?
        /// A new profile picture asked for (its id), or asking to have none.
        let photo: String?; let removePhoto: Bool?
    }
    let id: Int
    let childId: String
    let childName: String?
    let kind: String
    let detail: Detail
    let note: String?
    let status: String
    let createdAt: Double
}

struct LinkOffer: Codable { let id: String; let code: String; let url: String; let expiresAt: Double }

struct LinkInfo: Codable, Hashable {
    struct Phone: Codable, Hashable { let name: String; let platform: String?; let model: String?; let osVersion: String? }
    let id: String
    let childId: String
    let status: String
    let expiresAt: Double
    let device: Phone?
}

struct UsageDay: Codable, Hashable, Identifiable {
    struct App: Codable, Hashable { let package: String; let name: String; let minutes: Int }
    let day: String
    let minutes: Int
    let apps: [App]
    var id: String { day }
}

struct ChildApp: Codable, Hashable, Identifiable {
    let package: String
    let name: String
    let todayMinutes: Int
    let limit: Int?
    let blocked: Bool
    let alwaysAllowed: Bool
    let waitingForApproval: Bool
    /// What the app says it is, like "game" (Android).
    let category: String?
    var id: String { package }
}

struct FeedReply: Codable { let now: Double; let alerts: [AlertItem]; let requests: [RequestItem]; let links: [LinkInfo] }

struct ClaimReply: Codable {
    struct Name: Codable { let name: String? }
    let claimId: String
    let claimToken: String
    let expiresAt: Double
    let child: Name
    let family: Name
    let parents: [String]
}

struct ClaimStatus: Codable { let status: String; let deviceToken: String?; let device: Device?; let child: Child? }

struct CheckinReply: Codable {
    struct Command: Codable { let id: Int; let kind: String }
    let child: Child
    let policyVersion: Int
    let policy: Policy?
    let locked: Bool
    let today: Today
    let commands: [Command]
}

// MARK: - Client

struct Api {
    let base: String

    init(_ base: String) {
        self.base = Api.normalize(base)
    }

    /// "rethink.example.com" -> "https://rethink.example.com"; addresses on this network or this Mac stay http.
    static func normalize(_ input: String) -> String {
        var s = input.trimmingCharacters(in: .whitespacesAndNewlines)
        while s.hasSuffix("/") { s.removeLast() }
        if s.isEmpty || s.hasPrefix("http://") || s.hasPrefix("https://") { return s }
        let local = s.hasPrefix("localhost") || s.hasPrefix("127.") || s.hasPrefix("10.") || s.hasPrefix("192.168.")
            || s.range(of: #"^172\.(1[6-9]|2\d|3[01])\."#, options: .regularExpression) != nil || s.contains(".local")
        return (local ? "http://" : "https://") + s
    }

    private static let decoder = JSONDecoder()
    private static let encoder = JSONEncoder()

    private func send(_ method: String, _ path: String, token: String?, body: Data?) async throws -> Data {
        guard !base.isEmpty, let url = URL(string: base + path) else {
            throw ApiError(status: 0, message: "ReThink doesn't know its server's address yet.")
        }
        var req = URLRequest(url: url, timeoutInterval: 20)
        req.httpMethod = method
        req.setValue("application/json", forHTTPHeaderField: "Content-Type")
        req.setValue("application/json", forHTTPHeaderField: "Accept")
        if let token { req.setValue("Bearer \(token)", forHTTPHeaderField: "Authorization") }
        req.httpBody = body
        let data: Data
        let response: URLResponse
        do {
            (data, response) = try await URLSession.shared.data(for: req)
        } catch {
            throw ApiError(status: 0, message: "Can't connect to ReThink. Check your internet connection and try again.")
        }
        let status = (response as? HTTPURLResponse)?.statusCode ?? 0
        guard (200..<300).contains(status) else {
            let json = (try? JSONSerialization.jsonObject(with: data)) as? [String: Any]
            let message = json?["error"] as? String ?? "Something went wrong (\(status))."
            if status == 428, let key = json?["captcha"] as? String, let body,
               var fields = (try? JSONSerialization.jsonObject(with: body)) as? [String: Any],
               let ask = RobotCheck.ask, let answer = await ask(key, message) {
                fields["captcha"] = answer
                return try await send(method, path, token: token, body: try JSONSerialization.data(withJSONObject: fields))
            }
            throw ApiError(status: status, message: message)
        }
        return data
    }

    func get<T: Decodable>(_ path: String, token: String?, as type: T.Type = T.self) async throws -> T {
        try Api.decoder.decode(T.self, from: try await send("GET", path, token: token, body: nil))
    }

    @discardableResult
    func post<T: Decodable>(_ path: String, method: String = "POST", token: String?, json: [String: Any] = [:], as type: T.Type = T.self) async throws -> T {
        let body = try JSONSerialization.data(withJSONObject: json)
        return try Api.decoder.decode(T.self, from: try await send(method, path, token: token, body: body))
    }

    /// For replies whose content isn't needed.
    func call(_ method: String, _ path: String, token: String?, json: [String: Any] = [:]) async throws {
        _ = try await send(method, path, token: token, body: try JSONSerialization.data(withJSONObject: json))
    }

    /// The reply as it came, for a file the parent saves.
    func data(_ path: String, token: String?) async throws -> Data {
        try await send("GET", path, token: token, body: nil)
    }

    func put<E: Encodable>(_ path: String, token: String?, value: E) async throws {
        _ = try await send("PUT", path, token: token, body: try Api.encoder.encode(value))
    }

    // MARK: Phones: alerts and check-ins (used by the keyboard too)

    func postAlert(token: String, alert: [String: Any]) async throws {
        try await call("POST", "/v1/device/alerts", token: token, json: alert)
    }

    func checkin(token: String, body: [String: Any]) async throws -> CheckinReply {
        try await post("/v1/device/checkin", token: token, json: body)
    }
}

/// Decodes `{"ok": true}` and other replies whose content isn't needed.
struct Empty: Codable {}
