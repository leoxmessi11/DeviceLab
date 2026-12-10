import Foundation
import UIKit
import WebKit

/// Forwards script messages without retaining the tab (avoids a retain cycle
/// through WKUserContentController).
@MainActor
final class WeakMessageProxy: NSObject, WKScriptMessageHandler {
    weak var target: BrowserTab?
    init(_ target: BrowserTab) { self.target = target }
    func userContentController(_ controller: WKUserContentController, didReceive message: WKScriptMessage) {
        target?.receive(message)
    }
}

struct LoadOutcome {
    var finalURL: String?
    var title: String?
    var httpStatus: Int?
    var seconds: Double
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

    init(configuration: WKWebViewConfiguration, viewport: CGSize, userAgent: String) {
        webView = WKWebView(frame: CGRect(origin: .zero, size: viewport), configuration: configuration)
        super.init()
        webView.customUserAgent = userAgent
        webView.navigationDelegate = self
        webView.uiDelegate = self
        webView.allowsBackForwardNavigationGestures = true
        webView.scrollView.contentInsetAdjustmentBehavior = .never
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

    /// A page request carrying this device's language.
    private func request(for url: URL) -> URLRequest {
        var r = URLRequest(url: url)
        if let acceptLanguage { r.setValue(acceptLanguage, forHTTPHeaderField: "Accept-Language") }
        return r
    }

    /// Loads a URL and waits until the page finishes, fails or times out.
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
                self?.finishLoad(.failure(LabError("Timed out after \(Int(timeout)) s loading \(url.absoluteString).", recoverable: true)))
            }
        }
        defer { timer.cancel() }
        return try await withCheckedThrowingContinuation { continuation in
            self.loadContinuation = continuation
            self.webView.load(self.request(for: url))
        }
    }

    private func finishLoad(_ result: Result<LoadOutcome, Error>) {
        guard let c = loadContinuation else { return }
        loadContinuation = nil
        c.resume(with: result)
    }

    func goBack() { if webView.canGoBack { webView.goBack() } }
    func goForward() { if webView.canGoForward { webView.goForward() } }
    func reload() { if webView.url != nil { webView.reload() } }
    func stop() { webView.stopLoading() }

    // MARK: Page tools

    func runJS(_ body: String) async throws -> String {
        let result = try await webView.callAsyncJavaScript(body, arguments: [:], in: nil, contentWorld: .page)
        return (result as? String) ?? ""
    }

    func snapshot() async -> UIImage? {
        await withCheckedContinuation { continuation in
            webView.takeSnapshot(with: nil) { image, _ in continuation.resume(returning: image) }
        }
    }

    // MARK: WKNavigationDelegate

    /// Page navigations the page starts itself (links, GET forms, redirects, script) don't carry the device's
    /// language, because WebKit uses the iPhone's language. Those are reissued once with the right
    /// Accept-Language. POST forms, back/forward and reloads are left untouched.
    func webView(_ webView: WKWebView, decidePolicyFor navigationAction: WKNavigationAction,
                 decisionHandler: @escaping (WKNavigationActionPolicy) -> Void) {
        let req = navigationAction.request
        if let acceptLanguage, navigationAction.targetFrame?.isMainFrame == true,
           !navigationAction.shouldPerformDownload,
           (req.httpMethod ?? "GET").uppercased() == "GET",
           let url = req.url, let scheme = url.scheme?.lowercased(), scheme == "http" || scheme == "https",
           navigationAction.navigationType != .backForward, navigationAction.navigationType != .reload,
           req.value(forHTTPHeaderField: "Accept-Language") != acceptLanguage,
           languageReloadURL != url {
            decisionHandler(.cancel)
            languageReloadURL = url
            var reissued = req
            reissued.setValue(acceptLanguage, forHTTPHeaderField: "Accept-Language")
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
    }

    func webView(_ webView: WKWebView, didStartProvisionalNavigation navigation: WKNavigation!) {
        owner?.touch("Loading \(webView.url?.host ?? "page")")
    }

    func webView(_ webView: WKWebView, didFinish navigation: WKNavigation!) {
        owner?.touch("Loaded \(webView.url?.absoluteString ?? "")")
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

    func webViewWebContentProcessDidTerminate(_ webView: WKWebView) {
        lastError = "The web content process ended (often low memory). Reloading."
        owner?.touch("Web content process ended; reloading", isError: true)
        webView.reload()
    }

    // MARK: WKUIDelegate

    /// Links that open a new window open as a new tab in the same environment.
    func webView(_ webView: WKWebView, createWebViewWith configuration: WKWebViewConfiguration,
                 for navigationAction: WKNavigationAction, windowFeatures: WKWindowFeatures) -> WKWebView? {
        if let url = navigationAction.request.url, let owner {
            let tab = owner.newTab()
            tab.open(url)
        }
        return nil
    }

    func webView(_ webView: WKWebView, runJavaScriptAlertPanelWithMessage message: String,
                 initiatedByFrame frame: WKFrameInfo, completionHandler: @escaping () -> Void) {
        owner?.touch("Page alert: \(message.prefix(120))")
        owner?.pendingDialog = PageDialog(message: message, isConfirm: false) { _ in completionHandler() }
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
        owner?.pendingDialog = PageDialog(message: message, isConfirm: true, respond: completionHandler)
    }

    // MARK: Script messages

    func receive(_ message: WKScriptMessage) {
        guard let body = message.body as? [String: Any], let text = body["message"] as? String else { return }
        let kind = body["kind"] as? String ?? "error"
        let line = "[\(kind)] \(text)"
        if jsErrors.count < 200 { jsErrors.append(line) }
        owner?.consoleLog.append(ConsoleLine(text: line))
    }
}

struct PageDialog: Identifiable {
    let id = UUID()
    var message: String
    var isConfirm: Bool
    var respond: (Bool) -> Void
}

struct ConsoleLine: Identifiable, Hashable {
    var id = UUID()
    var date = Date()
    var text: String
}
