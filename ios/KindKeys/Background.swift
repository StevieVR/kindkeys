import BackgroundTasks
import CoreLocation
import UIKit
import UserNotifications

/// Background work. iOS decides how often it runs (usually every few hours at most).
///  - On a parent's iPhone: checks for new alerts and requests and shows notifications.
///  - On a child's iPhone: checks in with the server (picking up new rules) and sends the location if asked.
enum BackgroundRefresh {
    static let taskID = "com.kindkeys.app.refresh"

    static func register() {
        BGTaskScheduler.shared.register(forTaskWithIdentifier: taskID, using: nil) { task in
            schedule()
            let work = Task {
                if SharedStore.shared.role == "parent" { await ParentFeed.check() } else { await ChildSync.shared.run(force: true) }
                task.setTaskCompleted(success: true)
            }
            task.expirationHandler = { work.cancel() }
        }
    }

    static func schedule() {
        let store = SharedStore.shared
        guard store.isLinkedChild || (store.role == "parent" && store.parentNotifications) else { return }
        let request = BGAppRefreshTaskRequest(identifier: taskID)
        request.earliestBeginDate = Date(timeIntervalSinceNow: 15 * 60)
        try? BGTaskScheduler.shared.submit(request)
    }
}

/// Notifications that arrive while ReThink is open. iOS keeps them quiet then unless told otherwise: a parent's
/// "Play Sound" still shows and sounds, since a child's iPhone gets it as ReThink opens (iPhones get no push from
/// ReThink yet, so that's when it checks in). Others stay quiet: the app already shows what they say.
final class ForegroundNotifications: NSObject, UNUserNotificationCenterDelegate {
    static let shared = ForegroundNotifications()

    func userNotificationCenter(_ center: UNUserNotificationCenter, willPresent notification: UNNotification,
                                withCompletionHandler done: @escaping (UNNotificationPresentationOptions) -> Void) {
        done(notification.request.identifier.hasPrefix("ring-") ? [.banner, .sound, .list] : [])
    }
}

/// Notifications for parents: new alerts, requests and phones waiting to be approved.
enum ParentFeed {
    static func check() async {
        let store = SharedStore.shared
        guard store.role == "parent", store.parentNotifications, let token = store.parentToken else { return }
        let after = store.lastFeedAt
        guard let feed: FeedReply = try? await store.api.get("/v1/feed?after=\(Int(after))", token: token) else { return }
        store.lastFeedAt = feed.now
        guard after > 0 else { return } // the first check only sets the starting point
        // SOS first, so it's never left out.
        for a in (feed.alerts.filter(\.isSOS) + feed.alerts.filter { !$0.isSOS }).prefix(5) {
            let who = a.childName ?? "Your child"
            let title: String
            switch a.kind {
            case "sos": title = "SOS from \(who)"
            case "place": title = String(a.message.dropLast(a.message.hasSuffix(".") ? 1 : 0))
            case "search": title = "\(who) searched for something worrying"
            case "incoming": title = "\(who) was sent a hurtful message"
            default: title = a.isWellbeing ? "\(who) may be struggling" : a.isInfo ? "ReThink" : "\(who) sent a hurtful message"
            }
            await notify(id: "alert-\(a.id)", title: title,
                         body: a.kind == "place" ? (a.deviceName ?? "ReThink") : a.message)
        }
        for r in feed.requests.prefix(5) {
            await notify(id: "request-\(r.id)", title: "\(r.childName ?? "Your child") is asking", body: requestText(r))
        }
    }

    static func notify(id: String, title: String, body: String) async {
        let content = UNMutableNotificationContent()
        content.title = title
        content.body = String(body.prefix(180))
        content.sound = .default
        try? await UNUserNotificationCenter.current().add(UNNotificationRequest(identifier: id, content: content, trigger: nil))
    }
}

/// What a request asks for, in words.
func requestText(_ r: RequestItem) -> String {
    switch r.kind {
    case "time": return "For \(minutesText(r.detail.minutes ?? 15)) more" + (r.detail.name.map { " on \($0)" } ?? "")
    case "app": return "To use \(r.detail.name ?? r.detail.package ?? "a new app")"
    case "profile":
        let pic = r.detail.photo != nil ? "a new picture" : r.detail.removePhoto == true ? "no picture" : nil
        if let name = r.detail.name, let pic { return "To be called \(name), with \(pic)" }
        if let name = r.detail.name { return "To be called \(name)" }
        return pic == "no picture" ? "To remove their picture" : "For a new profile picture"
    default: return "To visit \(r.detail.host ?? "a website")"
    }
}

/// A child's iPhone checking in: status to the parent, rules and commands back.
@MainActor
final class ChildSync: NSObject, CLLocationManagerDelegate {
    static let shared = ChildSync()
    private let location = CLLocationManager()
    private var running = false

