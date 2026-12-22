import MapKit
import SwiftUI
import UniformTypeIdentifiers

// MARK: - Daily limits and downtime (school hours are a routine)

struct ScreenTimeEditor: View {
    @Binding var policy: Policy
    private let days = Calendar.current.weekdaySymbols // Sunday first, as the server counts

    var body: some View {
        List {
            Section {
                Toggle(isOn: $policy.screenTime.enabled) {
                    SettingsRow(symbol: "hourglass", title: "Daily Limits")
                }
                if policy.screenTime.enabled {
                    ForEach(0..<7, id: \.self) { i in
                        TimeRulerRow(days[i], values: minuteSteps(15, 600, by: 15, keep: policy.screenTime.dailyMinutes[i]),
                                     value: policy.screenTime.dailyMinutes[i], none: "No Limit", start: 120) { m in
                            policy.screenTime.dailyMinutes[i] = m
                        }
                    }
                }
            }
            ScheduleSection(title: "Downtime", symbol: "moon.fill", schedule: $policy.screenTime.downtime)
        }
        .navigationTitle("Daily Limits & Downtime")
        .navigationBarTitleDisplayMode(.inline)
    }
}

struct ScheduleSection: View {
    let title: String
    let symbol: String
    @Binding var schedule: Schedule

    var body: some View {
        Section {
            Toggle(isOn: $schedule.enabled) { SettingsRow(symbol: symbol, title: title) }
            if schedule.enabled {
                DatePicker("From", selection: time(\.start), displayedComponents: .hourAndMinute)
                DatePicker("To", selection: time(\.end), displayedComponents: .hourAndMinute)
                DayPicker(days: $schedule.days)
            }
        }
    }

    private func time(_ key: WritableKeyPath<Schedule, String>) -> Binding<Date> {
        Binding(
            get: {
                let parts = schedule[keyPath: key].split(separator: ":").compactMap { Int($0) }
                return Calendar.current.date(bySettingHour: parts.first ?? 0, minute: parts.last ?? 0, second: 0, of: Date()) ?? Date()
            },
            set: { d in
                let c = Calendar.current.dateComponents([.hour, .minute], from: d)
                schedule[keyPath: key] = String(format: "%02d:%02d", c.hour ?? 0, c.minute ?? 0)
            })
    }
}

/// Seven round day buttons, like the ones in the Clock app's alarms.
struct DayPicker: View {
    @Binding var days: [Int]
    var body: some View {
        HStack {
            ForEach(0..<7, id: \.self) { i in
                let on = days.contains(i)
                Text(Calendar.current.veryShortWeekdaySymbols[i])
                    .font(.subheadline.weight(.semibold))
                    .frame(width: 36, height: 36)
                    .foregroundStyle(on ? Color.white : Color.primary)
                    .background(Circle().fill(on ? Color.accent : Color(.tertiarySystemFill)))
                    .onTapGesture {
                        if on { days.removeAll { $0 == i } } else { days = (days + [i]).sorted() }
                    }
                    .frame(maxWidth: .infinity)
                    .accessibilityLabel(Calendar.current.weekdaySymbols[i])
                    .accessibilityAddTraits(on ? .isSelected : [])
            }
        }
        .padding(.vertical, 4)
    }
}

// MARK: - Apps

struct AppsEditor: View {
    let childId: String
    @Binding var policy: Policy
    @EnvironmentObject private var model: AppModel
    @State private var apps: [ChildApp] = []
    @State private var loaded = false
    @State private var search = ""

    var body: some View {
        List {
            if loaded && apps.isEmpty {
                ContentUnavailableView("No Apps Yet", systemImage: "square.grid.2x2",
                                       description: Text("Apps show here once an Android phone is linked."))
                    .listRowBackground(Color.clear)
            }
            let shown = apps.filter { search.isEmpty || $0.name.localizedCaseInsensitiveContains(search) }
            ForEach(shown) { app in
                NavigationLink { AppRuleView(app: app, policy: $policy) } label: {
                    HStack {
                        VStack(alignment: .leading, spacing: 2) {
                            Text(app.name)
                            Text(app.todayMinutes > 0 ? "\(minutesText(app.todayMinutes)) today" : "Not used today")
                                .font(.footnote).foregroundStyle(.secondary)
                        }
                        Spacer()
                        Text(ruleText(app.package)).foregroundStyle(.secondary)
                    }
                }
            }
        }
        // Always showing (rather than hidden until the list is pulled down, where it went unnoticed).
        .searchable(text: $search, placement: .navigationBarDrawer(displayMode: .always), prompt: "Search Apps")
        .navigationTitle("Apps")
        .navigationBarTitleDisplayMode(.inline)
        .task {
            guard let token = model.token else { return }
            struct Reply: Codable { let apps: [ChildApp] }
            if let r: Reply = try? await model.api.get("/v1/children/\(childId)/apps", token: token) { apps = r.apps }
            loaded = true
        }
    }

