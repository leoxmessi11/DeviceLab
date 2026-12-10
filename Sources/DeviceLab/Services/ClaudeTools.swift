import Foundation

/// JSON-safe optional (nil becomes JSON null).
func nn(_ value: Any?) -> Any { value ?? NSNull() }

struct ToolOutcome {
    var success: Bool
    var summary: String       // one line shown in the chat
    var json: String          // full result returned to Claude
}

/// The tools Claude can call. Each one is a real app operation; nothing here
/// fabricates results. Permission toggles in Settings can switch groups off.
@MainActor
final class ClaudeTools {
    unowned let app: AppState
    init(app: AppState) { self.app = app }

    private static func schema(_ properties: [String: Any], required: [String] = []) -> [String: Any] {
        ["type": "object", "properties": properties, "required": required, "additionalProperties": false]
    }
    private static let deviceIDs: [String: Any] = ["type": "array", "items": ["type": "integer", "minimum": 1, "maximum": 5] as [String: Any],
                                                   "description": "Device numbers 1-5. Empty or omitted means all five."]
    private static let deviceID: [String: Any] = ["type": "integer", "minimum": 1, "maximum": 5, "description": "Device number 1-5."]

    private static let configureProperties: [String: Any] = {
        var p: [String: Any] = [:]
        p["device_ids"] = deviceIDs
        p["location_preset"] = ["type": "string", "description": "City name from the preset list: " + LocationConfig.presets.map(\.city).joined(separator: ", ")] as [String: Any]
        for key in ["country", "region", "city", "os_version"] { p[key] = ["type": "string"] as [String: Any] }
        p["time_zone"] = ["type": "string", "description": "IANA time zone, e.g. Europe/Paris"] as [String: Any]
        p["language"] = ["type": "string", "description": "BCP-47 tag, e.g. fr-FR"] as [String: Any]
        p["latitude"] = ["type": "number"] as [String: Any]
        p["longitude"] = ["type": "number"] as [String: Any]
        p["location_enabled"] = ["type": "boolean"] as [String: Any]
        p["javascript_enabled"] = ["type": "boolean"] as [String: Any]
        p["network_profile"] = ["type": "string", "enum": NetworkProfile.allCases.map(\.rawValue)] as [String: Any]
        p["testing_profile"] = ["type": "string", "enum": TestingProfile.allCases.map(\.rawValue)] as [String: Any]
        p["orientation"] = ["type": "string", "enum": Orientation.allCases.map(\.rawValue)] as [String: Any]
        p["proxy"] = ["type": "string", "description": "Network route for these devices: http://host:port or socks5://host:port of a proxy the user owns or may use, or an empty string for the iPhone's own connection. Passwords are not accepted here; the user enters them in device settings."] as [String: Any]
        p["real_browser_url"] = ["type": "string", "description": "WebDriver address (http://host:port) of a ChromeDriver or Selenium service the user runs, to give these devices a genuine Chrome engine with the device's profile. Empty string removes it. User names and access keys are not accepted here; the user enters them in device settings."] as [String: Any]
        p["browser"] = ["type": "string", "enum": [BrowserProfile.safari.rawValue, BrowserProfile.chrome.rawValue, BrowserProfile.samsungInternet.rawValue]] as [String: Any]
        return p
    }()

