import SwiftUI

/// First launch: what ReThink is, then whose iPhone this is.
struct WelcomeView: View {
    @EnvironmentObject private var model: AppModel
    @State private var showServer = false

    var body: some View {
        NavigationStack {
            ScrollView {
                VStack(spacing: 32) {
                    PageHeader(title: "Welcome to ReThink",
                               text: "Keeping parents updated and kids safer online.")
                        .padding(.top, 40)
                    VStack(alignment: .leading, spacing: 22) {
                        FeatureRow(symbol: "keyboard", title: "A keyboard that cares",
                                   text: "If a message looks hurtful, ReThink asks “Are you sure?” before it's sent.")
                        FeatureRow(symbol: "bell.badge", title: "Parents stay in the loop",
                                   text: "If a hurtful message is sent anyway, or a child seems to be struggling, their parent is told.")
                        FeatureRow(symbol: "hourglass", title: "Healthy screen time",
                                   text: "Daily limits, downtime, app approvals, website filters and location, all in one place.")
                        FeatureRow(symbol: "lock.shield", title: "Private by design",
                                   text: "Messages are checked on the phone. Only flagged ones are ever shared.")
                    }
                    .padding(.horizontal, 8)
                }
                .padding(.horizontal, 24)
                .padding(.bottom, 24)
            }
            .bottomButtons {
                VStack(spacing: 12) {
                    NavigationLink { ParentStartView() } label: { WideLabel("I'm a Parent") }
                        .prominentButton()
                        .accessibilityIdentifier("welcome.parent")
                    NavigationLink { ChildIntroView() } label: { WideLabel("Set Up My Child's iPhone") }
                        .glassButton()
                        .accessibilityIdentifier("welcome.child")
                    Button("Server Settings") { showServer = true }
                        .font(.footnote)
                        .padding(.top, 2)
                }
                .padding(.horizontal, 24)
                .padding(.vertical, 12)
            }
            .sheet(isPresented: $showServer) { ServerSettingsView() }
        }
    }
}

/// Where ReThink's server is. Only needed for testing: the app has its server built in.
struct ServerSettingsView: View {
    @Environment(\.dismiss) private var dismiss
    @State private var server = SharedStore.shared.serverURL
    @State private var checking = false
    @State private var result: String?

    var body: some View {
        NavigationStack {
            Form {
                Section {
                    TextField("rethink.example.com", text: $server)
                        .keyboardType(.URL)
                        .textInputAutocapitalization(.never)
                        .autocorrectionDisabled()
                        .accessibilityIdentifier("server.address")
                } header: {
                    Text("Server Address")
                } footer: {
                    Text("Leave this as it is unless you run your own ReThink server.")
                }
                Section {
                    Button {
                        Task { await check() }
                    } label: {
                        HStack { Text("Test Connection"); Spacer(); if checking { ProgressView() } }
                    }
                    if let result { Text(result).foregroundStyle(.secondary) }
                }
            }
            .navigationTitle("Server")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) { Button("Cancel") { dismiss() } }
                ToolbarItem(placement: .confirmationAction) {
                    Button("Save") {
                        SharedStore.shared.serverURL = Api.normalize(server)
                        dismiss()
                    }
                    .accessibilityIdentifier("server.save")
                }
            }
        }
    }

    private func check() async {
        checking = true
        defer { checking = false }
        struct Health: Codable { let ok: Bool; let version: String? }
        do {
            let h: Health = try await Api(server).get("/healthz", token: nil)
            result = h.ok ? "Connected (ReThink server \(h.version ?? "")). " : "That isn't a ReThink server."
        } catch {
            result = error.localizedDescription
        }
    }
}

// MARK: - Parent accounts