    override init() {
        super.init()
        location.delegate = self
        location.desiredAccuracy = kCLLocationAccuracyHundredMeters
    }

    /// The last place iOS knows this iPhone was, if the child allowed location.
    var lastKnown: CLLocation? { location.location }

    /// A fresh location for the parent, if the child allowed it (for SOS).
    func locateNow() {
        let auth = location.authorizationStatus
        if auth == .authorizedAlways || auth == .authorizedWhenInUse { location.requestLocation() }
    }

    func run(force: Bool = false) async {
        let store = SharedStore.shared
        guard store.isLinkedChild, let token = store.deviceToken, !running else { return }
        if !force, let last = store.lastCheckin, Date().timeIntervalSince(last) < 60 { return }
        running = true
        defer { running = false }
        UIDevice.current.isBatteryMonitoringEnabled = true
        let auth = location.authorizationStatus
        var protections: [String: Bool] = (store.policy?.location.enabled ?? false) ? ["location": auth == .authorizedAlways || auth == .authorizedWhenInUse] : [:]
        if PhotoCheck.wanted { protections["photos"] = PhotoCheck.allowed }
        await PhotoCheck.run()
        let body = store.checkinBody(
            protections: protections,
            battery: Double(UIDevice.current.batteryLevel),
            charging: UIDevice.current.batteryState == .charging || UIDevice.current.batteryState == .full)
        await store.flushQueue()
        await remindAboutKeyboard()
        do {
            let reply = try await store.api.checkin(token: token, body: body)
            store.apply(reply)
            for c in reply.commands { await perform(c, token: token) }
            updateLocationSharing()
        } catch let e as ApiError where e.status == 401 {
            store.clear() // the parent unlinked this iPhone
            NotificationCenter.default.post(name: .rethinkUnlinked, object: nil)
        } catch {}
    }

    /// ReThink Keyboard hasn't come up for a day (the parent is told by the check-in): once for each time
    /// that happens, the child is reminded how to switch back, which iOS doesn't let an app do itself.
    private func remindAboutKeyboard() async {
        let store = SharedStore.shared
        guard store.keyboardIdle, let used = store.keyboardUsedAt,
              (store.keyboardReminderAt ?? .distantPast) < used else { return }
        store.keyboardReminderAt = Date()
        await ParentFeed.notify(id: "keyboard-idle", title: "Switch Back to ReThink Keyboard",
                                body: "Your parent set up ReThink Keyboard on this iPhone. Touch and hold the globe under the keyboard, then choose ReThink.")
    }

    private func perform(_ c: CheckinReply.Command, token: String) async {
        switch c.kind {
        case "ring":
            await ParentFeed.notify(id: "ring-\(c.id)", title: "Your parent is looking for this iPhone", body: "Open ReThink to let them know you've seen this.")
        case "locate":
            location.requestLocation()
        default: break
        }
        try? await SharedStore.shared.api.call("POST", "/v1/device/commands/\(c.id)/done", token: token)
    }

    /// Location goes to the parent only if they turned it on and iOS allows it (the child is asked first).
    func updateLocationSharing() {
        guard SharedStore.shared.policy?.location.enabled == true else {
            location.stopMonitoringSignificantLocationChanges()
            return
        }
        switch location.authorizationStatus {
        case .notDetermined: location.requestWhenInUseAuthorization()
        case .authorizedWhenInUse:
            location.requestAlwaysAuthorization()
            location.requestLocation()
        case .authorizedAlways:
            location.startMonitoringSignificantLocationChanges()
            location.requestLocation()
        default: break
        }
    }

    nonisolated func locationManagerDidChangeAuthorization(_ manager: CLLocationManager) {
        Task { @MainActor in self.updateLocationSharing() }
    }

    nonisolated func locationManager(_ manager: CLLocationManager, didUpdateLocations locations: [CLLocation]) {
        guard let l = locations.last else { return }
        let body: [String: Any] = ["lat": l.coordinate.latitude, "lon": l.coordinate.longitude,
                                   "accuracy": l.horizontalAccuracy, "at": (l.timestamp.timeIntervalSince1970 * 1000).rounded()]
        Task { @MainActor in
            let store = SharedStore.shared
            guard let token = store.deviceToken else { return }
            try? await store.api.call("POST", "/v1/device/location", token: token, json: body)
            // iOS wakes ReThink for a new place now and then: a chance to check in too (new rules, Play Sound, or
            // being unlinked), at most once a minute.
            await ChildSync.shared.run()
        }
    }

    nonisolated func locationManager(_ manager: CLLocationManager, didFailWithError error: Error) {}
}

extension Notification.Name {
    static let rethinkUnlinked = Notification.Name("rethinkUnlinked")
}