    static let definitions: [[String: Any]] = [
        ["name": "list_devices",
         "description": "List all five device environments with model, screen, OS, browser, simulated location, network profile, live session status, open tabs and last activity.",
         "input_schema": schema([:])],
        ["name": "get_device_status",
         "description": "Detailed live status of one device: session state, each open tab's URL/title/HTTP status, recent JavaScript errors and recent activity.",
         "input_schema": schema(["device_id": deviceID], required: ["device_id"])],
        ["name": "open_device",
         "description": "Show a device's interactive screen to the user in the app (does not start its browser).",
         "input_schema": schema(["device_id": deviceID], required: ["device_id"])],
        ["name": "start_sessions",
         "description": "Start the browser session (launch the browser) on the given devices.",
         "input_schema": schema(["device_ids": deviceIDs])],
        ["name": "stop_sessions",
         "description": "Stop the browser session on the given devices (closes their tabs; website data is kept).",
         "input_schema": schema(["device_ids": deviceIDs])],
        ["name": "restart_sessions",
         "description": "Restart the browser session on the given devices (stop, then start again; website data is kept).",
         "input_schema": schema(["device_ids": deviceIDs])],
        ["name": "navigate",
         "description": "Open a URL in the active tab of the given devices and wait for it to load. Only works for authorized domains. Starts sessions if needed.",
         "input_schema": schema(["device_ids": deviceIDs, "url": ["type": "string"]], required: ["url"])],
        ["name": "browser_action",
         "description": "Browser control on one device: back, forward, reload, new_tab, close_tab, scroll_down, scroll_up, scroll_top, scroll_bottom.",
         "input_schema": schema(["device_id": deviceID,
                                 "action": ["type": "string", "enum": ["back", "forward", "reload", "new_tab", "close_tab", "scroll_down", "scroll_up", "scroll_top", "scroll_bottom"]] as [String: Any]],
                                required: ["device_id", "action"])],
        ["name": "configure_devices",
         "description": "Change test configuration of devices. Only the fields you pass change. Location fields set a SIMULATED location (what web pages see), never a real one. Running sessions restart to apply.",
         "input_schema": schema(configureProperties)],
        ["name": "take_screenshots",
         "description": "Save a screenshot of the active tab of each given device. Devices must have a running session.",
         "input_schema": schema(["device_ids": deviceIDs])],
        ["name": "run_compatibility_test",
         "description": "Run the full website test (loading, HTTP status, responsiveness, tap targets, text size, forms, same-site links, JavaScript errors, performance timing, resources, screenshot + comparison with previous run) on the given devices, then compare devices. Authorized domains only.",
         "input_schema": schema(["url": ["type": "string"], "device_ids": deviceIDs], required: ["url"])],
        ["name": "run_isolation_test",
         "description": "Verify that the five environments' cookie stores are isolated from each other.",
         "input_schema": schema([:])],
        ["name": "get_test_results",
         "description": "Return recent test runs with per-device results.",
         "input_schema": schema(["limit": ["type": "integer", "minimum": 1, "maximum": 10] as [String: Any]])],
        ["name": "generate_report",
         "description": "Create a Markdown report file from test runs (the latest run, or the last N runs) and show it in the Tests tab.",
         "input_schema": schema(["last_runs": ["type": "integer", "minimum": 1, "maximum": 20] as [String: Any]])],
        ["name": "real_browser",
         "description": "Control a device's genuine remote browser (real Chrome engine or a real phone, over WebDriver), which exists next to the built-in WebKit emulation. Actions: connect, disconnect, status, open (needs url, authorized domains only), back, forward, reload, screenshot. The device must have a real browser set up in its settings.",
         "input_schema": schema(["device_id": deviceID,
                                 "action": ["type": "string", "enum": ["connect", "disconnect", "status", "open", "back", "forward", "reload", "screenshot"]] as [String: Any],
                                 "url": ["type": "string"]], required: ["device_id", "action"])],
        ["name": "signal_report",
         "description": "Measure what a website can actually see from one device, next to the configured value: user agent, language, screen, pixel density (scripts and style sheets), engine, operating system, IP route. Each line says how it is transmitted and whether it matches, differs or is an iOS platform limitation. engine: built_in (WebKit on the iPhone) or real (the remote real browser).",
         "input_schema": schema(["device_id": deviceID, "engine": ["type": "string", "enum": ["built_in", "real"]] as [String: Any]], required: ["device_id"])],
        ["name": "list_authorized_domains",
         "description": "List the domains the user has confirmed they own or may test.",
         "input_schema": schema([:])],
    ]

    // MARK: Execution

    func execute(name: String, input: [String: Any]) async -> ToolOutcome {
        do {
            let (summary, payload) = try await run(name: name, input: input)
            app.log(.claude, name, summary)
            return ToolOutcome(success: true, summary: summary, json: ClaudeController.compactJSON(payload))
        } catch {
            let lab = error as? LabError
            let message = error.localizedDescription
            app.log(.claude, name, message, success: false)
            return ToolOutcome(success: false, summary: message,
                               json: ClaudeController.compactJSON(["error": message, "recoverable": lab?.recoverable ?? false] as [String: Any]))
        }
    }

