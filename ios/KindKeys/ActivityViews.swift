import SwiftUI

// MARK: - What a child did: websites, videos, searches, and their day in order

/// A website, YouTube video or search, kept by the child's Android phone for 30 days.
struct ActivityItem: Codable, Identifiable, Hashable {
    let id: Int
    let kind: String
    let at: Double
    let title: String
    let detail: String?
    let appName: String?
    let appPackage: String?
}

/// One thing in a child's day: an alert, a website, video or search, a request, or a place they were.
struct TimelineItem: Decodable, Identifiable, Hashable {
    let type: String
    let at: Double
    var until: Double?
    var lat: Double?
    var lon: Double?
    var place: String?
    var alert: AlertItem?
    var request: RequestItem?
    var activity: ActivityItem?
    let id: String

    private enum Keys: String, CodingKey { case type, at, until, lat, lon, place, alert, request }

    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: Keys.self)
        type = try c.decode(String.self, forKey: .type)
        at = try c.decode(Double.self, forKey: .at)
        until = try? c.decode(Double.self, forKey: .until)
        lat = try? c.decode(Double.self, forKey: .lat)
        lon = try? c.decode(Double.self, forKey: .lon)
        place = try? c.decode(String.self, forKey: .place)
        // Each kind is read on its own, so one the app doesn't know yet can't stop the rest showing.
        alert = try? c.decode(AlertItem.self, forKey: .alert)
        request = try? c.decode(RequestItem.self, forKey: .request)
        activity = ["site", "video", "search"].contains(type) ? try? ActivityItem(from: decoder) : nil
        id = "\(type)-\(Int(at))-\(alert?.id ?? request?.id ?? activity?.id ?? 0)"
    }
}

/// Items under one heading: a day, or a part of one.
struct Bunch<T: Hashable>: Identifiable { let id: String; var items: [T] }

/// Morning, Afternoon or Evening, for grouping a day.
private func partOfDay(_ ms: Double) -> String {
    let h = Calendar.current.component(.hour, from: dateFrom(ms: ms))
    return h < 12 ? "Morning" : h < 17 ? "Afternoon" : "Evening"
}

private func timeText(_ ms: Double) -> String { dateFrom(ms: ms).formatted(date: .omitted, time: .shortened) }

/// The app a website, video or search was in, from its icon on the child's phone, or a symbol.
struct ActivityMark: View {
    let package: String?
    let symbol: String
    @State private var icon: UIImage?

    var body: some View {
        let shown = icon ?? package.flatMap { PhotoCache.cachedIcon($0) }
        Group {
            if let shown {
                Image(uiImage: shown).resizable().scaledToFit()
            } else {
                SettingsIcon(symbol: symbol).scaleEffect(36.0 / 29.0)
            }
        }
        .frame(width: 36, height: 36)
        .accessibilityHidden(true)
        .task(id: package) {
            guard let p = package, PhotoCache.cachedIcon(p) == nil else { return }
            if let got = await PhotoCache.loadIcon(p) { withAnimation(.easeOut(duration: 0.2)) { icon = got } }
        }
    }
}

struct ActivityRow: View {
    let item: ActivityItem
    var body: some View {
        HStack(spacing: 12) {
            ActivityMark(package: item.appPackage, symbol: HistoryView.Kind(rawValue: item.kind)?.symbol ?? "safari.fill")
            VStack(alignment: .leading, spacing: 2) {
                Text(item.kind == "search" ? "\u{201C}\(item.title)\u{201D}" : item.title).lineLimit(1)
                let under = [item.detail, item.appName].compactMap { $0 }.filter { !$0.isEmpty }.joined(separator: " · ")
                if !under.isEmpty { Text(under).font(.footnote).foregroundStyle(.secondary).lineLimit(2) }
            }
            Spacer(minLength: 8)
            Text(timeText(item.at)).font(.footnote).foregroundStyle(.secondary)
        }
        .padding(.vertical, 2)
        .accessibilityElement(children: .combine)
    }
}

/// Web & YouTube History: what the child opened on their Android phone, newest first, by day.
struct HistoryView: View {
    let child: Child
    enum Kind: String, CaseIterable, Identifiable {
        case site, video, search
        var id: String { rawValue }
        var title: String { switch self { case .site: "Websites"; case .video: "Videos"; case .search: "Searches" } }
        var symbol: String { switch self { case .site: "safari.fill"; case .video: "play.rectangle.fill"; case .search: "magnifyingglass" } }
    }
    @EnvironmentObject private var model: AppModel
    @State private var kind = Kind.site
    @State private var items: [ActivityItem]?
    @State private var more = false
    @State private var error: String?

    private struct Reply: Codable { let items: [ActivityItem]; let more: Bool? }

