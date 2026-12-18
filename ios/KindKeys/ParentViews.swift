import Charts
import CoreImage.CIFilterBuiltins
import MapKit
import SwiftUI

/// A parent's ReThink: Family, Map, Alerts and Settings tabs, like Apple's own apps.
struct ParentRootView: View {
    @EnvironmentObject private var model: AppModel

    var body: some View {
        TabView {
            FamilyTab()
                .tint(.accent)
                .tabItem { Label("Family", systemImage: "figure.2.and.child.holdinghands") }
            NavigationStack {
                LiveMapView(title: "Map")
                    .navigationTitle("Map")
                    .navigationBarTitleDisplayMode(.inline)
            }
            .tint(.accent)
            .tabItem { Label("Map", systemImage: "map") }
            AlertsTab()
                .tint(.accent)
                .tabItem { Label("Alerts", systemImage: "bell") }
                .badge(model.alerts.filter { $0.receivedAt > (Date().timeIntervalSince1970 - 86400) * 1000 && !$0.isInfo }.count)
            ParentSettingsTab()
                .tint(.accent)
                .tabItem { Label("Settings", systemImage: "gear") }
        }
        .tint(Color.ink) // the tab bar: black, as the user chose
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
                } else if model.family == nil {
                    // While the family loads: rows shaped like the children's, a light passing over them.
                    Section {
                        ForEach(0..<2, id: \.self) { i in
                            HStack(spacing: 14) {
                                Circle().fill(Color(uiColor: .systemGray5)).frame(width: 48, height: 48)
                                VStack(alignment: .leading, spacing: 3) {
                                    Text(i == 0 ? "Child's name" : "Name").font(.headline)
                                    Text(i == 0 ? "1 phone · 2 hr today" : "1 phone · 45 min today").font(.subheadline)
                                }
                                Spacer()
                            }
                            .padding(.vertical, 4)
                            .placeholderLook()
                        }
                    }
                    .accessibilityLabel("Loading")
                }
                let sos = model.alerts.filter { $0.isSOS && $0.receivedAt > (Date().timeIntervalSince1970 - 86400) * 1000 }
                if !sos.isEmpty {
                    Section {
                        ForEach(sos) { a in
                            NavigationLink { AlertDetailView(alert: a) } label: { SOSRow(alert: a) }
                        }
                    } header: {
                        Text("SOS")
                    } footer: {
                        Text("In an emergency, call 112 or 999.")
                    }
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
                            Image(systemName: "person.crop.circle.badge.plus").font(.system(size: 44)).foregroundStyle(Color.ink)
                            Text("Add Your First Child").font(.headline)
                            Text("Then link their phone and choose their limits.")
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
            Avatar(name: child.name, size: 48, photo: child.photo)
            VStack(alignment: .leading, spacing: 3) {
                Text(child.name).font(.headline)
                Text(summary).font(.subheadline).foregroundStyle(.secondary)
            }
            Spacer()
        }
        .padding(.vertical, 4)
    }

    private var summary: String {
        let all = child.devices ?? []
        // ReThink for Computers checks an iPhone too: counted as a computer, not a phone.
        let computers = all.filter(\.isComputer).count
        let phones = all.count - computers
        var parts: [String] = all.isEmpty ? ["No phone linked"] : []
        if phones > 0 { parts.append(phones == 1 ? "1 phone" : "\(phones) phones") }
        if computers > 0 { parts.append(computers == 1 ? "1 computer" : "\(computers) computers") }
        if let m = child.todayMinutes, m > 0 { parts.append("\(minutesText(m)) today") }
        if let a = child.alertsToday, a > 0 { parts.append(a == 1 ? "1 alert" : "\(a) alerts") }
        return parts.joined(separator: " · ")
    }
}

/// A child asking for help: on top of the Family tab for a day.
struct SOSRow: View {
    let alert: AlertItem
    var body: some View {
        HStack(spacing: 12) {
            Image(systemName: "sos.circle.fill").font(.title2).foregroundStyle(.red).frame(width: 30)
            VStack(alignment: .leading, spacing: 2) {
                Text(alert.message).font(.headline)
                Text(agoText(ms: alert.receivedAt) + (alert.lat == nil ? " · location unknown" : ""))
                    .font(.subheadline).foregroundStyle(.secondary)
            }
        }
        .padding(.vertical, 4)
    }
}