    private func ids(_ input: [String: Any]) throws -> [Int] {
        let raw = (input["device_ids"] as? [Any])?.compactMap { ($0 as? NSNumber)?.intValue } ?? []
        let list = raw.isEmpty ? [1, 2, 3, 4, 5] : Array(Set(raw)).sorted()
        if let bad = list.first(where: { !(1...5).contains($0) }) { throw LabError("There is no device \(bad). Use 1-5.") }
        return list
    }

    private func id(_ input: [String: Any]) throws -> Int {
        guard let n = (input["device_id"] as? NSNumber)?.intValue, (1...5).contains(n) else { throw LabError("device_id must be 1-5.") }
        return n
    }

    private func require(_ allowed: Bool, _ what: String) throws {
        if !allowed { throw LabError("The user has turned off Claude's permission to \(what) (Privacy → Claude permissions).") }
    }

    private func status(_ r: DeviceRuntime) -> [String: Any] {
        let c = r.config
        return [
            "device_id": r.id, "name": c.title, "manufacturer": c.spec.manufacturer, "model": c.spec.model,
            "platform": c.spec.platform.rawValue, "os": c.osText, "browser": c.browser.rawValue,
            "screen": c.spec.resolutionText, "viewport": c.spec.viewportText, "orientation": c.orientation.rawValue,
            "simulated_location": c.locationEnabled ? "\(c.location.summary) (\(c.location.timeZoneID), \(c.location.language))" : "off",
            "network_profile": c.network.rawValue, "javascript": c.javaScriptEnabled, "testing_profile": c.testingProfile.rawValue,
            "network_route": c.proxy.map { "proxy \($0.displayText)" + (r.routeBlocked ? " (UNREACHABLE: traffic blocked)" : "") } ?? "direct (iPhone's own connection and IP)",
            "accept_language": c.acceptLanguage ?? "system default",
            "real_browser": c.realEngine.map { "\($0.displayText): \(r.real.state.rawValue)" + (r.real.isConnected ? " (\(r.real.engineSummary))" : "") } ?? "not set up",
            "session": r.status.rawValue, "open_tabs": r.tabs.count,
            "active_url": r.activeTab?.urlText ?? "",
            "last_activity": r.lastActivityText,
            "last_activity_at": r.lastActivity?.formatted(date: .omitted, time: .standard) ?? "never",
            "emulated": true,
            "engine_note": "The built-in browser is Apple WebKit with this device's profile. Only the real browser, when connected, is a genuine other engine.",
        ]
    }

