import Foundation
import UIKit

// MARK: WebDriver client

/// A small client for the W3C WebDriver protocol (the standard remote-control protocol of
/// ChromeDriver, Selenium Grid, Appium and real-device clouds). Plain HTTPS/HTTP + JSON.
final class WebDriverClient {
    let base: URL
    private let authorization: String?
    private let session: URLSession
    private(set) var sessionID: String?

    init(base: URL, username: String, accessKey: String) {
        self.base = base
        if username.isEmpty && accessKey.isEmpty {
            authorization = nil
        } else {
            authorization = "Basic " + Data("\(username):\(accessKey)".utf8).base64EncodedString()
        }
        let configuration = URLSessionConfiguration.ephemeral
        configuration.timeoutIntervalForRequest = 120
        configuration.httpCookieStorage = nil
        configuration.urlCache = nil
        session = URLSession(configuration: configuration)
    }

    private func endpoint(_ path: String) -> URL {
        let root = base.absoluteString.hasSuffix("/") ? String(base.absoluteString.dropLast()) : base.absoluteString
        return URL(string: root + path) ?? base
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
            (data, response) = try await session.data(for: request)
        } catch {
            throw LabError("The real-browser service at \(base.host ?? "?") did not answer: \(error.localizedDescription)", recoverable: true)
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
            throw LabError("The real-browser service answered HTTP \(status).")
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

    func performActions(_ actions: [[String: Any]]) async throws {
        try await call("POST", try sessionPath("/actions"), body: ["actions": actions])
        _ = try? await call("DELETE", try sessionPath("/actions"))
    }

    /// Chrome DevTools command (ChromeDriver only). Other services answer with an error.
    func chromeCommand(_ command: String, _ params: [String: Any]) async throws {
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
        if let language = config.acceptLanguage {
            let list = language.split(separator: ",").map { String($0.split(separator: ";")[0]) }.joined(separator: ",")
            args.append("--accept-lang=\(list)")
            options["prefs"] = ["intl.accept_languages": list]
        }
        if headless { args.append("--headless=new") }
        options["args"] = args
        return ["browserName": "chrome", "goog:chromeOptions": options]
    }
}

// MARK: Real browser session

/// What a page load in the real browser returned.
struct RealLoad {
    var finalURL: String
    var title: String
    var seconds: Double
}

/// One device's genuine remote browser. Shows what a real engine does with the page, next to the
/// built-in WebKit emulation. Everything shown comes from the remote browser itself.
@MainActor
final class RealBrowser: ObservableObject {
    enum State: String { case off = "Off", connecting = "Connecting", connected = "Connected", failed = "Failed" }

    @Published private(set) var state: State = .off
    @Published private(set) var screenshot: UIImage?
    @Published private(set) var urlText = ""
    @Published private(set) var title = ""
    @Published private(set) var lastError: String?
    @Published private(set) var busy = false
    /// What the service says it started, e.g. "chrome 131.0 on mac".
    @Published private(set) var engineSummary = ""
    /// Settings of the device profile that were applied in the real browser.
    @Published private(set) var applied: [String] = []
    /// Settings that could not be applied (with the reason).
    @Published private(set) var notApplied: [String] = []

    private(set) var reported: [String: Any] = [:]
    private var client: WebDriverClient?
    private var connectedEngine: RealEngine?

    var isConnected: Bool { state == .connected }
    var browserName: String { (reported["browserName"] as? String ?? "").lowercased() }
    var platformName: String { (reported["platformName"] as? String ?? "").lowercased() }
    var browserVersion: String { reported["browserVersion"] as? String ?? "" }

    func connect(config: EnvironmentConfig) async throws {
        guard let engine = config.realEngine, engine.isValid, let hub = engine.url else {
            throw LabError("Device \(config.id) has no real browser set up. Add one in the device settings.")
        }
        if isConnected && connectedEngine == engine { return }
        await disconnect()
        state = .connecting
        lastError = nil
        applied = []; notApplied = []
        let driver = WebDriverClient(base: hub, username: engine.username, accessKey: engine.accessKey)
        do {
            switch engine.kind {
            case .chromeProfile:
                do {
                    reported = try await driver.newSession(capabilities: engine.chromeCapabilities(for: config, withClientHints: true))
                    applied.append("Client hints (\(config.spec.platform == .android ? "Android" : "iOS"), mobile)")
                } catch let error as LabError where !error.recoverable {
                    // Older ChromeDriver versions do not know the clientHints option.
                    reported = try await driver.newSession(capabilities: engine.chromeCapabilities(for: config, withClientHints: false))
                }
                applied += ["Screen \(Int(config.viewportSize.width))×\(Int(config.viewportSize.height)) at \(config.spec.devicePixelRatio)x, touch",
                            "User agent with the DeviceLab test tag"]
                if let language = config.acceptLanguage { applied.append("Language \(language) on every request") }
            case .custom:
                reported = try await driver.newSession(capabilities: engine.customCapabilitiesObject ?? [:])
                notApplied.append("Screen, user agent and language come from the real device or browser you chose, not from this profile")
            }
            client = driver
            connectedEngine = engine
            await applyLocation(config, driver: driver)
            if config.proxy != nil { notApplied.append("Network route: the real browser uses the network of the machine it runs on, not this device's proxy") }
            if config.network != .standard { notApplied.append("Network profile \(config.network.rawValue): only applies to the built-in browser") }
            if !config.javaScriptEnabled { notApplied.append("JavaScript off: only applies to the built-in browser") }
            let name = reported["browserName"] as? String ?? "browser"
            engineSummary = "\(name) \(browserVersion) on \(reported["platformName"] as? String ?? "unknown platform")"
            state = .connected
        } catch {
            await driver.deleteSession()
            client = nil
            state = .failed
            lastError = error.localizedDescription
            throw error
        }
    }

