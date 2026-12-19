import PhotosUI
import SwiftUI
import UIKit

/// Profile pictures fetched from the server, kept while the app runs. A picture's id changes with the picture,
/// so what an id shows never changes.
enum PhotoCache {
    private static let cache = NSCache<NSString, UIImage>()

    static func cached(_ id: String) -> UIImage? { cache.object(forKey: id as NSString) }

    /// Fetches picture [id] with this iPhone's sign-in: a parent's, or a linked child's iPhone.
    static func load(_ id: String) async -> UIImage? {
        if let hit = cached(id) { return hit }
        let store = SharedStore.shared
        guard let data = try? await store.api.data("/v1/photos/\(id)", token: store.parentToken ?? store.deviceToken),
              let image = ready(data) else { return nil }
        cache.setObject(image, forKey: id as NSString)
        return image
    }

    /// An app's icon on the child's Android phone (sent by that phone), by its package.
    static func cachedIcon(_ package: String) -> UIImage? { cached("icon:" + package) }

    static func loadIcon(_ package: String) async -> UIImage? {
        if let hit = cachedIcon(package) { return hit }
        let store = SharedStore.shared
        let path = "/v1/icons/" + (package.addingPercentEncoding(withAllowedCharacters: .alphanumerics.union(CharacterSet(charactersIn: "._-"))) ?? package)
        guard let data = try? await store.api.data(path, token: store.parentToken),
              let image = ready(data) else { return nil }
        cache.setObject(image, forKey: ("icon:" + package) as NSString)
        return image
    }

    static func clear() { cache.removeAllObjects() }

    /// The picture decoded now, away from the screen, rather than the first time a list draws it while scrolling.
    private static func ready(_ data: Data) -> UIImage? {
        guard let image = UIImage(data: data) else { return nil }
        return image.preparingForDisplay() ?? image
    }

    /// A chosen picture made ready to send: the right way up, the middle square, 256 pixels across, as a JPEG
    /// small enough for the server (under 45 KB). Returns it to show and, as base64, to send.
    static func shrink(_ image: UIImage) -> (UIImage, String)? {
        let side = min(image.size.width, image.size.height)
        guard side > 0 else { return nil }
        let out: CGFloat = 256
        let format = UIGraphicsImageRendererFormat()
        format.scale = 1
        format.opaque = true
        let small = UIGraphicsImageRenderer(size: CGSize(width: out, height: out), format: format).image { ctx in
            UIColor.white.setFill() // a see-through picture goes on white
            ctx.fill(CGRect(x: 0, y: 0, width: out, height: out))
            let scale = out / side
            let w = image.size.width * scale, h = image.size.height * scale
            image.draw(in: CGRect(x: (out - w) / 2, y: (out - h) / 2, width: w, height: h)) // draw(in:) turns it the right way up
        }
        for q in [0.85, 0.75, 0.65, 0.5] {
            if let d = small.jpegData(compressionQuality: q), d.count < 45_000 { return (small, d.base64EncodedString()) }
        }
        return nil
    }
}

/// What a profile editor ends with. `photo`: nil (as it was), "" (taken away) or a new picture as base64 JPEG.
struct ProfileChoice {
    let name: String
    let email: String?
    let password: String?
    let photo: String?
    /// A child's date of birth as it now is ("YYYY-MM-DD"), when the editor shows it.
    var birthDate: String? = nil
}

/// A child's date of birth, which their parent can leave out: Add until it's given, then the date to change, and
/// Remove to take it away again.
struct BirthDateRow: View {
    @Binding var date: Date?

    var body: some View {
        if let d = date {
            DatePicker("Date of Birth", selection: Binding(get: { d }, set: { date = $0 }), in: Self.range, displayedComponents: .date)
            Button("Remove Date of Birth", role: .destructive) { withAnimation(.smooth) { date = nil } }
        } else {
            Button { withAnimation(.smooth) { date = Self.start } } label: {
                LabeledContent("Date of Birth") { Text("Add").foregroundStyle(Color.accentColor) }
            }
            .foregroundStyle(.primary)
        }
    }

    /// Up to 25 years ago, and not in the future.
    static var range: ClosedRange<Date> {
        let now = Date()
        return Calendar.current.date(byAdding: .year, value: -25, to: now)!...now
    }
    /// Where the date starts when Add is tapped: ten years ago.
    static var start: Date { Calendar.current.date(byAdding: .year, value: -10, to: Date())! }
}