    var body: some View {
        List {
            Section {
                Picker("Show", selection: $kind) {
                    ForEach(Kind.allCases) { Text($0.title).tag($0) }
                }
                .pickerStyle(.segmented)
                .listRowBackground(Color.clear)
                .listRowInsets(EdgeInsets())
            }
            if let error {
                Section { ErrorText(message: error) }
            } else if let items {
                if items.isEmpty {
                    Section {
                        Text("Nothing yet. \(kind.title) show here from \(child.name)'s Android phone, for 30 days.").foregroundStyle(.secondary)
                    }
                }
                ForEach(days(items)) { day in
                    Section(day.id) { ForEach(day.items) { ActivityRow(item: $0) } }
                }
                if more {
                    Section { Button("Show More") { Task { await load(before: items.last?.at) } } }
                }
            } else {
                Section {
                    ForEach(0..<6, id: \.self) { _ in
                        ActivityRow(item: ActivityItem(id: 0, kind: kind.rawValue, at: Date().timeIntervalSince1970 * 1000, title: "A website you know",
                                                       detail: "A page's title", appName: "Chrome", appPackage: nil)).placeholderLook()
                    }
                }
            }
        }
        .navigationTitle("History")
        .navigationBarTitleDisplayMode(.inline)
        .task(id: kind) { items = nil; await load() }
        .refreshable { await load() }
    }

    private func days(_ list: [ActivityItem]) -> [Bunch<ActivityItem>] {
        let cal = Calendar.current
        var out: [Bunch<ActivityItem>] = []
        for i in list {
            let d = dateFrom(ms: i.at)
            let label = cal.isDateInToday(d) ? "Today" : cal.isDateInYesterday(d) ? "Yesterday" : d.formatted(.dateTime.weekday(.wide).day().month(.wide))
            if out.last?.id == label { out[out.count - 1].items.append(i) } else { out.append(Bunch(id: label, items: [i])) }
        }
        return out
    }

    private func load(before: Double? = nil) async {
        guard let token = model.token else { return }
        do {
            var path = "/v1/children/\(child.id)/activity?kind=\(kind.rawValue)"
            if let before { path += "&before=\(Int(before))" }
            let r: Reply = try await model.api.get(path, token: token)
            items = before == nil ? r.items : (items ?? []) + r.items
            more = r.more ?? false
            error = nil
        } catch { self.error = error.localizedDescription }
    }
}

/// Timeline: a child's day in order. With placesOnly, Location History: only where they were.
struct DayTimelineView: View {
    let child: Child
    var placesOnly = false
    @EnvironmentObject private var model: AppModel
    /// Days back from today: 0 is today, up to 6.
    @State private var back = 0
    @State private var items: [TimelineItem]?
    @State private var error: String?

    private struct Reply: Decodable { let items: [TimelineItem] }

    var body: some View {
        List {
            Section {
                HStack {
                    Button { back = min(back + 1, 6) } label: { Image(systemName: "chevron.left").font(.body.weight(.semibold)) }
                        .disabled(back >= 6)
                        .accessibilityLabel("Day Before")
                    Spacer()
                    Text(dayTitle).font(.headline).contentTransition(.numericText()).animation(.smooth, value: back)
                    Spacer()
                    Button { back = max(back - 1, 0) } label: { Image(systemName: "chevron.right").font(.body.weight(.semibold)) }
                        .disabled(back == 0)
                        .accessibilityLabel("Day After")
                }
                .buttonStyle(.borderless)
            }
            if let error {
                Section { ErrorText(message: error) }
            } else if let items {
                let shown = items.filter { !placesOnly || $0.type == "place" }
                if shown.isEmpty {
                    Section {
                        Text(placesOnly ? "No places on this day. Location is kept for 7 days." : "Nothing on this day yet.").foregroundStyle(.secondary)
                    }
                }
                ForEach(parts(shown)) { part in
                    Section(part.id) { ForEach(part.items) { row($0) } }
                }
            } else {
                Section {
                    ForEach(0..<5, id: \.self) { _ in SettingsRow(symbol: "mappin", title: "Somewhere they were", value: "9:41 AM").placeholderLook() }
                }
            }
        }
        .navigationTitle(placesOnly ? "Location History" : "Timeline")
        .navigationBarTitleDisplayMode(.inline)
        .task(id: back) { items = nil; await load() }
        .refreshable { await load() }
    }

    private var day: Date { Calendar.current.date(byAdding: .day, value: -back, to: Date()) ?? Date() }
    private var dayTitle: String {
        back == 0 ? "Today" : back == 1 ? "Yesterday" : day.formatted(.dateTime.weekday(.wide).day().month(.abbreviated))
    }

