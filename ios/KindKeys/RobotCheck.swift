import SwiftUI
import UIKit
import WebKit

/// Shows Cloudflare's "not a robot" check (Turnstile) in a sheet when the server asks for it. Cloudflare's box stays
/// hidden (its "interaction-only" mode): ReThink's own spinner shows while Cloudflare checks in the background, then a
/// tick, and the sheet closes. Only if Cloudflare wants a person to tick its box does the box show, in the spinner's
/// place. The box is ReThink's own captcha.html page, from ReThink's server, in a web view that goes nowhere else;
/// the page hands back the answer.
enum RobotCheckSheet {
    static func register() {
        RobotCheck.ask = { key, message in await show(key, message) }
    }

    @MainActor
    static func show(_ siteKey: String, _ message: String) async -> String? {
        guard let top = topController() else { return nil }
        let base = Api.normalize(SharedStore.shared.serverURL)
        var parts = URLComponents(string: base + "/captcha.html")
        let dark = top.traitCollection.userInterfaceStyle == .dark
        parts?.queryItems = [URLQueryItem(name: "key", value: siteKey), URLQueryItem(name: "theme", value: dark ? "dark" : "light")]
        guard let page = parts?.url else { return nil }
        return await withCheckedContinuation { (done: CheckedContinuation<String?, Never>) in
            let session = Session(done)
            let host = UIHostingController(rootView: RobotCheckView(page: page, pagePrefix: base + "/captcha.html", message: message,
                                                                    finish: session.finish))
            host.isModalInPresentation = true // only Cancel closes it, so the waiting request always hears back
            host.sheetPresentationController?.detents = [.custom { _ in 250 }]
            host.sheetPresentationController?.prefersGrabberVisible = false
            session.host = host
            top.present(host, animated: true)
        }
    }

    /// The topmost screen of the app's window, to show the sheet over.
    private static func topController() -> UIViewController? {
        let windows = UIApplication.shared.connectedScenes.compactMap { $0 as? UIWindowScene }.flatMap(\.windows)
        guard var top = (windows.first { $0.isKeyWindow } ?? windows.first)?.rootViewController else { return nil }
        while let next = top.presentedViewController, !next.isBeingDismissed { top = next }
        return top
    }

    /// One showing of the check: answers the waiting request once, then closes the sheet.
    private final class Session {
        private var done: CheckedContinuation<String?, Never>?
        weak var host: UIViewController?

        init(_ done: CheckedContinuation<String?, Never>) { self.done = done }

        func finish(_ answer: String?) {
            guard let d = done else { return }
            done = nil
            host?.dismiss(animated: true)
            d.resume(returning: answer)
        }
    }
}

private struct RobotCheckView: View {
    let page: URL
    let pagePrefix: String
    let message: String
    let finish: (String?) -> Void

    private enum Phase { case checking, slow, needsYou, done, failed }
    @State private var phase = Phase.checking
    @State private var height: CGFloat = 65 // Cloudflare's box; the page says how tall it really is
    @State private var errors = 0

    private var words: String {
        switch phase {
        case .checking: "Checking you're not a robot…"
        case .slow: "Still checking… Make sure you're online."
        case .needsYou: message
        case .done: "Done"
        case .failed: "The check didn't load. Cancel, then try again."
        }
    }