/// The picture at the top of a profile: tap it, or Change Picture (Add Picture), to choose one from Photos; Remove
/// takes it off. The two buttons are plain capsules like the rows below them, as the Google button on the sign-in
/// page is (the user found iOS's blue bordered buttons out of place here), Remove's words in red.
struct PictureChooser: View {
    let name: String
    /// The saved picture, if there is one.
    let photo: String?
    @Binding var chosen: UIImage?
    /// The chosen picture, ready to send.
    @Binding var data: String?
    @Binding var removed: Bool
    @Binding var error: String?
    var size: CGFloat = 112

    @State private var picked: PhotosPickerItem?
    @State private var bump = false

    private var pictured: Bool { chosen != nil || (photo != nil && !removed) }

    var body: some View {
        VStack(spacing: 16) {
            PhotosPicker(selection: $picked, matching: .images) {
                Avatar(name: name, size: size, photo: removed ? nil : photo, image: chosen)
                    .scaleEffect(bump ? 1 : 0.92)
            }
            .buttonStyle(PressFade())
            .accessibilityLabel(pictured ? "Change Picture" : "Add Picture")
            HStack(spacing: 10) {
                PhotosPicker(selection: $picked, matching: .images) {
                    capsule(pictured ? "Change Picture" : "Add Picture", color: .primary)
                        .contentTransition(.opacity)
                }
                .buttonStyle(PressFade())
                if pictured {
                    Button {
                        withAnimation(.smooth) { chosen = nil; data = nil; removed = true }
                    } label: {
                        capsule("Remove", color: .red)
                    }
                    .buttonStyle(PressFade())
                    .transition(.scale(scale: 0.8).combined(with: .opacity))
                }
            }
            .animation(.smooth, value: pictured)
        }
        .frame(maxWidth: .infinity)
        .listRowBackground(Color.clear)
        .listRowInsets(EdgeInsets(top: 8, leading: 0, bottom: 8, trailing: 0))
        .onAppear { withAnimation(.spring(response: 0.42, dampingFraction: 0.7)) { bump = true } }
        .onChange(of: picked) { _, item in
            guard let item else { return }
            Task { await use(item) }
        }
    }

    private func capsule(_ title: String, color: Color) -> some View {
        Text(title)
            .font(.subheadline.weight(.semibold))
            .foregroundStyle(color)
            .padding(.horizontal, 16)
            .frame(minHeight: 36)
            .background(Capsule().fill(Color(uiColor: .secondarySystemGroupedBackground)))
            .contentShape(Capsule())
    }

    private func use(_ item: PhotosPickerItem) async {
        picked = nil
        guard let raw = try? await item.loadTransferable(type: Data.self), let image = UIImage(data: raw),
              let shrunk = PhotoCache.shrink(image) else {
            withAnimation(.smooth) { error = "That picture couldn't be opened. Try another." }
            return
        }
        error = nil
        bump = false
        chosen = shrunk.0
        data = shrunk.1
        removed = false
        withAnimation(.spring(response: 0.42, dampingFraction: 0.7)) { bump = true }
    }
}

/// A profile being changed: the picture (tap it, or Change Picture, to choose one from Photos), the name, and
/// for a parent their email, with their current password once the email's changed.
struct ProfileEditor: View {
    let title: String
    let name: String
    let photo: String?
    var email: String?
    var maxName = 60
    var footer: String?
    var saveLabel = "Save"
    /// A child's date of birth, shown to their parent to change ("YYYY-MM-DD", or nil when it wasn't given).
    var withBirth = false
    var birthDate: String?
    /// Shown as a page of its own (pushed, with Back), rather than in a sheet with Cancel.
    var pushed = false
    let save: (ProfileChoice) async throws -> Void

    @Environment(\.dismiss) private var dismiss
    @State private var newName = ""
    @State private var newEmail = ""
    @State private var password = ""
    @State private var chosen: UIImage?
    @State private var data: String?
    @State private var removed = false
    @State private var error: String?
    @State private var saving = false
    @State private var born: Date?
    private var emailChanged: Bool {
        email != nil && newEmail.trimmingCharacters(in: .whitespaces).lowercased() != email!.lowercased()
    }

    var body: some View {
        if pushed { form } else { NavigationStack { form } }
    }

