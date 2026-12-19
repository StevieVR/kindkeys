import SwiftUI
import AuthenticationServices
import CryptoKit

/// First launch: what ReThink is, then whose iPhone this is.
struct WelcomeView: View {
    @EnvironmentObject private var model: AppModel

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
                }
                .padding(.horizontal, 24)
                .padding(.vertical, 12)
            }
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
                           text: "Create an account to link your children's phones, choose their limits and get alerts.")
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
    /// Goes up by one each time signing in or up fails: the fields shake, as a head shakes no (as the website's do).
    @State private var shakes: CGFloat = 0
    @State private var showForgot = false
    @State private var codeSent = false
    /// The box for agreeing to the terms, which has to be ticked before an account can be made.
    @State private var agreed = false
    /// Whether the server has Sign in with Google set up.
    /// Whether Sign in with Google is set up, as last time at first, so its button is there from the start.
    @AppStorage("auth.googleOn") private var googleOn = false
    @Environment(\.webAuthenticationSession) private var webAuth
    @Environment(\.colorScheme) private var scheme
    @FocusState private var focus: Field?
    enum Field { case name, email, password }

    /// UI tests turn off password AutoFill: its "Strong Password" offer swallows what the test types.
    /// In UI tests, neither box is marked as an account's, so iOS doesn't offer to save the test password.
    private var testing: Bool { TestSwitches.has("-resetForTests") }

    private var passwordType: UITextContentType? {
        if testing { return .oneTimeCode }
        return mode == .signUp ? .newPassword : .password
    }

    /// Parents only, with the terms and the privacy policy a tap away.
    private var agreement: AttributedString {
        let base = SharedStore.shared.api.base
        let web = base.hasPrefix("http")
        let terms = web ? "[Terms of Service](\(base)/terms.html)" : "Terms of Service"
        let policy = web ? "[Privacy Policy](\(base)/privacy.html)" : "Privacy Policy"
        let words = "I'm 18 or over and agree to the \(terms) and \(policy)."
        return (try? AttributedString(markdown: words)) ?? AttributedString(words)
    }

    private var ready: Bool {
        email.contains("@") && password.count >= 8 && (mode == .signIn || (agreed && !name.trimmingCharacters(in: .whitespaces).isEmpty))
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
                    .textContentType(testing ? nil : .username)
                    .keyboardType(.emailAddress)
                    .textInputAutocapitalization(.never)
                    .autocorrectionDisabled()
                    .focused($focus, equals: .email)
                    .submitLabel(.next)
                    .onSubmit { focus = .password }
                    .accessibilityIdentifier("account.email")
                    .modifier(Shake(travel: shakes))
                SecureField("Password", text: $password)
                    .textContentType(passwordType)
                    .focused($focus, equals: .password)
                    .submitLabel(.go)
                    .onSubmit { if ready { Task { await submit() } } }
                    .accessibilityIdentifier("account.password")
                    .modifier(Shake(travel: shakes))
            } footer: {
                VStack(alignment: .leading, spacing: 8) {
                    ErrorText(message: error)
                    if mode == .signUp {
                        Text("Use 8 or more characters for your password.")
                        HStack(alignment: .center, spacing: 10) {
                            Button { agreed.toggle() } label: {
                                Image(systemName: agreed ? "checkmark.circle.fill" : "circle")
                                    .font(.title3)
                                    .foregroundStyle(agreed ? Color.blue : Color.secondary)
                                    .contentTransition(.symbolEffect(.replace))
                            }
                            .buttonStyle(.plain)
                            .accessibilityLabel("Agree to the Terms of Service and Privacy Policy")
                            .accessibilityAddTraits(agreed ? .isSelected : [])
                            .accessibilityIdentifier("account.agree")
                            Text(agreement)
                        }
                        .padding(.top, 4)
                    }
                }
            }
            Section {
                Button {
                    Task { await submit() }
                } label: {
                    WideLabel(mode == .signUp ? "Continue" : "Sign In")
                        .opacity(busy ? 0 : 1)
                        .overlay { if busy { ProgressView().tint(.white) } }
                }
                .prominentButton()
                .disabled(!ready || busy)
                .accessibilityIdentifier("account.submit")
                .listRowBackground(Color.clear)
                .listRowInsets(EdgeInsets())
                if mode == .signIn {
                    Button("Forgot Password?") { showForgot = true }
                        .frame(maxWidth: .infinity)
                        .listRowBackground(Color.clear)
                }
            }
            if googleOn {
                // Sign in with Google, in Google's own look for its button. A new account needs the box ticked too.
                Section {
                    Button { Task { await google() } } label: {
                        HStack(spacing: 10) {
                            Image("GoogleG").resizable().frame(width: 18, height: 18).accessibilityHidden(true)
                            Text("Continue with Google").font(.body.weight(.medium))
                        }
                        .foregroundStyle(scheme == .dark ? Color(white: 0.89) : Color(white: 0.12))
                        .frame(maxWidth: .infinity, minHeight: 52)
                        .background(Capsule().fill(scheme == .dark ? Color(red: 0.075, green: 0.075, blue: 0.08) : .white))
                        .overlay(Capsule().strokeBorder(scheme == .dark ? Color(white: 0.56) : Color(white: 0.46), lineWidth: 1))
                        .contentShape(Capsule())
                    }
                    .buttonStyle(.plain)
                    .disabled(busy || (mode == .signUp && !agreed))
                    .opacity(mode == .signUp && !agreed ? 0.4 : 1)
                    .accessibilityIdentifier("account.google")
                    .listRowBackground(Color.clear)
                    .listRowInsets(EdgeInsets())
                } header: {
                    HStack(spacing: 12) {
                        Rectangle().fill(.quaternary).frame(height: 1)
                        Text("or").font(.subheadline).foregroundStyle(.secondary).textCase(nil)
                        Rectangle().fill(.quaternary).frame(height: 1)
                    }
                }
            }
        }
        .navigationTitle(mode == .signUp ? "Create Account" : "Sign In")
        .navigationBarTitleDisplayMode(.large)
        .animation(.smooth, value: error)
        .navigationDestination(isPresented: $showForgot) { ForgotPasswordView(email: email.trimmingCharacters(in: .whitespaces)) }
        .navigationDestination(isPresented: $codeSent) {
            SignUpCodeView(name: name, email: email.trimmingCharacters(in: .whitespaces), password: password)
        }
        .onAppear { focus = mode == .signUp ? .name : .email }
        .task {
            if let o: AuthOptions = try? await SharedStore.shared.api.get("/v1/auth/options", token: nil) { googleOn = o.google }
        }
    }

    /**
     * Sign in with Google, in Safari's sign-in sheet (Google doesn't sign in inside apps), through ReThink's server,
     * which sends it back to rethink://auth with a one-time code. The code is swapped for a sign-in with a secret only
     * this screen has.
     */
    private func google() async {
        error = nil
        let api = SharedStore.shared.api
        func key(_ n: Int) -> String {
            var bytes = [UInt8](repeating: 0, count: n)
            _ = SecRandomCopyBytes(kSecRandomDefault, n, &bytes)
            return Data(bytes).base64URL
        }
        let state = key(24), verifier = key(32)
        let challenge = Data(SHA256.hash(data: Data(verifier.utf8))).base64URL
        guard var start = URLComponents(string: api.base + "/v1/auth/google/start") else { return }
        start.queryItems = [URLQueryItem(name: "app", value: "ios"), URLQueryItem(name: "state", value: state), URLQueryItem(name: "challenge", value: challenge)]
            + (mode == .signUp && agreed ? [URLQueryItem(name: "terms", value: "1")] : [])
        guard let url = start.url else { return }
        do {
            let back = try await webAuth.authenticate(using: url, callbackURLScheme: "rethink")
            let answer = URLComponents(url: back, resolvingAgainstBaseURL: false)?.queryItems ?? []
            func value(_ k: String) -> String? { answer.first { $0.name == k }?.value }
            guard value("state") == state else { error = "That Google sign-in didn't work. Try again."; return }
            if let e = value("error") {
                error = e == "terms" ? "There's no ReThink account for that Google account yet. To make one, go back, choose Create Account and tick the box to agree, then choose Continue with Google."
                    : e == "cancelled" ? nil : "Google couldn't confirm your email. Try again, or use your email and password."
                return
            }
            busy = true
            defer { busy = false }
            let r: AuthReply = try await api.post("/v1/auth/google/finish", token: nil,
                json: ["code": value("code") ?? "", "verifier": verifier, "deviceName": UIDevice.current.name])
            model.signedIn(token: r.token)
        } catch let e as ASWebAuthenticationSessionError where e.code == .canceledLogin {
            // Closed without signing in.
        } catch {
            self.error = error.localizedDescription
        }
    }

    private func submit() async {
        busy = true
        error = nil
        defer { busy = false }
        do {
            let api = SharedStore.shared.api
            if mode == .signUp {
                // A code goes to the email first, to show it's theirs: the account is made on the next page.
                let _: Empty = try await api.post("/v1/auth/signup/code", token: nil,
                    json: ["name": name, "email": email.trimmingCharacters(in: .whitespaces), "password": password, "acceptTerms": agreed])
                codeSent = true
            } else {
                let r: AuthReply = try await api.post("/v1/auth/signin", token: nil,
                    json: ["email": email, "password": password, "deviceName": UIDevice.current.name])
                model.signedIn(token: r.token)
            }
        } catch {
            self.error = error.localizedDescription
            UINotificationFeedbackGenerator().notificationOccurred(.error)
            if !UIAccessibility.isReduceMotionEnabled { withAnimation(.linear(duration: 0.4)) { shakes += 1 } }
        }
    }
}

