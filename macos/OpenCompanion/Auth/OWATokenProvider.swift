import AppKit
import Observation
import os
import WebKit

/// Gets access tokens by letting Outlook on the web sign in inside a WKWebView we host, then
/// reading the Authorization headers Outlook itself sends to Outlook and Microsoft Graph.
/// Tokens are only ever held in memory: they are never written to disk or logged. The web
/// view's own cookies (your sign-in session) live in the app's sandbox container.
@Observable
final class OWATokenProvider: NSObject, TokenProviding {
    enum State: Equatable {
        case idle
        case connecting
        case signInVisible
        case signedIn
    }

    private(set) var state: State = .idle
    /// Remembered between launches, so pages are loaded from the address this account really
    /// lives at. Loading the generic address instead bounces through a redirect and the sign-in
    /// page each time, which is what caused repeated sign-in prompts.
    private(set) var host = UserDefaults.standard.string(forKey: OWATokenProvider.hostKey) ?? "https://outlook.office.com" {
        didSet { if host != oldValue { UserDefaults.standard.set(host, forKey: Self.hostKey) } }
    }
    private static let hostKey = "outlookWebHost"
    /// Learned from Outlook's own presence requests, in case it differs by region or cloud.
    @ObservationIgnored private(set) var presenceURL = "https://teams.cloud.microsoft/ups/global/v1/presence/getpresence"
    /// The signed-in account's sign-in name, once a token has told us.
    private(set) var account: String?

    /// Called when tokens start arriving for a different account than before.
    @ObservationIgnored var onAccountChanged: (() -> Void)?
    /// Called when a sign-in the user completed in the sign-in window succeeds.
    @ObservationIgnored var onSignInCompleted: (() -> Void)?

    /// One page gives every token the app needs: Outlook's People page calls Outlook, Microsoft
    /// Graph and Teams presence. Loading a second page for the others would mean signing in twice.
    private var pageURL: URL { URL(string: host + "/people/") ?? URL(string: "https://outlook.office.com/people/")! }
    /// How long to keep the page open after the first token, for the other services' tokens to arrive.
    private static let lingerDelay: Duration = .seconds(25)
    private static let messageName = "occToken"
    /// Progress only: tokens and addresses are never logged.
    private static let log = Logger(subsystem: "io.github.opencalendarcompanion.OpenCompanion", category: "sign-in")
    private static let signInPromptDelay: Duration = .seconds(20)
    /// If Outlook signed in but never called a service we're waiting for, stop waiting for it.
    private static let unavailableDelay: Duration = .seconds(45)

    @ObservationIgnored private var tokens: [TokenResource: (value: String, expires: Date)] = [:]
    @ObservationIgnored private var pending: [TokenResource: [CheckedContinuation<String, Error>]] = [:]
    @ObservationIgnored private var capturedSinceLoad = false
    #if DEBUG
    @ObservationIgnored private var surveyed: Set<String> = []
    @ObservationIgnored private let surveyUntil = Date().addingTimeInterval(50)
    #endif
    @ObservationIgnored private var isLoaded = false
    @ObservationIgnored private var linger: Task<Void, Never>?
    @ObservationIgnored private var timers: [Task<Void, Never>] = []
    @ObservationIgnored private var loginCheck: Task<Void, Never>?
    @ObservationIgnored private lazy var webView = makeWebView()
    @ObservationIgnored private lazy var window = makeWindow()

    // MARK: TokenProviding

    func token(for resource: TokenResource) async throws -> String {
        if let cached = tokens[resource], cached.expires.timeIntervalSinceNow > 300 { return cached.value }
        return try await withCheckedThrowingContinuation { continuation in
            let idle = pending.isEmpty
            pending[resource, default: []].append(continuation)
            if !isLoaded { load() }
        }
    }

    func invalidate(_ resource: TokenResource) { tokens[resource] = nil }

    // MARK: Account actions

    /// Brings the sign-in window forward. Used when silent sign-in didn't work.
    func showSignIn() {
        presentWindow()
        if pending.isEmpty { Task { _ = try? await token(for: .outlook) } }
    }

    /// Forgets the current session and asks for a new sign-in.
    func switchAccount() async {
        fail(AuthError.cancelled)
        tokens.removeAll()
        account = nil
        await WKWebsiteDataStore.default().removeData(ofTypes: WKWebsiteDataStore.allWebsiteDataTypes(), modifiedSince: .distantPast)
        onAccountChanged?()
        showSignIn()
    }

