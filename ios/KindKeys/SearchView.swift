import SwiftUI

/// Search, from the magnifying glass at the top of Family: children, settings and alerts in one place, like the search
/// in the iPhone's Settings. A child or one of their settings opens their page; the parent's own settings open their
/// page, or the Settings tab; an alert opens as it does from Alerts.
struct FamilySearchView: View {
    @EnvironmentObject private var model: AppModel
    @State private var text = ""
    @State private var searching = false

    private enum Place { case child, profile, password, settings }

    /// A setting: its name and symbol, other words a parent might look for it by, and where it is.
    private struct Entry: Identifiable {
        let title: String
        let symbol: String
        let words: String
        var place = Place.child
        var id: String { title }
        init(_ title: String, _ symbol: String, _ words: String, _ place: Place = .child) {
            self.title = title; self.symbol = symbol; self.words = words; self.place = place
        }
    }

    /// What each child's page has.
    private static let childSettings: [Entry] = [
        Entry("Daily Limits & Downtime", "hourglass", "screen time limit bedtime downtime schedule hours"),
        Entry("Give Extra Time Today", "hourglass.badge.plus", "bonus more time"),
        Entry("App Limits & Blocking", "square.grid.2x2.fill", "apps app blocking block limit"),
        Entry("Category Limits", "square.stack.3d.up.fill", "games social video"),
        Entry("Approve New Apps", "checkmark.seal.fill", "install new app"),
        Entry("Websites", "safari.fill", "website filter block adult sites internet"),
        Entry("Routines", "calendar.badge.clock", "school bedtime homework"),
        Entry("Timeline", "chart.line.uptrend.xyaxis", "activity day"),
        Entry("Web & YouTube History", "clock.arrow.circlepath", "history searches youtube browsing"),
        Entry("Message Warnings", "hand.raised.fill", "keyboard warn hurtful typing"),
        Entry("Hurtful Message Alerts", "exclamationmark.bubble.fill", "bullying alerts messages"),
        Entry("Wellbeing Alerts", "heart.fill", "mental health self harm eating"),
        Entry("Incoming Messages", "tray.and.arrow.down.fill", "received messages"),
        Entry("Photo Checks", "photo.fill", "nudity pictures photos"),
        Entry("Share Location", "location.fill", "map where location"),
        Entry("Arrive & Leave Alerts", "mappin.and.ellipse", "places home school geofence"),
        Entry("Location History", "point.topleft.down.to.point.bottomright.curvepath", "where they've been"),
        Entry("SOS Button", "sos.circle.fill", "emergency help"),
        Entry("Uninstall Protection", "lock.fill", "device admin delete app"),
        Entry("Phones", "iphone", "linked devices add phone unlink play sound"),
    ]

    /// The parent's own settings.
    private static let parentSettings: [Entry] = [
        Entry("Your Profile", "person.crop.circle.fill", "name picture photo email account me", .profile),
        Entry("Change Password", "key.fill", "password account", .password),
        Entry("Passcode", "lock.fill", "face id touch id unlock lock", .settings),
        Entry("Notifications", "bell.badge.fill", "alerts push sounds", .settings),
        Entry("Appearance", "circle.lefthalf.filled", "dark mode light theme colour color", .settings),
        Entry("Emails", "envelope.fill", "weekly email alert email", .settings),
        Entry("Invite a Parent", "person.badge.plus", "family partner add remove parent", .settings),
        Entry("Join a Family", "person.2.fill", "family code", .settings),
        Entry("Privacy Policy", "hand.raised.fill", "privacy terms", .settings),
        Entry("Download My Family's Data", "square.and.arrow.down.fill", "export data", .settings),
        Entry("Sign Out", "rectangle.portrait.and.arrow.right", "log out", .settings),
        Entry("Delete Account", "trash.fill", "remove account close", .settings),
    ]

    var body: some View {
        let q = text.trimmingCharacters(in: .whitespacesAndNewlines)
        let kids = model.family?.children ?? []
        let foundKids = q.isEmpty ? [] : kids.filter { $0.name.localizedStandardContains(q) }
        let childHits = q.isEmpty ? [] : Self.childSettings.filter { "\($0.title) \($0.words)".localizedStandardContains(q) }
        let parentHits = q.isEmpty ? [] : Self.parentSettings.filter { "\($0.title) \($0.words)".localizedStandardContains(q) }
        let alerts = q.isEmpty ? [] : Array(model.alerts.filter { matches($0, q) }.prefix(50))
        let ids = alerts.map(\.id)
        let nothing = foundKids.isEmpty && childHits.isEmpty && parentHits.isEmpty && alerts.isEmpty

        List {
            if !foundKids.isEmpty {
                Section("Children") {
                    ForEach(foundKids) { child in
                        NavigationLink(value: child.id) { ChildRow(child: child) }
                    }
                }
            }
            if !childHits.isEmpty || !parentHits.isEmpty {
                Section("Settings") {
                    // Each child's, under their name when there's more than one child.
                    ForEach(childHits) { s in
                        ForEach(kids) { child in
                            NavigationLink(value: child.id) {
                                SettingsRow(symbol: s.symbol, title: s.title, value: kids.count > 1 ? child.name : nil)
                            }
                        }
                    }
                    ForEach(parentHits) { s in
                        switch s.place {
                        case .profile:
                            NavigationLink(value: ProfileRoute()) { SettingsRow(symbol: s.symbol, title: s.title) }
                        case .password:
                            NavigationLink { ChangePasswordView() } label: { SettingsRow(symbol: s.symbol, title: s.title) }
                        case .settings, .child:
                            // In the Settings tab: taken there.
                            Button { model.parentTab = .settings } label: {
                                HStack {
                                    SettingsRow(symbol: s.symbol, title: s.title, value: "Settings")
                                    Image(systemName: "chevron.right").font(.footnote.weight(.semibold))
                                        .foregroundStyle(Color(uiColor: .tertiaryLabel))
                                }
                            }
                            .foregroundStyle(Color.primary)
                        }
                    }
                }
            }
            if !alerts.isEmpty {
                Section("Alerts") {
                    ForEach(alerts) { a in
                        NavigationLink(value: AlertRoute(alert: a, ids: ids)) { AlertRow(alert: a) }
                    }
                }
            }
        }
        .overlay {
            if q.isEmpty {
                ContentUnavailableView("Search ReThink", systemImage: "magnifyingglass",
                                       description: Text("Find a child, a setting or an alert."))
            } else if nothing {
                ContentUnavailableView.search(text: q)
            }
        }
        .animation(.smooth(duration: 0.25), value: q)
        .navigationTitle("Search")
        .navigationBarTitleDisplayMode(.inline)
        .searchable(text: $text, isPresented: $searching, placement: .navigationBarDrawer(displayMode: .always),
                    prompt: "Children, Settings and Alerts")
        .navigationDestination(for: AlertRoute.self) { r in AlertDetailView(alertId: r.alert.id, first: r.alert, ids: r.ids) }
        .task {
            // Ready to type once the page has slid in.
            try? await Task.sleep(for: .milliseconds(350))
            searching = true
        }
    }

    /// An alert whose kind, words, app, child or the person it was to or from has what was typed in it.
    private func matches(_ a: AlertItem, _ q: String) -> Bool {
        let words = [AlertType.of(a).title, a.kind == "photo" ? "" : a.message, a.appName ?? "", a.childName ?? "", a.recipient ?? ""]
        return words.contains { $0.localizedStandardContains(q) }
    }
}
