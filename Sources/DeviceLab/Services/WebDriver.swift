import Foundation
#if canImport(FoundationNetworking)
import FoundationNetworking
#endif
#if canImport(CryptoKit) && canImport(Security)
import CryptoKit
import Security
#endif

// This file has no screen code in it. The app uses it through `RealBrowser`, and the Android lab
// check (Tests/AndroidLab) compiles this same file on Linux to run it against a genuine Android system.

/// Reads booleans and numbers out of parsed JSON the same way on iOS and on Linux.
enum JSONValue {
    static func bool(_ value: Any?) -> Bool {
        if let flag = value as? Bool { return flag }
        return (value as? NSNumber)?.boolValue ?? false
    }
    static func double(_ value: Any?) -> Double? {
        if let number = value as? NSNumber { return number.doubleValue }
        if let number = value as? Double { return number }
        if let number = value as? Int { return Double(number) }
        return nil
    }
}

#if canImport(CryptoKit) && canImport(Security)
/// Accepts a server only when its certificate is exactly the expected one (compared by SHA-256 fingerprint).
/// Used for the DeviceLab Bridge, which makes its own certificate: no authority vouches for it, the
/// fingerprint the user copied from the bridge does.
final class CertificatePin: NSObject, URLSessionDelegate {
    let expected: String

    init(expected: String) { self.expected = expected }

    /// Lower-case hex without colons or spaces ("AB:CD…" and "abcd…" are the same fingerprint).
    static func normalized(_ text: String) -> String {
        text.lowercased().filter { $0.isHexDigit }
    }

    static func fingerprint(ofDER data: Data) -> String {
        SHA256.hash(data: data).map { String(format: "%02x", $0) }.joined()
    }

    func urlSession(_ session: URLSession, didReceive challenge: URLAuthenticationChallenge,
                    completionHandler: @escaping (URLSession.AuthChallengeDisposition, URLCredential?) -> Void) {
        guard challenge.protectionSpace.authenticationMethod == NSURLAuthenticationMethodServerTrust,
              let trust = challenge.protectionSpace.serverTrust,
              let chain = SecTrustCopyCertificateChain(trust) as? [SecCertificate], let leaf = chain.first else {
            completionHandler(.cancelAuthenticationChallenge, nil)
            return
        }
        if Self.fingerprint(ofDER: SecCertificateCopyData(leaf) as Data) == expected {
            completionHandler(.useCredential, URLCredential(trust: trust))
        } else {
            completionHandler(.cancelAuthenticationChallenge, nil)
        }
    }
}
#endif

// MARK: WebDriver client

/// A small client for the W3C WebDriver protocol (the standard remote-control protocol of
/// ChromeDriver, Selenium Grid, Appium and real-device clouds). Plain HTTPS/HTTP + JSON.
final class WebDriverClient {
    let base: URL
    let authorization: String?
    let certificatePin: String
    private let session: URLSession
    private(set) var sessionID: String?

    /// `certificatePin`: when set, the connection is only used if the server shows exactly the certificate
    /// with this SHA-256 fingerprint (the DeviceLab Bridge prints it). Anything else is refused.
    init(base: URL, username: String, accessKey: String, certificatePin: String = "") {
        self.base = base
        if username.isEmpty && accessKey.isEmpty {
            authorization = nil
        } else {
            authorization = "Basic " + Data("\(username):\(accessKey)".utf8).base64EncodedString()
        }
        self.certificatePin = certificatePin
        session = Self.transport(certificatePin: certificatePin, timeout: 120)
    }

    /// A URLSession without cookies or cache, with the certificate check when a fingerprint is given.
    static func transport(certificatePin: String, timeout: TimeInterval) -> URLSession {
        let configuration = URLSessionConfiguration.ephemeral
        configuration.timeoutIntervalForRequest = timeout
        configuration.httpCookieStorage = nil
        configuration.urlCache = nil
        #if canImport(CryptoKit) && canImport(Security)
        let pin = CertificatePin.normalized(certificatePin)
        if !pin.isEmpty {
            return URLSession(configuration: configuration, delegate: CertificatePin(expected: pin), delegateQueue: nil)
        }
        #endif
        return URLSession(configuration: configuration)
    }

    /// One HTTP exchange on any session (works the same on iOS and on Linux).
    static func exchange(_ session: URLSession, _ request: URLRequest) async throws -> (Data, URLResponse) {
        #if canImport(FoundationNetworking)
        return try await withCheckedThrowingContinuation { continuation in
            session.dataTask(with: request) { data, response, error in
                if let response = response, error == nil {
                    continuation.resume(returning: (data ?? Data(), response))
                } else {
                    continuation.resume(throwing: error ?? URLError(.badServerResponse))
                }
            }.resume()
        }
        #else
        return try await session.data(for: request)
        #endif
    }

    private func endpoint(_ path: String) -> URL {
        let root = base.absoluteString.hasSuffix("/") ? String(base.absoluteString.dropLast()) : base.absoluteString
        return URL(string: root + path) ?? base
    }

