import SwiftUI
import UIKit
import UserNotifications

struct AlertItem: Identifiable {
    let id: Int
    let level: String
    let reason: String
    let message: String
    let appName: String
    let recipient: String
    let platform: String
    let deviceName: String
    let occurred: Date?

    init?(_ d: [String: Any]) {
        guard let id = d["id"] as? Int else { return nil }
        self.id = id
        level = d["level"] as? String ?? "alert"
        reason = d["reason"] as? String ?? ""
        message = d["message"] as? String ?? ""
        let app = (d["app_name"] as? String).flatMap { $0.isEmpty ? nil : $0 } ?? (d["app_package"] as? String ?? "")
        appName = app
        recipient = d["recipient"] as? String ?? ""
        platform = d["platform"] as? String ?? ""
        deviceName = d["device_name"] as? String ?? "Phone"
        occurred = ISOTime.parse(d["occurred_at"] as? String) ?? ISOTime.parse(d["received_at"] as? String)
    }

    var badge: (String, Color) {
        switch level {
        case "wellbeing": return ("Wellbeing concern", .blue)
        case "info": return ("Info", .gray)
        case "warn": return ("Possibly hurtful", .orange)
        default: return ("Hurtful message sent", .red)
        }
    }

    var notShared: String { platform == "ios" ? "Not shared by iPhone" : "Unknown" }
}

struct DeviceItem: Identifiable {
    let id: String
    let name: String
    let platform: String
    let lastSeen: Date?
    let status: [String: Any]

    init?(_ d: [String: Any]) {
        guard let id = d["id"] as? String else { return nil }
        self.id = id
        name = d["name"] as? String ?? "Phone"
        platform = d["platform"] as? String ?? ""
        lastSeen = ISOTime.parse(d["last_seen"] as? String)
        status = d["status"] as? [String: Any] ?? [:]
    }

    var summary: String {
        let kind = platform == "ios" ? "iPhone" : "Android"
        let seen = lastSeen.map { $0.formatted(.relative(presentation: .named)) } ?? "never"
        return "\(kind) · last seen \(seen)"
    }

    var statusText: (String, Bool) {
        if status.isEmpty { return ("Waiting for first check-in", true) }
        if platform == "ios" {
            if let used = ISOTime.parse(status["keyboard_used_at"] as? String) {
                return ("Keyboard last used \(used.formatted(.relative(presentation: .named)))", true)
            }
            return ("Keyboard not set up yet (needs Allow Full Access)", false)
        }
        if status["guard_enabled"] as? Bool == true { return ("Protection on", true) }
        return ("Protection is OFF", false)
    }
}

@MainActor
final class ParentModel: ObservableObject {
    @Published var alerts: [AlertItem] = []
    @Published var devices: [DeviceItem] = []
    @Published var pairingCode: String?
    @Published var pairingExpires: Date?
    @Published var error: String?
    @Published var loaded = false

    private var store: SharedStore { .shared }
    private var api: Api { Api(store.serverURL) }
    private var key: String { store.parentKey ?? "" }

    func refresh() async {
        do {
            let family = try await api.family(key: key)
            devices = (family["devices"] as? [[String: Any]] ?? []).compactMap(DeviceItem.init)
            if let code = family["pairing_code"] as? String, let left = family["pairing_expires_in"] as? Int, left > 0 {
                pairingCode = code
                pairingExpires = Date().addingTimeInterval(TimeInterval(left))
            }
            alerts = try await api.alerts(key: key).compactMap(AlertItem.init)
            if let newest = alerts.first?.id, newest > store.lastSeenAlertID { store.lastSeenAlertID = newest }
            error = nil
        } catch {
            self.error = error.localizedDescription
        }
        loaded = true
    }

    func newCode() async {
        do {
            let r = try await api.newPairingCode(key: key)
            pairingCode = r["pairing_code"] as? String
            pairingExpires = Date().addingTimeInterval(TimeInterval(r["pairing_expires_in"] as? Int ?? 1800))
        } catch {
            self.error = error.localizedDescription
        }
    }

    func delete(_ alert: AlertItem) async {
        alerts.removeAll { $0.id == alert.id }
        try? await api.deleteAlert(key: key, id: alert.id)
    }

    func unlink(_ device: DeviceItem) async {
        devices.removeAll { $0.id == device.id }
        try? await api.unlinkDevice(key: key, id: device.id)
    }
}

struct ParentHomeView: View {
    @EnvironmentObject private var app: AppModel
    @StateObject private var model = ParentModel()
    @State private var showPairing = false
    @State private var showKey = false
    @State private var confirmSignOut = false
    @State private var notify = SharedStore.shared.parentNotifications