struct RequestRow: View {
    let request: RequestItem
    @EnvironmentObject private var model: AppModel

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack(spacing: 12) {
                if request.kind == "profile" && (request.detail.photo != nil || request.detail.removePhoto == true) {
                    // The picture asked for, so the parent sees it before deciding.
                    Avatar(name: request.childName ?? "", size: 44, photo: request.detail.photo)
                } else {
                    Image(systemName: request.kind == "time" ? "hourglass" : request.kind == "app" ? "app.badge" : request.kind == "profile" ? "person.crop.circle" : "safari")
                        .font(.title3).foregroundStyle(Color.ink).frame(width: 28)
                }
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
    @State private var born: Date?
    @State private var busy = false
    @State private var error: String?
    @State private var created: Child?

    var body: some View {
        NavigationStack {
            Form {
                Section {
                    HStack { Spacer(); Avatar(name: name.isEmpty ? "?" : name, size: 84); Spacer() }
                        .listRowBackground(Color.clear)
                }
                Section {
                    TextField("First Name", text: $name).textContentType(.givenName).accessibilityIdentifier("child.name")
                }
                Section {
                    BirthDateRow(date: $born)
                } footer: {
                    Text("Optional")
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
                ChooseFeaturesView(child: child) { dismiss() }
            }
        }
    }

    private func add() async {
        guard let token = model.token else { return }
        busy = true
        defer { busy = false }
        struct Reply: Codable { let child: Child }
        do {
            var body: [String: Any] = ["name": name]
            if let born { body["birthDate"] = Child.birthFormat.string(from: born) }
            let r: Reply = try await model.api.post("/v1/children", token: token, json: body)
            await model.refreshFamily()
            created = r.child
        } catch {
            self.error = error.localizedDescription
        }
    }
}

// MARK: - Linking a phone

/// Shows a QR code and a 6-digit code for the child's phone, then asks the parent to approve it.
/// Straight after Add Child: everything ReThink can do on the child's phone, on or off, before a phone is linked.
struct ChooseFeaturesView: View {
    let child: Child
    let done: () -> Void
    @EnvironmentObject private var model: AppModel
    @State private var policy: Policy?
    @State private var busy = false
    @State private var error: String?
    @State private var linking = false

    init(child: Child, done: @escaping () -> Void) {
        self.child = child
        self.done = done
        _policy = State(initialValue: child.policy)
    }

    var body: some View {
        Form {
            Section {
                Text("You can change these later on \(child.name)'s page.")
                    .font(.subheadline).foregroundStyle(.secondary)
                    .listRowBackground(Color.clear)
                    .listRowInsets(EdgeInsets(top: 0, leading: 4, bottom: 0, trailing: 4))
            }
            if let p = Binding($policy) {
                Section {
                    Toggle(isOn: p.warns) { SettingsRow(symbol: "hand.raised.fill", title: "Message Warnings") }
                    Toggle(isOn: p.keyboard.alerts) { SettingsRow(symbol: "exclamationmark.bubble.fill", title: "Hurtful Message Alerts") }
                    Toggle(isOn: p.keyboard.wellbeing) { SettingsRow(symbol: "heart.fill", title: "Wellbeing Alerts") }
                    Toggle(isOn: p.incomingOn) { SettingsRow(symbol: "tray.and.arrow.down.fill", title: "Incoming Messages", value: "Android") }
                    Toggle(isOn: p.photosOn) { SettingsRow(symbol: "photo.fill", title: "Photo Checks") }
                } header: {
                    Text("Messages")
                } footer: {
                    Text("Wellbeing Alerts tell you if \(child.name) seems to be struggling. Photo Checks tell you if a new picture on their phone may show nudity; the picture never leaves the phone.")
                }
                Section {
                    Toggle(isOn: p.dailyLimitsOn) { SettingsRow(symbol: "hourglass", title: "Daily Limits") }
                    Toggle(isOn: p.screenTime.downtime.enabled) { SettingsRow(symbol: "moon.fill", title: "Downtime") }
                    Toggle(isOn: p.screenTime.schoolTime.enabled) { SettingsRow(symbol: "graduationcap.fill", title: "School Time") }
                    Toggle(isOn: p.apps.approveNew) { SettingsRow(symbol: "checkmark.seal.fill", title: "Ask to Use New Apps") }
                } header: {
                    Text("Screen Time")
                } footer: {
                    Text("Daily limits start at 2 hours on school days and 3 at weekends.")
                }
                Section {
                    Toggle(isOn: p.web.blockAdult) { SettingsRow(symbol: "hand.raised.slash.fill", title: "Block Adult Websites") }
                    Toggle(isOn: p.web.safeSearch) { SettingsRow(symbol: "magnifyingglass", title: "SafeSearch") }
                    Toggle(isOn: p.searchAlertsOn) { SettingsRow(symbol: "exclamationmark.magnifyingglass", title: "Worrying Searches") }
                } header: {
                    Text("Websites")
                } footer: {
                    Text("You're told about worrying searches straight away.")
                }
                Section {
                    Toggle(isOn: p.location.enabled) { SettingsRow(symbol: "location.fill", title: "Share Location") }
                    Toggle(isOn: p.placeAlertsOn) { SettingsRow(symbol: "mappin.circle.fill", title: "Arrive & Leave Alerts") }
                } header: {
                    Text("Location")
                } footer: {
                    Text("For places you add, like Home or School.")
                }
                Section {
                    Toggle(isOn: p.sosButton) { SettingsRow(symbol: "sos.circle.fill", title: "SOS Button") }
                    Toggle(isOn: p.requestsOn) { SettingsRow(symbol: "hand.raised.fill", title: "Requests") }
                    Toggle(isOn: p.uninstallProtection) { SettingsRow(symbol: "lock.fill", title: "Uninstall Protection", value: "Android") }
                } header: {
                    Text("On \(child.name)'s Phone")
                } footer: {
                    Text("Requests let \(child.name) ask for more time, an app or a website.")
                }
            }
            if let error { Section { ErrorText(message: error) } }
        }
        .navigationTitle("Choose What's On")
        .navigationBarTitleDisplayMode(.inline)
        .toolbar {
            ToolbarItem(placement: .confirmationAction) {
                Button("Next") { Task { await next() } }
                    .disabled(busy)
                    .accessibilityIdentifier("features.next")
            }
        }
        .navigationDestination(isPresented: $linking) { LinkPhoneView(child: child, done: done) }
    }

    private func next() async {
        guard let token = model.token else { return }
        guard let policy else { linking = true; return }
        busy = true
        defer { busy = false }
        do {
            try await model.api.put("/v1/children/\(child.id)/policy", token: token, value: ["policy": policy])
            linking = true
        } catch {
            self.error = error.localizedDescription
        }
    }
}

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
                    if link?.device?.platform == "computer" {
                        PageHeader(symbol: "checkmark.circle.fill", title: "Computer Linked",
                                   text: "\(link?.device?.name ?? "The computer") will check \(child.name)'s iPhone. Next, connect the iPhone to it with a cable: the app shows you how.")
                    } else {
                        PageHeader(symbol: "checkmark.circle.fill", title: "Phone Linked",
                                   text: "\(link?.device?.name ?? "The phone") now belongs to \(child.name). Next, \(child.name) turns on \(link?.device?.platform == "android" ? "ReThink Protection" : "ReThink Keyboard"): the app shows them how.")
                    }
                } else if let link, link.status == "claimed", let phone = link.device {
                    if phone.platform == "computer" {
                        PageHeader(symbol: "laptopcomputer", title: "Approve This Computer?",
                                   text: "“\(phone.name)” wants to check \(child.name)'s iPhone.\(phone.model.map { " (\($0))" } ?? "") Only approve it if it's your computer.")
                    } else {
                        PageHeader(symbol: phone.platform == "ios" ? "iphone" : "smartphone", title: "Approve This Phone?",
                                   text: "“\(phone.name)” wants to link to \(child.name).\(phone.model.map { " (\($0))" } ?? "")")
                    }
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
                    PageHeader(symbol: "exclamationmark.triangle", title: "Couldn't Make a Code", text: error)
                } else {
                    ProgressView().tint(Color(.systemGray)).padding(.top, 80)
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
    /// The day whose bar was tapped ("yyyy-MM-dd"), or nil for today.
    @State private var pickedDay: String?
    /// The week's bars rise from the bottom the first time the page shows them.
    @State private var barsUp = false
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @State private var error: String?
    @State private var addingPhone = false
    @State private var confirmRemove = false
    @State private var addingPlace = false
    @State private var saving: Task<Void, Never>?
    @State private var unlinkCode: UnlinkCode?
    @State private var codeError: String?
    @State private var editing = false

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
                activity(detail.child)
                keyboard(policy: policy)
                location(detail, policy: policy)
                phoneSection(detail.child.name, policy: policy)
                Section {
                    NavigationLink { AlertsList(childId: childId, title: "\(detail.child.name)'s Alerts") } label: {
                        SettingsRow(symbol: "bell.fill", title: "Alerts",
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
                loading
            }
        }
        .navigationTitle(detail?.child.name ?? "")
        .navigationBarTitleDisplayMode(.inline)
        .toolbar {
            if detail != nil { ToolbarItem(placement: .primaryAction) { Button("Edit") { editing = true } } }
        }
        .navigationDestination(isPresented: $editing) {
            if let child = detail?.child {
                ProfileEditor(title: "\(child.name)'s Profile", name: child.name, photo: child.photo, maxName: 40,
                              withBirth: true, birthDate: child.birthDate, pushed: true) { c in
                    try await model.saveChildProfile(child, c)
                    await load()
                }
            }
        }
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
        .sheet(isPresented: $addingPlace) {
            AddPlaceView(childName: detail?.child.name ?? "your child",
                         start: detail?.location.map { CLLocationCoordinate2D(latitude: $0.lat, longitude: $0.lon) }) { place in
                policy?.location.places = (policy?.location.places ?? []) + [place]
            }
        }
        .confirmationDialog("Remove \(detail?.child.name ?? "this child")?", isPresented: $confirmRemove, titleVisibility: .visible) {
            Button("Remove", role: .destructive) { Task { await remove() } }
        }
        .sheet(item: $unlinkCode) { c in UnlinkCodeView(childName: detail?.child.name ?? "your child", code: c) }
        .alert("Couldn't Make an Unlink Code", isPresented: Binding(get: { codeError != nil }, set: { if !$0 { codeError = nil } })) {
            Button("OK") {}
        } message: {
            Text(codeError ?? "")
        }
    }

    /// While the page loads: grey shapes where the picture, screen time and phones will be, a light passing over them.
    @ViewBuilder private var loading: some View {
        Section {
            VStack(spacing: 8) {
                Circle().fill(Color(uiColor: .systemGray5)).frame(width: 80, height: 80)
                Text("Child's name").font(.title2.bold())
            }
            .frame(maxWidth: .infinity)
            .placeholderLook()
            .accessibilityLabel("Loading")
            .listRowBackground(Color.clear)
        }
        Section {
            VStack(alignment: .leading, spacing: 6) {
                Text("Today").font(.subheadline)
                Text("2 hr 30 min").font(.system(.largeTitle, design: .rounded).weight(.semibold))
            }
            .padding(.vertical, 6)
            .placeholderLook()
            SettingsRow(symbol: "hourglass.badge.plus", title: "Give Extra Time Today").placeholderLook()
        }
        Section { SettingsRow(symbol: "iphone", title: "Child's phone", value: "Seen just now").placeholderLook() }
    }

    // MARK: Sections

    private func header(_ child: Child) -> some View {
        Section {
            VStack(spacing: 8) {
                // Their picture: tap it to change it, or their name.
                Button { editing = true } label: { Avatar(name: child.name, size: 80, photo: child.photo) }
                    .buttonStyle(.plain)
                    .accessibilityLabel("Edit \(child.name)'s Profile")
                Text(child.name).font(.title2.bold())
                if let age = child.age {
                    Text("Age \(age)").foregroundStyle(.secondary)
                }
            }
            .frame(maxWidth: .infinity)
            .listRowBackground(Color.clear)
        }
    }

    private func screenTime(_ d: ChildDetail) -> some View {
        // Tapping a day's bar shows that day's total and top apps; today is shown at first.
        let picked = pickedDay ?? d.today.day
        let isToday = picked == d.today.day
        let shown = week.first { $0.day == picked } ?? week.last
        let title = isToday ? "Today"
            : Calendar.current.isDateInYesterday(date(of: picked)) ? "Yesterday"
            : date(of: picked).formatted(.dateTime.weekday(.wide))
        let counted = week.contains(where: { $0.minutes > 0 })
        return Section {
            VStack(alignment: .leading, spacing: 6) {
                Text(title).font(.subheadline).foregroundStyle(.secondary)
                    .contentTransition(.opacity)
                Text(minutesText(isToday ? d.today.minutes : shown?.minutes ?? 0)).font(.system(.largeTitle, design: .rounded).weight(.semibold))
                    .contentTransition(.numericText())
                if isToday, let b = d.today.bonusMinutes, b > 0 {
                    Text("Includes \(minutesText(b)) of extra time").font(.footnote).foregroundStyle(.secondary)
                }
                if counted {
                    Chart {
                        ForEach(week, id: \.day) { day in
                            BarMark(x: .value("Day", date(of: day.day), unit: .day), y: .value("Minutes", barsUp ? day.minutes : 0))
                                .foregroundStyle(day.day == picked ? Color.ink : Color(uiColor: .systemGray3))
                                .cornerRadius(4)
                        }
                        // Unseen, at the week's most: the scale on the right stays put while the bars rise.
                        RuleMark(y: .value("Minutes", week.map(\.minutes).max() ?? 0))
                            .opacity(0)
                            .accessibilityHidden(true)
                    }
                    .onAppear {
                        guard !barsUp else { return }
                        if reduceMotion { barsUp = true } else { withAnimation(.smooth(duration: 0.7).delay(0.15)) { barsUp = true } }
                    }
                    .chartOverlay { proxy in
                        GeometryReader { geo in
                            Rectangle().fill(.clear).contentShape(Rectangle())
                                .onTapGesture { location in
                                    guard let plot = proxy.plotFrame else { return }
                                    let x = location.x - geo[plot].origin.x
                                    guard let tapped: Date = proxy.value(atX: x),
                                          let hit = week.first(where: { Calendar.current.isDate(date(of: $0.day), inSameDayAs: tapped) })
                                    else { return }
                                    pickedDay = hit.day == d.today.day ? nil : hit.day
                                }
                        }
                    }
                    .sensoryFeedback(.selection, trigger: pickedDay)
                    .accessibilityHint("Tap a day to see it.")
                    // One letter under each day, as in Apple's Screen Time.
                    .chartXAxis {
                        AxisMarks(values: .stride(by: .day)) { _ in
                            AxisValueLabel(format: .dateTime.weekday(.narrow), centered: true)
                        }
                    }
                    .chartYAxis { AxisMarks(position: .trailing) }
                    .frame(height: 130)
                    .padding(.top, 6)
                }
            }
            .padding(.vertical, 6)
            .animation(.smooth(duration: 0.25), value: pickedDay)
            if let top = shown?.apps.prefix(3), !top.isEmpty {
                ForEach(Array(top), id: \.package) { app in
                    HStack { Text(app.name); Spacer(); Text(minutesText(app.minutes)).foregroundStyle(.secondary) }
                }
            } else if counted {
                Text(isToday ? "No screen time yet today" : "No screen time counted").foregroundStyle(.secondary)
            }
            TimeActionRow(title: "Give Extra Time", values: minuteSteps(5, 240, by: 5), start: 30, action: "Give Time",
                          pick: { m in Task { await giveTime(m) } }) {
                SettingsRow(symbol: "hourglass.badge.plus", title: "Give Extra Time Today")
            }
            // Extra time given today can be taken back, up to all of it.
            if let given = d.today.bonusMinutes, given > 0 {
                TimeActionRow(title: "Take Away Extra Time", values: minuteSteps(5, max(5, given - given % 5), by: 5, keep: given).filter { $0 <= given },
                              start: given, action: "Take Away", pick: { m in Task { await giveTime(-m) } }) {
                    SettingsRow(symbol: "minus.circle", title: "Take Away Extra Time")
                }
            }
        } header: {
            Text("Screen Time")
        } footer: {
            if d.child.devices?.contains(where: \.isIPhone) == true {
                Text("For an iPhone, see Settings › Screen Time › \(d.child.name) on your iPhone.")
            }
        }
    }

    private func phones(_ d: ChildDetail) -> some View {
        let linked = !(d.child.devices ?? []).isEmpty
        return Section {
            ForEach(d.child.devices ?? []) { device in
                NavigationLink { DeviceDetailView(device: device) } label: { DeviceRow(device: device) }
            }
            Button { addingPhone = true } label: { Label("Add Phone", systemImage: "plus.circle.fill") }
                .accessibilityIdentifier("child.addPhone")
            if linked {
                Button { Task { await makeUnlinkCode() } } label: { Label("Unlink Code", systemImage: "key.fill") }
            }
        } header: {
            Text((d.child.devices ?? []).contains(where: \.isComputer) ? "Phones and Computers" : "Phones")
        } footer: {
            if linked {
                Text("\(d.child.name) needs an unlink code from you to unlink their phone.")
            }
        }
    }

    private func makeUnlinkCode() async {
        guard let token = model.token else { return }
        do { unlinkCode = try await model.api.post("/v1/children/\(childId)/unlink-code", token: token) }
        catch { codeError = error.localizedDescription }
    }

    private func limits(_ d: ChildDetail, policy: Binding<Policy>) -> some View {
        let hasIPhone = d.child.devices?.contains(where: \.isIPhone) == true
        return Section {
            NavigationLink { ScreenTimeEditor(policy: policy) } label: {
                SettingsRow(symbol: "hourglass", title: "Daily Limits & Downtime",
                            value: policy.wrappedValue.screenTime.enabled || policy.wrappedValue.screenTime.downtime.enabled ? "On" : "Off")
            }
            NavigationLink { RoutinesView(childName: d.child.name, policy: policy) } label: {
                let r = policy.wrappedValue.screenTime.routines ?? []
                SettingsRow(symbol: "calendar.badge.clock", title: "Routines", value: r.isEmpty ? "None" : "\(r.filter(\.enabled).count) on")
            }
            NavigationLink { AppsEditor(childId: childId, policy: policy) } label: {
                SettingsRow(symbol: "square.grid.2x2.fill", title: "Apps",
                            value: policy.wrappedValue.apps.blocked.isEmpty && policy.wrappedValue.apps.limits.isEmpty ? nil
                                : "\(policy.wrappedValue.apps.limits.count) limits · \(policy.wrappedValue.apps.blocked.count) blocked")
            }
            NavigationLink { CategoryLimitsEditor(childId: childId, policy: policy) } label: {
                let n = policy.wrappedValue.apps.categoryLimits?.count ?? 0
                SettingsRow(symbol: "square.stack.3d.up.fill", title: "Category Limits", value: n == 0 ? nil : n == 1 ? "1 limit" : "\(n) limits")
            }
            Toggle(isOn: policy.apps.approveNew) {
                SettingsRow(symbol: "checkmark.seal.fill", title: "Approve New Apps")
            }
            NavigationLink { WebEditor(policy: policy) } label: {
                SettingsRow(symbol: "safari.fill", title: "Websites",
                            value: policy.wrappedValue.web.allowListOnly ? "Allowed only" : policy.wrappedValue.web.blockAdult ? "Adult blocked" : "Off")
            }
            if hasIPhone {
                NavigationLink { AppleScreenTimeGuide(childName: d.child.name) } label: {
                    SettingsRow(symbol: "apple.logo", title: "Limits on iPhone")
                }
            }
        } header: {
            Text("Limits")
        }
    }

    private func activity(_ child: Child) -> some View {
        Section {
            NavigationLink { DayTimelineView(child: child) } label: { SettingsRow(symbol: "chart.line.uptrend.xyaxis", title: "Timeline") }
            NavigationLink { HistoryView(child: child) } label: { SettingsRow(symbol: "clock.arrow.circlepath", title: "Web & YouTube History") }
        } header: {
            Text("Activity")
        } footer: {
            Text("Their day in order, and the websites, videos and searches on their Android phone.")
        }
    }

    private func keyboard(policy: Binding<Policy>) -> some View {
        Section {
            Toggle(isOn: policy.warns) {
                SettingsRow(symbol: "hand.raised.fill", title: "Message Warnings")
            }
            Toggle(isOn: policy.keyboard.alerts) {
                SettingsRow(symbol: "exclamationmark.bubble.fill", title: "Hurtful Message Alerts")
            }
            Toggle(isOn: policy.keyboard.shareText) {
                SettingsRow(symbol: "text.bubble.fill", title: "Include the Message")
            }
            .disabled(!policy.wrappedValue.keyboard.alerts)
            Toggle(isOn: policy.keyboard.wellbeing) {
                SettingsRow(symbol: "heart.fill", title: "Wellbeing Alerts")
            }
            Toggle(isOn: Binding(get: { policy.wrappedValue.keyboard.incoming ?? false }, set: { policy.wrappedValue.keyboard.incoming = $0 })) {
                SettingsRow(symbol: "tray.and.arrow.down.fill", title: "Incoming Messages", value: "Android")
            }
            Toggle(isOn: Binding(get: { policy.wrappedValue.keyboard.photos ?? false }, set: { policy.wrappedValue.keyboard.photos = $0 })) {
                SettingsRow(symbol: "photo.fill", title: "Photo Checks")
            }
        } header: {
            Text("Messages")
        } footer: {
            Text("Wellbeing Alerts tell you if your child seems to be struggling. Incoming Messages checks messages they get, for bullying. Photo Checks tell you if a new picture on their phone may show nudity; the picture never leaves the phone.")
        }
    }

    private func phoneSection(_ name: String, policy: Binding<Policy>) -> some View {
        Section {
            Toggle(isOn: policy.sosButton) { SettingsRow(symbol: "sos.circle.fill", title: "SOS Button") }
            Toggle(isOn: policy.requestsOn) { SettingsRow(symbol: "hand.raised.fill", title: "Requests") }
            Toggle(isOn: policy.uninstallProtection) { SettingsRow(symbol: "lock.fill", title: "Uninstall Protection", value: "Android") }
        } header: {
            Text("On \(name)'s Phone")
        } footer: {
            Text("Requests let \(name) ask for more time, an app or a website.")
        }
    }

    private func location(_ d: ChildDetail, policy: Binding<Policy>) -> some View {
        Section {
            Toggle(isOn: policy.location.enabled) {
                SettingsRow(symbol: "location.fill", title: "Share Location")
            }
            if policy.wrappedValue.location.enabled {
                if let place = d.location {
                    let pin = CLLocationCoordinate2D(latitude: place.lat, longitude: place.lon)
                    Map(initialPosition: .region(MKCoordinateRegion(center: pin, latitudinalMeters: 1200, longitudinalMeters: 1200))) {
                        Marker(d.child.name, coordinate: pin).tint(Color.ink)
                    }
                    .frame(height: 200)
                    .clipShape(RoundedRectangle(cornerRadius: 14, style: .continuous))
                    .listRowInsets(EdgeInsets(top: 8, leading: 8, bottom: 8, trailing: 8))
                    Text("\(place.deviceName ?? "Phone") · \(agoText(ms: place.at))").font(.footnote).foregroundStyle(.secondary)
                    NavigationLink {
                        LiveMapView(focus: d.child.id).navigationTitle("Map").navigationBarTitleDisplayMode(.inline)
                    } label: {
                        Label("See on Map", systemImage: "map")
                    }
                    NavigationLink { DayTimelineView(child: d.child, placesOnly: true) } label: {
                        Label("Location History", systemImage: "point.topleft.down.to.point.bottomright.curvepath")
                    }
                } else {
                    Text("No location yet. \(d.child.name)'s phone will ask them to allow it.").foregroundStyle(.secondary)
                }
                Button { Task { await locate(d) } } label: { Label("Update Location Now", systemImage: "location.magnifyingglass") }
                Toggle(isOn: Binding(get: { policy.wrappedValue.location.placeAlerts ?? true }, set: { policy.wrappedValue.location.placeAlerts = $0 })) {
                    SettingsRow(symbol: "mappin.and.ellipse", title: "Arrive & Leave Alerts")
                }
                ForEach(policy.wrappedValue.location.places ?? []) { place in
                    NavigationLink {
                        LiveMapView(pin: MapPin(lat: place.lat, lon: place.lon, title: place.name, note: "A place you saved"))
                            .navigationTitle(place.name).navigationBarTitleDisplayMode(.inline)
                    } label: {
                        SettingsRow(symbol: place.name.lowercased() == "home" ? "house.fill" : "mappin",
                                    title: place.name, value: place.radius >= 1000 ? "Within 1 km" : "Within \(Int(place.radius)) m")
                    }
                }
                .onDelete { policy.wrappedValue.location.places?.remove(atOffsets: $0) }
                if (policy.wrappedValue.location.places?.count ?? 0) < 20 {
                    Button { addingPlace = true } label: { Label("Add Place", systemImage: "plus.circle.fill") }
                }
            }
        } header: {
            Text("Location")
        } footer: {
            if policy.wrappedValue.location.enabled, !(policy.wrappedValue.location.places ?? []).isEmpty {
                Text("Swipe left on a place to remove it.")
            }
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

    /// The server's "yyyy-MM-dd" day as midnight on that day here.
    private func date(of day: String) -> Date {
        let f = DateFormatter()
        f.calendar = Calendar(identifier: .gregorian)
        f.locale = Locale(identifier: "en_US_POSIX")
        f.dateFormat = "yyyy-MM-dd"
        return f.date(from: day) ?? Date()
    }
}

struct DeviceRow: View {
    let device: Device
    var body: some View {
        HStack(spacing: 14) {
            Image(systemName: device.isComputer ? "laptopcomputer" : device.isIPhone ? "iphone" : "smartphone")
                .font(.title2).foregroundStyle(.secondary).frame(width: 30)
            VStack(alignment: .leading, spacing: 2) {
                Text(device.name)
                Text(subtitle).font(.footnote).foregroundStyle(.secondary)
            }
            Spacer()
            if device.locked { Image(systemName: "lock.fill").foregroundStyle(.secondary) }
            if problems > 0 { Image(systemName: "exclamationmark.triangle.fill").foregroundStyle(.secondary) }
        }
    }

    private var problems: Int { device.status?.protections?.values.filter { !$0 }.count ?? 0 }

    private var subtitle: String {
        var parts = [device.isComputer ? "Checked \(agoText(ms: device.lastSeen).lowercased())" : "Seen \(agoText(ms: device.lastSeen).lowercased())"]
        if let b = device.status?.battery { parts.append("\(Int(b * 100))% battery") }
        return parts.joined(separator: " · ")
    }
}

/// An unlink code from the server: six digits that work once, until expiresAt (ms).
struct UnlinkCode: Codable, Identifiable {
    let code: String
    let expiresAt: Double
    var id: String { code }
}

/// Shows an unlink code for the child to type on their phone, its numbers popping up, and how long it lasts.
struct UnlinkCodeView: View {
    let childName: String
    let code: UnlinkCode
    @Environment(\.dismiss) private var dismiss

    var body: some View {
        let ends = dateFrom(ms: code.expiresAt)
        NavigationStack {
            VStack(spacing: 18) {
                Text("Enter this on \(childName)'s phone to unlink it from ReThink. It works once.")
                    .foregroundStyle(.secondary)
                    .multilineTextAlignment(.center)
                PoppingDigits(code: code.code)
                TimelineView(.periodic(from: .now, by: 1)) { context in
                    let s = max(0, Int(ends.timeIntervalSince(context.date).rounded()))
                    Text(s > 0 ? "Runs out in \(s / 60):\(String(format: "%02d", s % 60))" : "This code has run out. Make a new one.")
                        .font(.footnote.monospacedDigit())
                        .foregroundStyle(.secondary)
                        .contentTransition(.numericText(countsDown: true))
                        .animation(.default, value: s)
                }
                Spacer()
            }
            .padding(24)
            .navigationTitle("Unlink Code")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar { ToolbarItem(placement: .confirmationAction) { Button("Done") { dismiss() } } }
        }
        .presentationDetents([.medium])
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
        "keyboard": "ReThink Keyboard", "keyboardInUse": "Keyboard In Use", "fullAccess": "Keyboard Full Access", "guard": "Message Check",
        "usageAccess": "Screen Time Access", "deviceAdmin": "Uninstall Protection", "location": "Location Access",
        "notifications": "Notifications", "webFilter": "Website Filter", "incoming": "Incoming Message Check", "photos": "Photo Checks",
        "autoTime": "Automatic Date & Time", "noDebugging": "Developer Options Off",
    ]

    var body: some View {
        List {
            Section {
                TextField("Name", text: $device.name).onSubmit { Task { await rename() } }
                LabeledContent("Model", value: device.model ?? (device.isComputer ? "Computer" : device.isIPhone ? "iPhone" : "Android phone"))
                if let os = device.osVersion { LabeledContent("System", value: os) }
                if let b = device.status?.battery {
                    LabeledContent("Battery", value: "\(Int(b * 100))%\(device.status?.charging == true ? ", charging" : "")")
                }
                LabeledContent(device.isComputer ? "Last Checked" : "Last Seen", value: agoText(ms: device.lastSeen))
                if let used = device.status?.keyboardUsedAt {
                    LabeledContent("Keyboard Last Used", value: agoText(ms: used))
                }
                LabeledContent("Linked", value: dateFrom(ms: device.createdAt).formatted(date: .abbreviated, time: .omitted))
            }
            if let p = device.status?.protections, !p.isEmpty {
                Section("Protection") {
                    ForEach(p.keys.sorted(), id: \.self) { k in
                        HStack {
                            Text(labels[k] ?? k)
                            Spacer()
                            Image(systemName: p[k] == true ? "checkmark.circle.fill" : "xmark.circle.fill")
                                .foregroundStyle(p[k] == true ? Color.ink : Color.red)
                        }
                    }
                }
            }
            if !device.isComputer { Section {
                if !device.isIPhone {
                    Toggle(isOn: Binding(get: { device.locked }, set: { v in device.locked = v; Task { await lock(v) } })) {
                        HStack(spacing: 14) {
                            // The lock closes or opens with the switch.
                            SettingsIcon(symbol: device.locked ? "lock.fill" : "lock.open.fill")
                                .contentTransition(.symbolEffect(.replace))
                            Text("Lock Phone Now")
                        }
                        .animation(.default, value: device.locked)
                    }
                }
                Button { Task { await command("ring") } } label: { Label("Play Sound", systemImage: "speaker.wave.2.fill") }
                Button { Task { await command("locate") } } label: { Label("Update Location", systemImage: "location.fill") }
            } footer: {
                if let sent { Text(sent).transition(.opacity) }
                else if device.isIPhone { Text("To lock an iPhone, use Downtime in Apple's Screen Time.") }
            }
            .animation(.smooth, value: sent) }
            Section {
                Button(device.isComputer ? "Unlink This Computer" : "Unlink This Phone", role: .destructive) { confirmUnlink = true }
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

/// What an alert is about (the server sends it as category): its name, its symbol, and what a parent can do,
/// for a message the child sent, one they got, or a search. The same words as on Android and the website.
struct AlertType {
    let title: String
    let symbol: String
    let tips: [String: [String]]

    static let order = ["bullying", "mental_health", "eating", "sexual", "drugs", "violence", "grooming", "nudity", "sos", "places", "notice"]
    static let all: [String: AlertType] = [
        "bullying": AlertType(title: "Bullying", symbol: "exclamationmark.bubble.fill", tips: [
            "sent": ["Talk with them calmly, in private. Ask what was going on before they sent it.",
                     "Help them think about how it felt for the person who read it.",
                     "Agree together on how to put it right, like saying sorry.",
                     "If it keeps happening, their school may be able to help."],
            "received": ["Tell them they're not in trouble, and that you're glad you know.",
                         "They shouldn't reply. Keep the messages in case they're needed.",
                         "Block and report the person in the app.",
                         "If it's someone from school, let the school know."]]),
        "mental_health": AlertType(title: "Mental Health", symbol: "heart.fill", tips: ["any": [
            "Find a quiet time to check in. Ask how they've been feeling, and listen without judging.",
            "Take it seriously, even if it seems small or like a joke.",
            "If you think they may be in danger, call 112 or 999 now.",
            "Their doctor can help, and so can Samaritans, any time, on 116 123."]]),
        "eating": AlertType(title: "Eating & Body Image", symbol: "fork.knife", tips: ["any": [
            "Ask gently how they feel about food and their body. Try not to comment on weight or looks.",
            "Keep talk of diets, and of good and bad foods, out of home.",
            "If you're worried, talk to their doctor. Eating disorders are easier to treat early."]]),
        "sexual": AlertType(title: "Sexual Content", symbol: "eye.slash.fill", tips: [
            "sent": ["Talk calmly about what's OK to share, and that messages and pictures can be saved and passed on.",
                     "Ask who they were talking to, and whether they know them in real life.",
                     "Stay calm, so they'll come to you next time."],
            "received": ["Ask whether they know the person, and how the message made them feel.",
                         "Remind them they never have to reply, or send anything back.",
                         "Block and report anyone who sends sexual messages to a child."],
            "search": ["Talk openly about what they were looking for, and answer their questions honestly for their age.",
                       "The Website Filter can block adult sites."]]),
        "drugs": AlertType(title: "Drugs & Alcohol", symbol: "pills.fill", tips: ["any": [
            "Ask what they know and what they've heard from friends, without lecturing.",
            "Be honest about the risks, and let them know they can always call you for a lift, no questions asked.",
            "Look out for other changes, in friends, sleep, mood or money."]]),
        "violence": AlertType(title: "Violence", symbol: "bolt.fill", tips: ["any": [
            "Ask what was said, and whether anyone could be hurt.",
            "If someone was threatened or a weapon was mentioned, take it seriously: tell the school, or the police.",
            "Help them find other ways to deal with anger, like walking away or talking to you."]]),
        "grooming": AlertType(title: "Predators", symbol: "person.fill.xmark", tips: ["any": [
            "Ask how they know this person. An adult who flatters them, asks for secrets or pictures, or wants to talk somewhere private is a warning sign.",
            "Make sure they know they're not in trouble for telling you.",
            "Keep the messages, block the person, and report them to the app and to the police."]]),
        "nudity": AlertType(title: "Nudity", symbol: "photo.fill", tips: ["any": [
            "The picture stayed on their phone. ReThink only tells you it may show nudity.",
            "Talk calmly about why sharing pictures like this is risky, even with someone they trust.",
            "If an adult asked for it, or it's being passed around, tell the police."]]),
        "sos": AlertType(title: "SOS", symbol: "sos", tips: ["any": [
            "Call them now.",
            "If you can't reach them and you're worried, call 112 or 999.",
            "Where they were when they pressed it is on the map."]]),
        "places": AlertType(title: "Places", symbol: "mappin.and.ellipse", tips: [:]),
        "notice": AlertType(title: "Notice", symbol: "shield.fill", tips: [:]),
    ]

    static func of(_ a: AlertItem) -> AlertType { all[a.category ?? ""] ?? all["bullying"]! }
    /// Which way it went: something the child sent, something they got, or a search.
    static func way(_ a: AlertItem) -> String { a.kind == "incoming" ? "received" : a.kind == "search" ? "search" : "sent" }
    static func tips(_ a: AlertItem) -> [String] { let t = of(a).tips; return t[way(a)] ?? t["any"] ?? t["sent"] ?? [] }

    /// Where it happened and who with, in words: "Message to Sam in WhatsApp", "Search in Chrome".
    static func whereText(_ a: AlertItem) -> String {
        let app = a.appName.flatMap { $0.isEmpty ? nil : " in \($0)" } ?? ""
        let who = a.recipient.flatMap { $0.isEmpty ? nil : $0 }
        if a.isSOS { return "Pressed SOS" }
        switch a.kind {
        case "place": return "Places"
        case "search": return "Search" + app
        case "incoming": return "Message" + (who.map { " from \($0)" } ?? "") + app
        case "photo": return "Photo" + app
        default: return a.isInfo ? (a.deviceName ?? "Notice") : "Message" + (who.map { " to \($0)" } ?? "") + app
        }
    }

    static func subtitle(_ a: AlertItem) -> String { [a.childName, whereText(a)].compactMap { $0 }.joined(separator: " · ") }
}

/// An alert's picture, as Bark shows it: the app it happened in (its own icon, sent by the child's phone), with
/// the child's picture on its corner. With no app's icon, the alert type's symbol on a tile.
struct AlertMark: View {
    let alert: AlertItem
    var size: CGFloat = 44
    var ring = Color(uiColor: .secondarySystemGroupedBackground)
    @State private var icon: UIImage?

    var body: some View {
        let shown = icon ?? alert.appPackage.flatMap { PhotoCache.cachedIcon($0) }
        ZStack(alignment: .bottomTrailing) {
            Group {
                if let shown {
                    Image(uiImage: shown).resizable().scaledToFit().transition(.opacity)
                } else {
                    RoundedRectangle(cornerRadius: size * 0.225, style: .continuous)
                        .fill(alert.isSOS ? Color.red : Color(uiColor: .systemGray))
                        .overlay(Image(systemName: AlertType.of(alert).symbol).font(.system(size: size * 0.42, weight: .semibold)).foregroundStyle(.white))
                }
            }
            .frame(width: size, height: size)
            .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
            if let name = alert.childName {
                Avatar(name: name, size: size * 0.48, photo: alert.childPhoto)
                    .padding(2)
                    .background(Circle().fill(ring))
            }
        }
        .frame(width: size + 6, height: size + 6)
        .accessibilityHidden(true)
        .task(id: alert.appPackage) {
            guard alert.appIcon == true, let p = alert.appPackage, PhotoCache.cachedIcon(p) == nil else { return }
            if let got = await PhotoCache.loadIcon(p) { withAnimation(.easeOut(duration: 0.2)) { icon = got } }
        }
    }
}

struct AlertsList: View {
    let childId: String?
    let title: String
    @EnvironmentObject private var model: AppModel
    /// Which alerts show, of which type, and newest or oldest first. Kept while the app is open.
    @AppStorage("alerts.show") private var show = "all"
    @State private var type: String?
    @AppStorage("alerts.oldest") private var oldest = false
    /// The one just opened from Unread: it stays in that list until the list is shown afresh.
    @State private var justRead: Int?

    private var mine: [AlertItem] { model.alerts.filter { childId == nil || $0.childId == childId } }
    private var unread: Int { mine.filter { $0.seen != true }.count }
    /// Nothing's come yet: the family is still loading.
    private var loading: Bool { mine.isEmpty && model.family == nil && model.loadError == nil }
    private var types: [String] { AlertType.order.filter { k in mine.contains { $0.category == k } } }
    private var items: [AlertItem] {
        mine.filter { a in
            (show == "unread" ? (a.seen != true || a.id == justRead) : show == "saved" ? a.saved == true : true) && (type == nil || a.category == type)
        }
        .sorted { oldest ? when($0) < when($1) : when($0) > when($1) }
    }

    var body: some View {
        let shown = items
        let ids = shown.map(\.id)
        List {
            if loading {
                // While the family loads: the picker and alerts shaped like the ones to come, a light passing over them.
                Section {
                    Capsule().fill(Color(uiColor: .systemGray5)).frame(height: 32).placeholderLook()
                        .listRowBackground(Color.clear).listRowInsets(EdgeInsets())
                }
                Section("Today") {
                    ForEach(0..<4, id: \.self) { i in
                        HStack(alignment: .top, spacing: 12) {
                            RoundedRectangle(cornerRadius: 10, style: .continuous).fill(Color(uiColor: .systemGray5)).frame(width: 40, height: 40)
                            VStack(alignment: .leading, spacing: 3) {
                                HStack { Text(i % 2 == 0 ? "Bullying" : "Mental Health").font(.headline); Spacer(); Text("3:11 PM").font(.footnote) }
                                Text("Name · Message in an app").font(.footnote)
                                Text(i % 2 == 0 ? "A message that was sent today" : "A search from this afternoon").font(.subheadline)
                            }
                        }
                        .padding(.vertical, 3)
                        .placeholderLook()
                    }
                }
                .accessibilityLabel("Loading")
            }
            if !mine.isEmpty {
                Section {
                    Picker("Show", selection: $show) {
                        Text("All").tag("all")
                        Text(unread > 0 ? "Unread (\(unread))" : "Unread").tag("unread")
                        Text("Saved").tag("saved")
                    }
                    .pickerStyle(.segmented)
                    .listRowBackground(Color.clear)
                    .listRowInsets(EdgeInsets())
                    .accessibilityIdentifier("alerts.show")
                }
            }
            ForEach(groups(shown)) { group in
                Section(group.id) {
                    ForEach(group.alerts) { a in
                        NavigationLink { AlertDetailView(alertId: a.id, first: a, ids: ids) } label: { AlertRow(alert: a) }
                            .simultaneousGesture(TapGesture().onEnded { if show == "unread" { justRead = a.id } })
                            .swipeActions { Button("Delete", role: .destructive) { Task { await model.deleteAlert(a) } } }
                            .swipeActions(edge: .leading) {
                                Button { Task { await model.reviewAlert(a.id, ["seen": a.seen != true]) } } label: {
                                    Label(a.seen == true ? "Unread" : "Read", systemImage: a.seen == true ? "envelope.badge" : "envelope.open")
                                }
                                .tint(.blue)
                            }
                    }
                }
            }
        }
        .overlay {
            if mine.isEmpty && !loading {
                ContentUnavailableView("No Alerts", systemImage: "bell.slash",
                                       description: Text("Alerts about hurtful messages, searches, SOS and places show up here."))
            } else if !mine.isEmpty && shown.isEmpty {
                ContentUnavailableView(show == "unread" ? "No New Alerts" : show == "saved" ? "No Saved Alerts" : "No Alerts Like This",
                                       systemImage: show == "saved" ? "bookmark" : "bell.slash",
                                       description: Text(show == "saved" ? "Alerts you save show up here." : ""))
            }
        }
        .toolbar {
            if !mine.isEmpty {
                ToolbarItem(placement: .topBarTrailing) {
                    Menu {
                        Button { Task { await model.readAllAlerts(childId: childId) } } label: { Label("Mark All as Read", systemImage: "envelope.open") }
                            .disabled(unread == 0)
                        if types.count > 1 {
                            Picker("Type", selection: $type) {
                                Text("All Types").tag(String?.none)
                                ForEach(types, id: \.self) { k in Label(AlertType.all[k]!.title, systemImage: AlertType.all[k]!.symbol).tag(String?.some(k)) }
                            }
                        }
                        Picker("Order", selection: $oldest) {
                            Label("Newest First", systemImage: "arrow.down").tag(false)
                            Label("Oldest First", systemImage: "arrow.up").tag(true)
                        }
                    } label: {
                        Label("Filter", systemImage: type == nil ? "line.3.horizontal.decrease.circle" : "line.3.horizontal.decrease.circle.fill")
                    }
                    .accessibilityIdentifier("alerts.filter")
                }
            }
        }
        .onChange(of: show) { justRead = nil }
        .navigationTitle(title)
        .refreshable { await model.refreshAlerts() }
    }

    private func when(_ a: AlertItem) -> Double { a.occurredAt ?? a.receivedAt }

    struct DayGroup: Identifiable { let id: String; var alerts: [AlertItem] }

    private func groups(_ list: [AlertItem]) -> [DayGroup] {
        let cal = Calendar.current
        var out: [DayGroup] = []
        for a in list {
            let d = dateFrom(ms: when(a))
            let label = cal.isDateInToday(d) ? "Today" : cal.isDateInYesterday(d) ? "Yesterday" : d.formatted(date: .complete, time: .omitted)
            if out.last?.id == label { out[out.count - 1].alerts.append(a) } else { out.append(DayGroup(id: label, alerts: [a])) }
        }
        return out
    }
}

/// One alert in a list, as Bark shows them: the app it happened in with the child on its corner, what it's
/// about, the child and where, and the start of the message. A new one has a blue dot, as in Mail.
struct AlertRow: View {
    let alert: AlertItem
    var body: some View {
        let type = AlertType.of(alert)
        HStack(alignment: .top, spacing: 12) {
            AlertMark(alert: alert)
            VStack(alignment: .leading, spacing: 3) {
                HStack(spacing: 6) {
                    if alert.seen != true { Circle().fill(Color.blue).frame(width: 9, height: 9).accessibilityLabel("New") }
                    Text(type.title).font(.headline).foregroundStyle(alert.isSOS ? Color.red : Color.ink)
                    Spacer(minLength: 4)
                    if alert.saved == true { Image(systemName: "bookmark.fill").font(.caption).foregroundStyle(.secondary).accessibilityLabel("Saved") }
                    Text(dateFrom(ms: alert.occurredAt ?? alert.receivedAt).formatted(date: .omitted, time: .shortened)).font(.footnote).foregroundStyle(.secondary)
                }
                Text(AlertType.subtitle(alert)).font(.footnote).foregroundStyle(.secondary)
                if !alert.message.isEmpty {
                    Text(alert.kind == "photo" ? "A picture that may show nudity" : alert.message).font(.subheadline).lineLimit(2)
                }
            }
        }
        .padding(.vertical, 3)
        .accessibilityElement(children: .combine)
    }
}

/// One alert's own page: what it's about, which child, which app, who it was to or from, when, the message,
/// where on the map, what a parent can do, and whether it helped. Opening it marks it read.
struct AlertDetailView: View {
    let alertId: Int
    /// The alert as the list had it, for if it's deleted while the page is open.
    let first: AlertItem
    /// The list it was opened from, for Next Alert.
    var ids: [Int] = []
    @EnvironmentObject private var model: AppModel
    @Environment(\.dismiss) private var dismiss
    @State private var confirmDelete = false

    init(alertId: Int, first: AlertItem, ids: [Int] = []) { self.alertId = alertId; self.first = first; self.ids = ids }
    init(alert: AlertItem) { self.init(alertId: alert.id, first: alert, ids: [alert.id]) }

    private var alert: AlertItem { model.alerts.first { $0.id == alertId } ?? first }

    var body: some View {
        let a = alert
        let type = AlertType.of(a)
        let way = AlertType.way(a)
        let next = ids.firstIndex(of: alertId).flatMap { i in i + 1 < ids.count ? ids[i + 1] : nil }
        List {
            Section {
                HStack(spacing: 14) {
                    AlertMark(alert: a, size: 60, ring: Color(uiColor: .systemGroupedBackground))
                    VStack(alignment: .leading, spacing: 4) {
                        Text(type.title).font(.title2.bold()).foregroundStyle(a.isSOS ? Color.red : Color.ink)
                        Text(AlertType.subtitle(a)).font(.subheadline).foregroundStyle(.secondary)
                    }
                }
                .listRowBackground(Color.clear)
                .listRowInsets(EdgeInsets(top: 4, leading: 4, bottom: 4, trailing: 4))
            }
            if !a.message.isEmpty {
                Section {
                    bubble(a, way: way)
                } header: {
                    Text(a.kind == "photo" ? "Picture" : way == "search" ? "What They Searched For" : way == "received" ? "Message They Got" : a.kind == "place" ? "What Happened" : "Message They Sent")
                } footer: {
                    if a.level == "alert" && way == "sent" && a.kind != "photo" { Text("They were warned it may be hurtful, and sent it anyway.") }
                    else if a.isWellbeing { Text("This can be a sign they're struggling.") }
                }
            }
            if let lat = a.lat, let lon = a.lon {
                Section {
                    let pin = CLLocationCoordinate2D(latitude: lat, longitude: lon)
                    Map(initialPosition: .region(MKCoordinateRegion(center: pin, latitudinalMeters: 800, longitudinalMeters: 800))) {
                        Marker(a.childName ?? "Here", coordinate: pin).tint(a.isSOS ? Color.red : Color.ink)
                    }
                    .frame(height: 180)
                    .clipShape(RoundedRectangle(cornerRadius: 14, style: .continuous))
                    .listRowInsets(EdgeInsets(top: 8, leading: 8, bottom: 8, trailing: 8))
                    NavigationLink {
                        LiveMapView(pin: MapPin(lat: lat, lon: lon, title: a.message,
                                                note: a.isSOS ? "Where they pressed SOS" : "Where it happened",
                                                at: a.occurredAt ?? a.receivedAt, sos: a.isSOS))
                            .navigationTitle(a.isSOS ? "SOS" : "Map").navigationBarTitleDisplayMode(.inline)
                    } label: {
                        Label("Show on Map", systemImage: "map")
                    }
                    .accessibilityIdentifier("alert.showOnMap")
                }
            }
            Section("Details") {
                if let c = a.childName { LabeledContent("Child", value: c) }
                if let app = a.appName, !app.isEmpty { LabeledContent("App", value: app) }
                if way != "search", let r = a.recipient, !r.isEmpty { LabeledContent(way == "received" ? "From" : "To", value: r) }
                LabeledContent("When", value: dateFrom(ms: a.occurredAt ?? a.receivedAt).formatted(date: .complete, time: .shortened))
                if let d = a.deviceName { LabeledContent("Phone", value: d) }
            }
            let tips = AlertType.tips(a)
            if !tips.isEmpty {
                Section("What You Can Do") {
                    ForEach(Array(tips.enumerated()), id: \.offset) { i, tip in
                        Label { Text(tip) } icon: { Image(systemName: "\(i + 1).circle.fill").foregroundStyle(.blue) }
                    }
                }
            }
            Section {
                HStack(spacing: 12) {
                    helpfulButton(a, yes: true)
                    helpfulButton(a, yes: false)
                }
                .listRowBackground(Color.clear)
                .listRowInsets(EdgeInsets())
            } header: {
                Text("Was This Alert Helpful?")
            } footer: {
                Text(a.helpful == nil ? "It helps ReThink tell you about the right things." : "Thanks for letting us know.")
            }
            if let next, let following = model.alerts.first(where: { $0.id == next }) {
                Section {
                    NavigationLink { AlertDetailView(alertId: next, first: following, ids: ids) } label: { Label("Next Alert", systemImage: "chevron.forward.circle") }
                }
            }
        }
        .navigationTitle(type.title)
        .navigationBarTitleDisplayMode(.inline)
        .toolbar {
            ToolbarItemGroup(placement: .topBarTrailing) {
                Button { Task { await model.reviewAlert(a.id, ["saved": a.saved != true]) } } label: {
                    Label(a.saved == true ? "Saved" : "Save", systemImage: a.saved == true ? "bookmark.fill" : "bookmark")
                }
                .accessibilityIdentifier("alert.save")
                ShareLink(item: shareText(a)) { Label("Share", systemImage: "square.and.arrow.up") }
                Button(role: .destructive) { confirmDelete = true } label: { Label("Delete", systemImage: "trash") }
                    .accessibilityIdentifier("alert.delete")
            }
        }
        .confirmationDialog("Delete This Alert?", isPresented: $confirmDelete, titleVisibility: .visible) {
            Button("Delete", role: .destructive) { Task { await model.deleteAlert(a); dismiss() } }
        } message: {
            Text("It will be deleted for every parent in your family. This can't be undone.")
        }
        .onAppear { model.markSeen(a) }
    }

    /// The message as a bubble, as in Messages: blue on the right for one they sent, grey on the left for one
    /// they got. The words that were caught are picked out.
    private func bubble(_ a: AlertItem, way: String) -> some View {
        let mine = way == "sent" && a.kind != "photo"
        let words = a.kind == "photo" ? "The picture stayed on their phone. ReThink checked it there, and only tells you it may show nudity." : a.message
        var text = AttributedString(words)
        if a.kind != "photo", let reason = a.reason?.trimmingCharacters(in: .whitespaces), reason.count >= 3,
           let range = text.range(of: reason, options: .caseInsensitive) {
            text[range].backgroundColor = mine ? Color.white.opacity(0.28) : Color.red.opacity(0.2)
            text[range].font = .body.bold()
        }
        return HStack {
            if mine { Spacer(minLength: 40) }
            HStack(alignment: .firstTextBaseline, spacing: 6) {
                if way == "search" { Image(systemName: "magnifyingglass").foregroundStyle(.secondary) }
                Text(text).textSelection(.enabled)
            }
            .padding(.horizontal, 14).padding(.vertical, 9)
            .foregroundStyle(mine ? Color.white : Color.ink)
            .background(mine ? Color.blue : Color(uiColor: .systemGray5), in: RoundedRectangle(cornerRadius: 18, style: .continuous))
            if !mine { Spacer(minLength: 40) }
        }
    }

    private func helpfulButton(_ a: AlertItem, yes: Bool) -> some View {
        let picked = a.helpful == yes
        return Button {
            let answer: Any = picked ? NSNull() : yes // the same again takes the answer back
            Task { await model.reviewAlert(a.id, ["helpful": answer]) }
        } label: {
            Label(yes ? "Yes" : "No", systemImage: picked ? (yes ? "hand.thumbsup.fill" : "hand.thumbsdown.fill") : (yes ? "hand.thumbsup" : "hand.thumbsdown"))
                .frame(maxWidth: .infinity)
                .padding(.vertical, 6)
        }
        .buttonStyle(.borderedProminent)
        .tint(picked ? Color.blue : Color(uiColor: .tertiarySystemFill))
        .foregroundStyle(picked ? Color.white : Color.blue)
        .buttonBorderShape(.capsule)
        .accessibilityAddTraits(picked ? .isSelected : [])
    }

    private func shareText(_ a: AlertItem) -> String {
        let at = dateFrom(ms: a.occurredAt ?? a.receivedAt).formatted(date: .abbreviated, time: .shortened)
        return ["ReThink alert: \(AlertType.of(a).title)", AlertType.subtitle(a), at,
                a.kind == "photo" || a.message.isEmpty ? nil : "\u{201C}\(a.message)\u{201D}"].compactMap { $0 }.joined(separator: "\n")
    }
}
