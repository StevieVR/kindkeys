import Charts
import CoreImage.CIFilterBuiltins
import MapKit
import SwiftUI

/// A parent's ReThink: Family, Map, Alerts and Settings tabs, like Apple's own apps.
struct ParentRootView: View {
    @EnvironmentObject private var model: AppModel
    @Environment(\.scenePhase) private var scenePhase

    var body: some View {
        TabView(selection: $model.parentTab) {
            FamilyTab()
                .tint(.accent)
                .tabItem { Label("Family", systemImage: "figure.2.and.child.holdinghands") }
                .tag(AppModel.ParentTab.family)
            NavigationStack {
                LiveMapView(title: "Map")
                    .navigationTitle("Map")
                    .navigationBarTitleDisplayMode(.inline)
            }
            .tint(.accent)
            .tabItem { Label("Map", systemImage: "map") }
            .tag(AppModel.ParentTab.map)
            AlertsTab()
                .tint(.accent)
                .tabItem { Label("Alerts", systemImage: "bell") }
                // The new ones, as the band on Family and the website's tab count them.
                .badge(model.newAlerts)
                .tag(AppModel.ParentTab.alerts)
            ParentSettingsTab()
                .tint(.accent)
                .tabItem { Label("Settings", systemImage: "gear") }
                .tag(AppModel.ParentTab.settings)
        }
        .tint(Color.ink) // the tab bar: black, as the user chose
        .background { TabBackdrop(family: model.parentTab == .family) }
        .task {
            // While the app is open: everything once, then a quick check every 4 seconds, and what's new (an alert, a
            // request, more screen time) slides in within seconds (AppModel.pulse).
            await model.refreshAll()
            while !Task.isCancelled {
                try? await Task.sleep(nanoseconds: 4_000_000_000)
                if scenePhase == .active { await model.pulse() }
            }
        }
    }
}

/// What's behind the tabs. On iOS 26 a tab coming in doesn't cover the whole screen at once, and behind it was the
/// window's white: it showed around Family's dark band in light mode (its sides, the top corners and round the curved
/// corners) each time you switched to Family. Now it's the band's colour at the top while Family is the tab, and the
/// pages' grey below, so whatever shows through is what's about to be there.
private struct TabBackdrop: View {
    let family: Bool

    var body: some View {
        ZStack(alignment: .top) {
            Color(uiColor: .systemGroupedBackground)
            if family {
                BandColors().band.frame(height: 215) // to just below the curved corners
            }
        }
        .ignoresSafeArea()
        .accessibilityHidden(true)
    }
}

// MARK: - Family

struct FamilyTab: View {
    @EnvironmentObject private var model: AppModel
    @State private var addingChild = false
    @State private var path = NavigationPath()

