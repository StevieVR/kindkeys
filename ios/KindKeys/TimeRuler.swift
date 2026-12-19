import SwiftUI

// MARK: - Choosing an amount of time on a ruler

/// Minutes from `from` to `to`, every `by`, with `keep` (one already chosen) kept if it falls between.
func minuteSteps(_ from: Int, _ to: Int, by: Int, keep: Int? = nil) -> [Int] {
    var all = Set(stride(from: from, through: to, by: by))
    if let keep { all.insert(keep) }
    return all.sorted()
}

/// A ruler's number: 30m, 1h, 1h30.
private func shortMinutes(_ m: Int) -> String {
    m < 60 ? "\(m)m" : m % 60 == 0 ? "\(m / 60)h" : "\(m / 60)h\(m % 60)"
}

/// A row for an amount of time, like a menu row: its name and the time chosen. Tapping it brings up a ruler to
/// choose another. With `none` (such as "No Limit") there can be no time at all.
struct TimeRulerRow<Label: View>: View {
    let title: String
    let values: [Int]
    let value: Int?
    var none: String?
    var start = 30
    let pick: (Int?) -> Void
    @ViewBuilder var label: () -> Label
    @State private var open = false

    var body: some View {
        Button { open = true } label: {
            HStack(spacing: 8) {
                label()
                Spacer(minLength: 8)
                Text(value.map(minutesText) ?? none ?? "").foregroundStyle(Color.secondary).lineLimit(1)
                    .contentTransition(.numericText())
                    .animation(.smooth, value: value)
                Image(systemName: "chevron.up.chevron.down").font(.footnote.weight(.medium)).foregroundStyle(Color.secondary)
            }
            .contentShape(Rectangle())
        }
        .accessibilityValue(value.map(minutesText) ?? none ?? "")
        .sheet(isPresented: $open) {
            TimeRulerSheet(title: title, values: values, start: value ?? start, none: none, action: nil, pick: pick)
        }
    }
}

extension TimeRulerRow where Label == Text {
    init(_ title: String, values: [Int], value: Int?, none: String? = nil, start: Int = 30, pick: @escaping (Int?) -> Void) {
        self.init(title: title, values: values, value: value, none: none, start: start, pick: pick) {
            Text(title).foregroundStyle(Color.primary) // not the button's blue
        }
    }
}

/// A row that does something with an amount of time (Give Extra Time): tapping it brings up a ruler with the
/// button that does it.
struct TimeActionRow<Label: View>: View {
    let title: String
    let values: [Int]
    let start: Int
    let action: String
    let pick: (Int) -> Void
    @ViewBuilder var label: () -> Label
    @State private var open = false

    var body: some View {
        Button { open = true } label: { label() }
            .sheet(isPresented: $open) {
                TimeRulerSheet(title: title, values: values, start: start, none: nil, action: action) { if let m = $0 { pick(m) } }
            }
    }
}

/// The ruler in a short sheet: the time chosen, large, over a ruler you drag or flick along, which clicks
/// softly at each step, with Cancel, and Done (or the action) to set it.
struct TimeRulerSheet: View {
    let title: String
    let values: [Int]
    let start: Int
    let none: String?
    let action: String?
    let pick: (Int?) -> Void
    @Environment(\.dismiss) private var dismiss
    @State private var picked: Int?

    init(title: String, values: [Int], start: Int, none: String?, action: String?, pick: @escaping (Int?) -> Void) {
        self.title = title
        self.values = values
        let first = values.contains(start) ? start : values.min(by: { abs($0 - start) < abs($1 - start) }) ?? start
        self.start = first
        self.none = none
        self.action = action
        self.pick = pick
        _picked = State(initialValue: first)
    }