struct ParentStartView: View {
    var body: some View {
        ScrollView {
            VStack(spacing: 28) {
                PageHeader(symbol: "figure.2.and.child.holdinghands",
                           title: "Your Family",
                           text: "Create a ReThink account to set up your family, link your children's phones and choose their limits. A second parent can join with an invite.")
                    .padding(.top, 30)
            }
            .padding(.horizontal, 24)
        }
        .bottomButtons {
            VStack(spacing: 12) {
                NavigationLink { AccountFormView(mode: .signUp) } label: { WideLabel("Create Account") }
                    .prominentButton()
                    .accessibilityIdentifier("parent.signup")
                NavigationLink { AccountFormView(mode: .signIn) } label: { WideLabel("Sign In") }
                    .glassButton()
                    .accessibilityIdentifier("parent.signin")
            }
            .padding(.horizontal, 24)
            .padding(.vertical, 12)
        }
        .navigationBarTitleDisplayMode(.inline)
    }
}

struct AccountFormView: View {
    enum Mode { case signUp, signIn }
    let mode: Mode
    @EnvironmentObject private var model: AppModel
    @State private var name = ""
    @State private var email = ""
    @State private var password = ""
    @State private var busy = false
    @State private var error: String?
    @State private var recoveryKey: String?
    @State private var pendingToken: String?
    @State private var showRecover = false
    @FocusState private var focus: Field?
    enum Field { case name, email, password }

    /// UI tests turn off password AutoFill: its "Strong Password" offer swallows what the test types.
    private var passwordType: UITextContentType? {
        if ProcessInfo.processInfo.arguments.contains("-resetForTests") { return .oneTimeCode }
        return mode == .signUp ? .newPassword : .password
    }

    private var ready: Bool {
        email.contains("@") && password.count >= 8 && (mode == .signIn || !name.trimmingCharacters(in: .whitespaces).isEmpty)
    }

    /// Laid out like the Android app's: a large title, the fields together in one card, a short note, and the
    /// main button right under them, here in iOS's inset grouped style with a blue Liquid Glass button.
    var body: some View {
        Form {
            Section {
                if mode == .signUp {
                    TextField("Name", text: $name)
                        .textContentType(.name)
                        .focused($focus, equals: .name)
                        .submitLabel(.next)
                        .onSubmit { focus = .email }
                        .accessibilityIdentifier("account.name")
                }
                TextField("Email", text: $email)
                    .textContentType(.username)
                    .keyboardType(.emailAddress)
                    .textInputAutocapitalization(.never)
                    .autocorrectionDisabled()
                    .focused($focus, equals: .email)
                    .submitLabel(.next)
                    .onSubmit { focus = .password }
                    .accessibilityIdentifier("account.email")
                SecureField("Password", text: $password)
                    .textContentType(passwordType)
                    .focused($focus, equals: .password)
                    .submitLabel(.go)
                    .onSubmit { if ready { Task { await submit() } } }
                    .accessibilityIdentifier("account.password")
            } footer: {
                VStack(alignment: .leading, spacing: 8) {
                    ErrorText(message: error)
                    if mode == .signUp {
                        Text("Use 8 or more characters for your password. Your email is only used to sign in, and your children see your name when they link their phones.")
                    }
                }
            }
            Section {
                Button {
                    Task { await submit() }
                } label: {
                    WideLabel(mode == .signUp ? "Create Account" : "Sign In")
                        .opacity(busy ? 0 : 1)
                        .overlay { if busy { ProgressView().tint(.white) } }
                }
                .prominentButton()
                .disabled(!ready || busy)
                .accessibilityIdentifier("account.submit")
                .listRowBackground(Color.clear)
                .listRowInsets(EdgeInsets())
                if mode == .signIn {
                    Button("Forgot Password?") { showRecover = true }
                        .frame(maxWidth: .infinity)
                        .listRowBackground(Color.clear)
                }
            }
        }
        .navigationTitle(mode == .signUp ? "Create Account" : "Sign In")
        .navigationBarTitleDisplayMode(.large)
        .animation(.smooth, value: error)
        .navigationDestination(isPresented: $showRecover) { RecoverView() }
        .onAppear { focus = mode == .signUp ? .name : .email }
        .sheet(item: Binding(get: { recoveryKey.map { RecoveryKeyItem(key: $0) } }, set: { _ in })) { item in
            RecoveryKeyView(key: item.key) {
                recoveryKey = nil
                if let token = pendingToken { model.signedIn(token: token) }
            }
            .interactiveDismissDisabled()
        }
    }