    var body: some View {
        NavigationStack(path: $path) {
            List {
                if let error = model.loadError, model.family == nil {
                    Section { ErrorText(message: error) }
                } else if model.family == nil {
                    LoadingRow()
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
                NeedsAttentionSection(children: model.family?.children ?? [])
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
            .animation(.smooth, value: model.family == nil) // the family fades in once it's loaded
            .navigationTitle(model.family?.family.name ?? "Family")
            .modifier(HomeBand(familyName: model.family?.family.name ?? "Family", me: model.family?.me))
            // Behind the pages as they slide: the band's colour while Family's corners can show, the pages' grey
            // while another page's can.
            .background(PageBackdrop(depth: path.count))
            .navigationDestination(for: String.self) { ChildDetailView(childId: $0, page: model.childPages[$0]) }
            .navigationDestination(for: SearchRoute.self) { _ in FamilySearchView() }
            .navigationDestination(for: ProfileRoute.self) { _ in MyProfilePage() }
            .refreshable {
                // Held about a second, as Apple's own lists are: a refresh this quick sent the children back up
                // while the spinner was still showing, over them.
                let started = Date()
                await model.refreshAll()
                let left = 0.9 - Date().timeIntervalSince(started)
                if left > 0 { try? await Task.sleep(for: .seconds(left)) }
            }
            .sheet(isPresented: $addingChild) { AddChildView() }
        }
    }
}


/// ReThink's band at the top of Family: near-black, and in dark mode the grey of the rows (the children's), as the
/// user chose after trying white. White words on it either way, and a white clock.
///
/// One colour that picks its shade where it's drawn, never white. It used to be chosen from the page's light or dark
/// setting and then drawn as the rows' grey, which takes its own shade from the screen: after the theme was changed on
/// Settings, Family could still be marked dark while being drawn light, and the rows' grey in light is white.
struct BandColors {
    static let uiShade = UIColor { traits in
        traits.userInterfaceStyle == .dark
            ? UIColor.secondarySystemGroupedBackground.resolvedColor(with: UITraitCollection(userInterfaceStyle: .dark))
            : UIColor(white: 0.07, alpha: 1)
    }
    private static let shade = Color(uiColor: uiShade)
    var band: Color { Self.shade }
    var ink: Color { .white }
    var faint: Color { .white.opacity(0.7) }
}

/// Opens Search, and the parent's own profile, from the top of Family.
struct SearchRoute: Hashable {}
struct ProfileRoute: Hashable {}

/**
 * The top of the Family tab, as the user liked in a school app: a band with the logo and "ReThink" where the bar's
 * title would be, Search and the parent's picture (their profile) at the right, then the family's name and how many
 * alerts are new; the page's top edge curves up into it at both corners and the rows scroll beneath it.
 *
 * Everything seen is drawn by the page, up behind the see-through bar, so it slides as one piece when a child's page
 * opens or closes: drawn by the bar, the logo and buttons faded on their own while the band slid, which broke it apart
 * at both corners (and a band coloured by the bar snapped across the whole top at once). The bar keeps see-through
 * buttons over the band's two, which take the taps (a bar takes every tap in its area) and tell the band's to dim.
 * (Android tried a band too; the user had it taken off there.)
 */
struct HomeBand: ViewModifier {
    let familyName: String
    let me: Me?
    @EnvironmentObject private var model: AppModel
    @State private var barHeight: CGFloat = 44
    @State private var searchDown = false
    @State private var pictureDown = false

    func body(content: Content) -> some View {
        let c = BandColors()
        let banded = content
            .contentMargins(.top, 0, for: .scrollContent)
            .navigationBarTitleDisplayMode(.inline)
            .toolbarBackground(Color.clear, for: .navigationBar)
            .toolbarBackground(.visible, for: .navigationBar) // "visible", so the bar's dark scheme gives a white clock
            .toolbarColorScheme(.dark, for: .navigationBar)
            .safeAreaInset(edge: .top, spacing: 0) { band(c) }
            .background(BarHeight(height: $barHeight))
        // No title in the bar (the band says the family's name), and no blur under it either: the band is there.
        if #available(iOS 26.0, *) {
            banded.scrollEdgeEffectHidden(true, for: .top).toolbar {
                ToolbarItem(placement: .principal) { Color.clear.frame(width: 1, height: 1) }.sharedBackgroundVisibility(.hidden)
                ToolbarItem(placement: .topBarTrailing) { catchers }.sharedBackgroundVisibility(.hidden)
            }
        } else {
            banded.toolbar {
                ToolbarItem(placement: .principal) { Color.clear.frame(width: 1, height: 1) }
                ToolbarItem(placement: .topBarTrailing) { catchers }
            }
        }
    }

    /// The see-through buttons in the bar, laid out as the band's two below them.
    private var catchers: some View {
        HStack(spacing: Self.gap) {
            NavigationLink(value: SearchRoute()) { Color.clear.frame(width: 44, height: 44).contentShape(Rectangle()) }
                .buttonStyle(PressReport(down: $searchDown))
                .accessibilityLabel("Search")
                .accessibilityIdentifier("family.search")
            NavigationLink(value: ProfileRoute()) { Color.clear.frame(width: 44, height: 44).contentShape(Rectangle()) }
                .buttonStyle(PressReport(down: $pictureDown))
                .accessibilityLabel("Your Profile")
                .accessibilityIdentifier("family.profile")
        }
    }

    private static let gap: CGFloat = 6

    private func band(_ c: BandColors) -> some View {
        VStack(spacing: 0) {
            VStack(alignment: .leading, spacing: 0) {
                // In the bar's place, its height.
                HStack(spacing: Self.gap) {
                    brand(c)
                    Spacer(minLength: 8)
                    Image(systemName: "magnifyingglass")
                        .font(.system(size: 19, weight: .semibold))
                        .foregroundStyle(c.ink)
                        .frame(width: 44, height: 44)
                        .opacity(searchDown ? 0.45 : 1)
                        .accessibilityHidden(true) // the bar's see-through button is read instead
                    Avatar(name: me?.name ?? model.store.myName ?? "", size: 34, photo: me?.photo ?? model.store.myPhoto)
                        .overlay(Circle().stroke(c.ink.opacity(0.85), lineWidth: 1.5))
                        .frame(width: 44, height: 44)
                        .opacity(pictureDown ? 0.45 : 1)
                        .accessibilityHidden(true)
                }
                .animation(.easeOut(duration: 0.12), value: searchDown)
                .animation(.easeOut(duration: 0.12), value: pictureDown)
                .frame(height: barHeight)
                below(c)
                    .padding(.top, 4)
            }
            .padding(.horizontal, 16) // as the bar keeps its items 16 points in
            .padding(.bottom, 18)
            .frame(maxWidth: .infinity, alignment: .leading)
            .background(alignment: .bottom) { c.band.padding(.top, -400) } // up behind the bar and the clock
            // Only the two corners are drawn: between them is the page itself, so rows scrolling up pass under a curved
            // edge rather than a strip that covers them.
            BandCorners(radius: 28)
                .fill(c.band)
                .frame(height: 28)
                .allowsHitTesting(false)
                .accessibilityHidden(true)
        }
        .padding(.top, -barHeight) // up into the bar's place
    }

    /// The logo and "ReThink", as an app's name sits at the top of its home.
    private func brand(_ c: BandColors) -> some View {
        HStack(spacing: 9) {
            LogoMark().fill(c.ink).frame(width: 24, height: 25)
            Text("ReThink").font(.title2.weight(.bold)).foregroundStyle(c.ink)
        }
        .fixedSize()
        // The R's straight edge 2 points in, so it lines up with the family's name and the alerts line under it
        // (their letters start a little in from the edge; measured on the user's phone, the R was 1.3 points left).
        .padding(.leading, 2)
        .accessibilityElement(children: .combine)
        .accessibilityAddTraits(.isHeader)
    }

    /// The family's name, and whether any alerts are new (rather than the date).
    private func below(_ c: BandColors) -> some View {
        let n = model.newAlerts
        return VStack(alignment: .leading, spacing: 2) {
            Text(familyName).font(.title3.weight(.semibold)).foregroundStyle(c.ink)
                .contentTransition(.opacity)
            Text(n == 0 ? "No new alerts" : n == 1 ? "1 new alert" : "\(n) new alerts")
                .font(.subheadline).foregroundStyle(c.faint)
                .contentTransition(.numericText(value: Double(n)))
                .animation(.smooth, value: n)
        }
        .accessibilityElement(children: .combine)
    }
}

/// A button that looks as it is, and says when it's held down (so something drawn elsewhere can dim).
private struct PressReport: ButtonStyle {
    @Binding var down: Bool
    func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .onChange(of: configuration.isPressed) { _, p in down = p }
    }
}

