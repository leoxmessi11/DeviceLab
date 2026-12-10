import Foundation
import UIKit

/// One line of the "What websites see" report: the configured value next to the value
/// that was measured in the page, and how that value reaches a website.
struct SignalRow: Identifiable, Hashable {
    enum Channel: String {
        case request = "Sent with requests"
        case script = "Read by page scripts"
        case style = "Seen by style sheets"
        case network = "Network"
        case local = "Stays on this iPhone"
    }
    enum Status: String {
        case matches = "Matches"
        case limitation = "Platform limitation"
        case differs = "Differs"
        case info = "Info"
    }
    var id: String { signal }
    var signal: String
    var channel: Channel
    var configured: String
    var actual: String
    var status: Status
    var note: String

    var json: [String: Any] {
        ["signal": signal, "channel": channel.rawValue, "configured": configured, "actual": actual, "status": status.rawValue, "note": note]
    }
}

struct SignalReport {
    var engine: String          // "Built-in browser (Apple WebKit)" or the real browser's own description
    var pageURL: String
    var rows: [SignalRow]
    var limitations: Int { rows.filter { $0.status == .limitation }.count }
    var differences: Int { rows.filter { $0.status == .differs }.count }

    var json: [String: Any] {
        ["engine": engine, "page": pageURL, "matches": rows.filter { $0.status == .matches }.count,
         "platform_limitations": limitations, "differences": differences, "signals": rows.map(\.json)]
    }
}

/// Builds the report from values measured inside the page. Nothing here is copied from the
/// configuration into the "actual" column.
@MainActor
enum SignalAudit {
    private static func number(_ value: Any?) -> Double? { (value as? NSNumber)?.doubleValue }
    private static func text(_ value: Double?) -> String {
        guard let value else { return "not measurable on this page" }
        return value == value.rounded() ? "\(Int(value))x" : "\(value)x"
    }
    private static func sameLanguage(_ a: String, _ b: String) -> Bool {
        a.lowercased().replacingOccurrences(of: "_", with: "-") == b.lowercased().replacingOccurrences(of: "_", with: "-")
    }
    /// The language list WebKit sends for requests an app cannot touch, in Accept-Language form.
    static var systemAcceptLanguage: String {
        let first = Locale.preferredLanguages.first ?? "en-US"
        let base = first.split(separator: "-").first.map(String.init) ?? first
        return base.lowercased() == first.lowercased() ? first : "\(first),\(base);q=0.9"
    }

    private static func expectedEngine(_ config: EnvironmentConfig) -> String {
        if config.spec.platform == .iOS { return "Apple WebKit (every iPhone browser)" }
        return config.browser == .samsungInternet ? "Chromium Blink (Samsung Internet)" : "Chromium Blink (Chrome)"
    }

    /// Decided from engine features, not from the user agent or vendor (which a profile can change).
    private static func measuredEngine(_ s: [String: Any]) -> String {
        if s["webkitOnly"] as? Bool == true { return "Apple WebKit" }
        if s["blinkOnly"] as? Bool == true { return "Chromium Blink" }
        return "Other (\(s["vendor"] as? String ?? "unknown vendor"))"
    }

    /// Two names for the same time zone (for example Asia/Kolkata and Asia/Calcutta) count as equal.
    static func sameZone(_ a: String, _ b: String) -> Bool {
        if a == b { return true }
        guard let x = TimeZone(identifier: a), let y = TimeZone(identifier: b) else { return false }
        let now = Date(), later = Date().addingTimeInterval(182 * 86_400)
        return x.secondsFromGMT(for: now) == y.secondsFromGMT(for: now) && x.secondsFromGMT(for: later) == y.secondsFromGMT(for: later)
            && a.split(separator: "/").first == b.split(separator: "/").first
    }

