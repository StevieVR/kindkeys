import SwiftUI
import UIKit

/// A test screen (opened only with the launch argument -keyboardGallery): one text box for each kind
/// of return key and keyboard type, so UI tests can photograph Apple's keyboard and ReThink's on the
/// same boxes and compare them.
struct KeyboardGalleryView: View {
    /// "-stripes": bright colours behind everything, to show whether the keyboard lets them through.
    private let stripes = ProcessInfo.processInfo.arguments.contains("-stripes")
    private static let stripeColors: [Color] = [.red, .orange, .yellow, .green, .blue, .purple]

    static let boxes: [(name: String, keyboard: UIKeyboardType, returnKey: UIReturnKeyType)] = [
        ("default", .default, .default), ("send", .default, .send),
        ("search", .webSearch, .search), ("go", .URL, .go),
        ("done", .default, .done), ("next", .emailAddress, .next),
        ("join", .default, .join), ("route", .default, .route),
        ("continue", .default, .continue), ("emergency", .default, .emergencyCall),
        ("twitter", .twitter, .default), ("numbers", .numbersAndPunctuation, .default),
    ]

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            HStack {
                Text("Keyboard gallery").font(.headline)
                Spacer()
                Button("Hide keyboard") {
                    UIApplication.shared.sendAction(#selector(UIResponder.resignFirstResponder), to: nil, from: nil, for: nil)
                }
                .accessibilityIdentifier("gallery.hide")
            }
            LazyVGrid(columns: [GridItem(.flexible()), GridItem(.flexible())], spacing: 8) {
                ForEach(Self.boxes, id: \.name) { box in
                    GalleryField(name: box.name, keyboard: box.keyboard, returnKey: box.returnKey)
                        .frame(height: 34)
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
        .onAppear(perform: Self.passHeightMethod)
    }

    static let hurtful = "nobody likes you just go away"

    /// UI tests start this screen with "-heightMethod N" to try one of the keyboard's ways of asking iOS
    /// for its height (debug builds of the keyboard read it from the App Group).
    static func passHeightMethod() {
        let args = ProcessInfo.processInfo.arguments
        let defaults = SharedStore.shared.defaults
        if let i = args.firstIndex(of: "-heightMethod"), i + 1 < args.count, let n = Int(args[i + 1]) {
            defaults.set(n, forKey: "debug.height_method")
        } else {
            defaults.removeObject(forKey: "debug.height_method")
        }
        // "-holdKeys f,q,delete": the keyboard shows those keys held down, for screenshots of the pop-ups.
        if let i = args.firstIndex(of: "-holdKeys"), i + 1 < args.count {
            defaults.set(args[i + 1], forKey: "debug.hold_keys")
        } else {
            defaults.removeObject(forKey: "debug.hold_keys")
        }
        // "-showEmoji": the keyboard opens on its emoji page (iOS 26+ has no key for it, see KeyboardLayout).
        defaults.set(args.contains("-showEmoji"), forKey: "debug.show_emoji")
        defaults.synchronize()
    }
}

private struct GalleryField: UIViewRepresentable {
    let name: String
    let keyboard: UIKeyboardType
    let returnKey: UIReturnKeyType
    var text: String? = nil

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
        return field
    }

    func updateUIView(_ uiView: UITextField, context: Context) {}
}
