import SwiftUI
import UIKit

/// ReThink's look: Apple's own — inset grouped lists, SF Symbols, SF Pro, Liquid Glass on iOS 26 and later and
/// iOS's own animations — in black and white, except iOS's own colours for the controls: blue buttons, green
/// switches, red for destructive things. Icon tiles are plain grey; the tab bar and symbols are black. Rows with a
/// grey icon have black words even when they're buttons, as in Settings (blue words beside a grey icon looked off).
extension Color {
    /// Black in light mode, white in dark (iOS's label colour): symbols, ticks, the tab bar.
    static let ink = Color(uiColor: .label)
    /// Words and symbols on top of `ink`.
    static let onInk = Color(uiColor: .systemBackground)
    /// Buttons: iOS's system blue (brighter in dark mode, as iOS does it).
    static let accent = Color(uiColor: .systemBlue)
}

/// Switches in ReThink: iOS's own green switch (the app's blue tint would otherwise colour them blue).
struct InkSwitchStyle: ToggleStyle {
    func makeBody(configuration: Configuration) -> some View {
        Toggle(configuration).toggleStyle(.switch).tint(Color(uiColor: .systemGreen))
    }
}

extension View {
    /// The main button on a screen: prominent Liquid Glass on iOS 26+, a filled capsule before; blue with
    /// white words.
    @ViewBuilder func prominentButton() -> some View {
        if #available(iOS 26.0, *) {
            self.buttonStyle(.glassProminent).controlSize(.large).tint(.accent).foregroundStyle(.white)
        } else {
            self.buttonStyle(.borderedProminent).buttonBorderShape(.capsule).controlSize(.large)
                .tint(.accent).foregroundStyle(.white)
        }
    }

    /// A secondary button: Liquid Glass with blue words on iOS 26+, a tinted capsule before.
    @ViewBuilder func glassButton() -> some View {
        if #available(iOS 26.0, *) {
            self.buttonStyle(.glass).controlSize(.large).foregroundStyle(Color.accent)
        } else {
            self.buttonStyle(.bordered).buttonBorderShape(.capsule).controlSize(.large).tint(.accent)
        }
    }

    /// A floating card: Liquid Glass on iOS 26+, a material before.
    @ViewBuilder func glassCard(radius: CGFloat = 26) -> some View {
        if #available(iOS 26.0, *) {
            self.glassEffect(.regular, in: RoundedRectangle(cornerRadius: radius, style: .continuous))
        } else {
            self.background(.regularMaterial, in: RoundedRectangle(cornerRadius: radius, style: .continuous))
        }
    }

    /// Buttons pinned to the bottom of a page, over its scrolling content. On iOS 26+ they sit in a bar with
    /// Liquid Glass's scroll edge effect, so whatever scrolls under them fades away rather than showing
    /// through, as in Apple's own setup screens.
    @ViewBuilder func bottomButtons<Bar: View>(@ViewBuilder _ bar: () -> Bar) -> some View {
        if #available(iOS 26.0, *) {
            self.safeAreaBar(edge: .bottom) { bar() }
        } else {
            self.safeAreaInset(edge: .bottom) { bar().background(.bar) }
        }
    }

    /// Content settling in when a page first shows: a short fade and rise, like Apple's setup screens.
    func appearAnimation(delay: Double = 0) -> some View { modifier(AppearAnimation(delay: delay)) }
}

private struct AppearAnimation: ViewModifier {
    let delay: Double
    var enabled = true
    @State private var shown = false
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    func body(content: Content) -> some View {
        content
            .opacity(shown || !enabled ? 1 : 0)
            .offset(y: shown || reduceMotion || !enabled ? 0 : 12)
            .onAppear {
                guard enabled else { return }
                withAnimation(.smooth(duration: 0.45).delay(delay)) { shown = true }
            }
    }
}

/// A full-width label for prominentButton / glassButton.
struct WideLabel: View {
    let title: String
    var symbol: String?
    init(_ title: String, symbol: String? = nil) {
        self.title = title
        self.symbol = symbol
    }
    var body: some View {
        Group {
            if let symbol { Label(title, systemImage: symbol) } else { Text(title) }
        }
        .font(.body.weight(.semibold))
        .frame(maxWidth: .infinity)
        .padding(.vertical, 2)
    }
}

/// A person's picture: the default contact picture (a white silhouette on a grey circle), the same for
/// everyone, like Contacts before a photo is added. Drawn the same as on Android: a round head and shoulders
/// that run off the bottom of the circle (SF Symbols' person.fill stops short of the edge and leaves a strip).
struct Avatar: View {
    let name: String
    var size: CGFloat = 40
    /// Their profile picture's id on the server, shown in place of the silhouette once it's fetched.
    var photo: String? = nil
    /// A picture chosen but not saved yet.
    var image: UIImage? = nil
    @State private var loaded: (id: String, image: UIImage)?