    private func submit() async {
        busy = true
        error = nil
        defer { busy = false }
        do {
            let api = SharedStore.shared.api
            if mode == .signUp {
                let r: AuthReply = try await api.post("/v1/auth/signup", token: nil,
                    json: ["name": name, "email": email, "password": password, "deviceName": UIDevice.current.name])
                pendingToken = r.token
                recoveryKey = r.recoveryKey
            } else {
                let r: AuthReply = try await api.post("/v1/auth/signin", token: nil,
                    json: ["email": email, "password": password, "deviceName": UIDevice.current.name])
                model.signedIn(token: r.token)
            }
        } catch {
            self.error = error.localizedDescription
        }
    }
}

struct RecoveryKeyItem: Identifiable { let key: String; var id: String { key } }

/// The one-time recovery key, shown after creating an account or resetting a password.
struct RecoveryKeyView: View {
    let key: String
    let done: () -> Void
    @State private var saved = false

    var body: some View {
        NavigationStack {
            ScrollView {
                VStack(spacing: 28) {
                    PageHeader(symbol: "key.horizontal", title: "Your Recovery Key",
                               text: "If you forget your password, this key is the only way back into your account. Keep it somewhere safe, like your password manager.")
                    Text(key)
                        .font(.system(.title2, design: .monospaced).weight(.semibold))
                        .textSelection(.enabled)
                        .padding(.vertical, 18)
                        .frame(maxWidth: .infinity)
                        .glassCard(radius: 20)
                        .accessibilityIdentifier("recovery.key")
                    Button {
                        UIPasteboard.general.string = key
                    } label: { Label("Copy Key", systemImage: "doc.on.doc") }
                    Toggle("I've saved my recovery key", isOn: $saved)
                        .accessibilityIdentifier("recovery.saved")
                }
                .padding(24)
            }
            .bottomButtons {
                Button(action: done) { WideLabel("Continue") }
                    .prominentButton()
                    .disabled(!saved)
                    .padding(.horizontal, 24)
                    .padding(.vertical, 12)
                    .accessibilityIdentifier("recovery.continue")
            }
        }
    }
}

struct RecoverView: View {
    @EnvironmentObject private var model: AppModel
    @State private var email = ""
    @State private var key = ""
    @State private var password = ""
    @State private var busy = false
    @State private var error: String?
    @State private var newKey: String?
    @State private var pendingToken: String?

    var body: some View {
        Form {
            Section {
                TextField("Email", text: $email)
                    .keyboardType(.emailAddress).textInputAutocapitalization(.never).autocorrectionDisabled()
                TextField("Recovery key (XXXX-XXXX-XXXX-XXXX)", text: $key)
                    .textInputAutocapitalization(.characters).autocorrectionDisabled()
                    .font(.body.monospaced())
                SecureField("New password", text: $password).textContentType(.newPassword)
            } footer: {
                VStack(alignment: .leading, spacing: 6) {
                    Text("You were given your recovery key when you created your account. Resetting your password signs you out everywhere else.")
                    ErrorText(message: error)
                }
            }
            Section {
                Button {
                    Task { await reset() }
                } label: {
                    HStack { Spacer(); if busy { ProgressView() } else { Text("Reset Password").bold() }; Spacer() }
                }
                .disabled(busy || !email.contains("@") || key.count < 16 || password.count < 8)
            }
        }
        .navigationTitle("Reset Password")
        .sheet(item: Binding(get: { newKey.map { RecoveryKeyItem(key: $0) } }, set: { _ in })) { item in
            RecoveryKeyView(key: item.key) {
                newKey = nil
                if let token = pendingToken { model.signedIn(token: token) }
            }
            .interactiveDismissDisabled()
        }
    }

    private func reset() async {
        busy = true
        error = nil
        defer { busy = false }
        do {
            let r: AuthReply = try await SharedStore.shared.api.post("/v1/auth/recover", token: nil,
                json: ["email": email, "recoveryKey": key, "newPassword": password])
            pendingToken = r.token
            newKey = r.recoveryKey
        } catch {
            self.error = error.localizedDescription
        }
    }
}
