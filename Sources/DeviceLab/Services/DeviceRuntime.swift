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

    /// True while this device's proxy route can't be reached. All of the device's web traffic is
    /// then blocked, so pages never fall back to the iPhone's own connection and real IP address.
    @Published private(set) var routeBlocked = false

    /// This device's genuine remote browser (off until the user or Claude connects it).
    let real = RealBrowser()

    private var dataStore: WKWebsiteDataStore?
    private var ruleList: WKContentRuleList?
    private var blockAllList: WKContentRuleList?
    private var routeMonitor: Task<Void, Never>?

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
            if config.proxy != nil {
                blockAllList = try await Self.compileBlockAll()
                await checkRoute()
                startRouteMonitor()
            }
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
        routeMonitor?.cancel()
        routeMonitor = nil
        routeBlocked = false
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
        // The real browser was started with the old profile: close it so it can't show stale settings.
        if newConfig != config, real.state != .off { await real.disconnect(); touch("Real browser disconnected (settings changed)") }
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

    // MARK: Network route guard (fail closed)

    static func compileBlockAll() async throws -> WKContentRuleList? {
        let json = #"[{"trigger":{"url-filter":".*"},"action":{"type":"block"}}]"#
        return try await withCheckedThrowingContinuation { continuation in
            WKContentRuleListStore.default().compileContentRuleList(forIdentifier: "devicelab-route-blocked", encodedContentRuleList: json) { list, error in
                if let error { continuation.resume(throwing: error) } else { continuation.resume(returning: list) }
            }
        }
    }

    /// Checks that the proxy accepts connections and blocks or unblocks the device's traffic to match.
    func checkRoute() async {
        guard let proxy = config.proxy else { setRouteBlocked(false, proxy: nil); return }
        let reachable = await Self.canConnect(host: proxy.host, port: proxy.port)
        guard config.proxy == proxy else { return }
        setRouteBlocked(!reachable, proxy: proxy)
    }

    private func setRouteBlocked(_ blocked: Bool, proxy: DeviceProxy?) {
        guard blocked != routeBlocked else { return }
        routeBlocked = blocked
        if let blockAllList {
            for tab in tabs {
                let ucc = tab.webView.configuration.userContentController
                if blocked { ucc.add(blockAllList) } else { ucc.remove(blockAllList) }
            }
        }
        if blocked {
            touch("Proxy \(proxy?.displayText ?? "") can't be reached: all traffic of this device is blocked so your real IP address stays hidden", isError: true)
        } else {
            lastError = nil
            touch("Proxy \(proxy?.displayText ?? "") reachable again: traffic allowed")
        }
    }

    private func startRouteMonitor() {
        routeMonitor?.cancel()
        routeMonitor = Task { [weak self] in
            while !Task.isCancelled {
                try? await Task.sleep(nanoseconds: 5_000_000_000)
                guard !Task.isCancelled, let self else { return }
                await self.checkRoute()
            }
        }
    }

    /// Opens a plain TCP connection to the proxy. Fails after `timeout` seconds or when refused.
    nonisolated static func canConnect(host: String, port: Int, timeout: TimeInterval = 3) async -> Bool {
        guard let nwPort = NWEndpoint.Port(rawValue: UInt16(clamping: port)) else { return false }
        let connection = NWConnection(host: NWEndpoint.Host(host), port: nwPort, using: .tcp)
        let once = OnceFlag()
        let queue = DispatchQueue(label: "devicelab.route-check")
        return await withCheckedContinuation { (continuation: CheckedContinuation<Bool, Never>) in
            let finish: (Bool) -> Void = { ok in
                guard once.claim() else { return }
                connection.stateUpdateHandler = nil
                connection.cancel()
                continuation.resume(returning: ok)
            }
            connection.stateUpdateHandler = { state in
                switch state {
                case .ready: finish(true)
                case .waiting, .failed, .cancelled: finish(false)
                default: break
                }
            }
            connection.start(queue: queue)
            queue.asyncAfter(deadline: .now() + timeout) { finish(false) }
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
        if routeBlocked, let blockAllList { ucc.add(blockAllList) }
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

/// Lets exactly one caller through, from any thread.
final class OnceFlag: @unchecked Sendable {
    private let lock = NSLock()
    private var done = false
    func claim() -> Bool {
        lock.lock(); defer { lock.unlock() }
        if done { return false }
        done = true
        return true
    }
}
