import Charts
import CoreImage.CIFilterBuiltins
import MapKit
import SwiftUI

/// A parent's ReThink: Family, Alerts and Settings tabs, like Apple's own apps.
struct ParentRootView: View {
    @EnvironmentObject private var model: AppModel

    var body: some View {
        TabView {
            FamilyTab()
                .tabItem { Label("Family", systemImage: "figure.2.and.child.holdinghands") }
            AlertsTab()
                .tabItem { Label("Alerts", systemImage: "bell") }
                .badge(model.alerts.filter { $0.receivedAt > (Date().timeIntervalSince1970 - 86400) * 1000 && !$0.isInfo }.count)
            ParentSettingsTab()
                .tabItem { Label("Settings", systemImage: "gear") }
        }
        .task {
            // While the app is open, keep up with the family every 20 seconds.
            while !Task.isCancelled {
                await model.refreshAll()
                try? await Task.sleep(nanoseconds: 20_000_000_000)
            }
        }
    }
}

// MARK: - Family

struct FamilyTab: View {
    @EnvironmentObject private var model: AppModel
    @State private var addingChild = false

    var body: some View {
        NavigationStack {
            List {
                if let error = model.loadError, model.family == nil {
                    Section { ErrorText(message: error) }
                }
                if !model.requests.isEmpty {
                    Section("Requests") {
                        ForEach(model.requests) { RequestRow(request: $0) }
                    }
                }
                if let kids = model.family?.children, !kids.isEmpty {
                    Section {
                        ForEach(kids) { child in
                            NavigationLink(value: child.id) { ChildRow(child: child) }
                                .accessibilityIdentifier("family.child.\(child.name)")
                        }
                    }
                } else if model.family != nil {
                    Section {
                        VStack(spacing: 10) {
                            Image(systemName: "person.crop.circle.badge.plus").font(.system(size: 44)).foregroundStyle(Color.rethink)
                            Text("Add Your First Child").font(.headline)
                            Text("Then link their phone, choose their limits and get alerts.")
                                .font(.subheadline).foregroundStyle(.secondary).multilineTextAlignment(.center)
                        }
                        .frame(maxWidth: .infinity)
                        .padding(.vertical, 16)
                    }
                }
                Section {
                    Button { addingChild = true } label: { Label("Add Child", systemImage: "plus.circle.fill") }
                        .accessibilityIdentifier("family.addChild")
                }
            }
            .navigationTitle(model.family?.family.name ?? "Family")
            .navigationDestination(for: String.self) { ChildDetailView(childId: $0) }
            .refreshable { await model.refreshAll() }
            .sheet(isPresented: $addingChild) { AddChildView() }
        }
    }
}

struct ChildRow: View {
    let child: Child

    var body: some View {
        HStack(spacing: 14) {
            Avatar(name: child.name, color: child.color, size: 48)
            VStack(alignment: .leading, spacing: 3) {
                Text(child.name).font(.headline)
                Text(summary).font(.subheadline).foregroundStyle(.secondary)
            }
            Spacer()
            if (child.pendingRequests ?? 0) > 0 {
                Text("\(child.pendingRequests ?? 0)")
                    .font(.caption.bold()).foregroundStyle(.white)
                    .padding(.horizontal, 7).padding(.vertical, 2)
                    .background(Capsule().fill(.red))
            }
        }
        .padding(.vertical, 4)
    }

    private var summary: String {
        let phones = child.devices?.count ?? 0
        var parts = [phones == 0 ? "No phone linked" : phones == 1 ? "1 phone" : "\(phones) phones"]
        if let m = child.todayMinutes, m > 0 { parts.append("\(minutesText(m)) today") }
        if let a = child.alertsToday, a > 0 { parts.append(a == 1 ? "1 alert" : "\(a) alerts") }
        return parts.joined(separator: " · ")
    }
}