    @ViewBuilder private func row(_ i: TimelineItem) -> some View {
        if let a = i.alert {
            NavigationLink { AlertDetailView(alert: a) } label: { AlertRow(alert: a) }
        } else if i.type == "place", let lat = i.lat, let lon = i.lon {
            NavigationLink {
                LiveMapView(pin: MapPin(lat: lat, lon: lon, title: i.place ?? child.name, note: "Where \(child.name) was", at: i.at))
                    .navigationTitle(i.place ?? "Map").navigationBarTitleDisplayMode(.inline)
            } label: {
                HStack(spacing: 14) {
                    SettingsIcon(symbol: i.place == nil ? "location.fill" : "mappin")
                    VStack(alignment: .leading, spacing: 2) {
                        Text(i.place.map { "At \($0)" } ?? "Somewhere else")
                        if let until = i.until, until > i.at + 60_000 {
                            Text("Until \(timeText(until))").font(.footnote).foregroundStyle(.secondary)
                        }
                    }
                    Spacer(minLength: 8)
                    Text(timeText(i.at)).font(.footnote).foregroundStyle(.secondary)
                }
            }
        } else if let r = i.request {
            let what = r.kind == "time" ? "More time" : r.kind == "app" ? (r.detail.name ?? r.detail.package ?? "An app") : (r.detail.host ?? "A website")
            HStack(spacing: 14) {
                SettingsIcon(symbol: "hand.raised.fill")
                VStack(alignment: .leading, spacing: 2) {
                    Text("Asked for \(what)")
                    Text(r.status == "approved" ? "You said yes" : r.status == "denied" ? "You said no" : "Waiting for you")
                        .font(.footnote).foregroundStyle(.secondary)
                }
                Spacer(minLength: 8)
                Text(timeText(i.at)).font(.footnote).foregroundStyle(.secondary)
            }
            .accessibilityElement(children: .combine)
        } else if let a = i.activity {
            ActivityRow(item: a)
        }
    }

    private func parts(_ list: [TimelineItem]) -> [Bunch<TimelineItem>] {
        var out: [Bunch<TimelineItem>] = []
        for i in list {
            let p = partOfDay(i.at)
            if out.last?.id == p { out[out.count - 1].items.append(i) } else { out.append(Bunch(id: p, items: [i])) }
        }
        return out
    }

    private func load() async {
        guard let token = model.token else { return }
        let f = DateFormatter()
        f.calendar = Calendar(identifier: .gregorian)
        f.locale = Locale(identifier: "en_US_POSIX")
        f.dateFormat = "yyyy-MM-dd"
        do {
            let r: Reply = try await model.api.get("/v1/children/\(child.id)/timeline?day=\(f.string(from: day))", token: token)
            withAnimation(.smooth) { items = r.items }
            error = nil
        } catch { self.error = error.localizedDescription }
    }
}

// MARK: - Routines

/// The parent's own times, like homework or dinner: each pauses chosen kinds of apps, or every app, on an Android phone.
struct RoutinesView: View {
    let childName: String
    @Binding var policy: Policy
    @State private var opened: String?

    static let symbols = ["book.fill", "fork.knife", "moon.fill", "figure.run", "house.fill", "car.fill", "music.note", "star.fill"]
    /// The server keeps the symbol's plain name ("book"); iPhone shows its filled form.
    static func symbol(_ icon: String) -> String {
        symbols.first { $0 == icon || $0 == icon + ".fill" } ?? "star.fill"
    }

    var body: some View {
        List {
            if !routines.isEmpty {
                Section {
                    ForEach(routines) { r in
                        NavigationLink { editor(r.id) } label: {
                            HStack(spacing: 14) {
                                SettingsIcon(symbol: Self.symbol(r.icon))
                                VStack(alignment: .leading, spacing: 2) {
                                    Text(r.name)
                                    Text(Self.when(r)).font(.footnote).foregroundStyle(.secondary)
                                    Text(Self.pauses(r)).font(.footnote).foregroundStyle(.secondary)
                                }
                                Spacer(minLength: 8)
                                Text(r.enabled ? "On" : "Off").foregroundStyle(.secondary)
                            }
                        }
                    }
                    .onDelete { routines.remove(atOffsets: $0) }
                }
            }
            Section {
                Button {
                    let r = Policy.Routine(id: "r" + String(Int(Date().timeIntervalSince1970 * 1000), radix: 36), name: "Homework", icon: "book",
                                           enabled: true, start: "16:00", end: "18:00", days: [1, 2, 3, 4, 5], block: ["game", "social", "video"])
                    routines.append(r)
                    opened = r.id
                } label: { Label("Add Routine", systemImage: "plus.circle.fill") }
                .disabled(routines.count >= 10)
            } footer: {
                Text("During a routine, \(childName)'s Android phone pauses the apps it's set to. Always Allowed apps still work. An iPhone can't pause apps yet.")
            }
        }
        .navigationTitle("Routines")
        .navigationBarTitleDisplayMode(.inline)
        .navigationDestination(item: $opened) { id in editor(id) }
    }

