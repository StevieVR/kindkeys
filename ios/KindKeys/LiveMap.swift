import MapKit
import SwiftUI

// MARK: - The live map
//
// Where each child's phone is, like a family locator, on Apple's maps inside ReThink. While a map is on screen it
// asks the server (POST /v1/family/live) every 10 seconds: that keeps the children's phones sending where they are
// every 15 seconds, and wakes phones that have gone quiet. Once no parent is looking, they go back to their usual pace.

/// What the server says for the live map: each child, whether their phone shares its location, their places, and
/// each of their phones' newest location.
struct LiveAnswer: Decodable {
    let now: Double
    let children: [LiveChild]
}

struct LiveChild: Decodable, Identifiable {
    let id: String
    let name: String
    let photo: String?
    let sharing: Bool
    let places: [LivePlace]?
    let devices: [LivePhone]

    /// The phone that knows best where they are: whichever sent a location last.
    var newest: LivePhone? {
        devices.filter { $0.location != nil }.max { ($0.location?.at ?? 0) < ($1.location?.at ?? 0) }
    }
}

struct LivePhone: Decodable, Identifiable {
    struct Fix: Decodable, Hashable {
        let lat: Double
        let lon: Double
        let accuracy: Double?
        let at: Double
        var coordinate: CLLocationCoordinate2D { CLLocationCoordinate2D(latitude: lat, longitude: lon) }
    }
    let id: String
    let name: String
    let location: Fix?
}

/// One of the parent's places (Home, School), drawn as a soft circle with its name.
struct LivePlace: Decodable, Hashable {
    let name: String
    let lat: Double
    let lon: Double
    let radius: Double?
    var coordinate: CLLocationCoordinate2D { CLLocationCoordinate2D(latitude: lat, longitude: lon) }
}

/// A place marked on the map, where it starts: where SOS was pressed, where an alert happened, or a saved place.
struct MapPin: Hashable {
    var lat: Double
    var lon: Double
    var title: String
    /// What it is, under its title, like "Where they pressed SOS".
    var note: String
    var at: Double? = nil
    var sos = false
    var coordinate: CLLocationCoordinate2D { CLLocationCoordinate2D(latitude: lat, longitude: lon) }
}

/// The Map tab, and the map opened from an SOS, an alert, a place or a child's page. [pin] marks a place and starts
/// there; [focus] starts at that child. Otherwise it shows all the children.
struct LiveMapView: View {
    var pin: MapPin? = nil
    var focus: String? = nil
    /// The Map tab's title, drawn by the map itself on frost that thins away into it, as on the website, in place of
    /// iOS's bar (which draws a hard edge over a map). Maps opened from another page keep iOS's bar and its back button.
    var title: String? = nil

    @EnvironmentObject private var model: AppModel
    @Environment(\.scenePhase) private var phase
    @Namespace private var mapScope
    @StateObject private var locator = MeLocator()
    @State private var answer: LiveAnswer?
    @State private var camera: MapCameraPosition = .automatic
    @State private var placed = false
    @State private var failed: String?

    /// A location newer than this shows as live.
    private static let liveFor: Double = 45_000

    /// A child's picture on the map, and the circle for how sure their phone is of where it is.
    private struct Spot: Identifiable {
        let child: LiveChild
        let phone: LivePhone
        let fix: LivePhone.Fix
        var id: String { phone.id }
    }

    private var spots: [Spot] {
        (answer?.children ?? []).compactMap { c in
            guard c.sharing, let p = c.newest, let f = p.location else { return nil }
            return Spot(child: c, phone: p, fix: f)
        }
    }

    private var places: [LivePlace] {
        var seen = Set<String>()
        return (answer?.children ?? []).flatMap { $0.places ?? [] }.filter { p in
            seen.insert("\(p.name)|\(Int(p.lat * 10_000))|\(Int(p.lon * 10_000))").inserted
        }
    }