struct RequestRow: View {
    let request: RequestItem
    @EnvironmentObject private var model: AppModel

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack(spacing: 12) {
                Image(systemName: request.kind == "time" ? "hourglass" : request.kind == "app" ? "app.badge" : "safari")
                    .font(.title3).foregroundStyle(Color.rethink).frame(width: 28)
                VStack(alignment: .leading, spacing: 2) {
                    Text("\(request.childName ?? "Your child") is asking").font(.headline)
                    Text(requestText(request)).font(.subheadline)
                    if let note = request.note, !note.isEmpty { Text("“\(note)”").font(.subheadline).foregroundStyle(.secondary) }
                }
            }
            HStack(spacing: 10) {
                Button(role: .destructive) { Task { await model.decide(request, approve: false) } } label: { WideLabel("Don't Allow") }
                    .glassButton().controlSize(.regular)
                Button { Task { await model.decide(request, approve: true) } } label: { WideLabel("Allow") }
                    .prominentButton().controlSize(.regular)
            }
        }
        .padding(.vertical, 6)
        .buttonStyle(.borderless)
    }
}

struct AddChildView: View {
    @EnvironmentObject private var model: AppModel
    @Environment(\.dismiss) private var dismiss
    @State private var name = ""
    @State private var year = Calendar.current.component(.year, from: Date()) - 10
    @State private var color = "blue"
    @State private var busy = false
    @State private var error: String?
    @State private var created: Child?

    var body: some View {
        NavigationStack {
            Form {
                Section {
                    HStack { Spacer(); Avatar(name: name.isEmpty ? "?" : name, color: color, size: 84); Spacer() }
                        .listRowBackground(Color.clear)
                }
                Section {
                    TextField("First Name", text: $name).textContentType(.givenName).accessibilityIdentifier("child.name")
                    Picker("Year of Birth", selection: $year) {
                        let now = Calendar.current.component(.year, from: Date())
                        ForEach((now - 18)...(now - 3), id: \.self) { Text(String($0)).tag($0) }
                    }
                }
                Section("Colour") {
                    HStack {
                        ForEach(["blue", "purple", "pink", "orange", "green", "teal", "indigo"], id: \.self) { c in
                            Circle().fill(Color.named(c)).frame(width: 30, height: 30)
                                .overlay(Circle().stroke(.primary, lineWidth: color == c ? 2.5 : 0).padding(-4))
                                .onTapGesture { color = c }
                                .frame(maxWidth: .infinity)
                        }
                    }
                    .padding(.vertical, 6)
                }
                Section { ErrorText(message: error) }
            }
            .navigationTitle("Add Child")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) { Button("Cancel") { dismiss() } }
                ToolbarItem(placement: .confirmationAction) {
                    Button("Add") { Task { await add() } }
                        .disabled(name.trimmingCharacters(in: .whitespaces).isEmpty || busy)
                        .accessibilityIdentifier("child.add")
                }
            }
            .navigationDestination(item: $created) { child in
                LinkPhoneView(child: child) { dismiss() }
            }
        }
    }

    private func add() async {
        guard let token = model.token else { return }
        busy = true
        defer { busy = false }
        struct Reply: Codable { let child: Child }
        do {
            let r: Reply = try await model.api.post("/v1/children", token: token, json: ["name": name, "birthYear": year, "color": color])
            await model.refreshFamily()
            created = r.child
        } catch {
            self.error = error.localizedDescription
        }
    }
}

// MARK: - Linking a phone

/// Shows a QR code and a 6-digit code for the child's phone, then asks the parent to approve it.
struct LinkPhoneView: View {
    let child: Child
    var done: (() -> Void)?
    @EnvironmentObject private var model: AppModel
    @Environment(\.dismiss) private var dismiss
    @State private var offer: LinkOffer?
    @State private var link: LinkInfo?
    @State private var error: String?
    @State private var approved = false

