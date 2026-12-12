import Foundation
#if canImport(CoreGraphics)
import CoreGraphics
#endif

/// Persisted configuration of one of the five device environments.
struct EnvironmentConfig: Codable, Identifiable, Hashable {
    var id: Int                 // 1...5, the "device number"
    var storeID: UUID           // identifier of this environment's own WKWebsiteDataStore
    var nickname: String
    var spec: DeviceSpec
    var osVersion: String
    var browser: BrowserProfile
    var customUserAgent: String
    var location: LocationConfig
    var locationEnabled: Bool
    var network: NetworkProfile
    var javaScriptEnabled: Bool
    var testingProfile: TestingProfile
    var orientation: Orientation
    var homeURL: String
    /// Optional network route for this device only (a proxy the user owns or may use).
    /// nil = the iPhone's own connection.
    var proxy: DeviceProxy? = nil
    /// Optional genuine remote browser for this device (real Chrome, or a real phone in a device cloud),
    /// driven over the standard WebDriver protocol. nil = only the built-in WebKit emulation.
    var realEngine: RealEngine? = nil
    /// Optional genuine Android phone or emulator for this device, where real apps run. It is
    /// remote-controlled through Appium (on the user's computer or a device service). nil = none.
    var phone: PhoneLink? = nil
    /// Global Privacy Control: tells websites "do not sell or share my data" (Sec-GPC: 1 and
    /// navigator.globalPrivacyControl). A privacy request, not a disguise. nil = off (older settings).
    var globalPrivacyControl: Bool? = nil
    var sendsGPC: Bool { globalPrivacyControl ?? false }
    /// Device identity simulation: the profile's user agent, screen, platform, language and time zone are
    /// shown to websites on the authorized list and to controlled test addresses. Off = the device always
    /// shows this iPhone's own WebKit identity (still at the profile's layout size). nil = on (older settings).
    var identitySimulation: Bool? = nil
    var identitySimulationOn: Bool { identitySimulation ?? true }

    /// Accept-Language value matching the simulated language, or nil to leave the system value.
    var acceptLanguage: String? {
        guard locationEnabled else { return nil }
        let lang = location.language.trimmingCharacters(in: .whitespaces)
        guard !lang.isEmpty else { return nil }
        let base = lang.split(separator: "-").first.map(String.init) ?? lang
        return base.lowercased() == lang.lowercased() ? lang : "\(lang),\(base);q=0.9"
    }

    var title: String { "Device \(id) · \(spec.manufacturer) \(spec.model)" }

    /// The device profile's own UA, without the DeviceLab tag. Sent only to a site whose owner has
    /// verified it and allowed it in their test policy (see DomainPolicy); everywhere else the tag is added.
    var profileUserAgent: String {
        browser == .custom && !customUserAgent.trimmingCharacters(in: .whitespaces).isEmpty
            ? customUserAgent
            : DeviceCatalog.userAgent(spec: spec, osVersion: osVersion, browser: browser)
    }

    /// The UA sent to websites, always ending with the DeviceLab test tag.
    var effectiveUserAgent: String {
        profileUserAgent + " " + DeviceCatalog.trafficTag(deviceID: id, model: "\(spec.manufacturer) \(spec.model)")
    }

    var osText: String { "\(spec.platform.rawValue) \(osVersion)" }

    /// Switches this device to another phone profile. The device number, storage, location and links stay.
    mutating func useProfile(_ newSpec: DeviceSpec) {
        let platformChanged = newSpec.platform != spec.platform
        spec = newSpec
        osVersion = DeviceCatalog.defaultOS(for: newSpec)
        if platformChanged || !DeviceCatalog.browsers(for: newSpec.platform).contains(browser) || browser != .custom {
            browser = DeviceCatalog.defaultBrowser(for: newSpec)
        }
    }

    var viewportSize: CGSize {
        let w = CGFloat(spec.cssViewportWidth), h = CGFloat(spec.cssViewportHeight)
        return orientation == .portrait ? CGSize(width: w, height: h) : CGSize(width: h, height: w)
    }