/// A new account, step 2: the code emailed to show the email is theirs. Then the account is made, signed in.
struct SignUpCodeView: View {
    let name: String
    let email: String
    let password: String
    @EnvironmentObject private var model: AppModel
    @State private var code = ""
    @State private var busy = false
    @State private var resending = false
    @State private var resent = false
    @State private var error: String?
    @FocusState private var focused: Bool

    private var ready: Bool { code.count == 6 }

    var body: some View {
        Form {
            Section {
                TextField("6-digit code", text: $code)
                    .keyboardType(.numberPad)
                    .textContentType(.oneTimeCode) // iOS offers the code from Mail above the keyboard
                    .focused($focused)
                    .onChange(of: code) { _, typed in
                        let digits = String(typed.filter(\.isNumber).prefix(6))
                        if digits != typed { code = digits }
                    }
                    .accessibilityIdentifier("signup.code")
            } footer: {
                VStack(alignment: .leading, spacing: 8) {
                    ErrorText(message: error)
                    Text("We emailed \(resent ? "a new" : "a") 6-digit code to \(email). It works for 15 minutes.")
                }
            }
            Section {
                Button {
                    Task { await create() }
                } label: {
                    WideLabel("Create Account")
                        .opacity(busy ? 0 : 1)
                        .overlay { if busy { ProgressView().tint(.white) } }
                }
                .prominentButton()
                .disabled(!ready || busy)
                .accessibilityIdentifier("signup.submit")
                .listRowBackground(Color.clear)
                .listRowInsets(EdgeInsets())
                Button("Send a New Code") { Task { await resend() } }
                    .disabled(resending)
                    .frame(maxWidth: .infinity)
                    .listRowBackground(Color.clear)
            }
        }
        .navigationTitle("Check Your Email")
        .navigationBarTitleDisplayMode(.large)
        .animation(.smooth, value: error)
        .onAppear { focused = true }
    }