    /// One HTTP exchange.
    private func send(_ request: URLRequest) async throws -> (Data, URLResponse) {
        #if canImport(FoundationNetworking)
        // Foundation for Linux: use the callback form, which every version has.
        return try await withCheckedThrowingContinuation { continuation in
            session.dataTask(with: request) { data, response, error in
                if let response = response, error == nil {
                    continuation.resume(returning: (data ?? Data(), response))
                } else {
                    continuation.resume(throwing: error ?? URLError(.badServerResponse))
                }
            }.resume()
        }
        #else
        return try await session.data(for: request)
        #endif
    }

    /// Extra help for the most common setup problem: the service can't be reached from this iPhone.
    private static func reachHint(_ error: Error) -> String {
        let unreachable: [URLError.Code] = [.cannotConnectToHost, .timedOut, .cannotFindHost, .notConnectedToInternet, .networkConnectionLost]
        guard let code = (error as? URLError)?.code, unreachable.contains(code) else { return "" }
        return " Check that the service is running, that this iPhone is on the same network, and that DeviceLab is allowed to use the local network (iPhone Settings > Privacy & Security > Local Network). ChromeDriver on a computer must be started with --allowed-ips."
    }

    /// A quick check that something answers at the address, so a wrong or unreachable address
    /// fails in seconds instead of minutes.
    func checkReachable() async throws {
        var request = URLRequest(url: endpoint("/status"))
        request.timeoutInterval = 8
        if let authorization { request.setValue(authorization, forHTTPHeaderField: "Authorization") }
        do {
            _ = try await send(request)
        } catch {
            throw LabError("The real-browser service at \(base.host ?? "?") did not answer: \(error.localizedDescription)\(Self.reachHint(error))", recoverable: true)
        }
    }

    /// Sends one WebDriver command and returns the "value" of the answer.
    @discardableResult
    func call(_ method: String, _ path: String, body: [String: Any]? = nil, timeout: TimeInterval = 90) async throws -> Any {
        var request = URLRequest(url: endpoint(path))
        request.httpMethod = method
        request.timeoutInterval = timeout
        if let authorization { request.setValue(authorization, forHTTPHeaderField: "Authorization") }
        if method == "POST" {
            request.setValue("application/json; charset=utf-8", forHTTPHeaderField: "Content-Type")
            request.httpBody = try JSONSerialization.data(withJSONObject: body ?? [:])
        }
        let data: Data
        let response: URLResponse
        do {
            (data, response) = try await send(request)
        } catch {
            throw LabError("The real-browser service at \(base.host ?? "?") did not answer: \(error.localizedDescription)\(Self.reachHint(error))", recoverable: true)
        }
        let status = (response as? HTTPURLResponse)?.statusCode ?? 0
        let object = (try? JSONSerialization.jsonObject(with: data)) as? [String: Any]
        let value = object?["value"]
        if let failure = value as? [String: Any], let code = failure["error"] as? String {
            let message = (failure["message"] as? String ?? "").split(separator: "\n").first.map(String.init) ?? ""
            throw LabError("Real browser: \(code)\(message.isEmpty ? "" : " (\(message.prefix(300)))")")
        }
        guard (200..<300).contains(status) else {
            if status == 401 || status == 403 { throw LabError("The real-browser service refused the user name or access key (HTTP \(status)).") }
            let text = String(data: data.prefix(400), encoding: .utf8) ?? ""
            if text.contains("Host header") {
                // ChromeDriver refuses requests that name its computer instead of giving the IP address.
                throw LabError("ChromeDriver only accepts its computer's IP address (numbers like 192.168.1.20), not the computer's name. Change the address in the device settings.")
            }
            throw LabError("The real-browser service answered HTTP \(status).")
        }
        guard object != nil else {
            throw LabError("\(base.host ?? "The address") answered, but not like a WebDriver service. Check the address and the port.")
        }
        return value ?? NSNull()
    }

    private func sessionPath(_ suffix: String) throws -> String {
        guard let sessionID else { throw LabError("The real browser is not connected.") }
        return "/session/\(sessionID)\(suffix)"
    }

    /// Starts a browser. Returns the capabilities the service reports back (browser name, version, platform).
    func newSession(capabilities: [String: Any]) async throws -> [String: Any] {
        let value = try await call("POST", "/session", body: ["capabilities": ["alwaysMatch": capabilities]], timeout: 180)
        guard let dict = value as? [String: Any], let id = dict["sessionId"] as? String else {
            throw LabError("The real-browser service did not start a browser session.")
        }
        sessionID = id
        return dict["capabilities"] as? [String: Any] ?? [:]
    }

    func deleteSession() async {
        guard let path = try? sessionPath("") else { return }
        _ = try? await call("DELETE", path, timeout: 30)
        sessionID = nil
    }

    /// Closes a session this client did not start itself (one that was left open earlier).
    func deleteSession(id: String) async {
        _ = try? await call("DELETE", "/session/\(id)", timeout: 15)
    }

    /// How long the browser itself waits for a page before it gives up.
    func setPageLoadTimeout(_ seconds: TimeInterval) async throws {
        try await call("POST", try sessionPath("/timeouts"), body: ["pageLoad": Int(seconds * 1000)])
    }