    /// Rows shared by both engines, from one probe result.
    private static func commonRows(_ config: EnvironmentConfig, _ s: [String: Any], real: Bool) -> [SignalRow] {
        var rows: [SignalRow] = []
        let ua = s["ua"] as? String ?? ""
        rows.append(SignalRow(signal: "User agent", channel: .request, configured: config.effectiveUserAgent, actual: ua,
                              status: ua == config.effectiveUserAgent ? .matches : .differs,
                              note: "Sent with every request and readable by scripts. Always ends with the DeviceLab test tag."))
        let size = config.viewportSize
        let screenText = "\(Int(number(s["screenW"]) ?? 0))×\(Int(number(s["screenH"]) ?? 0))"
        rows.append(SignalRow(signal: "Screen size", channel: .script, configured: "\(Int(size.width))×\(Int(size.height))", actual: screenText,
                              status: screenText == "\(Int(size.width))×\(Int(size.height))" ? .matches : .differs, note: "screen.width and screen.height."))
        let inner = Int(number(s["innerW"]) ?? 0)
        rows.append(SignalRow(signal: "Page width", channel: .script, configured: "\(Int(size.width))", actual: "\(inner)",
                              status: inner == Int(size.width) ? .matches : .differs, note: "window.innerWidth, used by responsive layouts."))
        let dpr = number(s["dpr"])
        rows.append(SignalRow(signal: "Pixel density for scripts", channel: .script, configured: text(config.spec.devicePixelRatio), actual: text(dpr),
                              status: dpr == config.spec.devicePixelRatio ? .matches : .differs, note: "window.devicePixelRatio and matchMedia()."))
        if config.locationEnabled {
            let language = s["language"] as? String ?? ""
            rows.append(SignalRow(signal: "Language for scripts", channel: .script, configured: config.location.language, actual: language,
                                  status: sameLanguage(language, config.location.language) ? .matches : .differs, note: "navigator.language."))
            let zone = s["timeZone"] as? String ?? ""
            rows.append(SignalRow(signal: "Time zone", channel: .script, configured: config.location.timeZoneID, actual: zone,
                                  status: sameZone(zone, config.location.timeZoneID) ? .matches : .differs, note: "Simulated. Pages read it from the date functions."))
        }
        let gpu = s["gpu"] as? String ?? ""
        rows.append(SignalRow(signal: "Graphics chip (WebGL)", channel: .script, configured: "not configurable", actual: gpu.isEmpty ? "not reported" : gpu,
                              status: .info, note: real ? "The real hardware of the machine the browser runs on." : "The real hardware of this iPhone. DeviceLab does not fake it."))
        let webdriver = s["webdriver"] as? Bool == true, flag = s["deviceLabFlag"] as? Bool == true
        rows.append(SignalRow(signal: "Automation is declared", channel: .script, configured: "always declared",
                              actual: [ua.contains("DeviceLab-Test") ? "test tag in user agent" : nil, flag ? "window.__deviceLab" : nil,
                                       webdriver ? "navigator.webdriver" : nil].compactMap { $0 }.joined(separator: ", "),
                              status: ua.contains("DeviceLab-Test") || flag || webdriver ? .matches : .differs,
                              note: "Websites can always tell this is test traffic. DeviceLab never hides it."))
        return rows
    }

    /// The built-in browser: measured in the device's active tab.
    static func builtIn(_ runtime: DeviceRuntime) async throws -> SignalReport {
        let config = runtime.config
        guard runtime.isActive, let tab = runtime.activeTab else { throw LabError("Device \(config.id) has no active session. Start it first.") }
        guard config.javaScriptEnabled else { throw LabError("JavaScript is off for device \(config.id), so page values can't be measured. Turn it on in device settings.") }
        guard let data = try await tab.runJS(SignalProbe.script).data(using: .utf8),
              let s = try? JSONSerialization.jsonObject(with: data) as? [String: Any] else {
            throw LabError("The page did not return a signal report. Open a web page first.", recoverable: true)
        }
        var rows = commonRows(config, s, real: false)
        if let language = config.acceptLanguage {
            rows.append(SignalRow(signal: "Language of page loads, links and script requests", channel: .request, configured: language, actual: language,
                                  status: .matches, note: "DeviceLab sets the Accept-Language header on these requests itself."))
            let system = systemAcceptLanguage
            rows.append(SignalRow(signal: "Language of images, style sheets and form posts", channel: .request, configured: language, actual: system,
                                  status: system == language ? .matches : .limitation,
                                  note: "iOS sends these with the iPhone's own language, and gives apps no way to change it per device. Use a real browser engine for the configured language on every request."))
        }
        let style = number(s["styleDensity"])
        let screenScale = Double(UIScreen.main.scale)
        rows.append(SignalRow(signal: "Pixel density for style sheets", channel: .style, configured: text(config.spec.devicePixelRatio), actual: text(style),
                              status: style == nil ? .info : (style == config.spec.devicePixelRatio ? .matches : .limitation),
                              note: "CSS rules such as @media (min-resolution) use this iPhone's real screen (\(text(screenScale))). iOS has no setting to change it."))
        let expected = expectedEngine(config), measured = measuredEngine(s)
        rows.append(SignalRow(signal: "Browser engine", channel: .script, configured: expected, actual: measured,
                              status: expected.contains(measured) ? .matches : .limitation,
                              note: "Apple requires every iPhone app to use WebKit. DeviceLab does not fake Chrome's signals. Use a real browser engine for genuine Chrome results."))
        rows.append(SignalRow(signal: "Operating system", channel: .script, configured: config.osText, actual: "iOS \(UIDevice.current.systemVersion) (this iPhone)",
                              status: config.spec.platform == .iOS ? .info : .limitation,
                              note: "Only the user agent and navigator.platform show the profile's system. The page really runs on this iPhone."))
        rows.append(SignalRow(signal: "IP address", channel: .network, configured: config.proxy.map { "proxy \($0.displayText)" } ?? "iPhone's own connection",
                              actual: runtime.routeBlocked ? "blocked (proxy unreachable)" : (config.proxy.map { "sent through \($0.displayText)" } ?? "iPhone's own IP address"),
                              status: .info, note: "Websites see the proxy's address when a route is set. Only the website or proxy knows the exact public address."))
        rows.append(SignalRow(signal: "Nickname, history, screenshots, test results", channel: .local, configured: "private", actual: "never sent",
                              status: .matches, note: "Stored encrypted on this iPhone only."))
        return SignalReport(engine: "Built-in browser (Apple WebKit on this iPhone)", pageURL: tab.urlText, rows: rows)
    }