    // MARK: Loading Outlook on the web

    private func load() {
        capturedSinceLoad = false
        isLoaded = true
        if state != .signInVisible {
            state = .connecting
            parkWindow()
        }
        Self.log.info("Loading Outlook on the web")
        webView.load(URLRequest(url: pageURL))

        cancelTimers()
        timers = [
            Task { [weak self] in
                try? await Task.sleep(for: Self.signInPromptDelay)
                guard !Task.isCancelled, let self, !self.pending.isEmpty, !self.capturedSinceLoad, self.state != .signInVisible else { return }
                self.presentWindow()
            },
            Task { [weak self] in
                try? await Task.sleep(for: Self.unavailableDelay)
                guard !Task.isCancelled, let self, self.capturedSinceLoad else { return }
                self.fail(AuthError.unavailable)
                self.unload()
            },
            Task { [weak self] in
                // Fallback: tokens Outlook's sign-in library keeps in web storage.
                while !Task.isCancelled {
                    try? await Task.sleep(for: .seconds(2))
                    guard !Task.isCancelled, let self else { return }
                    await self.scanWebStorage()
                }
            },
        ]
    }

    /// Frees Outlook's memory; it is loaded again when a token is near expiry.
    private func unload() {
        isLoaded = false
        linger?.cancel()
        linger = nil
        #if DEBUG
        if ProcessInfo.processInfo.arguments.contains("--survey-tokens"), Date() < surveyUntil { return }
        #endif
        cancelTimers()
        window.orderOut(nil)
        webView.loadHTMLString("", baseURL: nil)
        if state != .signedIn { state = .idle }
    }

    private func cancelTimers() {
        timers.forEach { $0.cancel() }
        timers = []
        loginCheck?.cancel()
        loginCheck = nil
    }

    private func fail(_ error: Error) {
        let waiting = pending.values.flatMap { $0 }
        pending.removeAll()
        waiting.forEach { $0.resume(throwing: error) }
    }

    private func capture(_ resource: TokenResource, bearer: String, requestURL: URL?) {
        let expires = JWT.expiry(bearer) ?? Date().addingTimeInterval(45 * 60)
        guard expires.timeIntervalSinceNow > 60 else { return }
        tokens[resource] = (bearer, expires)
        if resource == .outlook, let url = requestURL, url.scheme == "https", TokenClassifier.isOutlookHost(url.host()), let h = url.host() {
            host = "https://" + h
        }
        if resource == .presence, let url = requestURL, url.scheme == "https", url.path().lowercased().hasSuffix("/getpresence"),
           var parts = URLComponents(url: url, resolvingAgainstBaseURL: false) {
            parts.query = nil
            if let clean = parts.string { presenceURL = clean }
        }
        if let who = JWT.account(bearer)?.lowercased() {
            let changed = account != nil && account != who
            account = who
            if changed { onAccountChanged?() }
        }
        Self.log.info("Got a token for \(resource.rawValue, privacy: .public)")
        capturedSinceLoad = true
        state = .signedIn
        let wasInteractive = window.alphaValue > 0
        if wasInteractive { parkWindow() }

        pending.removeValue(forKey: resource)?.forEach { $0.resume(returning: bearer) }
        // Stay on the page a little longer so the other services' tokens arrive from this same
        // load, then let it go. Whatever is still being waited for keeps it open (up to the give-up timer).
        let hasEverything = TokenResource.allCases.allSatisfy { (tokens[$0]?.expires.timeIntervalSinceNow ?? 0) > 300 }
        if hasEverything, pending.isEmpty {
            unload()
        } else if linger == nil {
            linger = Task { [weak self] in
                try? await Task.sleep(for: Self.lingerDelay)
                guard !Task.isCancelled, let self, self.pending.isEmpty else { return }
                self.unload()
            }
        }
        if wasInteractive { onSignInCompleted?() }
    }

    private func scanWebStorage() async {
        guard !pending.isEmpty, TokenClassifier.isOutlookHost(webView.url?.host()) else { return }
        guard let found = try? await webView.evaluateJavaScript(Self.storageScanScript) as? [String] else { return }
        for secret in found {
            guard let bearer = TokenClassifier.bearer(secret),
                  let resource = TokenClassifier.resource(forAudience: JWT.audience(bearer)),
                  pending[resource] != nil else { continue }
            capture(resource, bearer: bearer, requestURL: webView.url)
        }
    }

