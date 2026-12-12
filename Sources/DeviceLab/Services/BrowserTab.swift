import Foundation
import UIKit
import UIKit.UIGestureRecognizerSubclass
import WebKit

/// Forwards script messages without retaining the tab (avoids a retain cycle
/// through WKUserContentController).
@MainActor
final class WeakMessageProxy: NSObject, WKScriptMessageHandler {
    weak var target: BrowserTab?
    /// The device the tab belongs to. A window the page opened itself shares this handler and can
    /// outlive the tab that opened it, so the device is remembered too.
    weak var runtime: DeviceRuntime?
    init(_ target: BrowserTab, runtime: DeviceRuntime? = nil) { self.target = target; self.runtime = runtime }
    func userContentController(_ controller: WKUserContentController, didReceive message: WKScriptMessage) {
        // Hand the message to the tab it came from.
        let source = message.webView
        let tab = (runtime ?? target?.owner)?.tabs.first { $0.webView === source } ?? target
        tab?.receive(message)
    }
}

struct LoadOutcome {
    var finalURL: String?
    var title: String?
    var httpStatus: Int?
    var seconds: Double
}

/// Remembers when the web view was last touched, without getting in the way of the page.
final class TouchTracker: UIGestureRecognizer, UIGestureRecognizerDelegate {
    private(set) var lastTouch = Date.distantPast

    override init(target: Any?, action: Selector?) {
        super.init(target: target, action: action)
        cancelsTouchesInView = false
        delaysTouchesBegan = false
        delaysTouchesEnded = false
        delegate = self
    }

    override func touchesBegan(_ touches: Set<UITouch>, with event: UIEvent) {
        lastTouch = Date()
        state = .failed
    }

    func gestureRecognizer(_ gestureRecognizer: UIGestureRecognizer,
                           shouldRecognizeSimultaneouslyWith otherGestureRecognizer: UIGestureRecognizer) -> Bool {
        true
    }
}

/// Holds the answer of one script call, so a page that never answers can be given up on.
@MainActor
final class ScriptWait {
    private var result: Result<String, Error>?
    private var continuation: CheckedContinuation<String, Error>?

    func finish(_ outcome: Result<String, Error>) {
        guard result == nil else { return }
        result = outcome
        continuation?.resume(with: outcome)
        continuation = nil
    }

    func value() async throws -> String {
        if let result { return try result.get() }
        return try await withCheckedThrowingContinuation { continuation = $0 }
    }
}

/// Holds the answer of one snapshot request, so a web view that never answers can be given up on.
@MainActor
final class ImageWait {
    private var finished = false
    private var image: UIImage?
    private var continuation: CheckedContinuation<UIImage?, Never>?

    func finish(_ result: UIImage?) {
        guard !finished else { return }
        finished = true
        image = result
        continuation?.resume(returning: result)
        continuation = nil
    }

    func value() async -> UIImage? {
        if finished { return image }
        return await withCheckedContinuation { continuation = $0 }
    }
}

/// One browser tab inside one device environment: a real WKWebView that uses
/// the environment's own isolated website data store.
@MainActor
final class BrowserTab: NSObject, ObservableObject, Identifiable, WKNavigationDelegate, WKUIDelegate, WKDownloadDelegate {
    let id = UUID()
    let webView: WKWebView
    weak var owner: DeviceRuntime?
    /// Accept-Language sent with page loads (the device's simulated language); nil = system value.
    var acceptLanguage: String?
    /// True for a window that a page opened itself (it shares its opener's scripts and settings).
    var isPopup = false
    private var languageReloadURL: URL?

    @Published var title = "New Tab"
    @Published var urlText = ""
    @Published var canGoBack = false
    @Published var canGoForward = false
    @Published var isLoading = false
    @Published var progress: Double = 0
    @Published var lastHTTPStatus: Int?
    @Published var lastError: String?
    @Published var jsErrors: [String] = []

    private var observations: [NSKeyValueObservation] = []
    private var downloadDestinations: [ObjectIdentifier: URL] = [:]
    private var loadContinuation: CheckedContinuation<LoadOutcome, Error>?
    private var loadStarted = Date()

