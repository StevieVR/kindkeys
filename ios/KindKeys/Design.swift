import SwiftUI
import UIKit

/// ReThink's look: Apple's own, like an iPhone app Apple made — inset grouped lists, SF Symbols, SF Pro,
/// Liquid Glass on iOS 26 and later, iOS's own animations, and iOS's system colours: blue for buttons and
/// links, green switches, red for destructive things, and Settings-style icon tiles in one colour each.
extension Color {
    /// The accent: iOS's system blue (brighter in dark mode, as iOS does it).
    static let ink = Color(uiColor: .systemBlue)
    /// Text and symbols on top of `ink`.
    static let onInk = Color.white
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
            self.buttonStyle(.glassProminent).controlSize(.large).tint(.ink).foregroundStyle(Color.onInk)
        } else {
            self.buttonStyle(.borderedProminent).buttonBorderShape(.capsule).controlSize(.large)
                .tint(.ink).foregroundStyle(Color.onInk)
        }
    }

    /// A secondary button: Liquid Glass with blue words on iOS 26+, a tinted capsule before.
    @ViewBuilder func glassButton() -> some View {
        if #available(iOS 26.0, *) {
            self.buttonStyle(.glass).controlSize(.large).foregroundStyle(Color.ink)
        } else {
            self.buttonStyle(.bordered).buttonBorderShape(.capsule).controlSize(.large).tint(.ink)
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
    @State private var shown = false
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    func body(content: Content) -> some View {
        content
            .opacity(shown ? 1 : 0)
            .offset(y: shown || reduceMotion ? 0 : 12)
            .onAppear {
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

/// A person's picture: Apple's default contact picture (a white silhouette on a grey circle), the same
/// for everyone, like Contacts before a photo is added.
struct Avatar: View {
    let name: String
    var size: CGFloat = 40

    var body: some View {
        Circle()
            .fill(LinearGradient(colors: [Color(white: 0.66), Color(white: 0.52)], startPoint: .top, endPoint: .bottom))
            .overlay(
                Image(systemName: "person.fill")
                    .resizable()
                    .scaledToFit()
                    .foregroundStyle(.white)
                    .frame(width: size * 0.62, height: size * 0.62)
                    .offset(y: size * 0.14)
            )
            .clipShape(Circle())
            .frame(width: size, height: size)
            .accessibilityHidden(true)
    }
}

/// A Settings-style row icon, as in iOS Settings: a white symbol on a tile of one solid colour.
struct SettingsIcon: View {
    let symbol: String
    var body: some View {
        RoundedRectangle(cornerRadius: 7, style: .continuous)
            .fill(Self.color(for: symbol))
            .frame(width: 29, height: 29)
            .overlay(Image(systemName: symbol).font(.system(size: 15, weight: .semibold)).foregroundStyle(.white))
            .accessibilityHidden(true)
    }

    /// Each tile's colour, picked by what the row is about, the way iOS Settings and Screen Time colour theirs
    /// (Downtime indigo, App Limits orange, Notifications red, Location and Safari blue, Messages green).
    /// Android and the website use the same colours for the same rows.
    static func color(for symbol: String) -> Color {
        switch symbol {
        case "moon.fill": return Color(uiColor: .systemIndigo)
        case "hourglass", "hourglass.badge.plus": return Color(uiColor: .systemOrange)
        case "graduationcap.fill": return Color(uiColor: .systemTeal)
        case "checkmark.seal.fill", "text.bubble.fill": return Color(uiColor: .systemGreen)
        case "exclamationmark.bubble.fill", "bell.fill", "bell.badge.fill": return Color(uiColor: .systemRed)
        case "heart.fill": return Color(uiColor: .systemPink)
        case "apple.logo": return Color(uiColor: .systemGray)
        default: return Color(uiColor: .systemBlue) // apps, websites, location, family, phones
        }
    }
}

/// A Settings-style row: icon, title, and a value on the right.
struct SettingsRow: View {
    let symbol: String
    let title: String
    var value: String?
    var body: some View {
        HStack(spacing: 14) {
            SettingsIcon(symbol: symbol)
            Text(title)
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
    let symbol: String
    let title: String
    let text: String
    @State private var bounce = false

    var body: some View {
        VStack(spacing: 14) {
            Image(systemName: symbol)
                .font(.system(size: 54, weight: .regular))
                .foregroundStyle(Color.ink)
                .symbolRenderingMode(.hierarchical)
                .symbolEffect(.bounce, value: bounce)
                .padding(.bottom, 4)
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
        .appearAnimation()
        .onAppear { bounce.toggle() }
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