    func windowHandles() async throws -> [String] {
        ((try await call("GET", try sessionPath("/window/handles"))) as? [Any] ?? []).compactMap { $0 as? String }
    }
    func currentWindow() async throws -> String { (try await call("GET", try sessionPath("/window"))) as? String ?? "" }
    func switchWindow(_ handle: String) async throws { try await call("POST", try sessionPath("/window"), body: ["handle": handle]) }
    func closeWindow() async throws { try await call("DELETE", try sessionPath("/window")) }

    func navigate(_ url: URL, timeout: TimeInterval) async throws {
        try await call("POST", try sessionPath("/url"), body: ["url": url.absoluteString], timeout: timeout)
    }
    func currentURL() async throws -> String { (try await call("GET", try sessionPath("/url"))) as? String ?? "" }
    func title() async throws -> String { (try await call("GET", try sessionPath("/title"))) as? String ?? "" }
    func back() async throws { try await call("POST", try sessionPath("/back")) }
    func forward() async throws { try await call("POST", try sessionPath("/forward")) }
    func refresh() async throws { try await call("POST", try sessionPath("/refresh")) }

    func screenshot() async throws -> Data {
        guard let text = (try await call("GET", try sessionPath("/screenshot"))) as? String,
              let data = Data(base64Encoded: text, options: .ignoreUnknownCharacters) else {
            throw LabError("The real browser returned no screenshot.", recoverable: true)
        }
        return data
    }

    /// Runs a script (a function body with `return`) in the page.
    func execute(_ script: String, args: [Any] = []) async throws -> Any {
        try await call("POST", try sessionPath("/execute/sync"), body: ["script": script, "args": args])
    }

    /// Runs a script that answers later by calling its last argument.
    func executeAsync(_ script: String, args: [Any] = []) async throws -> Any {
        try await call("POST", try sessionPath("/execute/async"), body: ["script": script, "args": args])
    }

    // Elements, tabs and the browser's own logs.

    static let elementKey = "element-6066-11e4-a52e-4f735466cecf"

    /// Finds one element; `using` is "css selector", "xpath", "link text" or "partial link text".
    func findElement(using: String, value: String) async throws -> String {
        let found = try await call("POST", try sessionPath("/element"), body: ["using": using, "value": value]) as? [String: Any]
        guard let id = found?[Self.elementKey] as? String ?? found?.values.first as? String else {
            throw LabError("Real browser: no such element.")
        }
        return id
    }
    func click(element id: String) async throws { try await call("POST", try sessionPath("/element/\(id)/click"), body: [:]) }
    func clear(element id: String) async throws { try await call("POST", try sessionPath("/element/\(id)/clear"), body: [:]) }
    func sendKeys(element id: String, text: String) async throws {
        try await call("POST", try sessionPath("/element/\(id)/value"), body: ["text": text, "value": text.map { String($0) }])
    }
    /// Opens a new, empty tab and returns its handle (the session stays on the old tab until switched).
    func newTab() async throws -> String {
        let made = try await call("POST", try sessionPath("/window/new"), body: ["type": "tab"]) as? [String: Any]
        guard let handle = made?["handle"] as? String else { throw LabError("The real browser did not open a new tab.") }
        return handle
    }
    /// The browser's own log ("performance" = DevTools network events, "browser" = console). Chrome only.
    func log(_ type: String) async throws -> [[String: Any]] {
        ((try await call("POST", try sessionPath("/se/log"), body: ["type": type])) as? [Any] ?? []).compactMap { $0 as? [String: Any] }
    }

    func performActions(_ actions: [[String: Any]]) async throws {
        try await call("POST", try sessionPath("/actions"), body: ["actions": actions])
        _ = try? await call("DELETE", try sessionPath("/actions"))
    }

    /// Any command of the current session, for example GET /window/rect or GET /source.
    @discardableResult
    func sessionCall(_ method: String, _ suffix: String, body: [String: Any]? = nil, timeout: TimeInterval = 90) async throws -> Any {
        try await call(method, try sessionPath(suffix), body: body, timeout: timeout)
    }

    /// Chrome DevTools command (ChromeDriver only). Other services answer with an error.
    @discardableResult
    func chromeCommand(_ command: String, _ params: [String: Any]) async throws -> Any {
        try await call("POST", try sessionPath("/goog/cdp/execute"), body: ["cmd": command, "params": params])
    }
}

// MARK: Capabilities

extension RealEngine {
    /// Chrome options that make a genuine Chrome behave like this device profile: screen, pixel density,
    /// touch, user agent (with the DeviceLab test tag), client hints and language.
    func chromeCapabilities(for config: EnvironmentConfig, withClientHints: Bool) -> [String: Any] {
        let size = config.viewportSize
        var mobile: [String: Any] = [
            "deviceMetrics": ["width": Int(size.width), "height": Int(size.height), "pixelRatio": config.spec.devicePixelRatio,
                              "mobile": true, "touch": true] as [String: Any],
            "userAgent": config.effectiveUserAgent,
        ]
        if withClientHints {
            let android = config.spec.platform == .android
            let major = config.osVersion.split(separator: ".").first.map(String.init) ?? config.osVersion
            mobile["clientHints"] = ["platform": android ? "Android" : "iOS", "mobile": true,
                                     "platformVersion": android ? "\(major).0.0" : config.osVersion,
                                     "model": android ? config.spec.modelCode : "iPhone"] as [String: Any]
        }
        var args = ["--window-size=\(Int(size.width)),\(Int(size.height))", "--no-first-run", "--no-default-browser-check"]
        var options: [String: Any] = ["mobileEmulation": mobile]
        if let list = config.languageList {
            args.append("--accept-lang=\(list)")
            options["prefs"] = ["intl.accept_languages": list]
        }
        if headless { args.append("--headless=new") }
        options["args"] = args
        return ["browserName": "chrome", "goog:chromeOptions": options, "goog:loggingPrefs": ["performance": "ALL", "browser": "ALL"]]
    }
}