    var body: some View {
        NavigationStack {
            VStack(spacing: 14) {
                ZStack {
                    // Cloudflare's box, out of sight unless it needs a person.
                    CheckWebView(page: page, pagePrefix: pagePrefix, onEvent: event)
                        .frame(height: height)
                        .opacity(phase == .needsYou ? 1 : 0)
                        .accessibilityHidden(phase != .needsYou)
                        .accessibilityLabel("Cloudflare check")
                    if phase == .done {
                        Image(systemName: "checkmark.circle.fill")
                            .font(.system(size: 44))
                            .foregroundStyle(.green)
                            .transition(.scale(scale: 0.4).combined(with: .opacity))
                    } else if phase == .checking || phase == .slow {
                        ProgressView().controlSize(.large).tint(Color(.systemGray))
                            .transition(.opacity)
                    }
                }
                .frame(minHeight: 65)
                Text(words)
                    .font(.subheadline)
                    .foregroundStyle(.secondary)
                    .multilineTextAlignment(.center)
                    .contentTransition(.opacity)
                Spacer(minLength: 0)
            }
            .padding(.horizontal, 20)
            .padding(.top, 8)
            .navigationTitle("Quick Check")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) { Button("Cancel") { finish(nil) } }
            }
            .task {
                try? await Task.sleep(for: .seconds(15))
                if phase == .checking { withAnimation { phase = .slow } }
            }
        }
    }

    /// What the check page says: the answer, that Cloudflare needs a person, its box's height, or a problem.
    private func event(_ kind: String, _ value: String, _ web: WKWebView?) {
        switch kind {
        case "answer" where !value.isEmpty && phase != .done:
            let shown = phase == .needsYou
            withAnimation(.spring(response: 0.35, dampingFraction: 0.6)) { phase = .done }
            if shown { finish(value); return }
            UINotificationFeedbackGenerator().notificationOccurred(.success)
            DispatchQueue.main.asyncAfter(deadline: .now() + 0.7) { finish(value) }
        case "show" where phase != .done:
            withAnimation { phase = .needsYou }
        case "size":
            if let h = Double(value) { height = min(max(CGFloat(h), 40), 240) }
        case "expired":
            web?.reload()
        case "error":
            errors += 1
            if errors < 3 { web?.reload() } else { withAnimation { phase = .failed } }
        default:
            break
        }
    }
}

private struct CheckWebView: UIViewRepresentable {
    let page: URL
    let pagePrefix: String
    let onEvent: (String, String, WKWebView?) -> Void

    func makeCoordinator() -> Coordinator { Coordinator(pagePrefix: pagePrefix, onEvent: onEvent) }

    func makeUIView(context: Context) -> WKWebView {
        let config = WKWebViewConfiguration()
        config.websiteDataStore = .nonPersistent() // nothing from the check is kept on the iPhone
        config.userContentController.add(context.coordinator, name: "check")
        let web = WKWebView(frame: .zero, configuration: config)
        web.isOpaque = false
        web.backgroundColor = .clear
        web.scrollView.isScrollEnabled = false
        web.navigationDelegate = context.coordinator
        web.load(URLRequest(url: page))
        return web
    }

    func updateUIView(_ web: WKWebView, context: Context) {}

    static func dismantleUIView(_ web: WKWebView, coordinator: Coordinator) {
        web.configuration.userContentController.removeScriptMessageHandler(forName: "check")
    }

    final class Coordinator: NSObject, WKScriptMessageHandler, WKNavigationDelegate {
        let pagePrefix: String
        let onEvent: (String, String, WKWebView?) -> Void

        init(pagePrefix: String, onEvent: @escaping (String, String, WKWebView?) -> Void) {
            self.pagePrefix = pagePrefix
            self.onEvent = onEvent
        }

        func userContentController(_ controller: WKUserContentController, didReceive message: WKScriptMessage) {
            guard let body = message.body as? [String: Any], let kind = body["kind"] as? String else { return }
            onEvent(kind, body["value"] as? String ?? "", message.webView)
        }

        // The page itself may load only ReThink's check page; Cloudflare's box inside it is a frame of its own.
        func webView(_ webView: WKWebView, decidePolicyFor action: WKNavigationAction,
                     decisionHandler: @escaping (WKNavigationActionPolicy) -> Void) {
            let mainFrame = action.targetFrame?.isMainFrame ?? true
            // ReThink's check page under either address: the live site sends /captcha.html on to /captcha, and
            // stopping that left the check spinning for good.
            let url = action.request.url?.absoluteString ?? ""
            let short = String(pagePrefix.dropLast(".html".count))
            let ours = url.hasPrefix(pagePrefix) || url == short || url.hasPrefix(short + "?")
            decisionHandler(mainFrame && !ours ? .cancel : .allow)
        }
    }
}