    var body: some View {
        ScrollView {
            VStack(spacing: 24) {
                if approved {
                    PageHeader(symbol: "checkmark.circle.fill", title: "Phone Linked",
                               text: "\(link?.device?.name ?? "The phone") now belongs to \(child.name). Next, \(child.name) turns on ReThink Keyboard: the app shows them how.",
                               color: .green)
                } else if let link, link.status == "claimed", let phone = link.device {
                    PageHeader(symbol: phone.platform == "ios" ? "iphone" : "smartphone", title: "Approve This Phone?",
                               text: "“\(phone.name)” wants to link to \(child.name).\(phone.model.map { " (\($0))" } ?? "")")
                    HStack(spacing: 12) {
                        Button(role: .destructive) { Task { await decide(false) } } label: { WideLabel("Don't Allow") }.glassButton()
                        Button { Task { await decide(true) } } label: { WideLabel("Approve") }.prominentButton()
                            .accessibilityIdentifier("link.approve")
                    }
                } else if let offer {
                    PageHeader(symbol: "qrcode", title: "Link \(child.name)'s Phone",
                               text: "On \(child.name)'s phone, open ReThink, tap Set Up My Child's iPhone (or the Android app), then scan this code or type the numbers.")
                    QRCodeImage(text: offer.url)
                        .frame(width: 210, height: 210)
                        .padding(18)
                        .background(RoundedRectangle(cornerRadius: 26, style: .continuous).fill(.white))
                    Text("\(String(offer.code.prefix(3))) \(String(offer.code.suffix(3)))")
                        .font(.system(size: 40, weight: .semibold, design: .rounded).monospacedDigit())
                        .accessibilityIdentifier("link.code")
                    expiry(offer)
                } else if let error {
                    PageHeader(symbol: "exclamationmark.triangle", title: "Couldn't Make a Code", text: error, color: .orange)
                } else {
                    ProgressView().padding(.top, 80)
                }
            }
            .padding(24)
        }
        .navigationTitle("Add Phone")
        .navigationBarTitleDisplayMode(.inline)
        .toolbar {
            ToolbarItem(placement: .confirmationAction) {
                Button("Done") { if let done { done() } else { dismiss() } }
            }
        }
        .task { await run() }
    }

    private func expiry(_ offer: LinkOffer) -> some View {
        TimelineView(.periodic(from: .now, by: 1)) { _ in
            let left = Int(dateFrom(ms: offer.expiresAt).timeIntervalSinceNow)
            if left > 0 {
                Text("Code works for \(left / 60):\(String(format: "%02d", left % 60))").font(.footnote).foregroundStyle(.secondary)
            } else {
                Button("Make a New Code") { Task { await run() } }
            }
        }
    }

    private func run() async {
        guard let token = model.token else { return }
        do {
            let o: LinkOffer = try await model.api.post("/v1/children/\(child.id)/links", token: token)
            offer = o
            link = nil
            struct Reply: Codable { let link: LinkInfo }
            while !Task.isCancelled && !approved {
                try await Task.sleep(nanoseconds: 2_000_000_000)
                let r: Reply = try await model.api.get("/v1/links/\(o.id)", token: token)
                link = r.link
                if r.link.status != "waiting" && r.link.status != "claimed" { break }
            }
        } catch is CancellationError {
        } catch {
            self.error = error.localizedDescription
        }
    }

    private func decide(_ approve: Bool) async {
        guard let token = model.token, let link else { return }
        do {
            try await model.api.call("POST", "/v1/links/\(link.id)/\(approve ? "approve" : "deny")", token: token)
            if approve {
                approved = true
                UINotificationFeedbackGenerator().notificationOccurred(.success)
                await model.refreshFamily()
            } else {
                await run()
            }
        } catch {
            self.error = error.localizedDescription
        }
    }
}

struct QRCodeImage: View {
    let text: String
    var body: some View {
        let filter = CIFilter.qrCodeGenerator()
        filter.message = Data(text.utf8)
        filter.correctionLevel = "M"
        let context = CIContext()
        if let output = filter.outputImage, let cg = context.createCGImage(output, from: output.extent) {
            return AnyView(Image(decorative: cg, scale: 1).interpolation(.none).resizable().scaledToFit())
        }
        return AnyView(Image(systemName: "qrcode").resizable().scaledToFit())
    }
}