    static func makeDefaults() -> [EnvironmentConfig] {
        let locations = [0, 2, 4, 3, 7].map { LocationConfig.presets[$0] }
        return DeviceCatalog.specs.enumerated().map { index, spec in
            EnvironmentConfig(
                id: index + 1, storeID: UUID(), nickname: "",
                spec: spec, osVersion: DeviceCatalog.defaultOS(for: spec),
                browser: DeviceCatalog.defaultBrowser(for: spec), customUserAgent: "",
                location: locations[index], locationEnabled: true,
                network: .standard, javaScriptEnabled: true,
                testingProfile: .standard, orientation: .portrait,
                homeURL: "about:blank")
        }
    }
}

enum Actor: String, Codable { case user = "You", claude = "Claude", system = "System" }

struct AuditEntry: Codable, Identifiable, Hashable {
    var id = UUID()
    var date = Date()
    var actor: Actor
    var action: String
    var deviceID: Int?
    var detail: String
    var success: Bool
}

struct CommandRecord: Codable, Identifiable, Hashable {
    var id = UUID()
    var date = Date()
    var text: String
    var outcome: String
    var success: Bool
}

enum TestVerdict: String, Codable { case passed = "Passed", warning = "Warnings", failed = "Failed" }

struct TestIssue: Codable, Hashable {
    enum Severity: String, Codable { case error, warning, info }
    var severity: Severity
    var category: String
    var message: String
}

struct ResourceEntry: Codable, Hashable {
    var url: String
    var type: String
    var durationMs: Double
    var transferBytes: Double
}

struct DeviceTestResult: Codable, Identifiable, Hashable {
    var id = UUID()
    var deviceID: Int
    var deviceName: String
    var url: String
    var finalURL: String?
    var pageTitle: String?
    var httpStatus: Int?
    var verdict: TestVerdict
    var issues: [TestIssue]
    // Performance (from the Navigation Timing API inside the page).
    var ttfbMs: Double?
    var domContentLoadedMs: Double?
    var loadMs: Double?
    var transferKB: Double?
    var resourceCount: Int?
    // Responsiveness.
    var viewportWidth: Int?
    var documentWidth: Int?
    var documentHeight: Int?
    var hasViewportMeta: Bool?
    var smallTapTargets: Int?
    var smallTextElements: Int?
    // Forms / navigation / JS.
    var formCount: Int?
    var unlabeledInputs: Int?
    var linksChecked: Int?
    var brokenLinks: [String]
    var jsErrors: [String]
    var failedResources: Int?
    var slowestResources: [ResourceEntry]
    // Screenshots.
    var screenshotFile: String?
    var baselineDiffPercent: Double?
    var durationSeconds: Double
    var attempts: Int
    /// The same page in this device's genuine remote browser, when one is set up.
    var realEngine: RealEngineResult? = nil
}

/// What the device's real browser (remote, over WebDriver) reported for the tested page.
struct RealEngineResult: Codable, Hashable {
    var engine: String
    var title: String?
    var finalURL: String?
    var loadSeconds: Double?
    var viewportWidth: Int?
    var documentWidth: Int?
    var documentHeight: Int?
    var screenshotFile: String?
    /// Differences between the real browser and the built-in emulation of the same device.
    var differences: [String] = []
    var error: String?
}

struct TestRun: Codable, Identifiable, Hashable {
    var id = UUID()
    var date = Date()
    var kind: String          // "Compatibility" or "Session isolation"
    var url: String
    var requestedBy: Actor
    var results: [DeviceTestResult]
    var crossDeviceNotes: [String]
    var summary: String

    var failedCount: Int { results.filter { $0.verdict == .failed }.count }
    var passedCount: Int { results.filter { $0.verdict != .failed }.count }
}

struct ClaudePermissions: Codable, Hashable {
    var allowNavigation = true
    var allowConfiguration = true
    var allowTests = true
    var allowSessionControl = true
    var allowScreenshots = true
    /// Tap, type, open and close apps on linked Android phones. Optional so settings saved by an earlier
    /// version still load; nil means on.
    var allowPhoneControl: Bool? = nil
    var phoneControlAllowed: Bool {
        get { allowPhoneControl ?? true }
        set { allowPhoneControl = newValue }
    }
}