    private let touches = TouchTracker(target: nil, action: nil)
    private var lastScriptRun = Date.distantPast
    private var lastCommit = Date.distantPast
    /// Addresses of pages that sent the visitor straight on (script redirects). Back skips them.
    private var bounces: Set<String> = []
    /// Times at which this tab's web process ended, to stop an endless reload loop.
    private var processEnds: [Date] = []

    /// Set by tests and Claude: which addresses the tab may go to while the guard lasts.
    private var navigationGuard: ((URL) -> Bool)?
    private var guardSetAt = Date.distantPast
    private var guardUntil = Date.distantPast

    init(configuration: WKWebViewConfiguration, viewport: CGSize, userAgent: String) {
        webView = WKWebView(frame: CGRect(origin: .zero, size: viewport), configuration: configuration)
        super.init()
        webView.customUserAgent = userAgent.isEmpty ? nil : userAgent
        webView.navigationDelegate = self
        webView.uiDelegate = self
        webView.allowsBackForwardNavigationGestures = true
        webView.scrollView.contentInsetAdjustmentBehavior = .never
        webView.addGestureRecognizer(touches)
        if #available(iOS 16.4, *) { webView.isInspectable = true }
        observations = [
            webView.observe(\.title, options: [.new]) { [weak self] view, _ in
                Task { @MainActor in self?.title = (view.title?.isEmpty == false ? view.title! : (view.url?.host ?? "New Tab")) }
            },
            webView.observe(\.url, options: [.new]) { [weak self] view, _ in
                Task { @MainActor in self?.urlText = view.url?.absoluteString ?? "" }
            },
            webView.observe(\.canGoBack, options: [.new]) { [weak self] view, _ in
                Task { @MainActor in self?.canGoBack = view.canGoBack }
            },
            webView.observe(\.canGoForward, options: [.new]) { [weak self] view, _ in
                Task { @MainActor in self?.canGoForward = view.canGoForward }
            },
            webView.observe(\.estimatedProgress, options: [.new]) { [weak self] view, _ in
                Task { @MainActor in self?.progress = view.estimatedProgress }
            },
            webView.observe(\.isLoading, options: [.new]) { [weak self] view, _ in
                Task { @MainActor in self?.isLoading = view.isLoading }
            },
        ]
    }

    func teardown() {
        observations.removeAll()
        webView.stopLoading()
        webView.navigationDelegate = nil
        webView.uiDelegate = nil
        webView.removeFromSuperview()
        finishLoad(.failure(LabError("The session was stopped.")))
    }

    // MARK: Navigation

    static func normalize(_ input: String) -> URL? {
        let text = input.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !text.isEmpty else { return nil }
        if text == "about:blank" { return URL(string: text) }
        if let url = URL(string: text), let scheme = url.scheme?.lowercased(), ["http", "https"].contains(scheme), url.host != nil {
            return url
        }
        if !text.contains(" "), text.contains("."), let url = URL(string: "https://" + text), url.host != nil {
            return url
        }
        return nil
    }

    /// Starts a load without waiting (manual browsing).
    func open(_ url: URL) {
        lastError = nil
        lastHTTPStatus = nil
        jsErrors.removeAll()
        loadStarted = Date()
        webView.load(request(for: url))
    }

    /// What a page load to this address should carry: the device's language, its Global Privacy Control
    /// signal, and, only on a site whose owner verified it and turned on owner-approved test mode, the test
    /// header (and the owner's own header). The user agent keeps the DeviceLab tag everywhere else.
    func pageProfile(for url: URL) -> (userAgent: String?, headers: [String: String]) {
        var headers: [String: String] = [:]
        if owner?.config.sendsGPC == true { headers["Sec-GPC"] = "1" }
        // Device identity simulation is only for authorized sites and controlled test addresses. Elsewhere the
        // page gets this iPhone's own WebKit user agent (with the test tag) and no simulated language.
        guard owner?.identityApplies(to: url) ?? true else { return (DeviceRuntime.ownUserAgent, headers) }
        if let acceptLanguage { headers["Accept-Language"] = acceptLanguage }
        var userAgent = owner?.config.effectiveUserAgent
        if let access = owner?.ownerAccess?(url) {
            headers.merge(access.headers) { current, _ in current }
            if access.realisticUserAgent { userAgent = owner?.config.profileUserAgent }
        }
        return (userAgent, headers)
    }