    // MARK: Window

    /// Keeps the web view in a real, on-screen but invisible window while it signs in silently,
    /// so WebKit doesn't throttle the page as a hidden one.
    private func parkWindow() {
        window.alphaValue = 0
        window.ignoresMouseEvents = true
        window.orderFrontRegardless()
        window.orderBack(nil)
        if state == .signInVisible { state = capturedSinceLoad ? .signedIn : .connecting }
    }

    private func presentWindow() {
        Self.log.info("Showing the sign-in window")
        window.alphaValue = 1
        window.ignoresMouseEvents = false
        window.center()
        NSApp.activate()
        window.makeKeyAndOrderFront(nil)
        state = .signInVisible
    }

    private func makeWindow() -> NSWindow {
        let window = NSWindow(contentRect: NSRect(x: 0, y: 0, width: 520, height: 720),
                              styleMask: [.titled, .closable, .resizable], backing: .buffered, defer: false)
        window.title = "Sign in to Microsoft 365"
        window.isReleasedWhenClosed = false
        window.isExcludedFromWindowsMenu = true
        window.collectionBehavior = [.transient, .ignoresCycle]
        window.contentView = webView
        window.delegate = self
        window.center()
        return window
    }

    private func makeWebView() -> WKWebView {
        let configuration = WKWebViewConfiguration()
        configuration.websiteDataStore = .default()
        // Identify as the Safari-class browser WebKit is, so sign-in and Outlook serve their normal pages.
        configuration.applicationNameForUserAgent = "Version/26.0 Safari/605.1.15"
        let script = WKUserScript(source: Self.hookScript, injectionTime: .atDocumentStart, forMainFrameOnly: false, in: .page)
        configuration.userContentController.addUserScript(script)
        configuration.userContentController.add(WeakMessageHandler(self), contentWorld: .page, name: Self.messageName)
        let view = WKWebView(frame: NSRect(x: 0, y: 0, width: 520, height: 720), configuration: configuration)
        view.navigationDelegate = self
        view.uiDelegate = self
        return view
    }

    // MARK: Scripts

    /// Reports the Authorization header of every fetch/XHR the page makes. Runs in Outlook's
    /// own JavaScript world because that is where its requests are made.
    private static let hookScript = """
    (function () {
      if (window.__occHooked) return;
      window.__occHooked = true;
      var handler = window.webkit && window.webkit.messageHandlers && window.webkit.messageHandlers.\(messageName);
      if (!handler) return;
      function report(url, auth) {
        try {
          if (!auth) return;
          handler.postMessage({ url: String(new URL(String(url), location.href)), auth: String(auth) });
        } catch (e) {}
      }
      function fromHeaders(h) {
        if (!h) return null;
        try {
          if (typeof Headers !== 'undefined' && h instanceof Headers) return h.get('authorization');
          if (Array.isArray(h)) {
            for (var i = 0; i < h.length; i++) if (String(h[i][0]).toLowerCase() === 'authorization') return h[i][1];
            return null;
          }
          for (var k in h) if (k.toLowerCase() === 'authorization') return h[k];
        } catch (e) {}
        return null;
      }
      var originalFetch = window.fetch;
      if (originalFetch) {
        window.fetch = function (input, init) {
          try {
            var isRequest = typeof Request !== 'undefined' && input instanceof Request;
            var auth = fromHeaders(init && init.headers) || (isRequest ? input.headers.get('authorization') : null);
            report(isRequest ? input.url : input, auth);
          } catch (e) {}
          return originalFetch.apply(this, arguments);
        };
      }
      var open = XMLHttpRequest.prototype.open;
      var setHeader = XMLHttpRequest.prototype.setRequestHeader;
      XMLHttpRequest.prototype.open = function (method, url) {
        try { this.__occURL = url; } catch (e) {}
        return open.apply(this, arguments);
      };
      XMLHttpRequest.prototype.setRequestHeader = function (name, value) {
        try { if (String(name).toLowerCase() === 'authorization') report(this.__occURL, value); } catch (e) {}
        return setHeader.apply(this, arguments);
      };
    })();
    """