extension EnvironmentConfig {
    /// The profile's languages as a plain list ("de-DE,de"), the form a browser's language setting takes.
    var languageList: String? {
        acceptLanguage.map { $0.split(separator: ",").map { String($0.split(separator: ";")[0]) }.joined(separator: ",") }
    }
}

// MARK: Real browser session

/// What a page load in the real browser returned.
struct RealLoad {
    var finalURL: String
    var title: String
    var seconds: Double
}

/// One device's genuine remote browser session: starting it with the device profile, and the
/// actions on it. Everything it returns comes from the remote browser itself.
final class RealSession {
    let engine: RealEngine
    let client: WebDriverClient
    /// The device profile this browser was started for (re-applied in every new tab).
    var profile: EnvironmentConfig?
    /// The test tag and language override of a real device, to repeat in a new tab.
    var tagParameters: [String: Any]?
    /// Tabs the user or Claude opened on purpose (a tab a page opens by itself is folded into the current one).
    var knownTabs: [String] = []
    /// Network and console events read from the browser's own DevTools log since the last page load.
    var networkEvents: [[String: Any]] = []
    var consoleEvents: [[String: Any]] = []
    /// False once the browser said it has no DevTools log (then page timing is used instead).
    var devToolsLogAvailable = true
    /// Safari's live event stream (console messages and page errors), when its driver offers one.
    var eventStream: BrowserEventStream?
    /// Why there is no event stream, in plain words.
    var eventStreamProblem = ""
    /// The address last opened on purpose (to show a redirect of the page load in browsers without a DevTools log).
    var lastOpened: String?
    /// How the last click or typing reached the page: by the driver's real input, or by a script as a fallback.
    var lastInput = ""
    /// The DeviceLab Bridge whose recording proxy lists this browser's requests (Safari keeps no network log of its own).
    var trafficBridge: DeviceBridgeClient?
    /// The newest proxy record before the last page load: later ones belong to that load.
    var trafficMark = 0
    /// The virtual Android phone whose screen this session set to the profile's (put back when the session ends).
    private(set) var screenSetOn: String?
    /// What Android reported about its screen after the profile's was set.
    private(set) var screenReport: DeviceBridgeClient.ScreenReport?
    /// What the service says it started (browser name, version, platform).
    private(set) var reported: [String: Any] = [:]
    /// Settings of the device profile that were applied in the real browser.
    private(set) var applied: [String] = []
    /// Settings that could not be applied (with the reason).
    private(set) var notApplied: [String] = []
    /// A real device's own user agent and client hints, read before the test tag was added (custom kind).
    private(set) var ownUserAgent = ""
    private(set) var ownClientHints: [String: Any]?
    private var pageLoadTimeout: TimeInterval = 0
    var mainWindow = ""

    /// The WebDriver session id, to close the browser later even after the app was restarted.
    var sessionID: String? { client.sessionID }

    var browserName: String { (reported["browserName"] as? String ?? "").lowercased() }
    var platformName: String { (reported["platformName"] as? String ?? "").lowercased() }
    var browserVersion: String { reported["browserVersion"] as? String ?? "" }
    /// What kind of machine this browser really is (never more than it reports itself).
    var executionKind: ExecutionKind {
        ExecutionKind.realBrowser(kind: engine.kind, platformName: platformName, ownUserAgent: ownUserAgent,
                                  model: ownClientHints?["model"] as? String ?? "",
                                  simulator: JSONValue.bool(engine.customCapabilitiesObject?["safari:useSimulator"]))
    }
    /// For example "chrome 131.0 on android".
    var summary: String {
        "\(reported["browserName"] as? String ?? "browser") \(browserVersion) on \(reported["platformName"] as? String ?? "unknown platform")"
    }

    private init(engine: RealEngine, client: WebDriverClient) {
        self.engine = engine
        self.client = client
        // A browser reached through the bridge can use the bridge's recording proxy, when that is switched on.
        if let link = DeviceBridgeClient.link(behind: engine) { trafficBridge = DeviceBridgeClient(link: link) }
    }

    /// Starts the device's real browser and applies the device profile to it.
    static func start(config: EnvironmentConfig) async throws -> RealSession {
        guard let engine = config.realEngine, engine.isValid, let hub = engine.url else {
            throw LabError("Device \(config.id) has no real browser set up. Add one in the device settings.")
        }
        func fresh() -> RealSession {
            RealSession(engine: engine, client: WebDriverClient(base: hub, username: engine.username, accessKey: engine.accessKey, certificatePin: engine.certificatePin ?? ""))
        }
        var session = fresh()
        try await session.client.checkReachable()
        // A browser can drop its connection while it starts (seen with Chrome on Android). Such a browser
        // would answer nothing afterwards, so it is closed and a new one is started: three tries in all.
        for attempt in 1...3 {
            do {
                try await session.begin(config)
            } catch {
                await session.client.deleteSession()
                // A browser that could not be reached while starting is started again; other errors are reported.
                guard attempt < 3, Self.isConnectionProblem(error) else { throw error }
                session = fresh()
                continue
            }
            if !(await session.lostConnection()) { return session }
            await session.client.deleteSession()
            if attempt < 3 { session = fresh() }
        }
        throw LabError("The real browser started, but lost its connection straight away (three tries). Check the browser on the other machine, then try again.", recoverable: true)
    }