// MARK: - One child, like Screen Time's page for a family member

struct ChildDetailView: View {
    let childId: String
    @EnvironmentObject private var model: AppModel
    @State private var detail: ChildDetail?
    @State private var policy: Policy?
    @State private var week: [UsageDay] = []
    @State private var error: String?
    @State private var addingPhone = false
    @State private var confirmRemove = false
    @State private var saving: Task<Void, Never>?

    var body: some View {
        List {
            if let detail, let policy = Binding($policy) {
                header(detail.child)
                screenTime(detail)
                phones(detail)
                if !detail.requests.isEmpty {
                    Section("Requests") { ForEach(detail.requests) { RequestRow(request: $0) } }
                }
                limits(detail, policy: policy)
                keyboard(policy: policy)
                location(detail, policy: policy)
                Section {
                    NavigationLink { AlertsList(childId: childId, title: "\(detail.child.name)'s Alerts") } label: {
                        SettingsRow(symbol: "bell.fill", color: .red, title: "Alerts",
                                    value: String(model.alerts.filter { $0.childId == childId && !$0.isInfo }.count))
                    }
                }
                Section {
                    Button("Remove \(detail.child.name)", role: .destructive) { confirmRemove = true }
                } footer: {
                    Text("Unlinks their phones and deletes their alerts, screen time and locations.")
                }
            } else if let error {
                ErrorText(message: error)
            } else {
                HStack { Spacer(); ProgressView(); Spacer() }
            }
        }
        .navigationTitle(detail?.child.name ?? "")
        .navigationBarTitleDisplayMode(.inline)
        .task { await load() }
        .refreshable { await load() }
        .onChange(of: policy) { new in
            guard let new, new != detail?.child.policy else { return }
            saving?.cancel()
            saving = Task {
                try? await Task.sleep(nanoseconds: 600_000_000)
                if !Task.isCancelled { await save(new) }
            }
        }
        .sheet(isPresented: $addingPhone, onDismiss: { Task { await load() } }) {
            if let child = detail?.child { NavigationStack { LinkPhoneView(child: child) } }
        }
        .confirmationDialog("Remove \(detail?.child.name ?? "this child")?", isPresented: $confirmRemove, titleVisibility: .visible) {
            Button("Remove", role: .destructive) { Task { await remove() } }
        }
    }

    // MARK: Sections

    private func header(_ child: Child) -> some View {
        Section {
            VStack(spacing: 8) {
                Avatar(name: child.name, color: child.color, size: 80)
                Text(child.name).font(.title2.bold())
                if let y = child.birthYear {
                    Text("Age \(Calendar.current.component(.year, from: Date()) - y)").foregroundStyle(.secondary)
                }
            }
            .frame(maxWidth: .infinity)
            .listRowBackground(Color.clear)
        }
    }

    private func screenTime(_ d: ChildDetail) -> some View {
        Section {
            VStack(alignment: .leading, spacing: 6) {
                Text("Today").font(.subheadline).foregroundStyle(.secondary)
                Text(minutesText(d.today.minutes)).font(.system(.largeTitle, design: .rounded).weight(.semibold))
                if let b = d.today.bonusMinutes, b > 0 {
                    Text("Includes \(minutesText(b)) of extra time").font(.footnote).foregroundStyle(.secondary)
                }
                if !week.isEmpty {
                    Chart(week) { day in
                        BarMark(x: .value("Day", shortDay(day.day)), y: .value("Minutes", day.minutes))
                            .foregroundStyle(day.day == d.today.day ? Color.rethink : Color.rethink.opacity(0.35))
                            .cornerRadius(4)
                    }
                    .chartYAxis { AxisMarks(position: .trailing) }
                    .frame(height: 130)
                    .padding(.top, 6)
                }
            }
            .padding(.vertical, 6)
            if let top = week.last?.apps.prefix(3), !top.isEmpty {
                ForEach(Array(top), id: \.package) { app in
                    HStack { Text(app.name); Spacer(); Text(minutesText(app.minutes)).foregroundStyle(.secondary) }
                }
            }
            Menu {
                ForEach([15, 30, 60, 120], id: \.self) { m in
                    Button(minutesText(m)) { Task { await giveTime(m) } }
                }
            } label: { Label("Give Extra Time Today", systemImage: "hourglass.badge.plus") }
        } header: {
            Text("Screen Time")
        } footer: {
            if d.child.devices?.contains(where: \.isIPhone) == true {
                Text("Screen time is counted on Android phones. For iPhones, see Apple's Screen Time on your own iPhone (Settings › Screen Time › \(d.child.name)).")
            }
        }
    }