    private var account: [String: Any] { ["name": name, "email": email, "password": password, "acceptTerms": true] }

    private func create() async {
        busy = true
        error = nil
        defer { busy = false }
        do {
            var body = account
            body["code"] = code
            body["deviceName"] = UIDevice.current.name
            let r: AuthReply = try await SharedStore.shared.api.post("/v1/auth/signup", token: nil, json: body)
            model.signedIn(token: r.token)
        } catch {
            self.error = error.localizedDescription
        }
    }

    private func resend() async {
        resending = true
        error = nil
        defer { resending = false }
        do {
            let _: Empty = try await SharedStore.shared.api.post("/v1/auth/signup/code", token: nil, json: account)
            code = ""
            resent = true
            focused = true
        } catch {
            self.error = error.localizedDescription
        }
    }
}

/// A forgotten password, step 1: the account's email, and ReThink emails a code to it.
struct ForgotPasswordView: View {
    @State var email: String
    @State private var busy = false
    @State private var error: String?
    @State private var sent = false
    @FocusState private var focused: Bool

    private var ready: Bool { email.contains("@") }

    var body: some View {
        Form {
            Section {
                TextField("Email", text: $email)
                    .textContentType(.emailAddress)
                    .keyboardType(.emailAddress)
                    .textInputAutocapitalization(.never)
                    .autocorrectionDisabled()
                    .focused($focused)
                    .submitLabel(.send)
                    .onSubmit { if ready { Task { await send() } } }
                    .accessibilityIdentifier("forgot.email")
            } footer: {
                VStack(alignment: .leading, spacing: 8) {
                    ErrorText(message: error)
                    Text("Enter your account's email, and we'll send you a code to reset your password.")
                }
            }
            Section {
                Button {
                    Task { await send() }
                } label: {
                    WideLabel("Send Code")
                        .opacity(busy ? 0 : 1)
                        .overlay { if busy { ProgressView().tint(.white) } }
                }
                .prominentButton()
                .disabled(!ready || busy)
                .accessibilityIdentifier("forgot.send")
                .listRowBackground(Color.clear)
                .listRowInsets(EdgeInsets())
            }
        }
        .navigationTitle("Reset Password")
        .navigationBarTitleDisplayMode(.large)
        .animation(.smooth, value: error)
        .navigationDestination(isPresented: $sent) { ResetCodeView(email: email.trimmingCharacters(in: .whitespaces)) }
        .onAppear { if email.isEmpty { focused = true } }
    }