    /// True when the browser no longer answers because its connection is gone.
    /// Other errors (for example a service that forbids scripts) do not count: the session itself is alive.
    private func lostConnection() async -> Bool {
        do {
            _ = try await client.execute("return 1")
            return false
        } catch {
            return Self.isConnectionProblem(error)
        }
    }

    /// Errors that mean the browser's connection is gone (as opposed to, say, a refused setting).
    private static func isConnectionProblem(_ error: Error) -> Bool {
        let text = error.localizedDescription.lowercased()
        return ["disconnected", "not connected", "invalid session id", "no such window", "not reachable", "session deleted"].contains { text.contains($0) }
    }

    private func begin(_ config: EnvironmentConfig) async throws {
        profile = config
        switch engine.kind {
        case .chromeProfile:
            do {
                reported = try await client.newSession(capabilities: engine.chromeCapabilities(for: config, withClientHints: true))
                applied.append("Client hints (\(config.spec.platform == .android ? "Android" : "iOS"), mobile)")
            } catch let error as LabError where !error.recoverable {
                // Older ChromeDriver versions do not know the clientHints option.
                reported = try await client.newSession(capabilities: engine.chromeCapabilities(for: config, withClientHints: false))
            }
            applied += ["Screen \(Int(config.viewportSize.width))×\(Int(config.viewportSize.height)) at \(config.spec.devicePixelRatio)x, touch",
                        "User agent with the DeviceLab test tag"]
            if let language = config.acceptLanguage { applied.append("Language \(language) on every request") }
        case .custom:
            var capabilities = engine.customCapabilitiesObject ?? [:]
            // Chrome can keep its own DevTools log of every request; ask for it unless the user set their own.
            if (capabilities["browserName"] as? String ?? "").lowercased().contains("chrome"), capabilities["goog:loggingPrefs"] == nil {
                capabilities["goog:loggingPrefs"] = ["performance": "ALL", "browser": "ALL"]
            }
            // Chrome on a virtual Android phone reached through the bridge: the phone's own screen gets the profile's
            // size and density, so the genuine browser lays pages out at the profile's real viewport.
            if let bridge = trafficBridge, config.spec.platform == .android,
               let serial = (capabilities["goog:chromeOptions"] as? [String: Any])?["androidDeviceSerial"] as? String, !serial.isEmpty {
                await applyProfileScreen(bridge, serial: serial, spec: config.spec)
            }
            if (capabilities["browserName"] as? String ?? "").lowercased().contains("safari"), capabilities["webSocketUrl"] == nil {
                // Safari keeps its live event stream behind a switch of its own. An older Safari that refuses it is started without.
                var withStream = capabilities
                withStream["webSocketUrl"] = true
                withStream["safari:experimentalWebSocketUrl"] = true
                do {
                    reported = try await client.newSession(capabilities: withStream)
                } catch let error as LabError where !Self.isConnectionProblem(error) {
                    eventStreamProblem = "this Safari refused the event-stream switch"
                    reported = try await client.newSession(capabilities: capabilities)
                }
            } else {
                reported = try await client.newSession(capabilities: capabilities)
            }
            await connectEventStream()
            if screenReport != nil {
                notApplied.append("User agent and engine are the real browser's own, not this profile's (the screen is the profile's, set on the virtual phone)")
            } else {
                notApplied.append("Screen and user agent are the real device's or browser's own, not this profile's")
            }
            await tagRealDevice(config)
        }
        await applyLocation(config)
        mainWindow = (try? await client.currentWindow()) ?? ""
        knownTabs = mainWindow.isEmpty ? [] : [mainWindow]
        if config.proxy != nil { notApplied.append("Network route: the real browser uses the network of the machine it runs on, not this device's proxy") }
        if config.network != .standard { notApplied.append("Network profile \(config.network.rawValue): only applies to the built-in browser") }
        if !config.javaScriptEnabled { notApplied.append("JavaScript off: only applies to the built-in browser") }
    }

