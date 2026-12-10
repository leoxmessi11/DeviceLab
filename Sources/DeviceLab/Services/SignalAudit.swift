import Foundation
import UIKit

/// Builds the "What websites see" report from values measured inside the page, for the built-in
/// browser and for the real browser. The row logic itself is in SignalRows.swift.
@MainActor
enum SignalAudit {
    /// The language list WebKit sends for requests an app cannot touch, in Accept-Language form.
    static var systemAcceptLanguage: String {
        let first = Locale.preferredLanguages.first ?? "en-US"
        let base = first.split(separator: "-").first.map(String.init) ?? first
        return base.lowercased() == first.lowercased() ? first : "\(first),\(base);q=0.9"
    }

    /// Two names for the same time zone (for example Asia/Kolkata and Asia/Calcutta) count as equal.
    static func sameZone(_ a: String, _ b: String) -> Bool { SignalRows.sameZone(a, b) }

    /// The built-in browser: measured in the device's active tab.
    static func builtIn(_ runtime: DeviceRuntime) async throws -> SignalReport {
        let config = runtime.config
        guard runtime.isActive, let tab = runtime.activeTab else { throw LabError("Device \(config.id) has no active session. Start it first.") }
        guard config.javaScriptEnabled else { throw LabError("JavaScript is off for device \(config.id), so page values can't be measured. Turn it on in device settings.") }
        guard let data = try await tab.runJS(SignalProbe.script).data(using: .utf8),
              let s = try? JSONSerialization.jsonObject(with: data) as? [String: Any] else {
            throw LabError("The page did not return a signal report. Open a web page first.", recoverable: true)
        }
        var rows = SignalRows.common(config, s, real: false)
        if let language = config.acceptLanguage {
            rows.append(SignalRow(signal: "Language of page loads, links and script requests", channel: .request, configured: language, actual: language,
                                  status: .matches, note: "DeviceLab sets the Accept-Language header on these requests itself."))
            let system = systemAcceptLanguage
            rows.append(SignalRow(signal: "Language of images, style sheets and form posts", channel: .request, configured: language, actual: system,
                                  status: system == language ? .matches : .limitation,
                                  note: "iOS sends these with the iPhone's own language, and gives apps no way to change it per device. Use a real browser engine for the configured language on every request."))
        }
        let style = JSONValue.double(s["styleDensity"])
        let screenScale = Double(UIScreen.main.scale)
        rows.append(SignalRow(signal: "Pixel density for style sheets", channel: .style, configured: SignalRows.densityText(config.spec.devicePixelRatio), actual: SignalRows.densityText(style),
                              status: style == nil ? .info : (style == config.spec.devicePixelRatio ? .matches : .limitation),
                              note: "CSS rules such as @media (min-resolution) use this iPhone's real screen (\(SignalRows.densityText(screenScale))). iOS has no setting to change it."))
        let expected = SignalRows.expectedEngine(config), measured = SignalRows.measuredEngine(s)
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
        let browser = runtime.real
        let s = try await browser.signals()
        let rows = SignalRows.real(runtime.config, s, engineSummary: browser.engineSummary, platformName: browser.platformName)
        return SignalReport(engine: "Real browser: \(browser.engineSummary)", pageURL: browser.urlText, rows: rows)
    }
}
