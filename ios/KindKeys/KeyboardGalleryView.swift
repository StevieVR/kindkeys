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
            Text("Keyboard gallery").font(.headline)
            LazyVGrid(columns: [GridItem(.flexible()), GridItem(.flexible())], spacing: 8) {
                ForEach(Self.boxes, id: \.name) { box in
                    GalleryField(name: box.name, keyboard: box.keyboard, returnKey: box.returnKey)
                        .frame(height: 34)
                }
            }
            Spacer()
        }
        .padding(.horizontal, 12)
        .padding(.top, 8)
    }
}

private struct GalleryField: UIViewRepresentable {
    let name: String
    let keyboard: UIKeyboardType
    let returnKey: UIReturnKeyType

    func makeUIView(context: Context) -> UITextField {
        let field = UITextField()
        field.placeholder = name
        field.accessibilityIdentifier = "gallery.\(name)"
        field.keyboardType = keyboard
        field.returnKeyType = returnKey
        field.borderStyle = .roundedRect
        field.font = .systemFont(ofSize: 14)
        return field
    }

    func updateUIView(_ uiView: UITextField, context: Context) {}
}
