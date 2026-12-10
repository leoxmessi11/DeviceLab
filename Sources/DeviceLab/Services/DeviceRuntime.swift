import Foundation
import UIKit
import WebKit
import Network

enum SessionStatus: String {
    case inactive = "Inactive"
    case starting = "Starting"
    case active = "Active"
    case testing = "Testing"
    case error = "Error"

    var isRunning: Bool { self == .active || self == .testing || self == .starting }
}

/// Live state of one device environment. Status values come only from real
/// events (session started/stopped, page loads, failures).
@MainActor
final class DeviceRuntime: ObservableObject, Identifiable {
    let id: Int
    @Published private(set) var config: EnvironmentConfig
    @Published var status: SessionStatus = .inactive
    @Published var tabs: [BrowserTab] = []
    @Published var activeTabID: UUID?
    @Published var lastActivity: Date?
    @Published var lastActivityText = "Not started yet"
    @Published var consoleLog: [ConsoleLine] = []
    @Published var activity: [ConsoleLine] = []
    @Published var pendingDialog: PageDialog?
    @Published var sessionStarted: Date?
    @Published var lastError: String?
    @Published var downloads: [URL] = []

    private var dataStore: WKWebsiteDataStore?
    private var ruleList: WKContentRuleList?

    init(config: EnvironmentConfig) {
        self.id = config.id
        self.config = config
    }

    var activeTab: BrowserTab? { tabs.first { $0.id == activeTabID } ?? tabs.first }
    var isActive: Bool { status.isRunning }

    func touch(_ text: String, isError: Bool = false) {
        lastActivity = Date()
        lastActivityText = text
        activity.insert(ConsoleLine(text: text), at: 0)
        if activity.count > 300 { activity.removeLast(activity.count - 300) }
        if isError { lastError = text }
    }

    // MARK: Session lifecycle

    func start() async throws {
        if isActive { return }
        status = .starting
        lastError = nil
        do {
            dataStore = makeDataStore()
            ruleList = try await Self.compileRules(for: config.network)
            sessionStarted = Date()
            let tab = newTab()
            if let url = BrowserTab.normalize(config.homeURL), url.absoluteString != "about:blank" { tab.open(url) }
            status = .active
            touch("Session started (\(config.osText), \(config.browser.rawValue))")
        } catch {
            status = .error
            touch("Could not start session: \(error.localizedDescription)", isError: true)
            throw error
        }
    }

    /// Stops and starts the session again (same website data).
    func restart() async throws {
        stop()
        try await start()
        touch("Session restarted")
    }

    func stop() {
        for tab in tabs { tab.teardown() }
        tabs.removeAll()
        activeTabID = nil
        dataStore = nil
        ruleList = nil
        sessionStarted = nil
        pendingDialog = nil
        status = .inactive
        touch("Session stopped")
    }

    /// Applies a changed configuration. A running session is rebuilt so the
    /// new user agent, scripts and network rules take effect; open pages are
    /// reopened. Website data (cookies, storage) is kept.
    func apply(_ newConfig: EnvironmentConfig) async {
        let wasActive = isActive
        let urls = tabs.compactMap { $0.webView.url }
        config = newConfig
        guard wasActive else { return }
        stop()
        do {
            try await start()
            if let first = urls.first { activeTab?.open(first) }
            for url in urls.dropFirst() { newTab().open(url) }
            touch("Configuration applied; session restarted")
        } catch {
            touch("Configuration applied but restart failed: \(error.localizedDescription)", isError: true)
        }
    }

    static func compileRules(for profile: NetworkProfile) async throws -> WKContentRuleList? {
        guard let json = profile.contentRules else { return nil }
        let identifier = "devicelab-" + String(describing: profile).lowercased()
        return try await withCheckedThrowingContinuation { continuation in
            WKContentRuleListStore.default().compileContentRuleList(forIdentifier: identifier, encodedContentRuleList: json) { list, error in
                if let error { continuation.resume(throwing: error) } else { continuation.resume(returning: list) }
            }
        }
    }

    /// This device's own persistent data store, with its own network route if one is set.
    private func makeDataStore() -> WKWebsiteDataStore {
        let store = WKWebsiteDataStore(forIdentifier: config.storeID)
        if let proxy = config.proxy, let route = proxy.configuration {
            store.proxyConfigurations = [route]
            touch("Network route: proxy \(proxy.displayText)")
        } else {
            store.proxyConfigurations = []
        }
        return store
    }