/**
 * What's behind Family's pages while one slides over another. On iOS 26 (on the phone; not the simulator) both pages
 * are drawn with the screen's rounded corners while they slide, and behind them was white: in light mode the top
 * corners and edges of Family's dark band flashed white each time a child's page closed (the user's screen recording).
 *
 * Now the top of what's behind is the band's colour while Family's corners can show, and the pages' grey while a child
 * page's can: it fades between them with the slide (following the finger when swiped back), dark to grey as a page
 * opens from Family, grey to dark as Family comes back. It sits at the back of the navigation's own view.
 */
private struct PageBackdrop: UIViewRepresentable {
    /// How many pages are open over Family (from the path: child pages, Search and the profile open by value).
    let depth: Int

    func makeUIView(context: Context) -> Installer { Installer() }
    func updateUIView(_ view: Installer, context: Context) { view.depth = depth }

    final class Installer: UIView {
        private weak var nav: UINavigationController?
        private weak var backdrop: Backdrop?
        private weak var cover: CornerCover?
        var depth = 0 {
            didSet {
                // A page opening from Family: once its slide has started, fade the band's colour out along with it.
                guard oldValue == 0, depth > 0 else { return }
                DispatchQueue.main.async { [weak self] in self?.follow(to: 0, tries: 3) }
            }
        }

        override init(frame: CGRect) {
            super.init(frame: frame)
            isUserInteractionEnabled = false
        }
        required init?(coder: NSCoder) { fatalError("not used") }

        override func didMoveToWindow() {
            super.didMoveToWindow()
            if window == nil {
                // Family has gone behind a page (or another tab): the pages' grey behind, and no corners covered.
                backdrop?.top.alpha = 0
                hiding?.cancel()
                cover?.alpha = 0
                return
            }
            install()
            // Family coming back (its page is put back on screen as the slide starts): fade the band's colour in.
            follow(to: 1)
        }

        private func install() {
            guard backdrop == nil, let nav = navigation() else { return }
            let b = Backdrop()
            b.frame = nav.view.bounds
            b.autoresizingMask = [.flexibleWidth, .flexibleHeight]
            nav.view.insertSubview(b, at: 0)
            self.nav = nav
            backdrop = b
            // And the screen's top corners, filled on top of everything while a slide shows Family's corners.
            if let w = window {
                let c = CornerCover()
                c.frame = w.bounds
                c.autoresizingMask = [.flexibleWidth, .flexibleHeight]
                c.alpha = 0
                w.addSubview(c)
                cover = c
            }
        }

        /// The band's colour to [alpha] along with the slide under way, or at once with none ([tries]: looks again on
        /// the next turns first, for a slide about to start). The corner cover follows it, then goes once the slide and
        /// iOS's rounded corners after it are over.
        private func follow(to alpha: CGFloat, tries: Int = 0) {
            guard let top = backdrop?.top else { return }
            let cover = self.cover
            if let cover { cover.superview?.bringSubviewToFront(cover) }
            guard let slide = nav?.transitionCoordinator, slide.isAnimated else {
                if tries > 0 {
                    DispatchQueue.main.async { [weak self] in self?.follow(to: alpha, tries: tries - 1) }
                } else {
                    top.alpha = alpha
                    // No slide to follow (or iOS didn't say): Family coming on screen gets its corners covered for
                    // as long as a slide back and the rounded corners after it last.
                    cover?.alpha = alpha
                    if alpha > 0 { hideCover(after: 0.9) }
                }
                return
            }
            // Right behind the two pages, in the view iOS slides them in.
            if let b = backdrop, b.superview !== slide.containerView {
                b.frame = slide.containerView.bounds
                slide.containerView.insertSubview(b, at: 0)
            }
            top.alpha = 1 - alpha
            cover?.alpha = 1 - alpha
            slide.animate(alongsideTransition: { _ in
                top.alpha = alpha
                cover?.alpha = alpha
            }, completion: { [weak self] context in
                top.alpha = context.isCancelled ? 1 - alpha : alpha
                if context.isCancelled || alpha == 0 {
                    cover?.alpha = 0
                } else {
                    cover?.alpha = 1
                    self?.hideCover(after: 0.6) // iOS rounds Family's corners for about 0.4 s after it's back
                }
            })
        }

        private var hiding: DispatchWorkItem?

        private func hideCover(after seconds: Double) {
            hiding?.cancel()
            let work = DispatchWorkItem { [weak self] in
                guard let cover = self?.cover else { return }
                UIView.animate(withDuration: 0.15) { cover.alpha = 0 }
            }
            hiding = work
            DispatchQueue.main.asyncAfter(deadline: .now() + seconds, execute: work)
        }

        private func navigation() -> UINavigationController? {
            var r: UIResponder? = self
            while let next = r?.next {
                if let vc = next as? UIViewController { return vc.navigationController }
                r = next
            }
            return nil
        }
    }

    /**
     * The screen's two top corners in the band's colour, on top of the pages while Family is showing. After Family
     * slides back, iOS keeps its page's corners rounded a moment longer, a little rounder than the screen's own, and
     * the thin curve between them showed white (measured in the user's recording: about 0.4 s, round 61 points).
     * Only the corners are drawn, outside a curve rounder still, so it never reaches the logo or the buttons.
     */
    final class CornerCover: UIView {
        private static let radius: CGFloat = 66
        private let shape = CAShapeLayer()

        override init(frame: CGRect) {
            super.init(frame: frame)
            isUserInteractionEnabled = false
            backgroundColor = BandColors.uiShade
            shape.fillRule = .evenOdd
            layer.mask = shape
            accessibilityElementsHidden = true
        }
        required init?(coder: NSCoder) { fatalError("not used") }

        override func layoutSubviews() {
            super.layoutSubviews()
            let r = Self.radius
            let box = CGRect(x: 0, y: 0, width: bounds.width, height: r + 10)
            let path = UIBezierPath(rect: box)
            path.append(UIBezierPath(roundedRect: box, byRoundingCorners: [.topLeft, .topRight], cornerRadii: CGSize(width: r, height: r)))
            shape.frame = bounds
            shape.path = path.cgPath
        }
    }