    var body: some View {
        NavigationStack {
            VStack(spacing: 14) {
                Text(minutesText(picked ?? start))
                    .font(.system(size: 40, weight: .semibold, design: .rounded))
                    .monospacedDigit()
                    .contentTransition(.numericText(value: Double(picked ?? start)))
                    .animation(.easeOut(duration: 0.16), value: picked)
                    .accessibilityHidden(true)
                TimeRuler(title: title, values: values, picked: $picked)
                if let none {
                    Button(none) { pick(nil); dismiss() }
                        .padding(.top, 4)
                }
            }
            .padding(.top, 4)
            .frame(maxHeight: .infinity, alignment: .top)
            .navigationTitle(title)
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) { Button("Cancel") { dismiss() } }
                ToolbarItem(placement: .confirmationAction) {
                    Button(action ?? "Done") { pick(picked ?? start); dismiss() }.fontWeight(.semibold)
                }
            }
        }
        .presentationDetents([.height(none == nil ? 270 : 310)])
        .presentationDragIndicator(.visible)
    }
}

/// A ruler of times: a tick for each, a number over some, the ticks up to the pointer in black, the rest grey.
/// It scrolls under the pointer and settles on a tick.
struct TimeRuler: View {
    let title: String
    let values: [Int]
    @Binding var picked: Int?
    private let gap: CGFloat = 12

    /// Numbers every half hour on a ruler of 5-minute steps, every hour on longer ones.
    private var every: Int { (values.count > 1 && values[1] - values[0] >= 15) ? 60 : 30 }

    var body: some View {
        let now = picked ?? values.first ?? 0
        GeometryReader { geo in
            ScrollViewReader { proxy in
                ScrollView(.horizontal, showsIndicators: false) {
                    HStack(spacing: 0) {
                        ForEach(values, id: \.self) { v in
                            tick(v, lit: v <= now).id(v)
                        }
                    }
                    .scrollTargetLayout()
                }
                .contentMargins(.horizontal, max(0, geo.size.width / 2 - gap / 2), for: .scrollContent)
                .scrollTargetBehavior(.viewAligned)
                .scrollPosition(id: $picked, anchor: .center)
                .onAppear { proxy.scrollTo(now, anchor: .center) }
            }
            .overlay(alignment: .bottom) {
                Triangle().fill(Color.ink).frame(width: 12, height: 8)
            }
            .mask(LinearGradient(stops: [.init(color: .clear, location: 0), .init(color: .black, location: 0.12),
                                         .init(color: .black, location: 0.88), .init(color: .clear, location: 1)],
                                 startPoint: .leading, endPoint: .trailing))
        }
        .frame(height: 72)
        .sensoryFeedback(.selection, trigger: picked)
        .accessibilityElement()
        .accessibilityLabel(title)
        .accessibilityValue(minutesText(now))
        .accessibilityAdjustableAction { direction in
            guard let i = values.firstIndex(of: now) else { return }
            switch direction {
            case .increment: if i < values.count - 1 { picked = values[i + 1] }
            case .decrement: if i > 0 { picked = values[i - 1] }
            @unknown default: break
            }
        }
    }

    private func tick(_ v: Int, lit: Bool) -> some View {
        let numbered = v % every == 0
        return VStack(spacing: 6) {
            Text(numbered ? shortMinutes(v) : " ")
                .font(.caption2.weight(.semibold))
                .foregroundStyle(Color.secondary)
                .fixedSize()
                .frame(height: 14)
            Capsule()
                .fill(lit ? Color.ink : Color(uiColor: .tertiaryLabel))
                .frame(width: 2.5, height: numbered ? 30 : 22)
                .animation(.easeOut(duration: 0.12), value: lit)
            Spacer(minLength: 0)
        }
        .frame(width: gap, height: 62, alignment: .bottom)
    }
}

/// The ruler's pointer, pointing up at the tick chosen.
private struct Triangle: Shape {
    func path(in r: CGRect) -> Path {
        Path { p in
            p.move(to: CGPoint(x: r.midX, y: r.minY))
            p.addLine(to: CGPoint(x: r.maxX, y: r.maxY))
            p.addLine(to: CGPoint(x: r.minX, y: r.maxY))
            p.closeSubpath()
        }
    }
}