    /// Sets the web view's user agent; an empty text means the web view's own.
    private func use(userAgent ua: String) -> Bool {
        guard (webView.customUserAgent ?? "") != ua else { return false }
        webView.customUserAgent = ua.isEmpty ? nil : ua
        return true
    }

    /// A page request carrying this device's language (and the other page-load headers above).
    private func request(for url: URL) -> URLRequest {
        var r = URLRequest(url: url)
        let profile = pageProfile(for: url)
        if let ua = profile.userAgent { _ = use(userAgent: ua) }
        for (name, value) in profile.headers { r.setValue(value, forHTTPHeaderField: name) }
        return r
    }

    /// Loads a URL and waits until the page finishes, fails or times out.
    /// Cancelling the surrounding task stops the load.
    func load(_ url: URL, timeout: TimeInterval) async throws -> LoadOutcome {
        finishLoad(.failure(LabError("Replaced by a newer navigation.", recoverable: true)))
        lastError = nil
        lastHTTPStatus = nil
        jsErrors.removeAll()
        loadStarted = Date()
        let timer = Task { [weak self] in
            try? await Task.sleep(nanoseconds: UInt64(timeout * 1_000_000_000))
            guard !Task.isCancelled else { return }
            await MainActor.run {
                self?.webView.stopLoading()
                self?.finishLoad(.failure(LabError("Timed out after \(Int(timeout)) s loading \(url.absoluteString.withoutLogin).", recoverable: true)))
            }
        }
        defer { timer.cancel() }
        return try await withTaskCancellationHandler {
            try await withCheckedThrowingContinuation { continuation in
                self.loadContinuation = continuation
                self.webView.load(self.request(for: url))
            }
        } onCancel: {
            Task { @MainActor [weak self] in
                self?.webView.stopLoading()
                self?.finishLoad(.failure(LabError("Stopped.")))
            }
        }
    }

    private func finishLoad(_ result: Result<LoadOutcome, Error>) {
        guard let c = loadContinuation else { return }
        loadContinuation = nil
        c.resume(with: result)
    }

    /// Goes back one page. Pages that sent the visitor straight on (a redirect) are skipped,
    /// otherwise Back would only bounce forward again.
    func goBack() {
        guard webView.canGoBack else { return }
        let back = webView.backForwardList.backList
        if let previous = back.last, bounces.contains(previous.url.absoluteString),
           let target = back.last(where: { !bounces.contains($0.url.absoluteString) }) {
            webView.go(to: target)
        } else {
            webView.goBack()
        }
    }

    func goForward() { if webView.canGoForward { webView.goForward() } }
    func reload() { if webView.url != nil { processEnds.removeAll(); webView.reload() } }
    func stop() { webView.stopLoading() }

    // MARK: Guard for tests and Claude

    /// Tests and Claude may only load pages on authorized domains. For `seconds`, this tab refuses to
    /// leave them (for example through a redirect). The guard ends early when the user touches the page.
    func guardNavigations(for seconds: TimeInterval, allow: @escaping (URL) -> Bool) {
        navigationGuard = allow
        guardSetAt = Date()
        guardUntil = guardSetAt.addingTimeInterval(seconds)
    }

    /// Called when the user moves the page with the app's own buttons (address bar, Back, Forward, Reload):
    /// the user may browse anywhere by hand.
    func clearNavigationGuard() { navigationGuard = nil }

    private var activeGuard: ((URL) -> Bool)? {
        guard let navigationGuard, Date() < guardUntil, touches.lastTouch < guardSetAt else { return nil }
        return navigationGuard
    }

    // MARK: Page tools

    /// Runs a script in the page and returns its text result. A page that does not answer in time
    /// (busy, or waiting in a dialog) gives an error instead of blocking forever.
    func runJS(_ body: String, timeout: TimeInterval = 20) async throws -> String {
        lastScriptRun = Date()
        let wait = ScriptWait()
        let view = webView
        Task { @MainActor in
            do {
                let value = try await view.callAsyncJavaScript(body, arguments: [:], in: nil, contentWorld: .page)
                wait.finish(.success((value as? String) ?? ""))
            } catch {
                wait.finish(.failure(error))
            }
        }
        let timer = Task { @MainActor in
            try? await Task.sleep(nanoseconds: UInt64(timeout * 1_000_000_000))
            wait.finish(.failure(LabError("The page did not answer within \(Int(timeout)) seconds (it may be busy or waiting in a dialog).", recoverable: true)))
        }
        defer { timer.cancel() }
        return try await wait.value()
    }