    var body: some View {
        let r = size / 2
        let shown = image ?? photo.flatMap { PhotoCache.cached($0) } ?? (loaded?.id == photo ? loaded?.image : nil)
        ZStack {
            Circle().fill(LinearGradient(colors: [Color(red: 0xA8 / 255, green: 0xA8 / 255, blue: 0xAD / 255),
                                                  Color(red: 0x85 / 255, green: 0x85 / 255, blue: 0x8A / 255)],
                                         startPoint: .top, endPoint: .bottom))
            Circle().fill(.white)
                .frame(width: r * 0.72, height: r * 0.72)
                .offset(y: -r * 0.2)
            Ellipse().fill(.white)
                .frame(width: r * 1.4, height: r * 1.25)
                .offset(y: r * 0.925)
            if let shown {
                Image(uiImage: shown).renderingMode(.original).resizable().scaledToFill() // (not tinted in a bar button)
                    .frame(width: size, height: size)
                    .transition(.opacity)
            }
        }
        .frame(width: size, height: size)
        .clipShape(Circle())
        .accessibilityHidden(true)
        .task(id: photo) {
            guard image == nil, let photo, PhotoCache.cached(photo) == nil else { return }
            guard let got = await PhotoCache.load(photo) else { return }
            withAnimation(.easeOut(duration: 0.22)) { loaded = (photo, got) }
        }
    }
}

/// All children (the Alerts filter): the family sign on the system's soft fill, so it doesn't look like a person
/// with no picture.
struct EveryoneAvatar: View {
    var size: CGFloat = 40
    var body: some View {
        Circle().fill(Color(uiColor: .secondarySystemFill))
            .overlay(Image(systemName: "person.2.fill").font(.system(size: size * 0.36, weight: .semibold)).foregroundStyle(Color.ink))
            .frame(width: size, height: size)
            .accessibilityHidden(true)
    }
}

/// A Settings-style row icon, as in iOS Settings: a white symbol on a tile of one solid colour, iOS's system
/// grey (the same flat grey as Settings' General icon; no gradient). Android and the website use the same.
struct SettingsIcon: View {
    let symbol: String
    var body: some View {
        RoundedRectangle(cornerRadius: 7, style: .continuous)
            .fill(Color(uiColor: .systemGray))
            .frame(width: 29, height: 29)
            .overlay(Image(systemName: symbol).font(.system(size: 15, weight: .semibold)).foregroundStyle(.white))
            .accessibilityHidden(true)
    }
}

/// A Settings-style row: icon, title, and a value on the right.
struct SettingsRow: View {
    let symbol: String
    let title: String
    var value: String?
    @Environment(\.isEnabled) private var enabled
    var body: some View {
        HStack(spacing: 14) {
            SettingsIcon(symbol: symbol)
            // Black even when the row is a button, as in Settings; grey when it's turned off.
            Text(title).foregroundStyle(enabled ? Color.ink : Color.secondary)
            Spacer(minLength: 8)
            if let value {
                Text(value).foregroundStyle(.secondary).lineLimit(1)
                    .contentTransition(.numericText())
                    .animation(.smooth, value: value)
            }
        }
    }
}

/// The big symbol and words at the top of a setup page, like Apple's own setup screens: the symbol in the
/// label colour (two-tone), bouncing once as the page appears.
struct PageHeader: View {
    /// An SF Symbol, or nil for ReThink's logo.
    var symbol: String?
    let title: String
    let text: String
    /// There from the start: no fade, rise or bounce (the first screens, as the user wanted).
    var still = false
    @State private var bounce = false

    var body: some View {
        VStack(spacing: 14) {
            if let symbol {
                Image(systemName: symbol)
                    .font(.system(size: 54, weight: .regular))
                    .foregroundStyle(Color.ink)
                    .symbolRenderingMode(.hierarchical)
                    .symbolEffect(.bounce, value: bounce)
                    .padding(.bottom, 4)
            } else {
                LogoMark()
                    .fill(Color.ink)
                    .frame(width: 54, height: 56)
                    .padding(.bottom, 6)
                    .accessibilityHidden(true)
            }
            Text(title)
                .font(.largeTitle.bold())
                .multilineTextAlignment(.center)
            Text(text)
                .font(.body)
                .foregroundStyle(.secondary)
                .multilineTextAlignment(.center)
        }
        .frame(maxWidth: .infinity)
        .padding(.horizontal, 8)
        .modifier(AppearAnimation(delay: 0, enabled: !still))
        .onAppear { if !still { bounce.toggle() } }
    }
}