    private func ruleText(_ pkg: String) -> String {
        if policy.apps.blocked.contains(pkg) { return "Blocked" }
        if policy.apps.alwaysAllowed.contains(pkg) { return "Always Allowed" }
        if let m = policy.apps.limits[pkg] { return minutesText(m) }
        return ""
    }
}

struct AppRuleView: View {
    let app: ChildApp
    @Binding var policy: Policy
    enum Rule: String, CaseIterable { case normal = "Allowed", limit = "Time Limit", blocked = "Blocked", always = "Always Allowed" }

    private var rule: Binding<Rule> {
        Binding(
            get: {
                if policy.apps.blocked.contains(app.package) { return .blocked }
                if policy.apps.alwaysAllowed.contains(app.package) { return .always }
                if policy.apps.limits[app.package] != nil { return .limit }
                return .normal
            },
            set: { r in
                policy.apps.blocked.removeAll { $0 == app.package }
                policy.apps.alwaysAllowed.removeAll { $0 == app.package }
                if r != .limit { policy.apps.limits[app.package] = nil }
                switch r {
                case .blocked: policy.apps.blocked.append(app.package)
                case .always: policy.apps.alwaysAllowed.append(app.package)
                case .limit: policy.apps.limits[app.package] = policy.apps.limits[app.package] ?? 30
                case .normal: break
                }
            })
    }

    var body: some View {
        List {
            Section {
                Picker("Rule", selection: rule) {
                    ForEach(Rule.allCases, id: \.self) { Text($0.rawValue).tag($0) }
                }
                .pickerStyle(.inline)
                .labelsHidden()
            }
            if rule.wrappedValue == .limit {
                Section("Each Day") {
                    TimeRulerRow("Time Limit", values: minuteSteps(5, 300, by: 5, keep: policy.apps.limits[app.package]),
                                 value: policy.apps.limits[app.package] ?? 30) { m in
                        if let m { policy.apps.limits[app.package] = m }
                    }
                }
            }
        }
        .navigationTitle(app.name)
        .navigationBarTitleDisplayMode(.inline)
    }
}

/// One daily limit for all the apps in a category together, like games (Android).
struct CategoryLimitsEditor: View {
    let childId: String
    @Binding var policy: Policy
    @EnvironmentObject private var model: AppModel
    @State private var apps: [ChildApp] = []

    struct Category: Identifiable { let id: String; let title: String }
    static let categories = [
        Category(id: "game", title: "Games"), Category(id: "social", title: "Social"), Category(id: "video", title: "Video & TV"),
        Category(id: "audio", title: "Music & Audio"), Category(id: "image", title: "Photos"), Category(id: "news", title: "News"),
    ]

    var body: some View {
        List {
            Section {
                ForEach(Self.categories) { c in
                    let now = policy.apps.categoryLimits?[c.id]
                    TimeRulerRow(title: c.title, values: minuteSteps(15, 600, by: 15, keep: now), value: now, none: "No Limit", start: 60,
                                 pick: { m in limit(c.id).wrappedValue = m ?? -1 }) {
                        VStack(alignment: .leading, spacing: 2) {
                            Text(c.title).foregroundStyle(Color.primary)
                            Text(appsIn(c.id)).font(.footnote).foregroundStyle(Color.secondary)
                        }
                    }
                }
            }
        }
        .navigationTitle("Category Limits")
        .navigationBarTitleDisplayMode(.inline)
        .task {
            guard let token = model.token else { return }
            struct Reply: Codable { let apps: [ChildApp] }
            if let r: Reply = try? await model.api.get("/v1/children/\(childId)/apps", token: token) { apps = r.apps }
        }
    }