    private func makeConfiguration() -> WKWebViewConfiguration {
        let c = WKWebViewConfiguration()
        c.websiteDataStore = dataStore ?? WKWebsiteDataStore(forIdentifier: config.storeID)
        c.allowsInlineMediaPlayback = true
        c.defaultWebpagePreferences.allowsContentJavaScript = config.javaScriptEnabled
        c.defaultWebpagePreferences.preferredContentMode = .mobile
        let ucc = WKUserContentController()
        ucc.addUserScript(WKUserScript(source: WebScripts.emulationShim(config: config), injectionTime: .atDocumentStart, forMainFrameOnly: false))
        ucc.addUserScript(WKUserScript(source: WebScripts.errorCapture, injectionTime: .atDocumentStart, forMainFrameOnly: true))
        if let ruleList { ucc.add(ruleList) }
        c.userContentController = ucc
        return c
    }

    @discardableResult
    func newTab() -> BrowserTab {
        if dataStore == nil { dataStore = makeDataStore() }
        let configuration = makeConfiguration()
        let tab = BrowserTab(configuration: configuration, viewport: config.viewportSize, userAgent: config.effectiveUserAgent)
        configuration.userContentController.add(WeakMessageProxy(tab), name: WebScripts.messageHandlerName)
        tab.owner = self
        tab.acceptLanguage = config.acceptLanguage
        tabs.append(tab)
        activeTabID = tab.id
        WebViewParking.shared.park(tab.webView)
        touch("Opened tab \(tabs.count)")
        return tab
    }

    func closeTab(_ id: UUID) {
        guard let index = tabs.firstIndex(where: { $0.id == id }) else { return }
        let tab = tabs.remove(at: index)
        tab.webView.configuration.userContentController.removeScriptMessageHandler(forName: WebScripts.messageHandlerName)
        tab.teardown()
        if activeTabID == id { activeTabID = tabs.last?.id }
        touch("Closed a tab (\(tabs.count) open)")
        if tabs.isEmpty && isActive { newTab() }
    }

    /// Returns the active tab, starting the session first if needed.
    func ensureTab() async throws -> BrowserTab {
        if !isActive { try await start() }
        if let tab = activeTab { return tab }
        return newTab()
    }

    // MARK: Website data

    var websiteDataStore: WKWebsiteDataStore { dataStore ?? WKWebsiteDataStore(forIdentifier: config.storeID) }

    func cookieCount() async -> Int {
        await websiteDataStore.httpCookieStore.allCookies().count
    }

    func dataRecordCount() async -> Int {
        await websiteDataStore.dataRecords(ofTypes: WKWebsiteDataStore.allWebsiteDataTypes()).count
    }

    /// Deletes every cookie, cache entry and storage item of this environment.
    func clearWebsiteData() async {
        let wasActive = isActive
        if wasActive { stop() }
        await websiteDataStore.removeData(ofTypes: WKWebsiteDataStore.allWebsiteDataTypes(), modifiedSince: .distantPast)
        consoleLog.removeAll()
        touch("Website data deleted (cookies, storage, cache)")
        if wasActive { try? await start() }
    }
}

/// Keeps WKWebViews that are not on screen inside the window (nearly
/// invisible) so they keep rendering and can be snapshotted during tests.
@MainActor
final class WebViewParking {
    static let shared = WebViewParking()
    weak var container: UIView?

    func park(_ webView: WKWebView) {
        guard let container, webView.superview !== container else { return }
        webView.removeFromSuperview()
        webView.transform = .identity
        webView.frame = CGRect(origin: .zero, size: webView.bounds.size)
        container.addSubview(webView)
    }
}

extension DeviceProxy {
    /// The Network framework proxy for this setting (iOS 17+), or nil if incomplete.
    var configuration: ProxyConfiguration? {
        guard isValid, let nwPort = NWEndpoint.Port(rawValue: UInt16(port)) else { return nil }
        let endpoint = NWEndpoint.hostPort(host: NWEndpoint.Host(host.trimmingCharacters(in: .whitespaces)), port: nwPort)
        var route: ProxyConfiguration
        switch kind {
        case .http: route = ProxyConfiguration(httpCONNECTProxy: endpoint, tlsOptions: nil)
        case .socks5: route = ProxyConfiguration(socksv5Proxy: endpoint)
        }
        if !username.isEmpty { route.applyCredential(username: username, password: password) }
        route.allowFailover = false   // if the proxy is unreachable, fail instead of using the real connection
        return route
    }
}