    /// The band's colour as tall as the band (to just below its curved corners), the pages' grey below.
    final class Backdrop: UIView {
        let top = UIView()

        override init(frame: CGRect) {
            super.init(frame: frame)
            isUserInteractionEnabled = false
            backgroundColor = .systemGroupedBackground
            top.backgroundColor = BandColors.uiShade
            addSubview(top)
        }
        required init?(coder: NSCoder) { fatalError("not used") }

        override func layoutSubviews() {
            super.layoutSubviews()
            // 215 points from the top of the screen, wherever this starts.
            let y = window == nil ? 0 : convert(CGPoint.zero, to: nil).y
            top.frame = CGRect(x: 0, y: 0, width: bounds.width, height: max(0, 215 - y))
        }
    }
}

/// How tall the navigation bar is (44 points before iOS 26; a little more on it), for the band's top row.
private struct BarHeight: UIViewRepresentable {
    @Binding var height: CGFloat

    func makeUIView(context: Context) -> Probe { Probe(height: $height) }
    func updateUIView(_ view: Probe, context: Context) { view.height = $height }

    final class Probe: UIView {
        var height: Binding<CGFloat>
        init(height: Binding<CGFloat>) {
            self.height = height
            super.init(frame: .zero)
            isUserInteractionEnabled = false
        }
        required init?(coder: NSCoder) { fatalError("not used") }

        override func layoutSubviews() {
            super.layoutSubviews()
            var r: UIResponder? = self
            while let next = r?.next, !(next is UIViewController) { r = next }
            guard let bar = (r?.next as? UIViewController)?.navigationController?.navigationBar else { return }
            let h = bar.frame.height
            if h >= 32, h <= 80, abs(h - height.wrappedValue) > 0.5 {
                DispatchQueue.main.async { self.height.wrappedValue = h }
            }
        }
    }
}

/// The band's two lower corners, curving into the page below: the band's colour outside a rounded top edge.
struct BandCorners: Shape {
    var radius: CGFloat

    func path(in rect: CGRect) -> Path {
        let page = UnevenRoundedRectangle(topLeadingRadius: radius, topTrailingRadius: radius, style: .continuous)
            .path(in: CGRect(x: rect.minX, y: rect.minY, width: rect.width, height: rect.height + radius))
        return Path(rect).subtracting(page)
    }
}

struct ChildRow: View {
    let child: Child