    /// A picture of the page. WebKit only draws web views that are in a window, so a web view whose
    /// screen is not showing is first moved to the app's on-screen parking place. Gives nil instead
    /// of waiting forever when WebKit does not answer.
    func snapshot(timeout: TimeInterval = 12) async -> UIImage? {
        if webView.window == nil {
            WebViewParking.shared.park(webView)
            try? await Task.sleep(nanoseconds: 200_000_000)
        }
        let wait = ImageWait()
        webView.takeSnapshot(with: nil) { image, _ in
            Task { @MainActor in wait.finish(image) }
        }
        let timer = Task { @MainActor in
            try? await Task.sleep(nanoseconds: UInt64(timeout * 1_000_000_000))
            wait.finish(nil)
        }
        let image = await wait.value()
        timer.cancel()
        return image
    }

    // MARK: WKNavigationDelegate

    /// Page navigations the page starts itself (links, GET forms, redirects, script) don't carry the device's
    /// language, because WebKit uses the iPhone's language. Those are reissued once with the right
    /// Accept-Language. POST forms, back/forward and reloads are left untouched.
    func webView(_ webView: WKWebView, decidePolicyFor navigationAction: WKNavigationAction,
                 decisionHandler: @escaping (WKNavigationActionPolicy) -> Void) {
        let req = navigationAction.request
        let isMainFrame = navigationAction.targetFrame?.isMainFrame == true
        // Tests and Claude stay on authorized domains, also when a page redirects somewhere else.
        if isMainFrame, let allow = activeGuard, let url = req.url, let scheme = url.scheme?.lowercased(),
           scheme == "http" || scheme == "https", !allow(url) {
            decisionHandler(.cancel)
            let message = "Stopped: the page tried to go to \(url.host ?? url.absoluteString), which is not on your authorized-domains list."
            lastError = message
            owner?.touch(message, isError: true)
            finishLoad(.failure(LabError(message)))
            return
        }
        // Links marked as downloads (and files made inside the page) are saved, not shown.
        if navigationAction.shouldPerformDownload {
            if let url = req.url, let scheme = url.scheme?.lowercased(), scheme == "blob" || scheme == "data" {
                // A file the page made itself. WebKit's own download of these is not reliable, so the
                // app reads the file out of the page (it belongs to that page) and saves it.
                decisionHandler(.cancel)
                Task { await self.saveFileMadeInPage(url) }
                return
            }
            decisionHandler(.download)
            return
        }
        // Headers and user agent this page load should have (language, privacy signal, owner test mode).
        // Owner headers never travel on to another site, for example through a redirect.
        var needsReissue = false
        var wanted: [String: String] = [:]
        var unwanted: [String] = []
        if isMainFrame, let url = req.url, let scheme = url.scheme?.lowercased(), scheme == "http" || scheme == "https" {
            let profile = pageProfile(for: url)
            wanted = profile.headers
            unwanted = (owner?.ownerHeaderNames?() ?? []).filter { name in
                !wanted.keys.contains { $0.caseInsensitiveCompare(name) == .orderedSame } && req.value(forHTTPHeaderField: name) != nil
            }
            if let ua = profile.userAgent, use(userAgent: ua) { needsReissue = true }
            if wanted.contains(where: { req.value(forHTTPHeaderField: $0.key) != $0.value }) || !unwanted.isEmpty { needsReissue = true }
        }
        if needsReissue, isMainFrame,
           (req.httpMethod ?? "GET").uppercased() == "GET",
           let url = req.url,
           navigationAction.navigationType != .backForward, navigationAction.navigationType != .reload,
           languageReloadURL != url {
            // A page that sends the visitor on by script right after it opened, with nobody touching it,
            // is a redirect: remember it, so Back does not land on it and bounce forward again.
            if navigationAction.navigationType == .other, let current = webView.backForwardList.currentItem?.url, current != url,
               Date().timeIntervalSince(lastCommit) < 3, touches.lastTouch < lastCommit, lastScriptRun < lastCommit {
                bounces.insert(current.absoluteString)
            }
            decisionHandler(.cancel)
            languageReloadURL = url
            var reissued = req
            for name in unwanted { reissued.setValue(nil, forHTTPHeaderField: name) }
            for (name, value) in wanted { reissued.setValue(value, forHTTPHeaderField: name) }
            webView.load(reissued)
            return
        }
        if req.url == languageReloadURL { languageReloadURL = nil }
        decisionHandler(.allow)
    }