    /// A real device keeps its own user agent. DeviceLab only adds its test tag and the profile's
    /// language, and hands the browser's own client hints back unchanged, so its requests are
    /// labelled as test traffic without changing what the device really is.
    private func tagRealDevice(_ config: EnvironmentConfig) async {
        let tag = DeviceCatalog.realTrafficTag(deviceID: config.id)
        do {
            // chrome://version is a page inside Chrome itself (no network). There Chrome gives its genuine client hints.
            let chromeFamily = ["chrome", "chromium", "edge", "opera", "samsung", "webview"].contains { browserName.contains($0) }
            if chromeFamily, let page = URL(string: "chrome://version/") { _ = try? await client.navigate(page, timeout: 30) }
            let answer = try await client.executeAsync(SignalProbe.identityScript)
            guard let text = answer as? String, let data = text.data(using: .utf8),
                  let info = (try? JSONSerialization.jsonObject(with: data)) as? [String: Any],
                  let own = info["ua"] as? String, !own.isEmpty else {
                throw LabError("The browser did not report its user agent.")
            }
            var params: [String: Any] = ["userAgent": own.contains("DeviceLab-Test") ? own : own + " " + tag]
            if let list = config.languageList { params["acceptLanguage"] = list }
            let hints = info["hints"] as? [String: Any]
            ownUserAgent = own
            ownClientHints = hints
            if let hints { params["userAgentMetadata"] = Self.clientHintMetadata(hints) }
            try await client.chromeCommand("Emulation.setUserAgentOverride", params)
            tagParameters = params
            applied.append("DeviceLab test tag added to the device's own user agent")
            if let language = config.acceptLanguage { applied.append("Language \(language) on every request") }
            if hints == nil {
                notApplied.append("Client hints: this browser did not report its own, so they are empty while the test tag is on")
            }
        } catch {
            notApplied.append("Test tag and language: this browser service does not allow changing request headers. The browser still declares automation itself (navigator.webdriver)")
        }
        if let blank = URL(string: "about:blank") { _ = try? await client.navigate(blank, timeout: 30) }
    }

    /// The browser's own client-hint values in the form Chrome's DevTools command expects.
    private static func clientHintMetadata(_ hints: [String: Any]) -> [String: Any] {
        func brands(_ value: Any?) -> [[String: Any]]? {
            guard let list = value as? [Any] else { return nil }
            return list.compactMap { item -> [String: Any]? in
                guard let entry = item as? [String: Any], let brand = entry["brand"] as? String, let version = entry["version"] as? String else { return nil }
                return ["brand": brand, "version": version]
            }
        }
        var meta: [String: Any] = [
            "platform": hints["platform"] as? String ?? "",
            "platformVersion": hints["platformVersion"] as? String ?? "",
            "architecture": hints["architecture"] as? String ?? "",
            "model": hints["model"] as? String ?? "",
            "mobile": JSONValue.bool(hints["mobile"]),
        ]
        if let list = brands(hints["brands"]) { meta["brands"] = list }
        if let list = brands(hints["fullVersionList"]) { meta["fullVersionList"] = list }
        if let bitness = hints["bitness"] as? String { meta["bitness"] = bitness }
        if hints["wow64"] != nil { meta["wow64"] = JSONValue.bool(hints["wow64"]) }
        if let factors = hints["formFactors"] as? [Any] { meta["formFactors"] = factors.compactMap { $0 as? String } }
        return meta
    }

    /// Time zone, locale and coordinates of the device profile, where the real browser supports setting them.
    private func applyLocation(_ config: EnvironmentConfig) async {
        guard config.locationEnabled else { return }
        let location = config.location
        do {
            try await client.chromeCommand("Emulation.setTimezoneOverride", ["timezoneId": location.timeZoneID])
            applied.append("Time zone \(location.timeZoneID)")
        } catch { notApplied.append("Time zone: this browser service does not allow setting it") }
        do {
            try await client.chromeCommand("Emulation.setGeolocationOverride", ["latitude": location.latitude, "longitude": location.longitude, "accuracy": 30])
            do {
                try await client.chromeCommand("Browser.grantPermissions", ["permissions": ["geolocation"]])
                applied.append("Simulated coordinates")
            } catch {
                applied.append("Simulated coordinates (that browser may still ask for location permission on its own screen)")
            }
        } catch { notApplied.append("Coordinates: this browser service does not allow setting them") }
        _ = try? await client.chromeCommand("Emulation.setLocaleOverride", ["locale": location.locale.replacingOccurrences(of: "_", with: "-")])
    }

    func end() async {
        eventStream?.stop()
        await client.deleteSession()
        if let serial = screenSetOn, let bridge = trafficBridge {
            _ = try? await bridge.resetScreen(of: serial)
            screenSetOn = nil
        }
    }

    /// Sets the virtual phone's screen to the profile's pixels and density, and reads back what Android reports.
    /// A physical phone is never changed: the bridge refuses, and the phone keeps its own (genuine) screen.
    private func applyProfileScreen(_ bridge: DeviceBridgeClient, serial: String, spec: DeviceSpec) async {
        let density = Int((spec.devicePixelRatio * 160).rounded())
        do {
            let report = try await bridge.setScreen(of: serial, width: spec.resolutionWidthPx, height: spec.resolutionHeightPx, density: density)
            guard report.width == spec.resolutionWidthPx, report.height == spec.resolutionHeightPx, report.density == density else {
                notApplied.append("Screen: Android reports \(report.text) instead of the profile's \(spec.resolutionWidthPx)×\(spec.resolutionHeightPx) px at density \(density)")
                screenSetOn = serial
                return
            }
            screenSetOn = serial
            screenReport = report
            applied.append("Screen of the virtual phone set to the profile's \(report.text), as Android itself reports it. A setting of the Android system on an emulator, not a physical panel")
        } catch {
            notApplied.append("Screen: \(error.localizedDescription)")
        }
    }