    /// A routine's own page, kept on it by its id (the list can change under it).
    @ViewBuilder private func editor(_ id: String) -> some View {
        if let start = routines.first(where: { $0.id == id }) {
            RoutineEditor(routine: Binding(
                get: { routines.first { $0.id == id } ?? start },
                set: { new in if let i = routines.firstIndex(where: { $0.id == id }) { routines[i] = new } })) {
                routines.removeAll { $0.id == id }
            }
        }
    }

    private var routines: [Policy.Routine] {
        get { policy.screenTime.routines ?? [] }
        nonmutating set { policy.screenTime.routines = newValue }
    }

    static func when(_ r: Policy.Routine) -> String {
        let times = "\(clock(r.start))–\(clock(r.end))"
        let days = r.days.sorted()
        switch days {
        case [0, 1, 2, 3, 4, 5, 6]: return times + ", every day"
        case [1, 2, 3, 4, 5]: return times + ", weekdays"
        case [0, 6]: return times + ", weekends"
        case []: return times
        default: return times + ", " + days.map { Calendar.current.shortWeekdaySymbols[$0] }.joined(separator: " ")
        }
    }

    static func pauses(_ r: Policy.Routine) -> String {
        r.block.isEmpty ? "All apps but Always Allowed"
            : r.block.map { b in CategoryLimitsEditor.categories.first { $0.id == b }?.title ?? b }.joined(separator: ", ")
    }

    /// "16:00" in this phone's way of writing times.
    static func clock(_ hhmm: String) -> String {
        let p = hhmm.split(separator: ":").compactMap { Int($0) }
        guard p.count == 2, let d = Calendar.current.date(bySettingHour: p[0] % 24, minute: p[1], second: 0, of: Date()) else { return hhmm }
        return d.formatted(date: .omitted, time: .shortened)
    }
}

struct RoutineEditor: View {
    @Binding var routine: Policy.Routine
    let delete: () -> Void
    @State private var confirmDelete = false
    @Environment(\.dismiss) private var dismiss

    var body: some View {
        List {
            Section {
                TextField("Name, like Homework", text: Binding(get: { routine.name }, set: { routine.name = String($0.prefix(40)) }))
                    .textInputAutocapitalization(.words)
                HStack {
                    ForEach(RoutinesView.symbols, id: \.self) { s in
                        let on = RoutinesView.symbol(routine.icon) == s
                        Button {
                            routine.icon = s.replacingOccurrences(of: ".fill", with: "")
                        } label: {
                            Image(systemName: s)
                                .font(.system(size: 15, weight: .semibold))
                                .frame(width: 34, height: 34)
                                .foregroundStyle(on ? Color.white : Color.primary)
                                .background(Circle().fill(on ? Color.accent : Color(.tertiarySystemFill)))
                        }
                        .buttonStyle(.borderless)
                        .frame(maxWidth: .infinity)
                        .accessibilityAddTraits(on ? .isSelected : [])
                    }
                }
                .padding(.vertical, 4)
            }
            ScheduleSection(title: routine.name.isEmpty ? "Routine" : routine.name, symbol: RoutinesView.symbol(routine.icon), schedule: $routine.schedule)
            Section {
                Toggle(isOn: Binding(get: { routine.block.isEmpty }, set: { routine.block = $0 ? [] : ["game", "social", "video"] })) {
                    SettingsRow(symbol: "nosign", title: "All Apps")
                }
                if !routine.block.isEmpty {
                    ForEach(CategoryLimitsEditor.categories) { c in
                        Toggle(c.title, isOn: Binding(
                            get: { routine.block.contains(c.id) },
                            set: { on in
                                if on { routine.block = CategoryLimitsEditor.categories.map(\.id).filter { routine.block.contains($0) || $0 == c.id } }
                                else if routine.block.count > 1 { routine.block.removeAll { $0 == c.id } }
                            }))
                    }
                }
            } header: {
                Text("Pause")
            } footer: {
                Text(routine.block.isEmpty ? "Every app but Always Allowed ones, and calls." : "Only these kinds of apps.")
            }
            Section {
                Button("Delete Routine", role: .destructive) { confirmDelete = true }
            }
        }
        .navigationTitle(routine.name.isEmpty ? "Routine" : routine.name)
        .navigationBarTitleDisplayMode(.inline)
        .confirmationDialog("Delete \(routine.name)?", isPresented: $confirmDelete, titleVisibility: .visible) {
            Button("Delete Routine", role: .destructive) { dismiss(); delete() }
        }
    }
}
