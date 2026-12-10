import Foundation

// No screen code in this file: the Android lab check (Tests/AndroidLab) compiles it on Linux too.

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
    /// True when `actual` was read inside the page, the way a website reads it. False when a page cannot
    /// read the value at all and `actual` is what this iPhone or the browser service is known to do.
    var measured = true

    var json: [String: Any] {
        ["signal": signal, "channel": channel.rawValue, "configured": configured, "actual": actual, "status": status.rawValue,
         "measured_in_page": measured, "note": note]
    }
}

struct SignalReport {
    var engine: String          // "Built-in browser (Apple WebKit)" or the real browser's own description
    var pageURL: String
    var rows: [SignalRow]
    var limitations: Int { rows.filter { $0.status == .limitation }.count }
    var differences: Int { rows.filter { $0.status == .differs }.count }

    var json: [String: Any] {
        ["engine": engine, "page": pageURL, "matches": rows.filter { $0.status == .matches && $0.measured }.count,
         "platform_limitations": limitations, "differences": differences,
         "not_measurable_in_page": rows.filter { !$0.measured }.count, "signals": rows.map(\.json)]
    }
}

/// Builds report rows from values measured inside a page. Nothing here is copied from the
/// configuration into the "actual" column.
enum SignalRows {
    static func densityText(_ value: Double?) -> String {
        guard let value else { return "not measurable on this page" }
        return value == value.rounded() ? "\(Int(value))x" : "\(value)x"
    }

    static func sameLanguage(_ a: String, _ b: String) -> Bool {
        a.lowercased().replacingOccurrences(of: "_", with: "-") == b.lowercased().replacingOccurrences(of: "_", with: "-")
    }

    static func expectedEngine(_ config: EnvironmentConfig) -> String {
        if config.spec.platform == .iOS { return "Apple WebKit (every iPhone browser)" }
        return config.browser == .samsungInternet ? "Chromium Blink (Samsung Internet)" : "Chromium Blink (Chrome)"
    }

    /// Decided from engine features, not from the user agent or vendor (which a profile can change).
    static func measuredEngine(_ s: [String: Any]) -> String {
        if JSONValue.bool(s["webkitOnly"]) { return "Apple WebKit" }
        if JSONValue.bool(s["blinkOnly"]) { return "Chromium Blink" }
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
    static func common(_ config: EnvironmentConfig, _ s: [String: Any], real: Bool) -> [SignalRow] {
        var rows: [SignalRow] = []
        let ua = s["ua"] as? String ?? ""
        rows.append(SignalRow(signal: "User agent", channel: .request, configured: config.effectiveUserAgent, actual: ua,
                              status: ua == config.effectiveUserAgent ? .matches : .differs,
                              note: "Sent with every request and readable by scripts. Always ends with the DeviceLab test tag."))
        let size = config.viewportSize
        let screenText = "\(Int(JSONValue.double(s["screenW"]) ?? 0))×\(Int(JSONValue.double(s["screenH"]) ?? 0))"
        rows.append(SignalRow(signal: "Screen size", channel: .script, configured: "\(Int(size.width))×\(Int(size.height))", actual: screenText,
                              status: screenText == "\(Int(size.width))×\(Int(size.height))" ? .matches : .differs, note: "screen.width and screen.height."))
        let inner = Int(JSONValue.double(s["innerW"]) ?? 0)
        rows.append(SignalRow(signal: "Page width", channel: .script, configured: "\(Int(size.width))", actual: "\(inner)",
                              status: inner == Int(size.width) ? .matches : .differs, note: "window.innerWidth, used by responsive layouts."))
        let dpr = JSONValue.double(s["dpr"])
        rows.append(SignalRow(signal: "Pixel density for scripts", channel: .script, configured: densityText(config.spec.devicePixelRatio), actual: densityText(dpr),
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
        let webdriver = JSONValue.bool(s["webdriver"]), flag = JSONValue.bool(s["deviceLabFlag"])
        rows.append(SignalRow(signal: "Automation is declared", channel: .script, configured: "always declared",
                              actual: [ua.contains("DeviceLab-Test") ? "test tag in user agent" : nil, flag ? "window.__deviceLab" : nil,
                                       webdriver ? "navigator.webdriver" : nil].compactMap { $0 }.joined(separator: ", "),
                              status: ua.contains("DeviceLab-Test") || flag || webdriver ? .matches : .differs,
                              note: "Websites can always tell this is test traffic. DeviceLab never hides it."))
        return rows
    }

    /// The real browser's report rows. `engineSummary` and `platformName` are what the browser service reported.
    static func real(_ config: EnvironmentConfig, _ s: [String: Any], engineSummary: String, platformName: String) -> [SignalRow] {
        let profile = config.realEngine?.kind == .chromeProfile
        var rows = common(config, s, real: true)
        if !profile {
            // A real device has its own screen and user agent: show them as facts, not as mismatches.
            let ua = s["ua"] as? String ?? ""
            rows = rows.map { row in
                var row = row
                if row.signal == "User agent" {
                    row.configured = "the device's own user agent, plus the DeviceLab test tag"
                    row.status = ua.contains("DeviceLab-Test") ? .matches : .info
                    row.note = ua.contains("DeviceLab-Test") ? "The real device's own user agent. DeviceLab only added its test tag at the end."
                        : "The real device's own user agent. This browser service does not allow adding the test tag; the browser still declares automation (see below)."
                } else if row.status == .differs && row.signal != "Automation is declared" {
                    row.status = .info
                    row.note += " This is the real device's own value."
                }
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
        let style = JSONValue.double(s["styleDensity"])
        rows.append(SignalRow(signal: "Pixel density for style sheets", channel: .style, configured: densityText(config.spec.devicePixelRatio), actual: densityText(style),
                              status: style == nil ? .info : (style == config.spec.devicePixelRatio ? .matches : (profile ? .differs : .info)),
                              note: "Measured with a real @media (min-resolution) rule in the page."))
        let expected = expectedEngine(config), measured = measuredEngine(s)
        rows.append(SignalRow(signal: "Browser engine", channel: .script, configured: expected, actual: "\(measured) (\(engineSummary))",
                              status: expected.contains(measured) ? .matches : .differs,
                              note: expected.contains(measured) ? "Genuine engine: these are the browser's own signals, not imitations."
                                    : "This profile's real browser uses a different engine than the connected browser."))
        let genuineSystem = (config.spec.platform == .android && platformName.contains("android")) || (config.spec.platform == .iOS && platformName.contains("ios"))
        rows.append(SignalRow(signal: "Operating system", channel: .script, configured: config.osText, actual: platformName.isEmpty ? "not reported" : platformName,
                              status: genuineSystem ? .matches : .differs,
                              note: (genuineSystem ? "A genuine \(config.spec.platform.rawValue) system."
                                    : "Chrome's phone mode on a computer is a real Chrome engine, but not a real phone. For a genuine \(config.spec.platform.rawValue) system, connect a real device or a device cloud.")
                                    + " This is what the browser service reports about its own machine.", measured: false))
        rows.append(SignalRow(signal: "IP address", channel: .network, configured: "the real browser's own network",
                              actual: "the network of \(config.realEngine?.url?.host ?? "the remote machine")", status: .info,
                              note: "The real browser runs on another machine, so websites see that machine's address. A page cannot read its own IP address.", measured: false))
        return rows
    }
}