    func webView(_ webView: WKWebView, decidePolicyFor navigationResponse: WKNavigationResponse,
                 decisionHandler: @escaping (WKNavigationResponsePolicy) -> Void) {
        let http = navigationResponse.response as? HTTPURLResponse
        if navigationResponse.isForMainFrame, let http { lastHTTPStatus = http.statusCode }
        // Files the browser can't show (or that the server marks as attachments) are downloaded.
        let disposition = http?.value(forHTTPHeaderField: "Content-Disposition")?.lowercased() ?? ""
        if disposition.hasPrefix("attachment") || !navigationResponse.canShowMIMEType {
            decisionHandler(.download)
            return
        }
        decisionHandler(.allow)
    }

    func webView(_ webView: WKWebView, navigationResponse: WKNavigationResponse, didBecome download: WKDownload) {
        download.delegate = self
    }

    func webView(_ webView: WKWebView, navigationAction: WKNavigationAction, didBecome download: WKDownload) {
        download.delegate = self
    }

    /// Reads a file that the page made itself (a blob: or data: address) and saves it in Downloads.
    private func saveFileMadeInPage(_ url: URL) async {
        let script = """
        const links = Array.from(document.querySelectorAll('a[download]'));
        const link = links.find(a => a.href === address);
        const response = await fetch(address);
        const blob = await response.blob();
        if (blob.size > 50 * 1024 * 1024) { return JSON.stringify({ error: 'The file is larger than 50 MB.' }); }
        const bytes = new Uint8Array(await blob.arrayBuffer());
        let text = '';
        for (let i = 0; i < bytes.length; i += 32768) { text += String.fromCharCode.apply(null, bytes.subarray(i, i + 32768)); }
        return JSON.stringify({ name: (link && link.download) || '', data: btoa(text) });
        """
        do {
            // The app's own script world first (page scripts can't interfere there), then the page's world.
            var value: Any?
            do {
                value = try await webView.callAsyncJavaScript(script, arguments: ["address": url.absoluteString], in: nil, contentWorld: .defaultClient)
            } catch {
                value = try await webView.callAsyncJavaScript(script, arguments: ["address": url.absoluteString], in: nil, contentWorld: .page)
            }
            guard let text = value as? String, let info = (try? JSONSerialization.jsonObject(with: Data(text.utf8))) as? [String: Any] else {
                throw LabError("The page did not hand over the file.")
            }
            if let problem = info["error"] as? String { throw LabError(problem) }
            guard let encoded = info["data"] as? String, let data = Data(base64Encoded: encoded) else { throw LabError("The page did not hand over the file.") }
            var name = (info["name"] as? String ?? "").trimmingCharacters(in: .whitespacesAndNewlines)
            if name.isEmpty { name = "download" }
            let safeName = String(name.components(separatedBy: CharacterSet(charactersIn: "/\\:")).joined(separator: "_").prefix(120))
            let file = SecureStore.downloadDirectory.appendingPathComponent("D\(owner?.id ?? 0)-\(AppState.fileStamp())-\(safeName)")
            try SecureStore.writeProtected(data, to: file)
            owner?.downloads.insert(file, at: 0)
            owner?.touch("Downloaded \(file.lastPathComponent) (made in the page)")
        } catch {
            owner?.touch("Download failed: \(error.localizedDescription)", isError: true)
        }
    }

    // MARK: WKDownloadDelegate