    private func limit(_ cat: String) -> Binding<Int> {
        Binding(
            get: { policy.apps.categoryLimits?[cat] ?? -1 },
            set: { m in
                var all = policy.apps.categoryLimits ?? [:]
                all[cat] = m < 0 ? nil : m
                policy.apps.categoryLimits = all
            })
    }

    private func appsIn(_ cat: String) -> String {
        let names = apps.filter { $0.category == cat }.map(\.name)
        if names.isEmpty { return "No apps yet" }
        return names.prefix(3).joined(separator: ", ") + (names.count > 3 ? " and \(names.count - 3) more" : "")
    }
}

// MARK: - Places

/// Adds a place, like Home or School: the parent moves the map until the pin is on it.
struct AddPlaceView: View {
    let childName: String
    let add: (Policy.SavedPlace) -> Void
    @Environment(\.dismiss) private var dismiss
    @State private var name = ""
    @State private var radius = 150.0
    @State private var center: CLLocationCoordinate2D?
    @State private var camera: MapCameraPosition
    private let startsAtChild: Bool

    init(childName: String, start: CLLocationCoordinate2D?, add: @escaping (Policy.SavedPlace) -> Void) {
        self.childName = childName
        self.add = add
        startsAtChild = start != nil
        _center = State(initialValue: start)
        let position: MapCameraPosition = start.map { MapCameraPosition.region(MKCoordinateRegion(center: $0, latitudinalMeters: 1000, longitudinalMeters: 1000)) } ?? .automatic
        _camera = State(initialValue: position)
    }

    var body: some View {
        NavigationStack {
            Form {
                Section {
                    TextField("Name, like Home or School", text: $name)
                        .textInputAutocapitalization(.words)
                }
                Section {
                    Map(position: $camera) {
                        if let center {
                            MapCircle(center: center, radius: radius)
                                .foregroundStyle(Color.accent.opacity(0.15))
                                .stroke(Color.accent, lineWidth: 2)
                        }
                    }
                    .overlay {
                        Image(systemName: "mappin").font(.title).foregroundStyle(.red)
                            .offset(y: -14).allowsHitTesting(false)
                    }
                    .onMapCameraChange(frequency: .continuous) { context in center = context.region.center }
                    .frame(height: 280)
                    .listRowInsets(EdgeInsets())
                    Picker("Size", selection: $radius) {
                        ForEach([100.0, 150, 250, 500, 1000], id: \.self) { r in
                            Text(r >= 1000 ? "1 km" : "\(Int(r)) m").tag(r)
                        }
                    }
                } footer: {
                    Text("Move the map so the pin is on the place." + (startsAtChild ? " It starts where \(childName) is now." : ""))
                }
            }
            .navigationTitle("Add Place")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) { Button("Cancel") { dismiss() } }
                ToolbarItem(placement: .confirmationAction) {
                    Button("Add") {
                        guard let center else { return }
                        add(Policy.SavedPlace(id: "p" + UUID().uuidString.prefix(8).lowercased(),
                                              name: String(name.trimmingCharacters(in: .whitespaces).prefix(40)),
                                              lat: center.latitude, lon: center.longitude, radius: radius))
                        dismiss()
                    }
                    .disabled(name.trimmingCharacters(in: .whitespaces).isEmpty || center == nil)
                }
            }
        }
    }
}

// MARK: - Websites

struct WebEditor: View {
    @Binding var policy: Policy
    @State private var newAllowed = ""
    @State private var newBlocked = ""

    var body: some View {
        List {
            Section {
                Toggle("Block Adult Websites", isOn: $policy.web.blockAdult)
                Toggle("SafeSearch", isOn: $policy.web.safeSearch)
                Toggle("Only Allowed Websites", isOn: $policy.web.allowListOnly)
            }
            Section {
                Toggle(isOn: Binding(get: { policy.web.searchAlerts ?? true }, set: { policy.web.searchAlerts = $0 })) {
                    SettingsRow(symbol: "magnifyingglass", title: "Worrying Searches")
                }
                Toggle(isOn: Binding(get: { policy.web.history ?? true }, set: { policy.web.history = $0 })) {
                    SettingsRow(symbol: "clock.arrow.circlepath", title: "Keep History")
                }
            } footer: {
                Text("You're told about worrying searches straight away. Keep History saves the websites, YouTube videos and searches on an Android phone for 30 days.")
            }
            HostList(title: policy.web.allowListOnly ? "Allowed Websites" : "Always Allow", hosts: $policy.web.allowed, adding: $newAllowed)
            if !policy.web.allowListOnly {
                HostList(title: "Never Allow", hosts: $policy.web.blocked, adding: $newBlocked)
            }
        }
        .navigationTitle("Websites")
        .navigationBarTitleDisplayMode(.inline)
    }
}