struct AppSettings: Codable, Hashable {
    var retentionDays: Int = 30          // 0 = keep until deleted
    var claudeModel: String = "claude-opus-5-5"
    var claudeEffort: String = "medium"
    var claudeConsentGiven = false
    var claudeConsentDate: Date?
    var permissions = ClaudePermissions()
    /// The DeviceLab Bridge on the user's computer (phones plugged into it). Optional so older data still loads.
    var bridge: BridgeLink? = nil
}

/// Everything DeviceLab persists, stored encrypted on disk by `SecureStore`.
struct AppData: Codable {
    var configs: [EnvironmentConfig] = EnvironmentConfig.makeDefaults()
    var testRuns: [TestRun] = []
    var audit: [AuditEntry] = []
    var commands: [CommandRecord] = []
    var authorizedDomains: [String] = []
    var settings = AppSettings()
    var claudeRequestCount = 0
    var claudeBytesSent = 0
    /// Remote browsers that are open right now. Kept so that a browser left running when the app was
    /// closed can be shut down the next time the app starts.
    var openRealSessions: [OpenRealSession]? = nil
    /// What site owners have proven and allowed, by authorized domain. Optional so older data still loads.
    var domainPolicies: [String: DomainPolicy]? = nil
    /// Android apps (package names) the user lets Claude tap and type in, besides Android's own screens.
    var phoneAppsForClaude: [String]? = nil
}

/// Proof that the user controls an authorized domain, and what its owner allows.
/// "Declared" = the user ticked "I own this or have permission". "Verified" = the site itself serves the
/// app's random token at /.well-known/devicelab-verification.txt, which only someone who controls the
/// site can do. Verification lasts 30 days, then must be repeated.
struct DomainPolicy: Codable, Hashable {
    var token: String = DomainPolicy.newToken()
    var verifiedAt: Date?
    /// Where the token was read (https://domain, or http://host:port for a computer on the local network).
    var verifiedVia: String?
    /// The owner's test policy, read from /.well-known/devicelab-policy.json (nil = none published).
    var policy: OwnerTestPolicy?
    /// The user's switch for owner-approved test mode on this domain.
    var ownerModeOn = false
    /// Optional header the owner's firewall uses to recognise test traffic (for example a skip rule).
    /// Stored encrypted with the rest of the app data, sent only to this domain, never shown to Claude.
    var ownerHeaderName: String?
    var ownerHeaderValue: String?

    static let validity: TimeInterval = 30 * 24 * 3600

    var isVerified: Bool {
        guard let verifiedAt else { return false }
        return Date().timeIntervalSince(verifiedAt) < Self.validity
    }
    var verificationLine: String { "devicelab-verification=\(token)" }
    var hasOwnerHeader: Bool { !(ownerHeaderName ?? "").isEmpty && !(ownerHeaderValue ?? "").isEmpty }
    /// Owner-approved test mode is on and still valid.
    var ownerModeActive: Bool { ownerModeOn && isVerified }
    /// The device's own user agent may be sent without the DeviceLab tag.
    var realisticUserAgentActive: Bool { ownerModeActive && policy?.allowRealisticUserAgent == true }

    static func newToken() -> String {
        (0..<24).map { _ in String("0123456789abcdef".randomElement()!) }.joined()
    }
}

/// A site owner's test policy, published by the owner on their own site.
struct OwnerTestPolicy: Codable, Hashable {
    /// The owner allows DeviceLab to send the device's own user agent without the test tag.
    var allowRealisticUserAgent = false
    /// Most automated page loads per minute the owner allows (nil = the app's default).
    var maxRequestsPerMinute: Int?
    /// Other hosts the owner's pages need (their own CDN, for example). Everything else from other
    /// sites is blocked in owner-approved test mode.
    var allowedThirdPartyHosts: [String] = []
    var contact: String?
}

