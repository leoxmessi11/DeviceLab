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