struct HostList: View {
    let title: String
    @Binding var hosts: [String]
    @Binding var adding: String

    var body: some View {
        Section(title) {
            ForEach(hosts, id: \.self) { Text($0) }
                .onDelete { hosts.remove(atOffsets: $0) }
            HStack {
                TextField("Add Website", text: $adding)
                    .keyboardType(.URL).textInputAutocapitalization(.never).autocorrectionDisabled()
                    .onSubmit(add)
                Button(action: add) { Image(systemName: "plus.circle.fill") }
                    .disabled(!adding.contains("."))
            }
        }
    }

    private func add() {
        var h = adding.trimmingCharacters(in: .whitespaces).lowercased()
        for prefix in ["https://", "http://", "www."] where h.hasPrefix(prefix) { h.removeFirst(prefix.count) }
        h = String(h.split(separator: "/").first ?? "")
        if h.contains("."), !hosts.contains(h) { hosts.append(h) }
        adding = ""
    }
}

// MARK: - iPhones: Apple's own Screen Time

/// Apple only lets apps limit an iPhone with its paid Family Controls permission, so for iPhones
/// ReThink walks the parent through Apple's own Screen Time (which is free and built in).
struct AppleScreenTimeGuide: View {
    let childName: String

    var body: some View {
        List {
            Section {
                PageHeader(symbol: "hourglass.circle", title: "Limits on iPhone",
                           text: "On iPhone, time limits, app limits, downtime and website filters are set with Apple's Screen Time, from your own iPhone.")
                    .listRowBackground(Color.clear)
            }
            Section("Once: Family Sharing") {
                step(1, "On your iPhone, open Settings › your name › Family, and add \(childName) (or create an Apple Account for them).")
            }
            Section("Then: Screen Time") {
                step(2, "Open Settings › Screen Time and tap \(childName) under Family.")
                step(3, "Turn on Screen Time, then set Downtime, App Limits and Always Allowed.")
                step(4, "In Content & Privacy Restrictions, set Web Content to Limit Adult Websites, and turn on Ask to Buy.")
                step(5, "Set a Screen Time passcode only you know.")
            }
            Section("Keep ReThink On") {
                Text("You're told if \(childName) stops using ReThink Keyboard.")
            }
            Section {
                Link(destination: URL(string: "https://support.apple.com/108806")!) {
                    Label("Apple's Guide to Screen Time for Children", systemImage: "safari")
                }
            }
        }
        .navigationTitle("Limits on iPhone")
        .navigationBarTitleDisplayMode(.inline)
    }

    private func step(_ n: Int, _ text: String) -> some View {
        HStack(alignment: .top, spacing: 14) {
            Text("\(n)").font(.subheadline.weight(.bold)).foregroundStyle(Color.onInk)
                .frame(width: 26, height: 26).background(Circle().fill(Color.ink))
            Text(text)
        }
        .padding(.vertical, 2)
    }
}

// MARK: - Settings

struct ParentSettingsTab: View {
    @EnvironmentObject private var model: AppModel
    @State private var invite: String?
    @State private var joining = false
    @State private var removing: ParentInfo?
    @State private var removeError: String?
    @State private var confirmSignOut = false
    @State private var deleting = false
    @State private var notifications = SharedStore.shared.parentNotifications
    @State private var export: JSONFile?
    @State private var exporting = false
    @State private var exportError: String?
    @State private var editingMe = false
    @State private var emailError: String?
    @State private var emailChoice: [String: Bool] = [:]
    @AppStorage(Appearance.key) private var appearance = "system"

