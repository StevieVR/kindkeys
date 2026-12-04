import SwiftUI
import UIKit

struct WelcomeView: View {
    @State private var server = SharedStore.shared.serverURL

    private var hasServer: Bool { !server.trimmingCharacters(in: .whitespaces).isEmpty }

    var body: some View {
        NavigationStack {
            Form {
                Section {
                    VStack(alignment: .leading, spacing: 8) {
                        Text("KindKeys").font(.largeTitle.bold())
                        Text("A keyboard that asks “Are you sure?” before a hurtful message is sent, and lets a parent know when one is.")
                            .foregroundStyle(.secondary)
                    }
                    .padding(.vertical, 6)
                }
                Section {
                    TextField("192.168.1.20:8787", text: $server)
                        .keyboardType(.URL)
                        .textInputAutocapitalization(.never)
                        .autocorrectionDisabled()
                } header: {
                    Text("KindKeys server address")
                } footer: {
                    Text("Shown in the window of the computer running the KindKeys server. This iPhone must be on the same Wi-Fi.")
                }
                Section {
                    NavigationLink("This is my child's iPhone") { ChildLinkView(server: server) }
                    NavigationLink("This is a parent's iPhone") { ParentSetupView(server: server) }
                }
                .disabled(!hasServer)
            }
        }
    }
}

struct ChildLinkView: View {
    let server: String
    @EnvironmentObject private var model: AppModel
    @State private var code = ""
    @State private var name = UIDevice.current.name
    @State private var agreed = false
    @State private var busy = false
    @State private var error: String?

    var body: some View {
        Form {
            Section("What KindKeys does") {
                Text("KindKeys adds a keyboard to this iPhone. Each message typed with it is checked on this iPhone. If a message looks hurtful, the keyboard shows a warning and asks “Are you sure?”.")
                Text("If a hurtful message is sent anyway, the message is shared with the parent who linked this iPhone. Other messages never leave this iPhone.")
                Toggle("The person who uses this iPhone knows about KindKeys", isOn: $agreed)
            }
            Section {
                TextField("6-digit pairing code", text: $code)
                    .keyboardType(.numberPad)
                TextField("Name for this iPhone", text: $name)
            } footer: {
                Text("The parent gets the code from the KindKeys dashboard or the KindKeys app on their phone.")
            }
            if let error {
                Section { Text(error).foregroundStyle(.red) }
            }
            Section {
                Button {
                    Task { await link() }
                } label: {
                    if busy { ProgressView() } else { Text("Link this iPhone") }
                }
                .disabled(!agreed || code.filter(\.isNumber).count != 6 || busy)
            }
        }
        .navigationTitle("Child's iPhone")
    }

    private func link() async {
        busy = true
        defer { busy = false }
        error = nil
        let store = SharedStore.shared
        store.serverURL = Api.normalize(server)
        do {
            let reply = try await Api(store.serverURL).pair(code: code.filter(\.isNumber), name: name)
            guard let token = reply["device_token"] as? String else {
                throw ApiError(status: 0, message: "The server sent an unexpected reply.")
            }
            store.deviceToken = token
            store.deviceName = name
            model.setRole("child")
            model.becameActive()
        } catch {
            self.error = error.localizedDescription
        }
    }
}

struct ChildHomeView: View {
    @EnvironmentObject private var model: AppModel
    @Environment(\.openURL) private var openURL
    @State private var test = ""
    @State private var confirmUnlink = false
    @State private var usedAt = SharedStore.shared.keyboardUsedAt

    var body: some View {
        NavigationStack {
            Form {
                Section {
                    Label("Linked as “\(model.store.deviceName ?? "iPhone")”", systemImage: "checkmark.shield.fill")
                }
                Section("Turn on the KindKeys keyboard") {
                    step(1, "Tap Open Settings, then Keyboards.")
                    step(2, "Turn on KindKeys, then turn on Allow Full Access (needed to tell the parent).")
                    step(3, "In any app, touch and hold 🌐 or 😊 below the keyboard and choose KindKeys.")
                    Button("Open Settings") {
                        if let url = URL(string: UIApplication.openSettingsURLString) { openURL(url) }
                    }
                }
                Section("Status") {
                    if let usedAt {
                        Label("Keyboard is working. Last used \(usedAt.formatted(.relative(presentation: .named))).",
                              systemImage: "checkmark.circle.fill")
                            .foregroundStyle(.green)
                    } else {
                        Label("Not set up yet. Turn on KindKeys with Allow Full Access, then type something below.",
                              systemImage: "exclamationmark.triangle.fill")
                            .foregroundStyle(.orange)
                    }
                }
                Section {
                    TextField("Type here with KindKeys", text: $test, axis: .vertical)
                        .lineLimit(3...6)
                } header: {
                    Text("Try it")
                } footer: {
                    Text("Practice only: nothing here is sent. Delete with the delete key rather than cutting it all, which looks like sending.")
                }
                Section {
                    Button("Unlink this iPhone", role: .destructive) { confirmUnlink = true }
                }
            }
            .navigationTitle("KindKeys")
            .onChange(of: model.activations) { _ in usedAt = SharedStore.shared.keyboardUsedAt }
            .onAppear { usedAt = SharedStore.shared.keyboardUsedAt }
            .confirmationDialog("Unlink this iPhone?", isPresented: $confirmUnlink, titleVisibility: .visible) {
                Button("Unlink", role: .destructive) { Task { await model.unlinkChild() } }
            } message: {
                Text("The parent will be told that KindKeys was unlinked.")
            }
        }
    }

