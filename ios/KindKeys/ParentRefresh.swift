import BackgroundTasks
import Foundation
import UserNotifications

/// Lets a parent's iPhone check for new alerts in the background (iOS decides how often, usually every few hours
/// at most) and show a notification. The dashboard on a computer updates every 15 seconds.
enum ParentRefresh {
    static let taskID = "com.kindkeys.app.refresh"

    static func register() {
        BGTaskScheduler.shared.register(forTaskWithIdentifier: taskID, using: nil) { task in
            schedule()
            let work = Task {
                await checkForNewAlerts()
                task.setTaskCompleted(success: true)
            }
            task.expirationHandler = { work.cancel() }
        }
    }

    static func schedule() {
        let store = SharedStore.shared
        guard store.role == "parent", store.parentNotifications else { return }
        let request = BGAppRefreshTaskRequest(identifier: taskID)
        request.earliestBeginDate = Date(timeIntervalSinceNow: 15 * 60)
        try? BGTaskScheduler.shared.submit(request)
    }

    static func checkForNewAlerts() async {
        let store = SharedStore.shared
        guard store.role == "parent", store.parentNotifications, let key = store.parentKey else { return }
        let after = store.lastSeenAlertID
        guard let alerts = try? await Api(store.serverURL).alerts(key: key, after: after), !alerts.isEmpty else { return }
        let newest = alerts.compactMap { $0["id"] as? Int }.max() ?? after
        store.lastSeenAlertID = max(after, newest)

        let content = UNMutableNotificationContent()
        let wellbeing = alerts.contains { $0["level"] as? String == "wellbeing" }
        if alerts.count == 1, let a = alerts.first {
            let device = a["device_name"] as? String ?? "Your child's phone"
            content.title = wellbeing ? "Wellbeing concern on \(device)" : "Hurtful message sent on \(device)"
            content.body = String((a["message"] as? String ?? "").prefix(180))
        } else {
            content.title = "\(alerts.count) new KindKeys alerts"
            content.body = wellbeing ? "Including a wellbeing concern. Open KindKeys to see them." : "Open KindKeys to see them."
        }
        content.sound = .default
        let request = UNNotificationRequest(identifier: "alerts-\(newest)", content: content, trigger: nil)
        try? await UNUserNotificationCenter.current().add(request)
    }
}