    func download(_ download: WKDownload, decideDestinationUsing response: URLResponse, suggestedFilename: String,
                  completionHandler: @escaping (URL?) -> Void) {
        let safeName = suggestedFilename.components(separatedBy: CharacterSet(charactersIn: "/\\:")).joined(separator: "_")
        let url = SecureStore.downloadDirectory.appendingPathComponent("D\(owner?.id ?? 0)-\(AppState.fileStamp())-\(safeName)")
        downloadDestinations[ObjectIdentifier(download)] = url
        owner?.touch("Downloading \(suggestedFilename)")
        completionHandler(url)
    }

    func downloadDidFinish(_ download: WKDownload) {
        guard let url = downloadDestinations.removeValue(forKey: ObjectIdentifier(download)) else { return }
        try? (url as NSURL).setResourceValue(URLFileProtection.complete, forKey: .fileProtectionKey)
        owner?.downloads.insert(url, at: 0)
        owner?.touch("Downloaded \(url.lastPathComponent)")
        finishLoad(.success(LoadOutcome(finalURL: url.absoluteString, title: "Download: \(url.lastPathComponent)",
                                        httpStatus: lastHTTPStatus, seconds: Date().timeIntervalSince(loadStarted))))
    }

    func download(_ download: WKDownload, didFailWithError error: Error, resumeData: Data?) {
        downloadDestinations.removeValue(forKey: ObjectIdentifier(download))
        owner?.touch("Download failed: \(error.localizedDescription)", isError: true)
        finishLoad(.failure(LabError("Download failed: \(error.localizedDescription)")))
    }

    func webView(_ webView: WKWebView, didStartProvisionalNavigation navigation: WKNavigation!) {
        owner?.touch("Loading \(webView.url?.host ?? "page")")
    }

    /// A new page has replaced the old one: errors of the old page no longer apply.
    func webView(_ webView: WKWebView, didCommit navigation: WKNavigation!) {
        lastCommit = Date()
        lastError = nil
        jsErrors.removeAll()
    }

    func webView(_ webView: WKWebView, didFinish navigation: WKNavigation!) {
        owner?.touch("Loaded \((webView.url?.absoluteString ?? "").withoutLogin)")
        finishLoad(.success(LoadOutcome(finalURL: webView.url?.absoluteString, title: webView.title,
                                        httpStatus: lastHTTPStatus, seconds: Date().timeIntervalSince(loadStarted))))
    }

    func webView(_ webView: WKWebView, didFail navigation: WKNavigation!, withError error: Error) {
        handle(error)
    }

    func webView(_ webView: WKWebView, didFailProvisionalNavigation navigation: WKNavigation!, withError error: Error) {
        handle(error)
    }

    private func handle(_ error: Error) {
        let ns = error as NSError
        if ns.domain == NSURLErrorDomain && ns.code == NSURLErrorCancelled { return }
        // 102 = "frame load interrupted": expected when a response turns into a download.
        if ns.domain == "WebKitErrorDomain" && ns.code == 102 { return }
        var message = error.localizedDescription
        if ns.domain == "WebKitErrorDomain" && ns.code == 104 || message.lowercased().contains("content blocker") {
            message += owner?.routeBlocked == true
                ? " (blocked because this device's proxy can't be reached; this keeps your real IP address hidden)"
                : " (blocked by this device's network profile)"
        }
        lastError = message
        owner?.touch("Error: \(message)", isError: true)
        let recoverable = [NSURLErrorTimedOut, NSURLErrorNetworkConnectionLost, NSURLErrorNotConnectedToInternet,
                           NSURLErrorCannotConnectToHost].contains(ns.code)
        finishLoad(.failure(LabError(message, recoverable: recoverable)))
    }

    /// iOS ends a page's web process when it uses too much memory. The page is reloaded, but only
    /// twice in two minutes: a page that keeps running out of memory would otherwise reload forever.
    func webViewWebContentProcessDidTerminate(_ webView: WKWebView) {
        let now = Date()
        processEnds = processEnds.filter { now.timeIntervalSince($0) < 120 } + [now]
        if processEnds.count > 2 {
            let message = "This page keeps ending its web process (it probably needs more memory than iOS allows). It was not reloaded again. Tap reload to try once more."
            lastError = message
            owner?.touch("Web content process ended again; not reloading", isError: true)
            finishLoad(.failure(LabError(message)))
            return
        }
        lastError = "The web content process ended (often low memory). Reloading."
        owner?.touch("Web content process ended; reloading", isError: true)
        webView.reload()
    }

