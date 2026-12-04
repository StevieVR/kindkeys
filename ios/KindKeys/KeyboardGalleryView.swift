import SwiftUI
import UIKit

/// A test screen (opened only with the launch argument -keyboardGallery): one text box for each kind
/// of return key and keyboard type, so UI tests can photograph Apple's keyboard and ReThink's on the
/// same boxes and compare them.
struct KeyboardGalleryView: View {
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
        field.borderStyle = .roundedRect
        field.font = .systemFont(ofSize: 14)
        return field
    }

    func updateUIView(_ uiView: UITextField, context: Context) {}
}