    private func send() async {
        busy = true
        error = nil
        defer { busy = false }
        do {
            let _: Empty = try await SharedStore.shared.api.post("/v1/auth/reset", token: nil,
                json: ["email": email.trimmingCharacters(in: .whitespaces)])
            sent = true
        } catch {
            self.error = error.localizedDescription
        }
    }
}

/// A forgotten password, step 2: the code from the email and a new password, then signed in. Signs out everywhere else.
struct ResetCodeView: View {
    let email: String
    @EnvironmentObject private var model: AppModel
    @Environment(\.dismiss) private var dismiss
    @State private var code = ""
    @State private var password = ""
    @State private var busy = false
    @State private var error: String?
    @FocusState private var focus: Field?
    enum Field { case code, password }

    private var ready: Bool { code.count == 6 && password.count >= 8 }

    var body: some View {
        Form {
            Section {
                TextField("6-digit code", text: $code)
                    .keyboardType(.numberPad)
                    .textContentType(.oneTimeCode) // iOS offers the code from Mail above the keyboard
                    .focused($focus, equals: .code)
                    .onChange(of: code) { _, typed in
                        let digits = String(typed.filter(\.isNumber).prefix(6))
                        if digits != typed { code = digits }
                        if digits.count == 6 && password.isEmpty { focus = .password }
                    }
                    .accessibilityIdentifier("reset.code")
                SecureField("New password", text: $password)
                    .textContentType(.newPassword)
                    .focused($focus, equals: .password)
                    .submitLabel(.go)
                    .onSubmit { if ready { Task { await reset() } } }
                    .accessibilityIdentifier("reset.password")
            } footer: {
                VStack(alignment: .leading, spacing: 8) {
                    ErrorText(message: error)
                    Text("We emailed a 6-digit code to \(email). It works for 15 minutes. Use 8 or more characters for your new password.")
                }
            }
            Section {
                Button {
                    Task { await reset() }
                } label: {
                    WideLabel("Reset Password")
                        .opacity(busy ? 0 : 1)
                        .overlay { if busy { ProgressView().tint(.white) } }
                }
                .prominentButton()
                .disabled(!ready || busy)
                .accessibilityIdentifier("reset.submit")
                .listRowBackground(Color.clear)
                .listRowInsets(EdgeInsets())
                Button("Send a New Code") { dismiss() }
                    .frame(maxWidth: .infinity)
                    .listRowBackground(Color.clear)
            }
        }
        .navigationTitle("Enter the Code")
        .navigationBarTitleDisplayMode(.large)
        .animation(.smooth, value: error)
        .onAppear { focus = .code }
    }

    private func reset() async {
        busy = true
        error = nil
        defer { busy = false }
        do {
            let r: AuthReply = try await SharedStore.shared.api.post("/v1/auth/reset/confirm", token: nil,
                json: ["email": email, "code": code, "newPassword": password])
            model.signedIn(token: r.token)
        } catch {
            self.error = error.localizedDescription
        }
    }
}

/// What the sign-in screens need to know from the server.
private struct AuthOptions: Decodable { let google: Bool }

private extension Data {
    /// Base64 for addresses: - and _ for + and /, and no = at the end.
    var base64URL: String {
        base64EncodedString().replacingOccurrences(of: "+", with: "-").replacingOccurrences(of: "/", with: "_").replacingOccurrences(of: "=", with: "")
    }
}