/// ReThink's logo: a bold R with a slash through it, drawn on its own 70 × 72 box and scaled to fit. Filled
/// with the label colour it sits on the page like the title under it (black, or white in dark mode).
struct LogoMark: Shape {
    func path(in rect: CGRect) -> Path {
        let s = min(rect.width / 70, rect.height / 72)
        let ox = rect.midX - 35 * s, oy = rect.midY - 36 * s
        func pt(_ x: CGFloat, _ y: CGFloat) -> CGPoint { CGPoint(x: ox + x * s, y: oy + y * s) }
        var p = Path()
        p.move(to: pt(0, 0))
        p.addLine(to: pt(40.5, 0))
        p.addCurve(to: pt(62.49, 17.72), control1: pt(51.08, 0), control2: pt(60.24, 7.38))
        p.addCurve(to: pt(49.84, 42.97), control1: pt(64.73, 28.06), control2: pt(59.47, 38.58))
        p.addLine(to: pt(70, 72))
        p.addLine(to: pt(50, 72))
        p.addLine(to: pt(20.83, 30))
        p.addLine(to: pt(40.5, 30))
        p.addCurve(to: pt(48, 22.5), control1: pt(44.64, 30), control2: pt(48, 26.64))
        p.addCurve(to: pt(40.5, 15), control1: pt(48, 18.36), control2: pt(44.64, 15))
        p.addLine(to: pt(10.42, 15))
        p.closeSubpath()
        p.move(to: pt(0, 8.77))
        p.addLine(to: pt(20, 37.57))
        p.addLine(to: pt(20, 72))
        p.addLine(to: pt(0, 72))
        p.closeSubpath()
        return p
    }
}

/// A feature line on a welcome page: symbol, heading, explanation.
struct FeatureRow: View {
    let symbol: String
    let title: String
    let text: String

    var body: some View {
        HStack(alignment: .top, spacing: 16) {
            Image(systemName: symbol)
                .font(.system(size: 28))
                .foregroundStyle(Color.ink)
                .symbolRenderingMode(.hierarchical)
                .frame(width: 40)
            VStack(alignment: .leading, spacing: 2) {
                Text(title).font(.headline)
                Text(text).font(.subheadline).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
            }
        }
    }
}

/// Minutes as Screen Time shows them: "45 min", "2 hr 5 min".
func minutesText(_ m: Int) -> String {
    if m < 60 { return "\(m) min" }
    let h = m / 60, r = m % 60
    return r == 0 ? "\(h) hr" : "\(h) hr \(r) min"
}

func dateFrom(ms: Double) -> Date { Date(timeIntervalSince1970: ms / 1000) }

/// "Just now", "5 min ago", "Yesterday"...
func agoText(ms: Double) -> String {
    let d = dateFrom(ms: ms)
    if Date().timeIntervalSince(d) < 60 { return "Just now" }
    return d.formatted(.relative(presentation: .named))
}

/// Shows an error under a form, Apple-style.
struct ErrorText: View {
    let message: String?
    var body: some View {
        if let message {
            Label(message, systemImage: "exclamationmark.circle")
                .font(.footnote)
                .foregroundStyle(.red)
                .transition(.opacity)
        }
    }
}

/// A soft light passing over something that's waiting or loading, left to right, again and again. Stands
/// still with Reduce Motion.
struct Shimmer: ViewModifier {
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @State private var phase: CGFloat = -1

    func body(content: Content) -> some View {
        content
            .overlay {
                if !reduceMotion {
                    GeometryReader { geo in
                        LinearGradient(colors: [.clear, .white.opacity(0.7), .clear], startPoint: .leading, endPoint: .trailing)
                            .frame(width: geo.size.width * 0.5)
                            .offset(x: phase * geo.size.width * 1.5)
                    }
                    .mask(content)
                    .allowsHitTesting(false)
                    .accessibilityHidden(true)
                }
            }
            .onAppear {
                guard !reduceMotion else { return }
                withAnimation(.linear(duration: 2.2).repeatForever(autoreverses: false)) { phase = 1 }
            }
    }
}

/// A button that dims a little while it's held, as iOS's own do.
struct PressFade: ButtonStyle {
    func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .opacity(configuration.isPressed ? 0.6 : 1)
            .animation(.easeOut(duration: 0.15), value: configuration.isPressed)
    }
}