    /// The real browser: measured over WebDriver in the remote browser's current page.
    static func real(_ runtime: DeviceRuntime) async throws -> SignalReport {
        let config = runtime.config
        let browser = runtime.real
        let s = try await browser.signals()
        let profile = config.realEngine?.kind == .chromeProfile
        var rows = commonRows(config, s, real: true)
        if !profile {
            // A real device has its own screen and user agent: show them as facts, not as mismatches.
            rows = rows.map { row in
                var row = row
                if row.status == .differs && row.signal != "Automation is declared" { row.status = .info; row.note += " This is the real device's own value." }
                return row
            }
        }
        if let language = config.acceptLanguage {
            let list = (s["languages"] as? String ?? "").split(separator: ",").map(String.init)
            let first = list.first ?? ""
            rows.append(SignalRow(signal: "Language of every request (pages, images, style sheets, forms)", channel: .request, configured: language,
                                  actual: list.joined(separator: ","), status: sameLanguage(first, config.location.language) ? .matches : (profile ? .differs : .info),
                                  note: "A real browser sends its language list with every request it makes."))
        }
        let style = number(s["styleDensity"])
        rows.append(SignalRow(signal: "Pixel density for style sheets", channel: .style, configured: text(config.spec.devicePixelRatio), actual: text(style),
                              status: style == nil ? .info : (style == config.spec.devicePixelRatio ? .matches : (profile ? .differs : .info)),
                              note: "Measured with a real @media (min-resolution) rule in the page."))
        let expected = expectedEngine(config), measured = measuredEngine(s)
        rows.append(SignalRow(signal: "Browser engine", channel: .script, configured: expected, actual: "\(measured) (\(browser.engineSummary))",
                              status: expected.contains(measured) ? .matches : .differs,
                              note: expected.contains(measured) ? "Genuine engine: these are the browser's own signals, not imitations."
                                    : "This profile's real browser uses a different engine than the connected browser."))
        let platform = browser.platformName
        let genuineSystem = (config.spec.platform == .android && platform.contains("android")) || (config.spec.platform == .iOS && platform.contains("ios"))
        rows.append(SignalRow(signal: "Operating system", channel: .script, configured: config.osText, actual: platform.isEmpty ? "not reported" : platform,
                              status: genuineSystem ? .matches : .differs,
                              note: genuineSystem ? "A genuine \(config.spec.platform.rawValue) system."
                                    : "Chrome's phone mode on a computer is a real Chrome engine, but not a real phone. For a genuine \(config.spec.platform.rawValue) system, connect a real device or a device cloud."))
        rows.append(SignalRow(signal: "IP address", channel: .network, configured: "the real browser's own network",
                              actual: "the network of \(config.realEngine?.url?.host ?? "the remote machine")", status: .info,
                              note: "The real browser runs on another machine, so websites see that machine's address."))
        return SignalReport(engine: "Real browser: \(browser.engineSummary)", pageURL: browser.urlText, rows: rows)
    }
}
