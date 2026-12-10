import Foundation
import CoreGraphics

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

    /// Accept-Language value matching the simulated language, or nil to leave the system value.
    var acceptLanguage: String? {
        guard locationEnabled else { return nil }
        let lang = location.language.trimmingCharacters(in: .whitespaces)
        guard !lang.isEmpty else { return nil }
        let base = lang.split(separator: "-").first.map(String.init) ?? lang
        return base.lowercased() == lang.lowercased() ? lang : "\(lang),\(base);q=0.9"
    }

    var title: String { "Device \(id) · \(spec.manufacturer) \(spec.model)" }

    /// The UA sent to websites, always ending with the DeviceLab test tag.
    var effectiveUserAgent: String {
        let base = browser == .custom && !customUserAgent.trimmingCharacters(in: .whitespaces).isEmpty
            ? customUserAgent
            : DeviceCatalog.userAgent(spec: spec, osVersion: osVersion, browser: browser)
        return base + " " + DeviceCatalog.trafficTag(deviceID: id, model: "\(spec.manufacturer) \(spec.model)")
    }

    var osText: String { "\(spec.platform.rawValue) \(osVersion)" }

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
}

struct AppSettings: Codable, Hashable {
    var retentionDays: Int = 30          // 0 = keep until deleted
    var claudeModel: String = "claude-opus-5-5"
    var claudeEffort: String = "medium"
    var claudeConsentGiven = false
    var claudeConsentDate: Date?
    var permissions = ClaudePermissions()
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

    /// Shown in lists and audit logs. Never includes the password.
    var displayText: String {
        let scheme = kind == .http ? "http" : "socks5"
        return "\(scheme)://\(username.isEmpty ? "" : username + "@")\(host):\(port)"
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