/// One open remote browser: where it runs and its WebDriver session id. No user name or key.
struct OpenRealSession: Codable, Hashable {
    var hubURL: String
    var sessionID: String
}

extension String {
    /// A web address without the user name and password some addresses carry
    /// (https://user:secret@example.com/…). Used wherever an address is logged, stored in a report or sent to Claude.
    var withoutLogin: String {
        guard contains("@"), var parts = URLComponents(string: self), parts.user != nil || parts.password != nil else { return self }
        parts.user = nil
        parts.password = nil
        return parts.string ?? self
    }
}

/// Errors that the control layer reports back to the user and to Claude.
struct LabError: LocalizedError {
    var message: String
    var recoverable = false
    init(_ message: String, recoverable: Bool = false) { self.message = message; self.recoverable = recoverable }
    var errorDescription: String? { message }
}

/// A per-device proxy (HTTP CONNECT or SOCKS5), applied to that device's website data store.
struct DeviceProxy: Codable, Hashable {
    enum Kind: String, Codable, CaseIterable, Identifiable {
        case http = "HTTP CONNECT"
        case socks5 = "SOCKS5"
        var id: String { rawValue }
    }
    var kind: Kind = .http
    var host: String = ""
    var port: Int = 8080
    var username: String = ""
    var password: String = ""

    var isValid: Bool { !host.trimmingCharacters(in: .whitespaces).isEmpty && (1...65535).contains(port) && !host.contains(" ") }

    /// Shown in lists, audit logs, reports and to Claude. Never includes the user name or the password.
    var displayText: String {
        let scheme = kind == .http ? "http" : "socks5"
        return "\(scheme)://\(host):\(port)" + (username.isEmpty ? "" : " (with login)")
    }

    /// Parses "http://host:port" or "socks5://host:port" (credentials are not accepted here).
    static func parse(_ text: String) throws -> DeviceProxy {
        guard let c = URLComponents(string: text.trimmingCharacters(in: .whitespaces)), let scheme = c.scheme?.lowercased(),
              let host = c.host, !host.isEmpty, let port = c.port else {
            throw LabError("Proxy must look like http://host:port or socks5://host:port.")
        }
        guard c.user == nil, c.password == nil else {
            throw LabError("For safety, proxy user names and passwords can only be entered in the device settings screen.")
        }
        let kind: Kind
        switch scheme {
        case "http", "https": kind = .http
        case "socks5", "socks": kind = .socks5
        default: throw LabError("Unsupported proxy type \(scheme). Use http or socks5.")
        }
        let p = DeviceProxy(kind: kind, host: host, port: port)
        guard p.isValid else { throw LabError("Proxy port must be 1-65535.") }
        return p
    }
}

/// A genuine Android phone or emulator that runs real apps, remote-controlled through an Appium
/// server with its UiAutomator2 driver (on the user's computer, or a real-device service).
/// Each DeviceLab device can be linked to its own phone, so five devices can be five real phones.
struct PhoneLink: Codable, Hashable {
    /// Appium address, e.g. http://192.168.1.20:4723
    var appiumURL = ""
    /// Which phone, when the computer has several: its serial as `adb devices` lists it
    /// (for example emulator-5554 or R5CT20ABCDE). Empty = the only phone that is connected.
    var deviceSerial = ""
    var username = ""
    var accessKey = ""
    /// Set the phone's language and GPS position to this device's profile when connecting.
    var applyProfile = true
    /// SHA-256 fingerprint of the server's certificate (set when linked through an encrypted DeviceLab Bridge).
    var certificatePin: String? = nil

    private var asEngine: RealEngine { RealEngine(hubURL: appiumURL) }
    var url: URL? { asEngine.url }
    /// Scheme, host and port: a different value means a different machine.
    var origin: String? { asEngine.origin }
    var transportProblem: String? { asEngine.transportProblem }
    var isValid: Bool { url != nil && transportProblem == nil && deviceSerial.allSatisfy { $0.isLetter || $0.isNumber || "-_.:".contains($0) } }