    private var form: some View {
        Form {
            Section {
                PictureChooser(name: newName.isEmpty ? name : newName, photo: photo, chosen: $chosen, data: $data,
                               removed: $removed, error: $error)
            }
            Section {
                TextField("Name", text: $newName)
                    .textContentType(email != nil ? UITextContentType.name : nil)
                    .onChange(of: newName) { _, v in if v.count > maxName { newName = String(v.prefix(maxName)) } }
                if email != nil {
                    TextField("Email", text: $newEmail)
                        .keyboardType(.emailAddress)
                        .textContentType(.emailAddress)
                        .textInputAutocapitalization(.never)
                        .autocorrectionDisabled()
                    if emailChanged {
                        SecureField("Current Password", text: $password)
                            .textContentType(.password)
                            .transition(.opacity.combined(with: .move(edge: .top)))
                    }
                }
            } footer: {
                if let footer { Text(footer) }
            }
            if withBirth {
                Section {
                    BirthDateRow(date: $born)
                } footer: {
                    Text("Optional")
                }
            }
            if let error {
                Section { Text(error).foregroundStyle(.red) }
            }
        }
        .animation(.smooth, value: emailChanged)
        .navigationTitle(title)
        .navigationBarTitleDisplayMode(.inline)
        .toolbar {
            if !pushed { ToolbarItem(placement: .cancellationAction) { Button("Cancel") { dismiss() } } }
            ToolbarItem(placement: .confirmationAction) {
                if saving { ProgressView().tint(Color(.systemGray)) } else {
                    Button(saveLabel) { Task { await doSave() } }
                        .disabled(newName.trimmingCharacters(in: .whitespaces).isEmpty)
                }
            }
        }
        .onAppear {
            newName = name
            newEmail = email ?? ""
            born = birthDate.flatMap { Child.birthFormat.date(from: $0) }
        }
    }

    private func doSave() async {
        saving = true
        defer { saving = false }
        let n = newName.trimmingCharacters(in: .whitespaces)
        let e = email == nil ? nil : newEmail.trimmingCharacters(in: .whitespaces)
        let choice = ProfileChoice(name: n, email: e, password: emailChanged ? password : nil,
                                   photo: data ?? (removed ? "" : nil),
                                   birthDate: born.map { Child.birthFormat.string(from: $0) })
        do {
            try await save(choice)
            UINotificationFeedbackGenerator().notificationOccurred(.success)
            dismiss()
        } catch {
            UINotificationFeedbackGenerator().notificationOccurred(.error)
            withAnimation(.smooth) { self.error = error.localizedDescription }
        }
    }
}

extension AppModel {
    /// The parent's own picture, name and email.
    func saveMyProfile(_ c: ProfileChoice) async throws {
        guard let token else { return }
        var body: [String: Any] = ["name": c.name]
        if let e = c.email { body["email"] = e }
        if let p = c.password { body["password"] = p }
        try await api.call("PATCH", "/v1/me", token: token, json: body)
        try await savePhoto(c.photo, path: "/v1/me/photo", token: token)
        await refreshFamily()
    }

    /// A child's picture and name, changed by their parent straight away.
    func saveChildProfile(_ child: Child, _ c: ProfileChoice) async throws {
        guard let token else { return }
        var change: [String: Any] = [:]
        if c.name != child.name { change["name"] = c.name }
        if c.birthDate != child.birthDate { change["birthDate"] = c.birthDate ?? NSNull() }
        if !change.isEmpty { try await api.call("PATCH", "/v1/children/\(child.id)", token: token, json: change) }
        try await savePhoto(c.photo, path: "/v1/children/\(child.id)/photo", token: token)
        await refreshFamily()
    }

    private func savePhoto(_ photo: String?, path: String, token: String) async throws {
        guard let photo else { return }
        if photo.isEmpty { try await api.call("DELETE", path, token: token) }
        else { try await api.call("PUT", path, token: token, json: ["photo": photo]) }
    }
}

/// A child asking, on their iPhone, to change their name or picture: it waits for a parent to allow it.
func askForProfile(_ c: ProfileChoice) async throws {
    let store = SharedStore.shared
    guard let token = store.deviceToken else { throw ApiError(status: 0, message: "This iPhone isn't linked.") }
    var body: [String: Any] = [:]
    if c.name != store.childName { body["name"] = c.name }
    if let p = c.photo { if p.isEmpty { body["removePhoto"] = true } else { body["photo"] = p } }
    if body.isEmpty { throw ApiError(status: 0, message: "Change your name or picture first.") }
    try await store.api.call("POST", "/v1/device/profile", token: token, json: body)
}