    private func step(_ n: Int, _ text: String) -> some View {
        HStack(alignment: .firstTextBaseline, spacing: 10) {
            Text("\(n)").font(.headline).foregroundStyle(.tint)
            Text(text)
        }
    }
}

struct ParentSetupView: View {
    let server: String
    @EnvironmentObject private var model: AppModel
    @State private var existingKey = ""
    @State private var newKey: String?
    @State private var busy = false
    @State private var error: String?

    var body: some View {
        Form {
            Section {
                Button {
                    Task { await createFamily() }
                } label: {
                    if busy && existingKey.isEmpty { ProgressView() } else { Text("Create a new family") }
                }
            } footer: {
                Text("Do this once. You'll get a parent key; keep it somewhere safe to sign in on other devices or the dashboard.")
            }
            Section {
                TextField("Parent key", text: $existingKey)
                    .textInputAutocapitalization(.never)
                    .autocorrectionDisabled()
                Button("Sign in") { Task { await signIn() } }
                    .disabled(existingKey.trimmingCharacters(in: .whitespaces).isEmpty || busy)
            } header: {
                Text("Already have a parent key?")
            }
            if let error {
                Section { Text(error).foregroundStyle(.red) }
            }
        }
        .navigationTitle("Parent's iPhone")
        .sheet(item: Binding(get: { newKey.map(KeyBox.init) }, set: { newKey = $0?.key })) { box in
            SaveKeyView(key: box.key) { model.setRole("parent") }
        }
    }

    private func createFamily() async {
        busy = true
        defer { busy = false }
        error = nil
        let store = SharedStore.shared
        store.serverURL = Api.normalize(server)
        do {
            let reply = try await Api(store.serverURL).createFamily()
            guard let key = reply["parent_key"] as? String else {
                throw ApiError(status: 0, message: "The server sent an unexpected reply.")
            }
            store.parentKey = key
            newKey = key
        } catch {
            self.error = error.localizedDescription
        }
    }

    private func signIn() async {
        busy = true
        defer { busy = false }
        error = nil
        let store = SharedStore.shared
        store.serverURL = Api.normalize(server)
        let key = existingKey.trimmingCharacters(in: .whitespacesAndNewlines)
        do {
            _ = try await Api(store.serverURL).family(key: key)
            store.parentKey = key
            model.setRole("parent")
        } catch {
            self.error = error.localizedDescription
        }
    }
}

struct KeyBox: Identifiable {
    let key: String
    var id: String { key }
}

struct SaveKeyView: View {
    let key: String
    let done: () -> Void
    @Environment(\.dismiss) private var dismiss
    @State private var copied = false

    var body: some View {
        NavigationStack {
            VStack(alignment: .leading, spacing: 16) {
                Text("Save your parent key").font(.title2.bold())
                Text("It's the only way to sign in to this family again. Keep it private: anyone with it can read the alerts.")
                    .foregroundStyle(.secondary)
                Text(key)
                    .font(.system(.body, design: .monospaced))
                    .textSelection(.enabled)
                    .padding()
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .background(Color(.secondarySystemBackground), in: RoundedRectangle(cornerRadius: 10))
                Button(copied ? "Copied" : "Copy key") {
                    UIPasteboard.general.string = key
                    copied = true
                }
                .buttonStyle(.bordered)
                Spacer()
                Button {
                    dismiss()
                    done()
                } label: {
                    Text("I've saved it").frame(maxWidth: .infinity)
                }
                .buttonStyle(.borderedProminent)
            }
            .padding()
        }
        .interactiveDismissDisabled()
    }
}