    private var pins: [MapPin] { pin.map { [$0] } ?? [] }
    private var now: Double { answer?.now ?? Date().timeIntervalSince1970 * 1000 }

    var body: some View {
        Map(position: $camera, interactionModes: [.pan, .zoom], scope: mapScope) {
            // The parent: Apple's blue dot, once iOS allows it. Only ever shown here, never sent.
            UserAnnotation()
            ForEach(places, id: \.self) { p in
                MapCircle(center: p.coordinate, radius: p.radius ?? 150)
                    .foregroundStyle(Color.ink.opacity(0.05))
                    .stroke(Color.ink.opacity(0.35), style: StrokeStyle(lineWidth: 1, dash: [4, 3]))
                Annotation(p.name, coordinate: p.coordinate, anchor: .center) {
                    Image(systemName: p.name.lowercased().contains("home") ? "house.fill" : "mappin")
                        .font(.system(size: 11, weight: .semibold))
                        .foregroundStyle(.white)
                        .frame(width: 24, height: 24)
                        .background(Circle().fill(Color.ink.opacity(0.7)))
                }
            }
            ForEach(spots.filter { ($0.fix.accuracy ?? 0) > 15 }) { s in
                MapCircle(center: s.fix.coordinate, radius: min(s.fix.accuracy ?? 0, 3000))
                    .foregroundStyle(Color.accent.opacity(0.12))
                    .stroke(Color.accent.opacity(0.35), lineWidth: 1)
            }
            ForEach(spots) { s in
                Annotation(s.child.name, coordinate: s.fix.coordinate, anchor: .bottom) {
                    LivePin(child: s.child, live: now - s.fix.at < Self.liveFor, old: now - s.fix.at > 30 * 60_000)
                }
            }
            ForEach(pins, id: \.self) { p in
                Marker(p.title, systemImage: p.sos ? "sos" : "mappin", coordinate: p.coordinate)
                    .tint(p.sos ? Color.red : Color.ink)
            }
        }
        .mapStyle(.standard(emphasis: .muted, pointsOfInterest: .excludingAll))
        .mapControls {}
        .safeAreaInset(edge: .top, spacing: 0) {
            if let title { FrostedTitle(title: title) }
        }
        .overlay(alignment: .topTrailing) {
            // Apple's locate button and scale, below the title.
            VStack(alignment: .trailing, spacing: 8) {
                MapUserLocationButton(scope: mapScope)
                MapScaleView(scope: mapScope)
            }
            .padding(.top, 8)
            .padding(.trailing, 12)
        }
        .modifier(MapBar(own: title != nil))
        .mapScope(mapScope)
        .safeAreaInset(edge: .bottom) { card }
        .onAppear { locator.askIfNeeded() }
        .overlay {
            if answer == nil {
                if let failed {
                    ContentUnavailableView("Map Unavailable", systemImage: "map", description: Text(failed))
                        .background(.background)
                } else {
                    ProgressView().controlSize(.large)
                }
            }
        }
        .task(id: phase) {
            // Only while ReThink is open and this map is on screen.
            guard phase == .active else { return }
            while !Task.isCancelled {
                await load()
                try? await Task.sleep(for: .seconds(10))
            }
        }
    }

    // MARK: The list of children

    @ViewBuilder private var card: some View {
        if let answer {
            let rows = VStack(spacing: 0) {
                if let pin {
                    Button { go(to: pin.coordinate) } label: { PinRow(pin: pin, now: now) }
                        .buttonStyle(.plain)
                    if !answer.children.isEmpty { Divider().padding(.leading, 68) }
                }
                ForEach(Array(answer.children.enumerated()), id: \.element.id) { i, c in
                    Button { if let f = c.newest?.location, c.sharing { go(to: f.coordinate) } } label: {
                        LiveRow(child: c, status: status(of: c))
                    }
                    .buttonStyle(.plain)
                    .accessibilityIdentifier("map.child.\(c.name)")
                    if i < answer.children.count - 1 { Divider().padding(.leading, 68) }
                }
                if answer.children.isEmpty {
                    Text("Add a child and link their phone to see them here.")
                        .font(.subheadline).foregroundStyle(.secondary)
                        .frame(maxWidth: .infinity).padding(16)
                }
            }
            Group {
                if answer.children.count + (pin == nil ? 0 : 1) > 4 {
                    ScrollView { rows }.frame(height: 290)
                } else {
                    rows
                }
            }
            .glassCard(radius: 22) // Liquid Glass, as Apple Maps' own cards (the old frosted material looked dated)
            .padding(.horizontal, 12)
            .padding(.bottom, 8)
        }
    }