    /// Returns unencrypted access tokens from the sign-in library's cache, when there are any.
    private static let storageScanScript = """
    (function () {
      var out = [];
      [window.localStorage, window.sessionStorage].forEach(function (store) {
        try {
          for (var i = 0; i < store.length; i++) {
            var key = store.key(i);
            if (!/accesstoken/i.test(key)) continue;
            try {
              var entry = JSON.parse(store.getItem(key));
              if (entry && typeof entry.secret === 'string' && entry.secret.split('.').length === 3) out.push(entry.secret);
            } catch (e) {}
          }
        } catch (e) {}
      });
      return out;
    })()
    """
}

// MARK: - WebKit delegates

extension OWATokenProvider: WKScriptMessageHandler {
    func userContentController(_ userContentController: WKUserContentController, didReceive message: WKScriptMessage) {
        // Only trust requests made by Outlook on the web itself, never a page it was redirected through.
        let origin = message.frameInfo.securityOrigin
        guard origin.protocol == "https", TokenClassifier.isOutlookHost(origin.host),
              let body = message.body as? [String: Any],
              let header = body["auth"] as? String,
              let bearer = TokenClassifier.bearer(header) else { return }
        let url = (body["url"] as? String).flatMap { URL(string: $0) }
        #if DEBUG
        // `--survey-tokens` lists which services Outlook on the web holds tokens for (names only).
        if ProcessInfo.processInfo.arguments.contains("--survey-tokens") {
            let isTeams = url?.host()?.contains("teams") == true
            let seen = "\(url?.host() ?? "?")\(isTeams ? (url?.path() ?? "") : "") | \(JWT.audience(bearer) ?? "opaque")"
            if surveyed.insert(seen).inserted { Self.log.info("Survey: \(seen, privacy: .public)") }
        }
        #endif
        guard let resource = TokenClassifier.resource(forRequest: url, bearer: bearer) else { return }
        capture(resource, bearer: bearer, requestURL: url)
    }
}

extension OWATokenProvider: WKNavigationDelegate, WKUIDelegate {
    func webView(_ webView: WKWebView, didFailProvisionalNavigation navigation: WKNavigation!, withError error: Error) {
        Self.log.error("Couldn't load the page: \(error.localizedDescription, privacy: .public)")
        guard (error as? URLError)?.code != .cancelled, !pending.isEmpty, !capturedSinceLoad else { return }
        fail(error)
        unload()
    }

    func webView(_ webView: WKWebView, didFinish navigation: WKNavigation!) {
        // Landing on a sign-in page and staying there means silent sign-in didn't happen.
        loginCheck?.cancel()
        Self.log.info("Page loaded from \(webView.url?.host() ?? "-", privacy: .public)")
        guard !pending.isEmpty, state != .signInVisible, let host = webView.url?.host(), !TokenClassifier.isOutlookHost(host) else { return }
        loginCheck = Task { [weak self] in
            try? await Task.sleep(for: .seconds(6))
            guard !Task.isCancelled, let self, !self.pending.isEmpty, !self.capturedSinceLoad,
                  let current = self.webView.url?.host(), !TokenClassifier.isOutlookHost(current) else { return }
            self.presentWindow()
        }
    }

    func webView(_ webView: WKWebView, createWebViewWith configuration: WKWebViewConfiguration,
                 for navigationAction: WKNavigationAction, windowFeatures: WKWindowFeatures) -> WKWebView? {
        // Sign-in flows sometimes ask for a pop-up; keep everything in the one window.
        if navigationAction.targetFrame == nil { webView.load(navigationAction.request) }
        return nil
    }
}

extension OWATokenProvider: NSWindowDelegate {
    func windowShouldClose(_ sender: NSWindow) -> Bool {
        // The user gave up on signing in: fail the waits so the UI can offer "Sign in" again.
        fail(AuthError.cancelled)
        state = tokens.isEmpty ? .idle : .signedIn
        unload()
        return false
    }
}

/// WKUserContentController retains its handlers; this keeps it from retaining the provider.
private final class WeakMessageHandler: NSObject, WKScriptMessageHandler {
    weak var target: (any WKScriptMessageHandler)?
    init(_ target: any WKScriptMessageHandler) { self.target = target }

    func userContentController(_ userContentController: WKUserContentController, didReceive message: WKScriptMessage) {
        target?.userContentController(userContentController, didReceive: message)
    }
}