    var body: some View {
        NavigationStack {
            List {
                if let me = model.family?.me {
                    Section {
                        // Like the Apple Account row in Settings: tap it to change the picture, name or email.
                        Button { editingMe = true } label: {
                            HStack(spacing: 14) {
                                Avatar(name: me.name, size: 56, photo: me.photo)
                                VStack(alignment: .leading, spacing: 2) {
                                    Text(me.name).font(.title3.weight(.semibold)).foregroundStyle(Color.primary)
                                    Text(me.email).foregroundStyle(Color.secondary) // grey: plain .secondary takes the button's blue
                                }
                                Spacer()
                                Image(systemName: "chevron.right").font(.footnote.weight(.semibold)).foregroundStyle(Color(uiColor: .tertiaryLabel))
                            }
                            .padding(.vertical, 4)
                            .contentShape(Rectangle())
                        }
                        .accessibilityHint("Change your picture, name or email")
                        NavigationLink("Change Password") { ChangePasswordView() }
                    }
                }
                PasscodeSection()
                Section {
                    ForEach(model.family?.parents ?? []) { p in
                        let row = LabeledContent(p.id == model.family?.me.id ? "\(p.name) (You)" : p.name, value: p.role == "organiser" ? "Organiser" : "Parent")
                        // The organiser can remove another parent.
                        if model.family?.me.role == "organiser", p.id != model.family?.me.id {
                            Menu {
                                Button("Remove from Family", systemImage: "person.badge.minus", role: .destructive) { removing = p }
                            } label: {
                                row.foregroundStyle(Color.primary, Color.secondary).contentShape(Rectangle())
                            }
                        } else { row }
                    }
                    Button { Task { await makeInvite() } } label: { SettingsRow(symbol: "person.badge.plus", title: "Invite a Parent") }
                    if let invite {
                        VStack(alignment: .leading, spacing: 6) {
                            Text(invite).font(.title2.monospaced().weight(.semibold)).textSelection(.enabled)
                            Text("They sign up for ReThink, then enter this code in Settings › Join a Family. It works once, for 7 days.")
                                .font(.footnote).foregroundStyle(.secondary)
                            ShareLink(item: "Join our family on ReThink with this code: \(invite)") { Label("Share Code", systemImage: "square.and.arrow.up") }
                        }
                    }
                    Button { joining = true } label: { SettingsRow(symbol: "person.2.fill", title: "Join a Family") }
                } header: {
                    Text(model.family?.family.name ?? "Family")
                }
                Section {
                    Toggle(isOn: $notifications) {
                        SettingsRow(symbol: "bell.badge.fill", title: "Alerts and Requests")
                    }
                    .onChange(of: notifications) { on in
                        if on { Task { await model.askForNotifications(); notifications = SharedStore.shared.parentNotifications } }
                        else { SharedStore.shared.parentNotifications = false }
                    }
                } header: {
                    Text("Notifications")
                }
                if let me = model.family?.me {
                    Section {
                        Toggle(isOn: emailBinding(me, \.emailAlerts, "emailAlerts")) {
                            SettingsRow(symbol: "envelope.fill", title: "Email Me Each Alert")
                        }
                        Toggle(isOn: emailBinding(me, \.weeklyEmail, "weeklyEmail")) {
                            SettingsRow(symbol: "calendar", title: "Weekly Email")
                        }
                    } header: {
                        Text("Emails")
                    } footer: {
                        if let emailError { ErrorText(message: emailError) }
                        else { Text("Sent to \(me.email). Alert emails say what an alert is about, never the message. The weekly one comes on Sundays.") }
                    }
                }
                Section {
                    // Light, dark, or as the iPhone is set (as Display & Brightness has it).
                    Picker(selection: $appearance) {
                        Text("Automatic").tag("system")
                        Text("Light").tag("light")
                        Text("Dark").tag("dark")
                    } label: {
                        SettingsRow(symbol: "circle.lefthalf.filled", title: "Appearance")
                    }
                    .onChange(of: appearance) {
                        // Once the choices' menu has closed, so it isn't in the picture that fades away.
                        Task { @MainActor in
                            try? await Task.sleep(nanoseconds: 300_000_000)
                            Appearance.apply(animated: true)
                        }
                    }
                    .accessibilityIdentifier("settings.appearance")
                }
                Section {
                    if let policyURL = URL(string: model.api.base + "/privacy.html"), policyURL.scheme?.hasPrefix("http") == true {
                        Link(destination: policyURL) { SettingsRow(symbol: "hand.raised.fill", title: "Privacy Policy") }
                    }
                    if let termsURL = URL(string: model.api.base + "/terms.html"), termsURL.scheme?.hasPrefix("http") == true {
                        Link(destination: termsURL) { SettingsRow(symbol: "doc.text.fill", title: "Terms of Service") }
                    }
                    Button { Task { await download() } } label: {
                        SettingsRow(symbol: "square.and.arrow.down.fill", title: "Download My Family's Data")
                    }
                } header: {
                    Text("Privacy")
                } footer: {
                    ErrorText(message: exportError)
                }
                if let site = URL(string: model.api.base + "/dashboard"), site.scheme?.hasPrefix("http") == true {
                    Section("Parent Website") {
                        Link(destination: site) { SettingsRow(symbol: "globe", title: "Open Parent Website") }
                    }
                }
                Section {
                    Button("Sign Out") { confirmSignOut = true }
                    Button("Delete Account", role: .destructive) { deleting = true }
                } footer: {
                    // With the build's own number (each app file made for the phone has its own), so which one is
                    // installed can be told apart.
                    Text("ReThink \(Bundle.main.object(forInfoDictionaryKey: "CFBundleShortVersionString") as? String ?? "") (build \(Bundle.main.object(forInfoDictionaryKey: "CFBundleVersion") as? String ?? ""))")
                }
            }
            .navigationTitle("Settings")
            .animation(.smooth, value: invite) // a new invite code slides in
            .animation(.smooth, value: emailError)
            // A pop-up in the middle of the screen (the user's choice), not a sheet from the button.
            .alert("Sign Out of ReThink?", isPresented: $confirmSignOut) {
                Button("Cancel", role: .cancel) {}
                Button("Sign Out", role: .destructive) { model.signOut() }
            }
            .alert("Remove \(removing?.name ?? "This Parent")?", isPresented: Binding(get: { removing != nil }, set: { if !$0 { removing = nil } }), presenting: removing) { p in
                Button("Cancel", role: .cancel) {}
                Button("Remove", role: .destructive) { Task { await remove(p) } }
            } message: { _ in
                Text("They won't see your children in ReThink any more. They keep their own account.")
            }
            .alert("Couldn't Remove", isPresented: Binding(get: { removeError != nil }, set: { if !$0 { removeError = nil } })) {
                Button("OK", role: .cancel) {}
            } message: {
                Text(removeError ?? "")
            }
            .sheet(isPresented: $joining) { JoinFamilyView() }
            .sheet(isPresented: $deleting) { DeleteAccountView() }
            // A page of its own, like Apple Account in Settings.
            .navigationDestination(isPresented: $editingMe) { MyProfilePage() }
            .fileExporter(isPresented: $exporting, document: export, contentType: .json,
                          defaultFilename: "rethink-data-\(Date().formatted(.iso8601.year().month().day()))") { _ in export = nil }
        }
    }