    private func phones(_ d: ChildDetail) -> some View {
        Section("Phones") {
            ForEach(d.child.devices ?? []) { device in
                NavigationLink { DeviceDetailView(device: device) } label: { DeviceRow(device: device) }
            }
            Button { addingPhone = true } label: { Label("Add Phone", systemImage: "plus.circle.fill") }
                .accessibilityIdentifier("child.addPhone")
        }
    }

    private func limits(_ d: ChildDetail, policy: Binding<Policy>) -> some View {
        let hasIPhone = d.child.devices?.contains(where: \.isIPhone) == true
        return Section {
            NavigationLink { ScreenTimeEditor(policy: policy) } label: {
                SettingsRow(symbol: "hourglass", color: .indigo, title: "Daily Limits & Downtime",
                            value: policy.wrappedValue.screenTime.enabled || policy.wrappedValue.screenTime.downtime.enabled ? "On" : "Off")
            }
            NavigationLink { AppsEditor(childId: childId, policy: policy) } label: {
                SettingsRow(symbol: "square.grid.2x2.fill", color: .blue, title: "Apps",
                            value: policy.wrappedValue.apps.blocked.isEmpty && policy.wrappedValue.apps.limits.isEmpty ? nil
                                : "\(policy.wrappedValue.apps.limits.count) limits · \(policy.wrappedValue.apps.blocked.count) blocked")
            }
            Toggle(isOn: policy.apps.approveNew) {
                SettingsRow(symbol: "checkmark.seal.fill", color: .green, title: "Approve New Apps")
            }
            NavigationLink { WebEditor(policy: policy) } label: {
                SettingsRow(symbol: "safari.fill", color: .cyan, title: "Websites",
                            value: policy.wrappedValue.web.allowListOnly ? "Allowed only" : policy.wrappedValue.web.blockAdult ? "Adult blocked" : "Off")
            }
            if hasIPhone {
                NavigationLink { AppleScreenTimeGuide(childName: d.child.name) } label: {
                    SettingsRow(symbol: "apple.logo", color: .gray, title: "Limits on iPhone")
                }
            }
        } header: {
            Text("Limits")
        } footer: {
            Text(hasIPhone ? "These limits are enforced on Android phones. On iPhone, Apple only lets its own Screen Time limit apps: “Limits on iPhone” shows how." : "Changes reach \(d.child.name)'s phone within a few minutes.")
        }
    }

    private func keyboard(policy: Binding<Policy>) -> some View {
        Section {
            Toggle(isOn: policy.keyboard.alerts) {
                SettingsRow(symbol: "exclamationmark.bubble.fill", color: .orange, title: "Hurtful Message Alerts")
            }
            Toggle(isOn: policy.keyboard.shareText) {
                SettingsRow(symbol: "text.bubble.fill", color: .teal, title: "Include the Message")
            }
            .disabled(!policy.wrappedValue.keyboard.alerts)
            Toggle(isOn: policy.keyboard.wellbeing) {
                SettingsRow(symbol: "heart.fill", color: .pink, title: "Wellbeing Alerts")
            }
        } header: {
            Text("ReThink Keyboard")
        } footer: {
            Text("You're told when a message ReThink warned about is sent anyway, or a message suggests your child is struggling. Turn off “Include the Message” to be told only that one was sent.")
        }
    }