    /// Shown in lists, logs and to Claude: never contains the user name or access key.
    var displayText: String {
        guard let u = url else { return "not set up" }
        let which = deviceSerial.isEmpty ? "" : " (\(deviceSerial))"
        return "Android phone via Appium at \(u.host ?? "")\(u.port.map { ":\($0)" } ?? "")\(which)"
    }
}

/// A genuine browser that runs outside this iPhone and is remote-controlled over the W3C WebDriver
/// protocol: ChromeDriver or Selenium Grid on a computer, Appium with an Android phone or emulator,
/// or a real-device cloud. It gives real engine results where iOS only allows WebKit.
struct RealEngine: Codable, Hashable {
    enum Kind: String, Codable, CaseIterable, Identifiable {
        case chromeProfile = "Chrome with this device's profile"
        case custom = "Real device or other browser (custom)"
        var id: String { rawValue }
    }
    var kind: Kind = .chromeProfile
    /// WebDriver address, e.g. http://192.168.1.20:9515 or https://hub.example.com/wd/hub
    var hubURL = ""
    var username = ""
    var accessKey = ""
    var headless = true
    /// JSON object with WebDriver capabilities, used when kind is .custom.
    var customCapabilities = ""
    /// SHA-256 fingerprint of the server's certificate (set when linked through an encrypted DeviceLab Bridge).
    var certificatePin: String? = nil

    var url: URL? {
        let text = hubURL.trimmingCharacters(in: .whitespacesAndNewlines)
        guard let u = URL(string: text), let scheme = u.scheme?.lowercased(), scheme == "http" || scheme == "https",
              let host = u.host, !host.isEmpty, u.user == nil, u.password == nil else { return nil }
        return u
    }

    var customCapabilitiesObject: [String: Any]? {
        guard let data = customCapabilities.data(using: .utf8),
              let object = try? JSONSerialization.jsonObject(with: data) as? [String: Any] else { return nil }
        return object
    }

    /// Scheme, host and port: a different value means a different machine.
    var origin: String? {
        guard let u = url else { return nil }
        return "\(u.scheme?.lowercased() ?? "")://\(u.host?.lowercased() ?? ""):\(u.port ?? (u.scheme?.lowercased() == "https" ? 443 : 80))"
    }

    /// iOS only lets an app use plain http:// for addresses on the local network (an IP address,
    /// a name ending in .local, or a bare computer name). Other names need https://.
    var transportProblem: String? {
        guard let u = url, u.scheme?.lowercased() == "http", let host = u.host?.lowercased() else { return nil }
        let parts = host.split(separator: ".")
        let isIPv4 = parts.count == 4 && parts.allSatisfy { Int($0) != nil }
        if isIPv4 || host.contains(":") || host.hasSuffix(".local") || !host.contains(".") { return nil }
        return "iOS only allows http:// for addresses on your own network. For \(host), use https:// or the computer's IP address (numbers like 192.168.1.20)."
    }

    var isValid: Bool { url != nil && transportProblem == nil && (kind == .chromeProfile || customCapabilitiesObject != nil) }

    /// Shown in lists, logs and to Claude: never contains the user name or access key.
    var displayText: String {
        guard let u = url else { return "not set up" }
        return "\(kind == .chromeProfile ? "Chrome" : "custom browser") at \(u.host ?? "")\(u.port.map { ":\($0)" } ?? "")"
    }

    /// Parses a WebDriver address given without credentials (used by Claude's tool).
    static func parseURL(_ text: String) throws -> String {
        let trimmed = text.trimmingCharacters(in: .whitespacesAndNewlines)
        guard let comps = URLComponents(string: trimmed), let scheme = comps.scheme?.lowercased(),
              scheme == "http" || scheme == "https", let host = comps.host, !host.isEmpty else {
            throw LabError("The real-browser address must look like http://host:port or https://host/path.")
        }
        guard comps.user == nil, comps.password == nil else {
            throw LabError("For safety, user names and access keys for a real-browser service can only be entered in the device settings screen.")
        }
        if let problem = RealEngine(hubURL: trimmed).transportProblem { throw LabError(problem) }
        return trimmed
    }
}