    /// One of the parent's email choices: shown straight away, saved to the server, put back if that fails.
    private func emailBinding(_ me: Me, _ key: KeyPath<Me, Bool?>, _ name: String) -> Binding<Bool> {
        Binding(
            get: { emailChoice[name] ?? me[keyPath: key] ?? false },
            set: { on in
                emailChoice[name] = on
                emailError = nil
                Task {
                    do {
                        try await model.api.call("PATCH", "/v1/me", token: model.token, json: [name: on])
                        await model.refreshFamily()
                    } catch {
                        emailChoice[name] = !on
                        emailError = error.localizedDescription
                    }
                }
            })
    }

    private func download() async {
        guard let token = model.token else { return }
        do {
            export = JSONFile(data: try await model.api.data("/v1/me/export", token: token))
            exportError = nil
            exporting = true
        } catch {
            exportError = error.localizedDescription
        }
    }

    private func remove(_ p: ParentInfo) async {
        guard let token = model.token else { return }
        do {
            try await model.api.call("DELETE", "/v1/family/parents/\(p.id)", token: token)
            UINotificationFeedbackGenerator().notificationOccurred(.success)
            await model.refreshFamily()
        } catch {
            removeError = error.localizedDescription
        }
    }

    private func makeInvite() async {
        guard let token = model.token else { return }
        struct Reply: Codable { let code: String }
        invite = (try? await model.api.post("/v1/family/invites", token: token, as: Reply.self))?.code
    }
}