    var body: some View {
        HStack(spacing: 14) {
            Avatar(name: child.name, size: 48, photo: child.photo)
            VStack(alignment: .leading, spacing: 3) {
                Text(child.name).font(.headline)
                // Its screen time rolls to the new minutes as it goes up while you look.
                Text(summary).font(.subheadline).foregroundStyle(.secondary)
                    .contentTransition(.numericText())
                    .animation(.smooth, value: summary)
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

// MARK: - Needs Attention

/// What a phone says is off, in a few words (a phone only reports the protections its parent turned on).
private let protectionOff: [String: String] = [
    "keyboard": "ReThink Keyboard off", "keyboardInUse": "ReThink Keyboard not used for a day", "fullAccess": "Full Access off",
    "guard": "ReThink Protection off", "usageAccess": "Screen Time Access off", "deviceAdmin": "Uninstall Protection off",
    "location": "Location off", "notifications": "Notifications off", "webFilter": "Website Filter off",
    "incoming": "Incoming Message Check off", "photos": "Photo Checks off", "autoTime": "Automatic Date & Time off",
    "noDebugging": "Developer Options on",
]

/// What's wrong with a phone or computer now: protections it says are off, or no word from it for longer than it
/// should be (as the server's QUIET: half a day for Android, 3 days for an iPhone, 4 for a computer).
func deviceTrouble(_ d: Device) -> [String] {
    var out: [String] = []
    let quiet: Double = d.isIPhone ? 3 * 86_400_000 : d.isComputer ? 4 * 86_400_000 : 12 * 3_600_000
    if d.lastSeen > 0, Date().timeIntervalSince1970 * 1000 - d.lastSeen > quiet {
        out.append("\(d.isComputer ? "Last checked" : "Last seen") \(agoText(ms: d.lastSeen).lowercased())")
    }
    for (k, on) in (d.status?.protections ?? [:]).sorted(by: { $0.key < $1.key }) where !on {
        out.append(protectionOff[k] ?? "\(k) off")
    }
    return out
}

/// One phone that needs a look, and whose it is.
private struct AttentionItem: Identifiable {
    let child: Child
    let device: Device
    let trouble: [String]
    var id: String { device.id }
}

/// Needs Attention: each phone with something switched off or gone quiet, kept near the top until it's put right
/// (an alert says once when it happens; this stays). On Family a row opens the child's page.
struct NeedsAttentionSection: View {
    let children: [Child]
    var link = true

    var body: some View {
        let items = children.flatMap { c in (c.devices ?? []).map { AttentionItem(child: c, device: $0, trouble: deviceTrouble($0)) } }
            .filter { !$0.trouble.isEmpty }
        if !items.isEmpty {
            Section {
                ForEach(items) { item in
                    if link {
                        NavigationLink(value: item.child.id) { AttentionRow(item: item) }
                    } else {
                        AttentionRow(item: item)
                    }
                }
            } header: {
                Text("Needs Attention")
            } footer: {
                Text("Fix these on the phone itself, or ask your child to.")
            }
            .accessibilityIdentifier("needsAttention")
        }
    }
}

private struct AttentionRow: View {
    let item: AttentionItem
    var body: some View {
        HStack(spacing: 12) {
            Image(systemName: "exclamationmark.triangle.fill").font(.title3).foregroundStyle(.orange).frame(width: 30)
            VStack(alignment: .leading, spacing: 2) {
                Text(item.device.name).font(.headline)
                Text(item.trouble.joined(separator: " · ")).font(.subheadline).foregroundStyle(.secondary)
            }
        }
        .padding(.vertical, 4)
        .accessibilityElement(children: .combine)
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
    // Their picture, chosen here as on their profile.
    @State private var chosen: UIImage?
    @State private var photoData: String?
    @State private var removed = false

    var body: some View {
        NavigationStack {
            Form {
                Section {
                    PictureChooser(name: name.isEmpty ? "?" : name, photo: nil, chosen: $chosen, data: $photoData,
                                   removed: $removed, error: $error, size: 96)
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
            var body: [String: Any] = ["name": name]
            if let born { body["birthDate"] = Child.birthFormat.string(from: born) }
            let r: Reply = try await model.api.post("/v1/children", token: token, json: body)
            // The picture, once they exist (a picture that doesn't save leaves the child added, without it).
            if let photoData {
                try? await model.api.call("PUT", "/v1/children/\(r.child.id)/photo", token: token, json: ["photo": photoData])
            }
            await model.refreshFamily()
            created = r.child
        } catch {
            self.error = error.localizedDescription
        }
    }
}

// MARK: - Linking a phone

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
    @State private var removeError: String?
    @State private var addingPlace = false
    /// Their phones were just asked where they are: the row says so for a moment.
    @State private var located = false
    @Environment(\.dismiss) private var dismissPage
    @State private var saving: Task<Void, Never>?
    @State private var editing = false

    /// [page]: the child's page as last loaded, shown at once while it's brought up to date.
    init(childId: String, page: AppModel.ChildPage? = nil) {
        self.childId = childId
        _detail = State(initialValue: page?.detail)
        _policy = State(initialValue: page?.detail.child.policy)
        _week = State(initialValue: page?.week ?? [])
    }

    /// The child as the family list has them: their name for the title while the page loads, and their phones, so
    /// the page updates when one is linked or unlinked.
    private var listed: Child? { model.family?.children.first { $0.id == childId } }

    var body: some View {
        List {
            if let detail, let policy = Binding($policy) {
                header(detail.child)
                NeedsAttentionSection(children: [detail.child], link: false)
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
                    NavigationLink(value: ChildAlertsRoute(childId: childId, title: "\(detail.child.name)'s Alerts")) {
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
        .animation(.smooth, value: detail == nil) // the page fades in if it had to load
        .navigationTitle(detail?.child.name ?? listed?.name ?? "")
        .navigationBarTitleDisplayMode(.inline)
        .toolbar {
            // There from the start (rather than appearing once the page loads), usable once it has.
            ToolbarItem(placement: .primaryAction) { Button("Edit") { editing = true }.disabled(detail == nil) }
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
        .navigationDestination(for: ChildAlertsRoute.self) { AlertsList(childId: $0.childId, title: $0.title) }
        .task { await load() }
        .refreshable { await load() }
        .onChange(of: listed?.devices) { Task { await load(keepPolicy: true) } }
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
        // A pop-up in the middle of the screen, as iOS asks before deleting something.
        .alert("Remove \(detail?.child.name ?? "this child")?", isPresented: $confirmRemove) {
            Button("Cancel", role: .cancel) {}
            Button("Remove", role: .destructive) { Task { await remove() } }
        } message: {
            Text("Their phones are unlinked, and their alerts, screen time and locations are deleted.")
        }
        .alert("Couldn't Remove", isPresented: Binding(get: { removeError != nil }, set: { if !$0 { removeError = nil } })) {
            Button("OK", role: .cancel) {}
        } message: {
            Text(removeError ?? "")
        }
    }

    /// While the page loads (the first time it's opened, before it's been fetched): iOS's spinner.
    private var loading: some View { LoadingRow() }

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
        Section {
            ForEach(d.child.devices ?? []) { device in
                NavigationLink { DeviceDetailView(device: device) } label: { DeviceRow(device: device) }
            }
            Button { addingPhone = true } label: { Label("Add Phone", systemImage: "plus.circle.fill") }
                .accessibilityIdentifier("child.addPhone")
        } header: {
            Text((d.child.devices ?? []).contains(where: \.isComputer) ? "Phones and Computers" : "Phones")
        }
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
            Toggle(isOn: policy.apps.approveNew) {
                SettingsRow(symbol: "checkmark.seal.fill", title: "Approve New Apps")
            }
            NavigationLink { AppsEditor(childId: childId, policy: policy) } label: {
                SettingsRow(symbol: "square.grid.2x2.fill", title: "App Limits & Blocking", value: appRules(policy.wrappedValue.apps))
            }
            NavigationLink { CategoryLimitsEditor(childId: childId, policy: policy) } label: {
                let n = policy.wrappedValue.apps.categoryLimits?.count ?? 0
                SettingsRow(symbol: "square.stack.3d.up.fill", title: "Category Limits", value: n == 0 ? "None" : n == 1 ? "1 limit" : "\(n) limits")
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

    /// "2 limits · 1 blocked", or nothing while there are none.
    private func appRules(_ apps: Policy.Apps) -> String? {
        var out: [String] = []
        if !apps.limits.isEmpty { out.append(apps.limits.count == 1 ? "1 limit" : "\(apps.limits.count) limits") }
        if !apps.blocked.isEmpty { out.append("\(apps.blocked.count) blocked") }
        return out.isEmpty ? nil : out.joined(separator: " · ")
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
            // Turning it on or off slides the map and places in or out, rather than them jumping.
            Toggle(isOn: policy.location.enabled.animation(.smooth)) {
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
                        SettingsRow(symbol: "point.topleft.down.to.point.bottomright.curvepath", title: "Location History")
                    }
                } else {
                    Text("No location yet. \(d.child.name)'s phone will ask them to allow it.").foregroundStyle(.secondary)
                }
                Button { Task { await locate(d) } } label: { SettingsRow(symbol: "location.magnifyingglass", title: "Update Location Now", value: located ? "Sent" : nil) }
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

    /// The page and the week's screen time, fetched together and shown together, so the chart doesn't arrive after
    /// the rest and push it down. [keepPolicy]: an update from elsewhere (a phone linked or unlinked) leaves the
    /// limits as they are on screen, in case the parent is changing one.
    private func load(keepPolicy: Bool = false) async {
        do {
            let page = try await model.loadChildPage(childId)
            withAnimation(.smooth) {
                detail = page.detail
                if !keepPolicy || policy == nil { policy = page.detail.child.policy }
                week = page.week
                error = nil
            }
        } catch is CancellationError {
        } catch {
            if detail == nil { self.error = error.localizedDescription }
        }
    }

    private func save(_ p: Policy) async {
        guard let token = model.token else { return }
        do {
            try await model.api.put("/v1/children/\(childId)/policy", token: token, value: ["policy": p])
            detail?.child.policy = p
            model.childPages[childId]?.detail.child.policy = p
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
        var sent = false
        for device in d.child.devices ?? [] where !device.isComputer {
            if (try? await model.api.call("POST", "/v1/devices/\(device.id)/commands", token: token, json: ["kind": "locate"])) != nil { sent = true }
        }
        UINotificationFeedbackGenerator().notificationOccurred(sent ? .success : .error)
        guard sent else { return }
        located = true
        try? await Task.sleep(nanoseconds: 2_500_000_000)
        located = false
    }

    /// Removes the child, then closes their page (back to Family, where their row slides away).
    private func remove() async {
        guard let token = model.token else { return }
        do {
            try await model.api.call("DELETE", "/v1/children/\(childId)", token: token)
            UINotificationFeedbackGenerator().notificationOccurred(.success)
            model.childPages[childId] = nil
            dismissPage()
            try? await Task.sleep(nanoseconds: 350_000_000) // once the page has slid away
            await model.refreshFamily(animated: true)
        } catch {
            UINotificationFeedbackGenerator().notificationOccurred(.error)
            removeError = error.localizedDescription
        }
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

/// One linked phone: its health, and remote actions.
struct DeviceDetailView: View {
    @State var device: Device
    @EnvironmentObject private var model: AppModel
    @Environment(\.dismiss) private var dismiss
    @State private var confirmUnlink = false
    @State private var sent: String?
    @State private var unlinkError: String?

    private let labels: [String: String] = [
        "keyboard": "ReThink Keyboard", "keyboardInUse": "Keyboard In Use", "fullAccess": "Full Access", "guard": "ReThink Protection",
        "usageAccess": "Screen Time Access", "deviceAdmin": "Uninstall Protection", "location": "Location",
        "notifications": "Notifications", "webFilter": "Website Filter", "incoming": "Incoming Message Check", "photos": "Photo Checks",
        "autoTime": "Automatic Date & Time", "noDebugging": "Developer Options Off",
    ]

    var body: some View {
        List {
            Section {
                TextField("Name", text: $device.name).onSubmit { Task { await rename() } }
                LabeledContent("Model", value: device.model ?? (device.isComputer ? "Computer" : device.isIPhone ? "iPhone" : "Android phone"))
                if let os = device.osVersion { LabeledContent("Software", value: os) }
                if let v = device.appVersion { LabeledContent("ReThink", value: v) }
                if let b = device.status?.battery {
                    LabeledContent("Battery", value: "\(Int(b * 100))%\(device.status?.charging == true ? " · Charging" : "")")
                }
                LabeledContent(device.isComputer ? "Last Checked" : "Last Seen", value: agoText(ms: device.lastSeen))
                if let used = device.status?.keyboardUsedAt {
                    LabeledContent("Keyboard Last Used", value: agoText(ms: used))
                }
                LabeledContent("Linked", value: dateFrom(ms: device.createdAt).formatted(date: .abbreviated, time: .omitted))
            }
            if let p = device.status?.protections, !p.isEmpty {
                Section {
                    ForEach(p.keys.sorted(), id: \.self) { k in
                        HStack {
                            Text(labels[k] ?? k)
                            Spacer()
                            Image(systemName: p[k] == true ? "checkmark.circle.fill" : "xmark.circle.fill")
                                .foregroundStyle(p[k] == true ? Color.ink : Color.red)
                        }
                    }
                } header: {
                    Text("Protections")
                } footer: {
                    Text("You're told if one of these is turned off.")
                }
            }
            if !device.isComputer { Section {
                if !device.isIPhone {
                    Toggle(isOn: Binding(get: { device.locked }, set: { v in device.locked = v; Task { await lock(v) } })) {
                        HStack(spacing: 14) {
                            // The lock closes or opens with the switch.
                            SettingsIcon(symbol: device.locked ? "lock.fill" : "lock.open.fill")
                                .contentTransition(.symbolEffect(.replace))
                            Text("Lock Phone")
                        }
                        .animation(.default, value: device.locked)
                    }
                }
                Button { Task { await command("ring") } } label: { Label("Play Sound", systemImage: "speaker.wave.2.fill") }
                Button { Task { await command("locate") } } label: { Label("Update Location", systemImage: "location.fill") }
            } footer: {
                if let sent { Text(sent).transition(.opacity) }
                else { Text(device.isIPhone ? "To lock an iPhone, use Downtime in Apple's Screen Time." : "Calls still ring while it's locked.") }
            }
            .animation(.smooth, value: sent) }
            Section {
                Button(device.isComputer ? "Unlink This Computer" : "Unlink This Phone", role: .destructive) { confirmUnlink = true }
                    // On the button, so on iOS 26 it opens from it.
                    .alert("Unlink \(device.name)?", isPresented: $confirmUnlink) {
                        Button("Cancel", role: .cancel) {}
                        Button("Unlink", role: .destructive) { Task { await unlink() } }
                    } message: {
                        Text(device.isComputer ? "It stops checking the iPhone until it's linked again."
                             : "Its alerts, limits and location stop. To link it again, you'll need it in your hands and a new code.")
                    }
            }
        }
        .navigationTitle(device.name)
        .navigationBarTitleDisplayMode(.inline)
        .alert("Couldn't Unlink", isPresented: Binding(get: { unlinkError != nil }, set: { if !$0 { unlinkError = nil } })) {
            Button("OK", role: .cancel) {}
        } message: {
            Text(unlinkError ?? "")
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

    /// Says plainly when the phone will act on it: iPhones get nothing from ReThink until ReThink opens on them
    /// (no push yet), and a phone that's been away gets it when it's back.
    private func command(_ kind: String) async {
        guard let token = model.token else { return }
        do {
            try await model.api.call("POST", "/v1/devices/\(device.id)/commands", token: token, json: ["kind": kind])
            UINotificationFeedbackGenerator().notificationOccurred(.success)
            let what = kind == "ring" ? "plays the sound" : "sends its location"
            let away = Date().timeIntervalSince(dateFrom(ms: device.lastSeen)) > 10 * 60
            sent = device.isIPhone ? "Sent. The iPhone \(what) when ReThink next opens on it."
                : away ? "Sent. It was last seen \(agoText(ms: device.lastSeen).lowercased()), so it \(what) when it's next online."
                : "Sent. The phone \(what) in a moment."
        } catch {
            UINotificationFeedbackGenerator().notificationOccurred(.error)
            sent = error.localizedDescription
        }
    }

    private func unlink() async {
        guard let token = model.token else { return }
        do {
            try await model.api.call("DELETE", "/v1/devices/\(device.id)", token: token)
            UINotificationFeedbackGenerator().notificationOccurred(.success)
            dismiss()
            await model.refreshFamily() // the child's page then drops the phone
        } catch {
            unlinkError = error.localizedDescription
        }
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

    static func of(_ a: AlertItem) -> AlertType { all[category(a)]! }
    /// What an alert is about, worked out as the server does when it didn't say, so a notice is never called Bullying.
    static func category(_ a: AlertItem) -> String {
        if let c = a.category, all[c] != nil { return c }
        if a.level == "sos" || a.kind == "sos" { return "sos" }
        if a.kind == "place" { return "places" }
        if a.kind == "photo" { return "nudity" }
        if a.level == "info" { return "notice" }
        return a.level == "wellbeing" ? "mental_health" : "bullying"
    }
    /// Which way it went: something the child sent, something they got, a search, or no message at all (ReThink's own
    /// notices, places, SOS).
    static func way(_ a: AlertItem) -> String {
        if a.kind == "incoming" { return "received" }
        if a.kind == "search" { return "search" }
        return a.isInfo || a.isSOS || a.kind == "sos" || a.kind == "place" ? "event" : "sent"
    }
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

/// An alert to open, and the list it was opened from (for Next Alert).
struct AlertRoute: Hashable {
    let alert: AlertItem
    let ids: [Int]
}

/// One child's alerts, opened from their page.
struct ChildAlertsRoute: Hashable {
    let childId: String
    let title: String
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

    /// The child the list is showing, when it's for the whole family.
    @State private var child: String?
    private var kids: [Child] {
        guard childId == nil else { return [] }
        return (model.family?.children ?? []).filter { k in model.alerts.contains { $0.childId == k.id } }
    }
    private var mine: [AlertItem] {
        model.alerts.filter { childId != nil ? $0.childId == childId : child == nil || $0.childId == child }
    }
    private var unread: Int { mine.filter { $0.seen != true }.count }
    /// Nothing's come yet: the family is still loading.
    private var loading: Bool { mine.isEmpty && model.family == nil && model.loadError == nil }
    private var types: [String] { AlertType.order.filter { k in mine.contains { AlertType.category($0) == k } } }
    private var items: [AlertItem] {
        mine.filter { a in
            (show == "unread" ? (a.seen != true || a.id == justRead) : show == "saved" ? a.saved == true : true) && (type == nil || AlertType.category(a) == type)
        }
        .sorted { oldest ? when($0) < when($1) : when($0) > when($1) }
    }

    var body: some View {
        let shown = items
        let ids = shown.map(\.id)
        List {
            if loading { LoadingRow() }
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
                        // By value, so the page stays open while the list changes under it (it's marked read, a
                        // new alert comes in). Opened from the row itself, the page closed again when its row
                        // changed, and an extra tap catcher on the row left some taps doing nothing.
                        NavigationLink(value: AlertRoute(alert: a, ids: ids)) { AlertRow(alert: a) }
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
            // Whose alerts, when more than one child has some: their picture, which opens a menu of everyone.
            if kids.count > 1 {
                ToolbarItem(placement: .topBarTrailing) { WhoPicker(kids: kids, child: $child) }
            }
        }
        .navigationDestination(for: AlertRoute.self) { r in
            AlertDetailView(alertId: r.alert.id, first: r.alert, ids: r.ids) { if show == "unread" { justRead = r.alert.id } }
        }
        .animation(.smooth, value: loading) // the alerts fade in once they've loaded
        // Choosing All, Unread or Saved, a child, a type or the order: the list moves to its new rows.
        .animation(.smooth, value: show)
        .animation(.smooth, value: type)
        .animation(.smooth, value: oldest)
        .animation(.smooth, value: child)
        .frostedTop() // frosted under the bar, thinning away below it, as on the Map tab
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

/// Whose alerts are shown: one round picture (the child chosen, or the family sign for all of them) that opens a
/// menu with everyone in it, each name with their picture at its far end (where iOS menus put a choice's picture)
/// and a tick by the one shown.
struct WhoPicker: View {
    let kids: [Child]
    @Binding var child: String?
    @Environment(\.displayScale) private var scale
    @Environment(\.colorScheme) private var scheme

    var body: some View {
        let chosen = kids.first { $0.id == child }
        Menu {
            Picker("Alerts For", selection: $child) {
                Label { Text("All Children") } icon: { picture(EveryoneAvatar(size: 28)) }.tag(String?.none)
                ForEach(kids) { k in
                    Label { Text(k.name) } icon: { picture(Avatar(name: k.name, size: 28, photo: k.photo)) }.tag(String?.some(k.id))
                }
            }
        } label: {
            // The new picture springs in as another is chosen.
            ZStack {
                Group {
                    if let chosen { Avatar(name: chosen.name, size: 30, photo: chosen.photo).id(chosen.id) } else { EveryoneAvatar(size: 30) }
                }
                .transition(.scale(scale: 0.6).combined(with: .opacity))
            }
            .animation(.bouncy, value: child)
        }
        .accessibilityLabel("Alerts for \(chosen?.name ?? "all children")")
        .accessibilityIdentifier("alerts.child")
    }

    /// A menu shows a picture as an image: drawn once here, in the right colours for light or dark.
    private func picture<V: View>(_ v: V) -> Image {
        let r = ImageRenderer(content: v.environment(\.colorScheme, scheme))
        r.scale = scale
        guard let ui = r.uiImage else { return Image(systemName: "person.crop.circle") }
        return Image(uiImage: ui.withRenderingMode(.alwaysOriginal)).renderingMode(.original)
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
                    Text(dateFrom(ms: alert.occurredAt ?? alert.receivedAt).formatted(date: .omitted, time: .shortened)).font(.footnote).foregroundStyle(.secondary)
                    if alert.saved == true { Image(systemName: "bookmark.fill").font(.caption).foregroundStyle(.secondary).accessibilityLabel("Saved") }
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
    /// Told when the page opens, before it's marked read (Unread keeps it listed until it's shown afresh).
    var opened: () -> Void = {}
    @EnvironmentObject private var model: AppModel
    @Environment(\.dismiss) private var dismiss
    @State private var confirmDelete = false

    init(alertId: Int, first: AlertItem, ids: [Int] = [], opened: @escaping () -> Void = {}) {
        self.alertId = alertId; self.first = first; self.ids = ids; self.opened = opened
    }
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
                    Text(a.kind == "photo" ? "Picture" : way == "search" ? "What They Searched For" : way == "received" ? "Message They Got" : way == "event" ? "What Happened" : "Message They Sent")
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
                    .contentTransition(.opacity)
                    .animation(.smooth(duration: 0.3), value: a.helpful == nil)
            }
            if let next, let following = model.alerts.first(where: { $0.id == next }) {
                Section {
                    NavigationLink { AlertDetailView(alertId: next, first: following, ids: ids, opened: opened) } label: { Label("Next Alert", systemImage: "chevron.forward.circle") }
                }
            }
        }
        .navigationTitle(type.title)
        .navigationBarTitleDisplayMode(.inline)
        .toolbar {
            ToolbarItemGroup(placement: .topBarTrailing) {
                // The bookmark fills (or empties) as it's tapped, as in Apple's apps.
                Button { Task { await model.reviewAlert(a.id, ["saved": a.saved != true]) } } label: {
                    Image(systemName: a.saved == true ? "bookmark.fill" : "bookmark")
                        .contentTransition(.symbolEffect(.replace))
                }
                .accessibilityLabel(a.saved == true ? "Saved" : "Save")
                .accessibilityIdentifier("alert.save")
                ShareLink(item: shareText(a)) { Label("Share", systemImage: "square.and.arrow.up") }
                Button(role: .destructive) { confirmDelete = true } label: { Label("Delete", systemImage: "trash") }
                    .accessibilityIdentifier("alert.delete")
            }
        }
        .alert("Delete This Alert?", isPresented: $confirmDelete) {
            Button("Cancel", role: .cancel) {}
            Button("Delete", role: .destructive) { Task { await model.deleteAlert(a); dismiss() } }
        } message: {
            Text("It will be deleted for every parent in your family. This can't be undone.")
        }
        .onAppear(perform: opened)
        .task {
            // Marked read once the page has slid in, so the list behind doesn't change while it moves.
            try? await Task.sleep(for: .milliseconds(450))
            if !Task.isCancelled { model.markSeen(alert) }
        }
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

    /// Yes or No: grey with blue words, or blue with white once picked. The capsule's colour, the words' colour and
    /// the thumb (filling in) all change together (before, the words switched at once while the capsule faded).
    private func helpfulButton(_ a: AlertItem, yes: Bool) -> some View {
        let picked = a.helpful == yes
        let thumb = yes ? "hand.thumbsup" : "hand.thumbsdown"
        return Button {
            let answer: Any = picked ? NSNull() : yes // the same again takes the answer back
            Task { await model.reviewAlert(a.id, ["helpful": answer]) }
        } label: {
            HStack(spacing: 8) {
                Image(systemName: picked ? thumb + ".fill" : thumb)
                    .contentTransition(.symbolEffect(.replace))
                Text(yes ? "Yes" : "No")
            }
            .font(.body.weight(.medium))
            .foregroundStyle(picked ? Color.white : Color.blue)
            .frame(maxWidth: .infinity, minHeight: 44)
            .background(Capsule().fill(picked ? Color.blue : Color(uiColor: .tertiarySystemFill)))
            .contentShape(Capsule())
        }
        .buttonStyle(PressFade())
        .accessibilityAddTraits(picked ? .isSelected : [])
        .animation(.smooth(duration: 0.3), value: picked)
    }

    private func shareText(_ a: AlertItem) -> String {
        let at = dateFrom(ms: a.occurredAt ?? a.receivedAt).formatted(date: .abbreviated, time: .shortened)
        return ["ReThink alert: \(AlertType.of(a).title)", AlertType.subtitle(a), at,
                a.kind == "photo" || a.message.isEmpty ? nil : "\u{201C}\(a.message)\u{201D}"].compactMap { $0 }.joined(separator: "\n")
    }
}