    /// Time zone, locale and coordinates of the device profile, where the real browser supports setting them.
    private func applyLocation(_ config: EnvironmentConfig, driver: WebDriverClient) async {
        guard config.locationEnabled else { return }
        let location = config.location
        do {
            try await driver.chromeCommand("Emulation.setTimezoneOverride", ["timezoneId": location.timeZoneID])
            applied.append("Time zone \(location.timeZoneID)")
        } catch { notApplied.append("Time zone: this browser service does not allow setting it") }
        do {
            try await driver.chromeCommand("Emulation.setGeolocationOverride", ["latitude": location.latitude, "longitude": location.longitude, "accuracy": 30])
            _ = try? await driver.chromeCommand("Browser.grantPermissions", ["permissions": ["geolocation"]])
            applied.append("Simulated coordinates")
        } catch { notApplied.append("Coordinates: this browser service does not allow setting them") }
        _ = try? await driver.chromeCommand("Emulation.setLocaleOverride", ["locale": location.locale.replacingOccurrences(of: "_", with: "-")])
    }

    func disconnect() async {
        if let client { await client.deleteSession() }
        client = nil
        connectedEngine = nil
        reported = [:]
        screenshot = nil
        urlText = ""; title = ""; engineSummary = ""
        applied = []; notApplied = []
        state = .off
    }

    private func driver() throws -> WebDriverClient {
        guard let client, isConnected else { throw LabError("The real browser is not connected. Connect it first.") }
        return client
    }

    private func work<T>(_ body: (WebDriverClient) async throws -> T) async throws -> T {
        let client = try driver()
        busy = true
        defer { busy = false }
        do {
            let value = try await body(client)
            lastError = nil
            return value
        } catch {
            lastError = error.localizedDescription
            throw error
        }
    }

    @discardableResult
    func open(_ url: URL, timeout: TimeInterval = 60) async throws -> RealLoad {
        try await work { client in
            let started = Date()
            try await client.navigate(url, timeout: timeout + 30)
            let load = RealLoad(finalURL: try await client.currentURL(), title: try await client.title(), seconds: Date().timeIntervalSince(started))
            self.urlText = load.finalURL
            self.title = load.title
            await self.updateScreenshot(client)
            return load
        }
    }

    /// Reads the address, title and a fresh picture from the real browser.
    func refreshView() async {
        guard let client, isConnected else { return }
        if let url = try? await client.currentURL() { urlText = url }
        if let text = try? await client.title() { title = text }
        await updateScreenshot(client)
    }

    private func updateScreenshot(_ client: WebDriverClient) async {
        if let data = try? await client.screenshot(), let image = UIImage(data: data) { screenshot = image }
    }

    func screenshotPNG() async throws -> Data {
        try await work { client in
            let data = try await client.screenshot()
            if let image = UIImage(data: data) { self.screenshot = image }
            return data
        }
    }

    func evaluate(_ script: String, args: [Any] = []) async throws -> Any {
        try await work { try await $0.execute(script, args: args) }
    }

    func back() async throws { try await work { try await $0.back() }; await refreshView() }
    func forward() async throws { try await work { try await $0.forward() }; await refreshView() }
    func reload() async throws { try await work { try await $0.refresh() }; await refreshView() }

    func scroll(by pixels: Int) async throws {
        _ = try await evaluate("window.scrollBy(0, arguments[0]); return true;", args: [pixels])
        await refreshView()
    }

    /// Taps the page at a position given as a fraction (0...1) of the visible page.
    func tap(xFraction: Double, yFraction: Double) async throws {
        try await work { client in
            let size = try await client.execute("return [window.innerWidth, window.innerHeight];") as? [Any] ?? []
            let width = (size.first as? NSNumber)?.doubleValue ?? 0, height = (size.last as? NSNumber)?.doubleValue ?? 0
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
        }
        try? await Task.sleep(nanoseconds: 600_000_000)
        await refreshView()
    }

    /// Types text into the field that has the focus in the real browser.
    func type(_ text: String) async throws {
        try await work { client in
            var keys: [[String: Any]] = []
            for character in text {
                keys.append(["type": "keyDown", "value": String(character)])
                keys.append(["type": "keyUp", "value": String(character)])
            }
            try await client.performActions([["type": "key", "id": "keyboard1", "actions": keys]])
        }
        await refreshView()
    }

    /// Reads what a website can see in the real browser.
    func signals() async throws -> [String: Any] {
        let value = try await evaluate(SignalProbe.script)
        guard let text = value as? String, let data = text.data(using: .utf8),
              let object = try? JSONSerialization.jsonObject(with: data) as? [String: Any] else {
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
