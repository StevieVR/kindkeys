import SwiftUI

/// ReThink's look: Apple's own (inset grouped lists, SF Symbols, Liquid Glass on iOS 26 and later).
extension Color {
    static let rethink = Color(red: 0.184, green: 0.435, blue: 0.369)

    static func named(_ name: String) -> Color {
        switch name {
        case "purple": return .purple
        case "pink": return .pink
        case "red": return .red
        case "orange": return .orange
        case "yellow": return .yellow
        case "green": return .green
        case "teal": return .teal
        case "indigo": return .indigo
        default: return .blue
        }
    }
}

extension View {
    /// The main button on a screen: prominent Liquid Glass on iOS 26+, a filled capsule before.
    @ViewBuilder func prominentButton() -> some View {
        if #available(iOS 26.0, *) {
            self.buttonStyle(.glassProminent).controlSize(.large)
        } else {
            self.buttonStyle(.borderedProminent).buttonBorderShape(.capsule).controlSize(.large)
        }
    }

    /// A secondary button: Liquid Glass on iOS 26+, a tinted capsule before.
    @ViewBuilder func glassButton() -> some View {
        if #available(iOS 26.0, *) {
            self.buttonStyle(.glass).controlSize(.large)
        } else {
            self.buttonStyle(.bordered).buttonBorderShape(.capsule).controlSize(.large)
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

/// A child's round initial, like the contact photos in Apple's apps.
struct Avatar: View {
    let name: String
    let color: String
    var size: CGFloat = 40

    var body: some View {
        Circle()
            .fill(LinearGradient(colors: [Color.named(color).opacity(0.75), Color.named(color)], startPoint: .top, endPoint: .bottom))
            .frame(width: size, height: size)
            .overlay(
                Text(String(name.prefix(1)).uppercased())
                    .font(.system(size: size * 0.45, weight: .semibold, design: .rounded))
                    .foregroundStyle(.white)
            )
            .accessibilityHidden(true)
    }
}

/// A Settings-style row icon: a white symbol on a coloured rounded square.
struct SettingsIcon: View {
    let symbol: String
    let color: Color
    var body: some View {
        RoundedRectangle(cornerRadius: 7, style: .continuous)
            .fill(color.gradient)
            .frame(width: 29, height: 29)
            .overlay(Image(systemName: symbol).font(.system(size: 15, weight: .semibold)).foregroundStyle(.white))
            .accessibilityHidden(true)
    }
}

/// A Settings-style row: icon, title, and a value on the right.
struct SettingsRow: View {
    let symbol: String
    let color: Color
    let title: String
    var value: String?
    var body: some View {
        HStack(spacing: 14) {
            SettingsIcon(symbol: symbol, color: color)
            Text(title)
            Spacer(minLength: 8)
            if let value { Text(value).foregroundStyle(.secondary).lineLimit(1) }
        }
    }
}

/// The big symbol and words at the top of a setup page, like Apple's own setup screens.
struct PageHeader: View {
    let symbol: String
    let title: String
    let text: String
    var color: Color = .rethink

    var body: some View {
        VStack(spacing: 14) {
            Image(systemName: symbol)
                .font(.system(size: 54, weight: .regular))
                .foregroundStyle(color.gradient)
                .symbolRenderingMode(.hierarchical)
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
    }
}

/// A feature line on a welcome page: symbol, heading, explanation.
struct FeatureRow: View {
    let symbol: String
    let title: String
    let text: String
    var color: Color = .rethink

    var body: some View {
        HStack(alignment: .top, spacing: 16) {
            Image(systemName: symbol)
                .font(.system(size: 28))
                .foregroundStyle(color)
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
        }
    }
}