    private func location(_ d: ChildDetail, policy: Binding<Policy>) -> some View {
        Section {
            Toggle(isOn: policy.location.enabled) {
                SettingsRow(symbol: "location.fill", color: .blue, title: "Share Location")
            }
            if policy.wrappedValue.location.enabled {
                if let place = d.location {
                    let pin = CLLocationCoordinate2D(latitude: place.lat, longitude: place.lon)
                    Map(initialPosition: .region(MKCoordinateRegion(center: pin, latitudinalMeters: 1200, longitudinalMeters: 1200))) {
                        Marker(d.child.name, coordinate: pin).tint(Color.named(d.child.color))
                    }
                    .frame(height: 200)
                    .clipShape(RoundedRectangle(cornerRadius: 14, style: .continuous))
                    .listRowInsets(EdgeInsets(top: 8, leading: 8, bottom: 8, trailing: 8))
                    Text("\(place.deviceName ?? "Phone") · \(agoText(ms: place.at))").font(.footnote).foregroundStyle(.secondary)
                } else {
                    Text("No location yet. \(d.child.name)'s phone will ask them to allow it.").foregroundStyle(.secondary)
                }
                Button { Task { await locate(d) } } label: { Label("Update Location Now", systemImage: "location.magnifyingglass") }
            }
        } header: {
            Text("Location")
        } footer: {
            Text("\(d.child.name) is asked before their phone shares its location, and can see that it's on.")
        }
    }

    // MARK: Data

    private func load() async {
        guard let token = model.token else { return }
        do {
            let d: ChildDetail = try await model.api.get("/v1/children/\(childId)", token: token)
            detail = d
            policy = d.child.policy
            struct Week: Codable { let days: [UsageDay] }
            if let w: Week = try? await model.api.get("/v1/children/\(childId)/usage?days=7", token: token) { week = w.days }
        } catch {
            self.error = error.localizedDescription
        }
    }

    private func save(_ p: Policy) async {
        guard let token = model.token else { return }
        do {
            try await model.api.put("/v1/children/\(childId)/policy", token: token, value: ["policy": p])
            detail?.child.policy = p
        } catch {
            self.error = error.localizedDescription
        }
    }

    private func giveTime(_ m: Int) async {
        guard let token = model.token else { return }
        try? await model.api.call("POST", "/v1/children/\(childId)/bonus", token: token, json: ["minutes": m])
        await load()
    }

    private func locate(_ d: ChildDetail) async {
        guard let token = model.token else { return }
        for device in d.child.devices ?? [] {
            try? await model.api.call("POST", "/v1/devices/\(device.id)/commands", token: token, json: ["kind": "locate"])
        }
    }

    private func remove() async {
        guard let token = model.token else { return }
        try? await model.api.call("DELETE", "/v1/children/\(childId)", token: token)
        await model.refreshFamily()
    }

    private func shortDay(_ day: String) -> String {
        let f = DateFormatter()
        f.dateFormat = "yyyy-MM-dd"
        guard let d = f.date(from: day) else { return day }
        f.dateFormat = "EEEEE"
        return f.string(from: d) + String(day.suffix(2)) // unique per day, e.g. "M05"
    }
}

struct DeviceRow: View {
    let device: Device
    var body: some View {
        HStack(spacing: 14) {
            Image(systemName: device.isIPhone ? "iphone" : "smartphone")
                .font(.title2).foregroundStyle(.secondary).frame(width: 30)
            VStack(alignment: .leading, spacing: 2) {
                Text(device.name)
                Text(subtitle).font(.footnote).foregroundStyle(.secondary)
            }
            Spacer()
            if device.locked { Image(systemName: "lock.fill").foregroundStyle(.orange) }
            if problems > 0 { Image(systemName: "exclamationmark.triangle.fill").foregroundStyle(.orange) }
        }
    }

    private var problems: Int { device.status?.protections?.values.filter { !$0 }.count ?? 0 }