/// While a page loads: iOS's own spinner in the middle, after a moment (a quick load shows nothing at all), fading in.
/// It took the place of grey shapes shaped like the rows to come, which the user found looked bad on the iPhone.
struct LoadingRow: View {
    @State private var shown = false

    var body: some View {
        ProgressView()
            .controlSize(.large)
            .frame(maxWidth: .infinity)
            .padding(.vertical, 48)
            .opacity(shown ? 1 : 0)
            .listRowBackground(Color.clear)
            .accessibilityLabel("Loading")
            .task {
                try? await Task.sleep(for: .milliseconds(300))
                withAnimation(.easeIn(duration: 0.2)) { shown = true }
            }
    }
}

/// The top of a page on frosted glass, as on the Map tab: what scrolls under the bar is blurred and washed with the
/// page's colour, the frost running up under the clock and thinning to nothing a little below the bar.
struct FrostedTop: ViewModifier {
    func body(content: Content) -> some View {
        let frosted = content.overlay(alignment: .top) {
            Rectangle()
                .fill(.ultraThinMaterial)
                .overlay(LinearGradient(colors: [Color.onInk.opacity(0.7), Color.onInk.opacity(0.3)], startPoint: .top, endPoint: .bottom))
                .mask {
                    VStack(spacing: 0) {
                        Color.black
                        LinearGradient(colors: [.black, .clear], startPoint: .top, endPoint: .bottom).frame(height: 18)
                    }
                }
                .frame(height: 18)
                .ignoresSafeArea(edges: .top)
                .allowsHitTesting(false)
                .accessibilityHidden(true)
        }
        if #available(iOS 26.0, *) {
            frosted.scrollEdgeEffectHidden(true, for: .top) // the frost instead of iOS's own blur
        } else {
            frosted
        }
    }
}

/// Light, dark, or as the iPhone is: the parent's choice in Settings › Appearance, for all of ReThink's windows.
enum Appearance {
    static let key = "appearance"
    static var choice: String { UserDefaults.standard.string(forKey: key) ?? "system" }
    static var style: UIUserInterfaceStyle { choice == "light" ? .light : choice == "dark" ? .dark : .unspecified }

    /// Every window takes the choice; [animated]: the screen fades from the old look to the new. A still picture of
    /// the screen as it was is laid over it while everything changes underneath at once, then faded away, so nothing
    /// is redrawn mid-fade (a live cross-fade left iOS's glass bars and the band patchy for a moment).
    @MainActor static func apply(animated: Bool = false) {
        for case let scene as UIWindowScene in UIApplication.shared.connectedScenes {
            for window in scene.windows where window.overrideUserInterfaceStyle != style {
                if animated, !UIAccessibility.isReduceMotionEnabled, !window.isHidden,
                   let still = window.snapshotView(afterScreenUpdates: false) {
                    still.frame = window.bounds
                    still.isUserInteractionEnabled = false
                    window.addSubview(still)
                    window.overrideUserInterfaceStyle = style
                    UIView.animate(withDuration: 0.35, delay: 0.05, options: [.curveEaseInOut]) {
                        still.alpha = 0
                    } completion: { _ in
                        still.removeFromSuperview()
                    }
                } else {
                    window.overrideUserInterfaceStyle = style
                }
            }
        }
    }
}

extension View {
    func frostedTop() -> some View { modifier(FrostedTop()) }
    func shimmer() -> some View { modifier(Shimmer()) }
    /// Grey shapes in place of the words while something loads, a light passing over them; read as one thing.
    func placeholderLook() -> some View {
        redacted(reason: .placeholder).shimmer().accessibilityElement(children: .ignore)
    }
}

/// Six numbers that pop up one after another (a code for a phone), with a gap after the third.
struct PoppingDigits: View {
    let code: String
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @State private var shown = false

    var body: some View {
        HStack(spacing: 4) {
            ForEach(Array(code.enumerated()), id: \.offset) { i, ch in
                Text(String(ch))
                    .font(.system(size: 44, weight: .semibold, design: .rounded).monospacedDigit())
                    .padding(.leading, i == 3 ? 14 : 0)
                    .opacity(shown || reduceMotion ? 1 : 0)
                    .offset(y: shown || reduceMotion ? 0 : 14)
                    .scaleEffect(shown || reduceMotion ? 1 : 0.9)
                    .animation(.spring(response: 0.42, dampingFraction: 0.62).delay(0.12 + Double(i) * 0.045), value: shown)
            }
        }
        .accessibilityElement(children: .ignore)
        .accessibilityLabel("Code " + code.map(String.init).joined(separator: " "))
        .onAppear { shown = true }
    }
}