    /// Connects to the browser's event stream when the driver named one in its answer.
    private func connectEventStream() async {
        guard let address = reported["webSocketUrl"] as? String, let parts = URLComponents(string: address) else {
            if eventStreamProblem.isEmpty { eventStreamProblem = "this browser's driver offered no event stream" }
            return
        }
        // A driver names its own machine as 127.0.0.1. Through another address only the DeviceLab Bridge passes the stream on
        // (it then names its own address), so a stream on "this machine" is used only when the driver is on this machine too.
        let local = ["127.0.0.1", "localhost", "::1", "[::1]"]
        if local.contains(parts.host ?? ""), !local.contains(client.base.host ?? "") {
            eventStreamProblem = "the driver's event stream is only reachable on the computer it runs on (connect through the DeviceLab Bridge to use it)"
            return
        }
        guard let url = parts.url else { return }
        let stream = BrowserEventStream()
        if await stream.start(url: url, authorization: client.authorization, certificatePin: client.certificatePin) {
            eventStream = stream
            eventStreamProblem = ""
        } else {
            eventStreamProblem = stream.problem
        }
    }

    /// Closes a browser that an earlier run of the app left open.
    static func close(_ leftover: OpenRealSession, credentials: RealEngine?) async {
        guard let hub = RealEngine(hubURL: leftover.hubURL).url else { return }
        let client = WebDriverClient(base: hub, username: credentials?.username ?? "", accessKey: credentials?.accessKey ?? "", certificatePin: credentials?.certificatePin ?? "")
        await client.deleteSession(id: leftover.sessionID)
    }

    func open(_ url: URL, timeout: TimeInterval = 60) async throws -> RealLoad {
        await startNetworkCapture()
        let started = Date()
        // Tell the browser itself how long to wait, so a page that never finishes does not block it for minutes.
        if pageLoadTimeout != timeout, (try? await client.setPageLoadTimeout(timeout)) != nil { pageLoadTimeout = timeout }
        do {
            try await client.navigate(url, timeout: timeout + 30)
        } catch let error as LabError where error.message.hasPrefix("Real browser: timeout") {
            throw LabError("The page did not finish loading in the real browser within \(Int(timeout)) seconds.", recoverable: true)
        }
        lastOpened = url.absoluteString
        let load = RealLoad(finalURL: try await client.currentURL(), title: try await client.title(), seconds: Date().timeIntervalSince(started))
        // Browsers without a DevTools log get the recorder as soon as the page is there.
        if !browserName.contains("chrome") { await placeRecorder() }
        return load
    }

    /// A link that opens a new tab would leave the picture on the old page. The new page is moved
    /// into the main tab instead (which keeps the test tag and the profile settings), and the extra tab is closed.
    @discardableResult
    func adoptNewWindow() async -> Bool {
        guard !mainWindow.isEmpty, let handles = try? await client.windowHandles(), handles.count > 1, handles.contains(mainWindow),
              let newest = handles.last(where: { $0 != mainWindow && !knownTabs.contains($0) }) else { return false }
        var address = ""
        if (try? await client.switchWindow(newest)) != nil {
            for _ in 0..<8 {
                address = (try? await client.currentURL()) ?? ""
                if address.hasPrefix("http") { break }
                try? await Task.sleep(nanoseconds: 250_000_000)
            }
            _ = try? await client.closeWindow()
        }
        _ = try? await client.switchWindow(mainWindow)
        // Close any other extra tabs too.
        for handle in handles where handle != mainWindow && handle != newest && !knownTabs.contains(handle) {
            if (try? await client.switchWindow(handle)) != nil { _ = try? await client.closeWindow() }
            _ = try? await client.switchWindow(mainWindow)
        }
        guard let url = URL(string: address), let scheme = url.scheme?.lowercased(), scheme == "http" || scheme == "https" else { return false }
        _ = try? await client.navigate(url, timeout: 60)
        return true
    }

    func currentURL() async throws -> String { try await client.currentURL() }
    func title() async throws -> String { try await client.title() }
    func screenshotPNG() async throws -> Data { try await client.screenshot() }
    func evaluate(_ script: String, args: [Any] = []) async throws -> Any { try await client.execute(script, args: args) }
    func back() async throws { try await client.back() }
    func forward() async throws { try await client.forward() }
    func reload() async throws { try await client.refresh() }

    func scroll(by pixels: Int) async throws {
        _ = try await client.execute("window.scrollBy(0, arguments[0]); return true;", args: [pixels])
    }

    /// Taps the page at a position given as a fraction (0...1) of the visible page.
    func tap(xFraction: Double, yFraction: Double) async throws {
        let size = try await client.execute("return [window.innerWidth, window.innerHeight];") as? [Any] ?? []
        let width = JSONValue.double(size.first) ?? 0, height = JSONValue.double(size.last) ?? 0
        guard width > 0, height > 0 else { throw LabError("The real browser did not report its page size.", recoverable: true) }
        let x = Int(max(0, min(width - 1, width * xFraction))), y = Int(max(0, min(height - 1, height * yFraction)))
        func pointer(_ type: String) -> [[String: Any]] {
            [["type": "pointer", "id": "finger1", "parameters": ["pointerType": type],
              "actions": [["type": "pointerMove", "duration": 0, "x": x, "y": y] as [String: Any],
                          ["type": "pointerDown", "button": 0], ["type": "pause", "duration": 60],
                          ["type": "pointerUp", "button": 0]]] as [String: Any]]
        }
        do { try await client.performActions(pointer("touch")) }
        catch { try await client.performActions(pointer("mouse")) }
        // Give a link that opens a new tab a moment, then bring that page into the main tab.
        try? await Task.sleep(nanoseconds: 400_000_000)
        await adoptNewWindow()
    }