    // MARK: WKUIDelegate

    /// A window the page opens (a link with target=_blank, or window.open) becomes a new tab in the same
    /// environment. The tab is built from the configuration WebKit hands over and is returned to WebKit,
    /// which loads the page into it. That gives the page a real window: window.open() is not null and
    /// window.opener works, as sign-in and payment pop-ups need.
    func webView(_ webView: WKWebView, createWebViewWith configuration: WKWebViewConfiguration,
                 for navigationAction: WKNavigationAction, windowFeatures: WKWindowFeatures) -> WKWebView? {
        guard let owner else { return nil }
        let tab = owner.newPopupTab(configuration: configuration)
        // The new window stays on authorized domains only while that rule is still in force here.
        // (A link the user tapped themselves has already ended it.)
        if activeGuard != nil {
            tab.navigationGuard = navigationGuard
            tab.guardSetAt = guardSetAt
            tab.guardUntil = guardUntil
        }
        return tab.webView
    }

    /// The page closed its own window (window.close()).
    func webViewDidClose(_ webView: WKWebView) {
        owner?.closeTab(id)
    }

    func webView(_ webView: WKWebView, runJavaScriptAlertPanelWithMessage message: String,
                 initiatedByFrame frame: WKFrameInfo, completionHandler: @escaping () -> Void) {
        guard let owner else { completionHandler(); return }
        owner.touch("Page alert: \(message.prefix(120))")
        owner.present(PageDialog(message: message, isConfirm: false, tabID: id) { _ in completionHandler() })
    }

    /// Camera / microphone requests from web pages: iOS shows its own permission prompt.
    func webView(_ webView: WKWebView, requestMediaCapturePermissionFor origin: WKSecurityOrigin,
                 initiatedByFrame frame: WKFrameInfo, type: WKMediaCaptureType,
                 decisionHandler: @escaping (WKPermissionDecision) -> Void) {
        owner?.touch("\(origin.host) asked for \(type == .camera ? "camera" : type == .microphone ? "microphone" : "camera and microphone")")
        decisionHandler(.prompt)
    }

    func webView(_ webView: WKWebView, runJavaScriptConfirmPanelWithMessage message: String,
                 initiatedByFrame frame: WKFrameInfo, completionHandler: @escaping (Bool) -> Void) {
        guard let owner else { completionHandler(false); return }
        owner.touch("Page question: \(message.prefix(120))")
        owner.present(PageDialog(message: message, isConfirm: true, tabID: id, respond: completionHandler))
    }

    // MARK: Script messages

    func receive(_ message: WKScriptMessage) {
        guard let body = message.body as? [String: Any], let text = body["message"] as? String else { return }
        let kind = String((body["kind"] as? String ?? "error").prefix(20))
        // Any script on the page can post here, so the text is cut to a safe length.
        let line = "[\(kind)] \(text.prefix(500))"
        if jsErrors.count < 200 { jsErrors.append(line) }
        owner?.record(console: line)
    }
}

/// A page's alert or question waiting for an answer. WebKit ends the app if the page's handler is
/// never called, or called twice, so `respond` can be called any number of times: only the first counts.
struct PageDialog: Identifiable {
    let id = UUID()
    var message: String
    var isConfirm: Bool
    var tabID: UUID?
    var respond: (Bool) -> Void

    init(message: String, isConfirm: Bool, tabID: UUID? = nil, respond: @escaping (Bool) -> Void) {
        self.message = message
        self.isConfirm = isConfirm
        self.tabID = tabID
        let once = DialogAnswer(respond)
        self.respond = { once.answer($0) }
    }
}

/// Calls a page dialog's handler exactly once (only ever used on the main thread).
final class DialogAnswer {
    private var handler: ((Bool) -> Void)?
    init(_ handler: @escaping (Bool) -> Void) { self.handler = handler }
    func answer(_ ok: Bool) {
        let h = handler
        handler = nil
        h?(ok)
    }
}

struct ConsoleLine: Identifiable, Hashable {
    var id = UUID()
    var date = Date()
    var text: String
}