/// The parent's own picture, name and email: from the top of Settings, or their picture at the top of Family.
struct MyProfilePage: View {
    @EnvironmentObject private var model: AppModel

    var body: some View {
        if let me = model.family?.me {
            ProfileEditor(title: "Your Profile", name: me.name, photo: me.photo, email: me.email,
                          footer: "To change your email, enter your current password too.", pushed: true) { c in
                try await model.saveMyProfile(c)
            }
        }
    }
}

struct ChangePasswordView: View {
    @EnvironmentObject private var model: AppModel
    @Environment(\.dismiss) private var dismiss
    @State private var current = ""
    @State private var new = ""
    @State private var error: String?

    var body: some View {
        Form {
            Section {
                SecureField("Current Password", text: $current).textContentType(.password)
                SecureField("New Password", text: $new).textContentType(.newPassword)
            } footer: {
                VStack(alignment: .leading) {
                    Text("At least 8 characters. You'll stay signed in here and be signed out everywhere else.")
                    ErrorText(message: error)
                }
            }
        }
        .navigationTitle("Change Password")
        .toolbar {
            ToolbarItem(placement: .confirmationAction) {
                Button("Save") {
                    Task {
                        do {
                            try await model.api.call("POST", "/v1/me/password", token: model.token, json: ["current": current, "password": new])
                            dismiss()
                        } catch { self.error = error.localizedDescription }
                    }
                }
                .disabled(current.isEmpty || new.count < 8)
            }
        }
    }
}

struct JoinFamilyView: View {
    @EnvironmentObject private var model: AppModel
    @Environment(\.dismiss) private var dismiss
    @State private var code = ""
    @State private var error: String?

    var body: some View {
        NavigationStack {
            Form {
                Section {
                    TextField("XXXX-XXXX", text: $code).textInputAutocapitalization(.characters).autocorrectionDisabled()
                        .font(.title3.monospaced())
                } footer: {
                    VStack(alignment: .leading) {
                        Text("Enter the invite code another parent made in their Settings. You'll leave your current family.")
                        ErrorText(message: error)
                    }
                }
            }
            .navigationTitle("Join a Family")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) { Button("Cancel") { dismiss() } }
                ToolbarItem(placement: .confirmationAction) {
                    Button("Join") {
                        Task {
                            do {
                                try await model.api.call("POST", "/v1/family/join", token: model.token, json: ["code": code])
                                await model.refreshAll()
                                dismiss()
                            } catch { self.error = error.localizedDescription }
                        }
                    }
                    .disabled(code.count < 9)
                }
            }
        }
        .presentationDetents([.medium])
    }
}

struct DeleteAccountView: View {
    @EnvironmentObject private var model: AppModel
    @Environment(\.dismiss) private var dismiss
    @State private var password = ""
    @State private var error: String?

    var body: some View {
        NavigationStack {
            Form {
                Section {
                    SecureField("Password", text: $password).textContentType(.password)
                } footer: {
                    VStack(alignment: .leading) {
                        Text("Deletes your account. If you're the only parent in your family, your children, their linked phones, alerts and screen time are deleted too. This can't be undone.")
                        ErrorText(message: error)
                    }
                }
                Section {
                    Button("Delete Account", role: .destructive) {
                        Task {
                            do {
                                try await model.api.call("DELETE", "/v1/me", token: model.token, json: ["password": password])
                                dismiss()
                                model.signOut()
                            } catch { self.error = error.localizedDescription }
                        }
                    }
                    .disabled(password.isEmpty)
                }
            }
            .navigationTitle("Delete Account")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar { ToolbarItem(placement: .cancellationAction) { Button("Cancel") { dismiss() } } }
        }
    }
}

/// A JSON file the parent saves with Files.
struct JSONFile: FileDocument {
    static var readableContentTypes: [UTType] { [.json] }
    let data: Data
    init(data: Data) { self.data = data }
    init(configuration: ReadConfiguration) throws { data = configuration.file.regularFileContents ?? Data() }
    func fileWrapper(configuration: WriteConfiguration) throws -> FileWrapper { FileWrapper(regularFileWithContents: data) }
}