    private func status(of c: LiveChild) -> (text: String, live: Bool) {
        if c.devices.isEmpty { return ("No phone linked", false) }
        if !c.sharing { return ("Location sharing is off", false) }
        guard let p = c.newest, let f = p.location else { return ("Waiting for their phone…", false) }
        let within = f.accuracy.map { " · within \(Int($0.rounded())) m" } ?? ""
        let age = now - f.at
        if age < Self.liveFor { return ("Live · \(p.name)\(within)", true) }
        return ("\(agoText(ms: Date().timeIntervalSince1970 * 1000 - age)) · \(p.name)\(within)", false)
    }

    // MARK: Moving the map

    private func go(to c: CLLocationCoordinate2D) {
        withAnimation(.smooth(duration: 0.8)) {
            camera = .region(MKCoordinateRegion(center: c, latitudinalMeters: 700, longitudinalMeters: 700))
        }
    }

    /// Where the map starts, once the first answer is in.
    private func place(_ a: LiveAnswer) {
        if let pin {
            camera = .region(MKCoordinateRegion(center: pin.coordinate, latitudinalMeters: 900, longitudinalMeters: 900))
            return
        }
        if let focus, let f = a.children.first(where: { $0.id == focus })?.newest?.location {
            camera = .region(MKCoordinateRegion(center: f.coordinate, latitudinalMeters: 900, longitudinalMeters: 900))
            return
        }
        let pts = a.children.filter(\.sharing).flatMap { $0.devices.compactMap(\.location) }
        // No child to show yet: where the parent is, if iOS allows it.
        guard let first = pts.first else { camera = .userLocation(fallback: .automatic); return }
        if pts.count == 1 {
            camera = .region(MKCoordinateRegion(center: first.coordinate, latitudinalMeters: 1200, longitudinalMeters: 1200))
            return
        }
        let lats = pts.map(\.lat), lons = pts.map(\.lon)
        let (s, n, w, e) = (lats.min()!, lats.max()!, lons.min()!, lons.max()!)
        camera = .region(MKCoordinateRegion(
            center: CLLocationCoordinate2D(latitude: (s + n) / 2, longitude: (w + e) / 2),
            span: MKCoordinateSpan(latitudeDelta: max((n - s) * 1.6, 0.008), longitudeDelta: max((e - w) * 1.6, 0.008))))
    }

    private func load() async {
        guard let token = model.token else { return }
        do {
            let a = try await model.api.post("/v1/family/live", token: token, as: LiveAnswer.self)
            if !placed { place(a); placed = true }
            answer = a
            failed = nil
        } catch {
            if answer == nil { failed = error.localizedDescription }
        }
    }
}

/// The Map tab's title on frosted glass, as on the website: the map under it blurred and washed with the page's colour,
/// the frost running up under the status bar and thinning to nothing a little below the title.
private struct FrostedTitle: View {
    let title: String