    private func run(name: String, input: [String: Any]) async throws -> (String, Any) {
        let perms = app.data.settings.permissions
        switch name {
        case "list_devices":
            return ("Listed 5 devices (\(app.activeCount) active)", app.runtimes.map(status))

        case "get_device_status":
            let r = try app.requireRuntime(try id(input))
            var s = status(r)
            s["tabs"] = r.tabs.map { ["title": $0.title, "url": $0.urlText, "http_status": nn($0.lastHTTPStatus), "loading": $0.isLoading, "error": nn($0.lastError)] as [String: Any] }
            s["recent_js_errors"] = Array(r.consoleLog.suffix(10).map(\.text))
            s["recent_activity"] = Array(r.activity.prefix(10).map(\.text))
            return ("Status of device \(r.id): \(r.status.rawValue)", s)

        case "open_device":
            let n = try id(input)
            app.openDevice(n)
            return ("Showing device \(n)", ["shown": n])

        case "start_sessions":
            try require(perms.allowSessionControl, "control sessions")
            var out: [[String: Any]] = []
            for n in try ids(input) {
                do { try await app.startSession(n, actor: .claude); out.append(["device_id": n, "session": "Active"]) }
                catch { out.append(["device_id": n, "error": error.localizedDescription]) }
            }
            let ok = out.filter { $0["error"] == nil }.count
            return ("Started \(ok)/\(out.count) session(s)", out)

        case "stop_sessions":
            try require(perms.allowSessionControl, "control sessions")
            let list = try ids(input)
            for n in list { try app.stopSession(n, actor: .claude) }
            return ("Stopped \(list.count) session(s)", ["stopped": list])

        case "restart_sessions":
            try require(perms.allowSessionControl, "control sessions")
            var out: [[String: Any]] = []
            for n in try ids(input) {
                do { try await app.restartSession(n, actor: .claude); out.append(["device_id": n, "session": "Active (restarted)"]) }
                catch { out.append(["device_id": n, "error": error.localizedDescription]) }
            }
            let ok = out.filter { $0["error"] == nil }.count
            if ok == 0 { throw LabError("No session could be restarted.", recoverable: true) }
            return ("Restarted \(ok)/\(out.count) session(s)", out)

        case "navigate":
            try require(perms.allowNavigation, "navigate")
            let url = try app.tests.authorizedURL(input["url"] as? String ?? "")
            var out: [[String: Any]] = []
            await withTaskGroup(of: [String: Any].self) { group in
                for n in (try? ids(input)) ?? [] {
                    group.addTask { @MainActor in
                        do {
                            var outcome: LoadOutcome?
                            var tries = 0
                            while outcome == nil {
                                tries += 1
                                do { outcome = try await self.app.navigate(n, to: url, actor: .claude, wait: true) }
                                catch let e as LabError where e.recoverable && tries < 2 { continue }
                            }
                            return ["device_id": n, "loaded": true, "final_url": outcome?.finalURL ?? "", "title": outcome?.title ?? "",
                                    "http_status": nn(outcome?.httpStatus), "seconds": ((outcome?.seconds ?? 0) * 10).rounded() / 10, "attempts": tries]
                        } catch {
                            return ["device_id": n, "loaded": false, "error": error.localizedDescription]
                        }
                    }
                }
                for await row in group { out.append(row) }
            }
            out.sort { ($0["device_id"] as? Int ?? 0) < ($1["device_id"] as? Int ?? 0) }
            let ok = out.filter { $0["loaded"] as? Bool == true }.count
            if ok == 0 { throw LabError("The page did not load on any device: " + out.compactMap { $0["error"] as? String }.joined(separator: "; ")) }
            return ("Loaded \(url.host ?? "") on \(ok)/\(out.count) device(s)", out)

        case "browser_action":
            try require(perms.allowNavigation, "navigate")
            let r = try app.requireRuntime(try id(input))
            let action = input["action"] as? String ?? ""
            let tab = try await r.ensureTab()
            switch action {
            case "back": guard tab.canGoBack else { throw LabError("Nothing to go back to on device \(r.id).") }; tab.goBack()
            case "forward": guard tab.canGoForward else { throw LabError("Nothing to go forward to on device \(r.id).") }; tab.goForward()
            case "reload": tab.reload()
            case "new_tab": r.newTab()
            case "close_tab": r.closeTab(tab.id)
            case "scroll_down", "scroll_up", "scroll_top", "scroll_bottom":
                _ = try await tab.runJS(WebScripts.scroll(String(action.dropFirst("scroll_".count))))
            default: throw LabError("Unknown action \(action).")
            }
            try? await Task.sleep(nanoseconds: 700_000_000)
            app.log(.claude, "Browser \(action)", device: r.id, r.activeTab?.urlText ?? "")
            return ("Device \(r.id): \(action.replacingOccurrences(of: "_", with: " "))",
                    ["device_id": r.id, "action": action, "tabs": r.tabs.count, "active_url": r.activeTab?.urlText ?? ""] as [String: Any])

        case "configure_devices":
            try require(perms.allowConfiguration, "change device configuration")
            var changed: [String] = []
            for n in try ids(input) {
                guard var c = app.config(n) else { continue }
                var notes: [String] = []
                if let preset = input["location_preset"] as? String {
                    guard let p = LocationConfig.presets.first(where: { $0.city.lowercased() == preset.lowercased() }) else {
                        throw LabError("Unknown location preset \(preset). Use one of: " + LocationConfig.presets.map(\.city).joined(separator: ", "))
                    }
                    c.location = p; c.locationEnabled = true; notes.append("location \(p.city) (simulated)")
                }
                if let v = input["country"] as? String { c.location.country = v; notes.append("country \(v)") }
                if let v = input["region"] as? String { c.location.region = v; notes.append("region \(v)") }
                if let v = input["city"] as? String { c.location.city = v; notes.append("city \(v)") }
                if let v = input["time_zone"] as? String {
                    guard TimeZone(identifier: v) != nil else { throw LabError("\(v) is not a valid IANA time zone.") }
                    c.location.timeZoneID = v; notes.append("time zone \(v)")
                }
                if let v = input["language"] as? String { c.location.language = v; c.location.locale = v.replacingOccurrences(of: "-", with: "_"); notes.append("language \(v)") }
                if let v = (input["latitude"] as? NSNumber)?.doubleValue {
                    guard (-90...90).contains(v) else { throw LabError("Latitude must be between -90 and 90.") }
                    c.location.latitude = v; notes.append("latitude \(v)")
                }
                if let v = (input["longitude"] as? NSNumber)?.doubleValue {
                    guard (-180...180).contains(v) else { throw LabError("Longitude must be between -180 and 180.") }
                    c.location.longitude = v; notes.append("longitude \(v)")
                }
                if let v = input["location_enabled"] as? Bool { c.locationEnabled = v; notes.append("simulated location \(v ? "on" : "off")") }
                if let v = input["network_profile"] as? String, let p = NetworkProfile(rawValue: v) { c.network = p; notes.append("network \(v)") }
                if let v = input["javascript_enabled"] as? Bool { c.javaScriptEnabled = v; notes.append("JavaScript \(v ? "on" : "off")") }
                if let v = input["testing_profile"] as? String, let p = TestingProfile(rawValue: v) { c.testingProfile = p; notes.append("testing \(v)") }
                if let v = input["orientation"] as? String, let p = Orientation(rawValue: v) { c.orientation = p; notes.append(v.lowercased()) }
                if let v = input["os_version"] as? String { c.osVersion = v; notes.append("OS \(v)") }
                if let v = input["proxy"] as? String {
                    if v.trimmingCharacters(in: .whitespaces).isEmpty { c.proxy = nil; notes.append("network route direct") }
                    else { let p = try DeviceProxy.parse(v); c.proxy = p; notes.append("network route proxy \(p.displayText)") }
                }
                if let v = input["real_browser_url"] as? String {
                    if v.trimmingCharacters(in: .whitespaces).isEmpty { c.realEngine = nil; notes.append("real browser removed") }
                    else {
                        var engine = c.realEngine ?? RealEngine()
                        engine.hubURL = try RealEngine.parseURL(v)
                        c.realEngine = engine; notes.append("real browser \(engine.displayText)")
                    }
                }
                if let v = input["browser"] as? String, let b = BrowserProfile(rawValue: v) {
                    guard DeviceCatalog.browsers(for: c.spec.platform).contains(b) else { throw LabError("\(v) is not available on \(c.spec.platform.rawValue) devices.") }
                    c.browser = b; notes.append("browser \(v)")
                }
                guard !notes.isEmpty else { throw LabError("No configuration fields were given.") }
                await app.updateConfig(c, actor: .claude, summary: notes.joined(separator: ", "))
                changed.append("Device \(n): " + notes.joined(separator: ", "))
            }
            return ("Configured \(changed.count) device(s)", ["changed": changed, "note": "Locations are simulated inside the web pages (JavaScript and the language header). The IP address changes only if a proxy route is set. The built-in browser is always Apple WebKit; a genuine Chrome engine needs the real browser."] as [String: Any])

        case "take_screenshots":
            try require(perms.allowScreenshots, "take screenshots")
            var out: [[String: Any]] = []
            for n in try ids(input) {
                do { let url = try await app.screenshot(n, actor: .claude); out.append(["device_id": n, "file": url.lastPathComponent]) }
                catch { out.append(["device_id": n, "error": error.localizedDescription]) }
            }
            let ok = out.filter { $0["file"] != nil }.count
            if ok == 0 { throw LabError("No screenshots were taken: " + out.compactMap { $0["error"] as? String }.joined(separator: "; ")) }
            return ("Saved \(ok)/\(out.count) screenshot(s)", out)

        case "run_compatibility_test":
            try require(perms.allowTests, "run tests")
            let run = try await app.tests.runCompatibility(url: input["url"] as? String ?? "", deviceIDs: try ids(input), actor: .claude)
            return (run.summary, ReportBuilder.json(for: run))

        case "run_isolation_test":
            try require(perms.allowTests, "run tests")
            let run = await app.tests.runIsolation(actor: .claude)
            return (run.summary, ReportBuilder.json(for: run))

        case "get_test_results":
            let limit = (input["limit"] as? NSNumber)?.intValue ?? 3
            let runs = Array(app.data.testRuns.prefix(limit))
            return ("Read \(runs.count) test run(s)", runs.map { ReportBuilder.json(for: $0) })

        case "generate_report":
            let count = (input["last_runs"] as? NSNumber)?.intValue ?? 1
            let runs = Array(app.data.testRuns.prefix(count))
            guard !runs.isEmpty else { throw LabError("There are no test results yet. Run a test first.") }
            let url = try ReportBuilder.write(runs: runs, app: app)
            app.selectedTab = .tests
            return ("Report saved: \(url.lastPathComponent)", ["file": url.lastPathComponent, "runs": runs.count,
                                                              "preview": String(ReportBuilder.markdown(runs: runs, app: app).prefix(3000))] as [String: Any])

        case "real_browser":
            let r = try app.requireRuntime(try id(input))
            let action = input["action"] as? String ?? ""
            guard r.config.realEngine?.isValid == true else {
                throw LabError("Device \(r.id) has no real browser set up. The user can add one in the device settings (a ChromeDriver address on their computer, or a real-device service).")
            }
            func state() -> [String: Any] {
                ["device_id": r.id, "real_browser": r.config.realEngine?.displayText ?? "", "state": r.real.state.rawValue,
                 "engine": r.real.engineSummary, "url": r.real.urlText, "title": r.real.title,
                 "profile_settings_applied": r.real.applied, "not_applied": r.real.notApplied, "error": nn(r.real.lastError)]
            }
            switch action {
            case "status":
                return ("Real browser of device \(r.id): \(r.real.state.rawValue)", state())
            case "connect":
                try require(perms.allowSessionControl, "control sessions")
                try await app.connectReal(r.id, actor: .claude)
                return ("Real browser connected on device \(r.id): \(r.real.engineSummary)", state())
            case "disconnect":
                try require(perms.allowSessionControl, "control sessions")
                await app.disconnectReal(r.id, actor: .claude)
                return ("Real browser disconnected on device \(r.id)", state())
            case "open":
                try require(perms.allowNavigation, "navigate")
                let url = try app.tests.authorizedURL(input["url"] as? String ?? "")
                let load = try await app.navigateReal(r.id, to: url, actor: .claude)
                var out = state()
                out["seconds"] = (load.seconds * 10).rounded() / 10
                return ("Real browser of device \(r.id) loaded \(url.host ?? "")", out)
            case "back", "forward", "reload":
                try require(perms.allowNavigation, "navigate")
                if action == "back" { try await r.real.back() } else if action == "forward" { try await r.real.forward() } else { try await r.real.reload() }
                app.log(.claude, "Real browser \(action)", device: r.id, r.real.urlText)
                return ("Real browser of device \(r.id): \(action)", state())
            case "screenshot":
                try require(perms.allowScreenshots, "take screenshots")
                let file = try await app.screenshotReal(r.id, actor: .claude)
                var out = state()
                out["file"] = file.lastPathComponent
                return ("Saved a real-browser screenshot of device \(r.id)", out)
            default:
                throw LabError("Unknown action \(action).")
            }

        case "signal_report":
            let r = try app.requireRuntime(try id(input))
            let report: SignalReport
            if (input["engine"] as? String) == "real" { report = try await SignalAudit.real(r) } else { report = try await SignalAudit.builtIn(r) }
            return ("Device \(r.id) signals (\(report.engine)): \(report.limitations) platform limitation(s), \(report.differences) difference(s)", report.json)

        case "list_authorized_domains":
            return ("\(app.data.authorizedDomains.count) authorized domain(s)", ["domains": app.data.authorizedDomains])

        default:
            throw LabError("Unknown tool \(name).")
        }
    }
}