    /// Types text into the field that has the focus in the real browser.
    func type(_ text: String) async throws {
        var keys: [[String: Any]] = []
        for character in text {
            keys.append(["type": "keyDown", "value": String(character)])
            keys.append(["type": "keyUp", "value": String(character)])
        }
        try await client.performActions([["type": "key", "id": "keyboard1", "actions": keys]])
    }

    /// Reads what a website can see in the real browser.
    func signals() async throws -> [String: Any] {
        let value = try await client.execute(SignalProbe.script)
        guard let text = value as? String, let data = text.data(using: .utf8),
              let object = (try? JSONSerialization.jsonObject(with: data)) as? [String: Any] else {
            throw LabError("The real browser returned no signal report for this page.", recoverable: true)
        }
        return object
    }
}

// MARK: Signal probe

/// One script, used in both the built-in browser and the real browser, that reads what any website
/// can read. It measures the values in the page instead of repeating the configuration.
enum SignalProbe {
    static let densitySteps: [Double] = [1, 1.5, 2, 2.5, 2.625, 2.75, 3, 3.5, 3.75, 4]

    /// Reads a real browser's own user agent and client hints (answers through a callback).
    static let identityScript = #"""
    const done = arguments[arguments.length - 1];
    const out = { ua: navigator.userAgent };
    const data = navigator.userAgentData;
    if (!data || !data.getHighEntropyValues) { done(JSON.stringify(out)); return; }
    data.getHighEntropyValues(['platformVersion', 'model', 'fullVersionList', 'architecture', 'bitness', 'wow64', 'formFactors'])
      .then(values => { out.hints = values; done(JSON.stringify(out)); })
      .catch(() => done(JSON.stringify(out)));
    """#

    static let script = #"""
    const out = {};
    out.ua = navigator.userAgent;
    out.platform = navigator.platform || '';
    out.vendor = navigator.vendor || '';
    out.language = navigator.language || '';
    out.languages = (navigator.languages || []).join(',');
    out.dpr = window.devicePixelRatio;
    out.screenW = screen.width; out.screenH = screen.height;
    out.innerW = window.innerWidth; out.innerH = window.innerHeight;
    try { out.timeZone = Intl.DateTimeFormat().resolvedOptions().timeZone; } catch (e) { out.timeZone = ''; }
    out.hasChrome = typeof window.chrome === 'object' && window.chrome !== null;
    // Engine features that a user agent or profile script cannot change.
    out.webkitOnly = false;
    try { out.webkitOnly = ('GestureEvent' in window) || CSS.supports('-webkit-touch-callout', 'none'); } catch (e) {}
    out.blinkOnly = !!navigator.userAgentData || (typeof window.chrome === 'object' && window.chrome !== null && !out.webkitOnly);
    out.webdriver = navigator.webdriver === true;
    out.deviceLabFlag = typeof window.__deviceLab !== 'undefined';
    out.touchPoints = navigator.maxTouchPoints || 0;
    if (navigator.userAgentData) {
      out.uaData = { mobile: !!navigator.userAgentData.mobile, platform: navigator.userAgentData.platform || '',
                     brands: (navigator.userAgentData.brands || []).map(b => b.brand + ' ' + b.version).join(', ') };
    }
    try {
      const gl = document.createElement('canvas').getContext('webgl');
      const info = gl && gl.getExtension('WEBGL_debug_renderer_info');
      out.gpu = gl ? String(info ? gl.getParameter(info.UNMASKED_RENDERER_WEBGL) : gl.getParameter(gl.RENDERER)) : '';
    } catch (e) { out.gpu = ''; }
    const steps = [1, 1.5, 2, 2.5, 2.625, 2.75, 3, 3.5, 3.75, 4];
    out.scriptDensity = null;
    try { steps.forEach(s => { if (window.matchMedia('(min-resolution: ' + s + 'dppx)').matches) out.scriptDensity = s; }); } catch (e) {}
    out.styleDensity = null;
    try {
      const root = document.body || document.documentElement;
      const host = document.createElement('div');
      host.style.cssText = 'position:absolute;left:-9999px;top:0;width:1px;visibility:hidden';
      const style = document.createElement('style');
      let css = '';
      steps.forEach((s, i) => {
        const cell = document.createElement('div');
        cell.id = 'devicelab-density-' + i;
        host.appendChild(cell);
        css += '@media (min-resolution: ' + s + 'dppx){#devicelab-density-' + i + '{height:1px}}';
      });
      style.textContent = css;
      host.appendChild(style);
      root.appendChild(host);
      steps.forEach((s, i) => { if (getComputedStyle(host.children[i]).height === '1px') out.styleDensity = s; });
      root.removeChild(host);
    } catch (e) {}
    return JSON.stringify(out);
    """#
}