    var body: some View {
        Text(title)
            .font(.headline)
            .foregroundStyle(Color.ink)
            .frame(maxWidth: .infinity)
            .frame(height: 44)
            .accessibilityAddTraits(.isHeader)
            .background {
                Rectangle()
                    .fill(.ultraThinMaterial)
                    .overlay(LinearGradient(colors: [Color.onInk.opacity(0.7), Color.onInk.opacity(0.3)],
                                            startPoint: .top, endPoint: .bottom))
                    .mask {
                        VStack(spacing: 0) {
                            Color.black
                            LinearGradient(colors: [.black, .clear], startPoint: .top, endPoint: .bottom).frame(height: 40)
                        }
                    }
                    .padding(.bottom, -40) // thins away below the title
                    .ignoresSafeArea(edges: .top) // and runs up under the status bar
                    .allowsHitTesting(false)
            }
    }
}

/// The Map tab hides iOS's bar (the map draws its own title); a map opened from another page keeps it, with its back
/// button, and on iOS 26 and later asks for the soft edge that fades into the map rather than the hard one.
private struct MapBar: ViewModifier {
    let own: Bool

    func body(content: Content) -> some View {
        if own {
            content.toolbar(.hidden, for: .navigationBar)
        } else if #available(iOS 26.0, *) {
            content.scrollEdgeEffectStyle(.soft, for: .top)
        } else {
            content
        }
    }
}

/// Asks iOS, the first time a map opens, whether the parent may see themselves on it (Apple's blue dot).
@MainActor final class MeLocator: ObservableObject {
    private let manager = CLLocationManager()

    func askIfNeeded() {
        if manager.authorizationStatus == .notDetermined { manager.requestWhenInUseAuthorization() }
    }
}

/// A child on the map: their picture in a white ring with a point at the bottom, a green dot while it's live,
/// grey once the location is over half an hour old.
struct LivePin: View {
    let child: LiveChild
    let live: Bool
    let old: Bool

    var body: some View {
        VStack(spacing: -3) {
            Avatar(name: child.name, size: 40, photo: child.photo)
                .padding(3)
                .background(Circle().fill(.white))
                .overlay(alignment: .bottomTrailing) {
                    if live {
                        Circle().fill(Color.green).frame(width: 12, height: 12)
                            .overlay(Circle().stroke(.white, lineWidth: 2))
                    }
                }
            Image(systemName: "triangle.fill")
                .font(.system(size: 10))
                .foregroundStyle(.white)
                .rotationEffect(.degrees(180))
        }
        .compositingGroup()
        .shadow(color: .black.opacity(0.25), radius: 4, y: 2)
        .saturation(old ? 0 : 1)
        .opacity(old ? 0.8 : 1)
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(child.name)
    }
}

private struct LiveRow: View {
    let child: LiveChild
    let status: (text: String, live: Bool)

    var body: some View {
        HStack(spacing: 12) {
            Avatar(name: child.name, size: 42, photo: child.photo)
            VStack(alignment: .leading, spacing: 2) {
                Text(child.name).font(.headline)
                HStack(spacing: 5) {
                    if status.live { Circle().fill(Color.green).frame(width: 7, height: 7) }
                    Text(status.text).lineLimit(1)
                }
                .font(.subheadline).foregroundStyle(.secondary)
            }
            Spacer(minLength: 0)
        }
        .padding(.horizontal, 14)
        .padding(.vertical, 10)
        .contentShape(Rectangle())
    }
}

private struct PinRow: View {
    let pin: MapPin
    let now: Double

    var body: some View {
        HStack(spacing: 12) {
            Image(systemName: pin.sos ? "sos.circle.fill" : "mappin.circle.fill")
                .font(.system(size: 38))
                .foregroundStyle(pin.sos ? Color.red : Color.ink)
                .frame(width: 42, height: 42)
            VStack(alignment: .leading, spacing: 2) {
                Text(pin.title).font(.headline).lineLimit(2)
                Text(pin.note + (pin.at.map { " · " + agoText(ms: $0) } ?? ""))
                    .font(.subheadline).foregroundStyle(.secondary).lineLimit(1)
            }
            Spacer(minLength: 0)
        }
        .padding(.horizontal, 14)
        .padding(.vertical, 10)
        .contentShape(Rectangle())
    }
}
