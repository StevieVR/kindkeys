import SwiftUI
import UIKit

/// A test screen (opened only with the launch argument -keyboardGallery): one text box for each kind
/// of return key and keyboard type, so UI tests can photograph Apple's keyboard and ReThink's on the
/// same boxes and compare them.
struct KeyboardGalleryView: View {
    /// "-stripes": bright colours behind everything, to show whether the keyboard lets them through.
    private let stripes = TestSwitches.has("-stripes")
    @State private var board = "none"
    private static let stripeColors: [Color] = [.red, .orange, .yellow, .green, .blue, .purple]

    static let boxes: [(name: String, keyboard: UIKeyboardType, returnKey: UIReturnKeyType)] = [
        ("default", .default, .default), ("send", .default, .send),
        ("search", .webSearch, .search), ("go", .URL, .go),
        ("done", .default, .done), ("next", .emailAddress, .next),
        ("join", .default, .join), ("route", .default, .route),
        ("continue", .default, .continue), ("emergency", .default, .emergencyCall),
        ("twitter", .twitter, .default), ("numbers", .numbersAndPunctuation, .default),
    ]

    /// "-keyboardBars": boxes set up in the ways apps do, to see which get Apple's suggestion bar.
    static let barBoxes: [(name: String, set: (UITextField) -> Void)] = [
        ("plain", { _ in }),
        ("correct-off", { $0.autocorrectionType = .no }),
        ("spell-off", { $0.spellCheckingType = .no }),
        ("both-off", { $0.autocorrectionType = .no; $0.spellCheckingType = .no }),
        ("web-off", { $0.keyboardType = .URL; $0.autocorrectionType = .no }),
        ("email-off", { $0.keyboardType = .emailAddress; $0.autocorrectionType = .no }),
        ("search-off", { $0.keyboardType = .webSearch; $0.autocorrectionType = .no }),
        ("inline-off", { $0.inlinePredictionType = .no }),
        ("username", { $0.textContentType = .username }),
        ("email-name", { $0.textContentType = .emailAddress }),
        ("person", { $0.textContentType = .name }),
        ("password", { $0.isSecureTextEntry = true }),
        ("password-shown", { $0.textContentType = .password }),
        ("code", { $0.textContentType = .oneTimeCode }),
        ("ascii", { $0.keyboardType = .asciiCapable }),
        ("number-pad", { $0.keyboardType = .numberPad }),
        ("decimal", { $0.keyboardType = .decimalPad }),
    ]

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            HStack {
                Text("Keyboard gallery").font(.headline)
                Spacer()
                // Where the whole keyboard is, iOS's part of it too, as an app is told.
                Text(board).font(.caption2).accessibilityIdentifier("gallery.kbframe")
                Button("Hide keyboard") {
                    UIApplication.shared.sendAction(#selector(UIResponder.resignFirstResponder), to: nil, from: nil, for: nil)
                }
                .accessibilityIdentifier("gallery.hide")
            }
            LazyVGrid(columns: [GridItem(.flexible()), GridItem(.flexible())], spacing: 8) {
                if TestSwitches.has("-keyboardBars") {
                    ForEach(Self.barBoxes, id: \.name) { box in
                        GalleryField(name: box.name, keyboard: .default, returnKey: .default, set: box.set)
                            .frame(height: 34)
                    }
                } else {
                    ForEach(Self.boxes, id: \.name) { box in
                        GalleryField(name: box.name, keyboard: box.keyboard, returnKey: box.returnKey)
                            .frame(height: 34)
                    }
                }
            }
            // Already holds a hurtful message, so the keyboard shows its warning as soon as it opens here.
            GalleryField(name: "warning", keyboard: .default, returnKey: .send, text: Self.hurtful)
                .frame(height: 34)
            Spacer()
        }
        .padding(.horizontal, 12)
        .padding(.top, 8)
        .background {
            if stripes {
                HStack(spacing: 0) {
                    ForEach(Self.stripeColors.indices, id: \.self) { Self.stripeColors[$0] }
                }
                .ignoresSafeArea()
            }
        }
        .onReceive(NotificationCenter.default.publisher(for: UIResponder.keyboardDidChangeFrameNotification)) { n in
            guard let f = n.userInfo?[UIResponder.keyboardFrameEndUserInfoKey] as? CGRect else { return }
            board = String(format: "y %.1f h %.1f", f.minY, f.height)
        }
        .onAppear(perform: Self.passSwitches)
    }

    static let hurtful = "nobody likes you just go away"

    /// What UI tests start this screen with, for debug builds of the keyboard to read from the App Group.
    static func passSwitches() {
        let args = TestSwitches.arguments
        let defaults = SharedStore.shared.defaults
        // "-holdKeys f,q,delete": the keyboard shows those keys held down, for screenshots of the pop-ups.
        if let i = args.firstIndex(of: "-holdKeys"), i + 1 < args.count {
            defaults.set(args[i + 1], forKey: "debug.hold_keys")
        } else {
            defaults.removeObject(forKey: "debug.hold_keys")
        }
        // "-showEmoji": the keyboard opens on its emoji page (iOS 26+ has no key for it, see KeyboardLayout).
        defaults.set(args.contains("-showEmoji"), forKey: "debug.show_emoji")
        // "-shortKeyboard": the keyboard never asks iOS to make room for its warning, as if iOS wouldn't.
        defaults.set(args.contains("-shortKeyboard"), forKey: "debug.short")
        defaults.synchronize()
    }
}

private struct GalleryField: UIViewRepresentable {
    let name: String
    let keyboard: UIKeyboardType
    let returnKey: UIReturnKeyType
    var text: String? = nil
    var set: ((UITextField) -> Void)? = nil

    func makeUIView(context: Context) -> UITextField {
        let field = UITextField()
        field.placeholder = name
        field.text = text
        field.accessibilityIdentifier = "gallery.\(name)"
        field.keyboardType = keyboard
        field.returnKeyType = returnKey
        // Like real search and message boxes: return is greyed out until something is typed.
        field.enablesReturnKeyAutomatically = returnKey == .search || returnKey == .send
        field.borderStyle = .roundedRect
        field.font = .systemFont(ofSize: 14)
        set?(field)
        // "-longText": a box with a lot in it already, and the cursor at the end, for holding delete.
        if name == "send", TestSwitches.has("-longText") {
            field.text = "one two three four five six seven eight nine ten eleven twelve thirteen fourteen fifteen"
            DispatchQueue.main.asyncAfter(deadline: .now() + 1) { field.becomeFirstResponder() }
        }
        return field
    }

    func updateUIView(_ uiView: UITextField, context: Context) {}
}