    var body: some View {
        NavigationStack {
            List {
                if let error = model.error {
                    Section { Text(error).foregroundStyle(.red) }
                }
                Section("Phones") {
                    if model.devices.isEmpty {
                        Text("No phones linked yet. Tap “Link a child's phone”.").foregroundStyle(.secondary)
                    }
                    ForEach(model.devices) { d in
                        VStack(alignment: .leading, spacing: 4) {
                            Text(d.name).font(.headline)
                            Text(d.summary)
                                .font(.subheadline).foregroundStyle(.secondary)
                            Text(d.statusText.0).font(.subheadline).foregroundStyle(d.statusText.1 ? Color.green : Color.red)
                        }
                        .swipeActions {
                            Button("Unlink", role: .destructive) { Task { await model.unlink(d) } }
                        }
                    }
                    Button("Link a child's phone") { showPairing = true }
                }
                Section("Alerts") {
                    if model.loaded && model.alerts.isEmpty {
                        Text("No alerts. You'll see a message here if a hurtful one is sent.").foregroundStyle(.secondary)
                    }
                    ForEach(model.alerts) { a in
                        AlertRow(alert: a)
                            .swipeActions {
                                Button("Delete", role: .destructive) { Task { await model.delete(a) } }
                            }
                    }
                }
                Section("Settings") {
                    Toggle("Notify me about new alerts", isOn: $notify)
                        .onChange(of: notify) { on in Task { await setNotifications(on) } }
                    Button("Show parent key") { showKey = true }
                    Button("Sign out of this family", role: .destructive) { confirmSignOut = true }
                }
            }
            .navigationTitle("KindKeys")
            .refreshable { await model.refresh() }
            .task {
                while !Task.isCancelled {
                    await model.refresh()
                    try? await Task.sleep(nanoseconds: 15_000_000_000)
                }
            }
            .sheet(isPresented: $showPairing) { PairingView(model: model) }
            .sheet(isPresented: $showKey) { SaveKeyView(key: SharedStore.shared.parentKey ?? "") {} }
            .confirmationDialog("Sign out?", isPresented: $confirmSignOut, titleVisibility: .visible) {
                Button("Sign out", role: .destructive) { app.signOut() }
            } message: {
                Text("You'll need your parent key to sign in again.")
            }
        }
    }

    private func setNotifications(_ on: Bool) async {
        let store = SharedStore.shared
        if on {
            let granted = (try? await UNUserNotificationCenter.current().requestAuthorization(options: [.alert, .sound, .badge])) ?? false
            if !granted {
                notify = false
                model.error = "Notifications are off for KindKeys. Turn them on in Settings."
                return
            }
            if let newest = model.alerts.first?.id { store.lastSeenAlertID = max(store.lastSeenAlertID, newest) }
        }
        store.parentNotifications = on
        ParentRefresh.schedule()
    }
}

struct AlertRow: View {
    let alert: AlertItem

    var body: some View {
        VStack(alignment: .leading, spacing: 6) {
            HStack {
                Text(alert.badge.0)
                    .font(.caption.bold())
                    .padding(.horizontal, 8)
                    .padding(.vertical, 3)
                    .background(alert.badge.1.opacity(0.15), in: Capsule())
                    .foregroundStyle(alert.badge.1)
                Spacer()
                if let t = alert.occurred {
                    Text(t.formatted(date: .abbreviated, time: .shortened)).font(.caption).foregroundStyle(.secondary)
                }
            }
            Text(alert.message).font(.body)
            Group {
                Text("Phone: ").bold() + Text(alert.deviceName)
                Text("App: ").bold() + Text(alert.appName.isEmpty ? alert.notShared : alert.appName)
                Text("Sent to: ").bold() + Text(alert.recipient.isEmpty ? alert.notShared : alert.recipient)
                if !alert.reason.isEmpty && alert.level != "info" {
                    Text("Why: ").bold() + Text("contains “\(alert.reason)”")
                }
            }
            .font(.subheadline)
            .foregroundStyle(.secondary)
            if alert.level == "wellbeing" {
                Text("Your child may be going through something hard. Check in with them gently. In the US you can call or text 988 any time for advice.")
                    .font(.subheadline)
                    .foregroundStyle(.blue)
            }
        }
        .padding(.vertical, 4)
    }
}

struct PairingView: View {
    @ObservedObject var model: ParentModel
    @Environment(\.dismiss) private var dismiss

    var body: some View {
        NavigationStack {
            VStack(spacing: 18) {
                Text("On your child's phone, open KindKeys, choose “This is my child's phone” and enter:")
                    .multilineTextAlignment(.center)
                    .foregroundStyle(.secondary)
                if let code = model.pairingCode, let expires = model.pairingExpires, expires > Date() {
                    Text(code)
                        .font(.system(size: 48, weight: .bold, design: .monospaced))
                        .textSelection(.enabled)
                    Text("Expires \(expires.formatted(.relative(presentation: .named)))")
                        .font(.subheadline)
                        .foregroundStyle(.secondary)
                } else {
                    ProgressView()
                }
                Button("New code") { Task { await model.newCode() } }
                    .buttonStyle(.bordered)
                Spacer()
            }
            .padding()
            .navigationTitle("Link a child's phone")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .confirmationAction) { Button("Done") { dismiss() } }
            }
            .task {
                if model.pairingCode == nil || (model.pairingExpires ?? .distantPast) <= Date() {
                    await model.newCode()
                }
            }
        }
    }
}