    private var subtitle: String {
        var parts = ["Seen \(agoText(ms: device.lastSeen).lowercased())"]
        if let b = device.status?.battery { parts.append("\(Int(b * 100))% battery") }
        return parts.joined(separator: " · ")
    }
}

/// One linked phone: its health, and remote actions.
struct DeviceDetailView: View {
    @State var device: Device
    @EnvironmentObject private var model: AppModel
    @Environment(\.dismiss) private var dismiss
    @State private var confirmUnlink = false
    @State private var sent: String?

    private let labels: [String: String] = [
        "keyboard": "ReThink Keyboard", "fullAccess": "Keyboard Full Access", "guard": "Message Check",
        "usageAccess": "Screen Time Access", "deviceAdmin": "Uninstall Protection", "location": "Location Access",
    ]

    var body: some View {
        List {
            Section {
                TextField("Name", text: $device.name).onSubmit { Task { await rename() } }
                LabeledContent("Model", value: device.model ?? (device.isIPhone ? "iPhone" : "Android phone"))
                if let os = device.osVersion { LabeledContent("System", value: os) }
                if let b = device.status?.battery {
                    LabeledContent("Battery", value: "\(Int(b * 100))%\(device.status?.charging == true ? ", charging" : "")")
                }
                LabeledContent("Last Seen", value: agoText(ms: device.lastSeen))
                LabeledContent("Linked", value: dateFrom(ms: device.createdAt).formatted(date: .abbreviated, time: .omitted))
            }
            if let p = device.status?.protections, !p.isEmpty {
                Section("Protection") {
                    ForEach(p.keys.sorted(), id: \.self) { k in
                        HStack {
                            Text(labels[k] ?? k)
                            Spacer()
                            Image(systemName: p[k] == true ? "checkmark.circle.fill" : "xmark.circle.fill")
                                .foregroundStyle(p[k] == true ? .green : .red)
                        }
                    }
                }
            }
            Section {
                if !device.isIPhone {
                    Toggle(isOn: Binding(get: { device.locked }, set: { v in device.locked = v; Task { await lock(v) } })) {
                        SettingsRow(symbol: "lock.fill", color: .orange, title: "Lock Phone Now")
                    }
                }
                Button { Task { await command("ring") } } label: { Label("Play Sound", systemImage: "speaker.wave.2.fill") }
                Button { Task { await command("locate") } } label: { Label("Update Location", systemImage: "location.fill") }
            } footer: {
                if let sent { Text(sent) }
                else if device.isIPhone { Text("To lock an iPhone, use Downtime in Apple's Screen Time.") }
            }
            Section {
                Button("Unlink This Phone", role: .destructive) { confirmUnlink = true }
            }
        }
        .navigationTitle(device.name)
        .navigationBarTitleDisplayMode(.inline)
        .confirmationDialog("Unlink \(device.name)?", isPresented: $confirmUnlink, titleVisibility: .visible) {
            Button("Unlink", role: .destructive) { Task { await unlink() } }
        } message: {
            Text("ReThink on this phone stops reporting to you.")
        }
    }

    private func rename() async {
        guard let token = model.token else { return }
        try? await model.api.call("PATCH", "/v1/devices/\(device.id)", token: token, json: ["name": device.name])
        await model.refreshFamily()
    }

    private func lock(_ on: Bool) async {
        guard let token = model.token else { return }
        try? await model.api.call("POST", "/v1/devices/\(device.id)/lock", token: token, json: ["locked": on])
    }

    private func command(_ kind: String) async {
        guard let token = model.token else { return }
        do {
            try await model.api.call("POST", "/v1/devices/\(device.id)/commands", token: token, json: ["kind": kind])
            sent = "Sent. The phone picks it up the next time it's online."
        } catch {
            sent = error.localizedDescription
        }
    }

    private func unlink() async {
        guard let token = model.token else { return }
        try? await model.api.call("DELETE", "/v1/devices/\(device.id)", token: token)
        await model.refreshFamily()
        dismiss()
    }
}

// MARK: - Alerts

struct AlertsTab: View {
    var body: some View {
        NavigationStack { AlertsList(childId: nil, title: "Alerts") }
    }
}

struct AlertsList: View {
    let childId: String?
    let title: String
    @EnvironmentObject private var model: AppModel

    private var items: [AlertItem] { model.alerts.filter { childId == nil || $0.childId == childId } }

    var body: some View {
        List {
            if items.isEmpty {
                ContentUnavailableView("No Alerts", systemImage: "bell.slash",
                                       description: Text("You'll see a message here if a hurtful one is sent, or one suggests your child is struggling."))
                    .listRowBackground(Color.clear)
            }
            ForEach(groups) { group in
                Section(group.id) {
                    ForEach(group.alerts) { a in
                        NavigationLink { AlertDetailView(alert: a) } label: { AlertRow(alert: a) }
                            .swipeActions { Button("Delete", role: .destructive) { Task { await model.deleteAlert(a) } } }
                    }
                }
            }
        }
        .navigationTitle(title)
        .refreshable { await model.refreshAlerts() }
    }

    struct DayGroup: Identifiable { let id: String; var alerts: [AlertItem] }

    private var groups: [DayGroup] {
        let cal = Calendar.current
        var out: [DayGroup] = []
        for a in items {
            let d = dateFrom(ms: a.receivedAt)
            let label = cal.isDateInToday(d) ? "Today" : cal.isDateInYesterday(d) ? "Yesterday" : d.formatted(date: .complete, time: .omitted)
            if out.last?.id == label { out[out.count - 1].alerts.append(a) } else { out.append(DayGroup(id: label, alerts: [a])) }
        }
        return out
    }
}

struct AlertRow: View {
    let alert: AlertItem
    var body: some View {
        HStack(alignment: .top, spacing: 12) {
            Image(systemName: alert.isWellbeing ? "heart" : alert.isInfo ? "info.circle" : "exclamationmark.bubble")
                .font(.title3)
                .foregroundStyle(alert.isWellbeing ? .pink : alert.isInfo ? .secondary : .orange)
                .frame(width: 26)
            VStack(alignment: .leading, spacing: 3) {
                HStack {
                    Text(alert.childName ?? "ReThink").font(.headline)
                    Spacer()
                    Text(dateFrom(ms: alert.receivedAt).formatted(date: .omitted, time: .shortened)).font(.footnote).foregroundStyle(.secondary)
                }
                Text(alert.message).font(.subheadline).lineLimit(3)
            }
        }
        .padding(.vertical, 3)
    }
}

struct AlertDetailView: View {
    let alert: AlertItem
    var body: some View {
        List {
            Section {
                Text(alert.message).font(.body).textSelection(.enabled)
            } header: {
                Text(alert.isWellbeing ? "May Be Struggling" : alert.isInfo ? "Notice" : "Sent After a Warning")
            }
            Section {
                if let c = alert.childName { LabeledContent("Child", value: c) }
                if let d = alert.deviceName { LabeledContent("Phone", value: d) }
                if let app = alert.appName, !app.isEmpty { LabeledContent("App", value: app) }
                if let r = alert.recipient, !r.isEmpty { LabeledContent("Sent To", value: r) }
                LabeledContent("When", value: dateFrom(ms: alert.occurredAt ?? alert.receivedAt).formatted(date: .abbreviated, time: .shortened))
                if let reason = alert.reason, !reason.isEmpty, !alert.isInfo { LabeledContent("Why", value: reason) }
            }
            if alert.isWellbeing {
                Section("What You Can Do") {
                    Text("Check in with them gently and listen. In the US you can call or text 988 any time for advice; elsewhere, your local helpline can help.")
                }
            } else if !alert.isInfo {
                Section("What You Can Do") {
                    Text("Talk about how the message might feel to the person who got it. ReThink asked them to think again first, so they already know it was flagged.")
                }
            }
        }
        .navigationTitle(alert.childName ?? "Alert")
        .navigationBarTitleDisplayMode(.inline)
    }
}
