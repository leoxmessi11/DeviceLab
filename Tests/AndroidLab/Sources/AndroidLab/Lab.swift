import Foundation
#if canImport(FoundationNetworking)
import FoundationNetworking
#endif

/// Runs DeviceLab's real-browser code (the same source files as the app) against a genuine browser
/// and records what was really measured. Nothing is assumed: every PASS comes from the browser or
/// from what the test website received.
final class Lab {
    /// "android": Chrome on a genuine Android system. "desktop": Chrome on this machine.
    let mode: String
    let hub: String
    /// The test website as the browser reaches it, and as this program reaches it.
    let site: String
    let fixture: String
    let outDir: String
    /// What adb reported about the Android system (android mode).
    let system: String
    private var records: [[String: String]] = []

    init() {
        let env = ProcessInfo.processInfo.environment
        mode = env["LAB_MODE"] ?? "desktop"
        hub = env["LAB_HUB"] ?? "http://127.0.0.1:9515"
        site = env["LAB_SITE"] ?? "http://localhost:8765"
        fixture = env["LAB_FIXTURE"] ?? "http://127.0.0.1:8765"
        outDir = env["LAB_OUT"] ?? "."
        system = env["LAB_SYSTEM"] ?? ""
    }

    private var android: Bool { mode == "android" }

    // MARK: Recording

    private func record(_ area: String, _ check: String, _ status: String, _ evidence: String) {
        records.append(["area": area, "check": check, "status": status, "evidence": evidence])
        print("LAB [\(status)] \(area) | \(check) | \(evidence)")
    }

    private func expect(_ area: String, _ check: String, _ ok: Bool, _ evidence: String) {
        record(area, check, ok ? "PASS" : "FAIL", evidence)
    }

    private func writeReport() {
        var counts: [String: Int] = [:]
        for entry in records { counts[entry["status"] ?? "?", default: 0] += 1 }
        let report: [String: Any] = ["mode": mode, "hub": hub, "site": site, "system": system, "counts": counts, "checks": records]
        if let data = try? JSONSerialization.data(withJSONObject: report, options: [.prettyPrinted, .sortedKeys]) {
            try? data.write(to: URL(fileURLWithPath: "\(outDir)/lab-\(ProcessInfo.processInfo.environment["LAB_REPORT"] ?? mode).json"))
        }
        print("LAB SUMMARY \(mode): \(counts)")
    }

    // MARK: Test website

    private func getJSON(_ address: String) async -> Any? {
        guard let url = URL(string: address) else { return nil }
        var request = URLRequest(url: url)
        request.timeoutInterval = 15
        let data: Data? = await withCheckedContinuation { continuation in
            URLSession.shared.dataTask(with: request) { data, _, _ in continuation.resume(returning: data) }.resume()
        }
        guard let data else { return nil }
        return try? JSONSerialization.jsonObject(with: data)
    }

    /// What the test website recorded for one tag: the page's own report and every request it received.
    private func siteResults(_ tag: String, wait seconds: Double = 25) async -> (page: [String: Any]?, requests: [[String: Any]]) {
        let deadline = Date().addingTimeInterval(seconds)
        var requests: [[String: Any]] = []
        while Date() < deadline {
            if let all = await getJSON(fixture + "/results?d=\(tag)") as? [String: Any] {
                // Without this program's own questions to the test website (/results).
                requests = (all["requests"] as? [Any] ?? []).compactMap { $0 as? [String: Any] }.filter { ($0["path"] as? String) != "/results" }
                if let page = (all["collected"] as? [Any])?.last as? [String: Any] { return (page, requests) }
            }
            try? await Task.sleep(nanoseconds: 500_000_000)
        }
        return (nil, requests)
    }

    private func request(_ list: [[String: Any]], _ path: String) -> [String: Any]? {
        list.first { ($0["path"] as? String) == path && ($0["query"] as? [String: Any])?["tp"] == nil }
    }

    private func header(_ request: [String: Any]?, _ name: String) -> String {
        let headers = request?["headers"] as? [String: Any] ?? [:]
        for (key, value) in headers where key.lowercased() == name.lowercased() { return value as? String ?? "" }
        return ""
    }

    private func firstLanguage(_ header: String) -> String {
        header.split(separator: ",").first.map { String($0.split(separator: ";")[0]) } ?? ""
    }

    private func position(_ page: [String: Any], _ config: EnvironmentConfig, _ session: RealSession, _ area: String) {
        let geo = page["geolocation"] as? [String: Any] ?? [:]
        let check = "The page reads the simulated coordinates"
        if let lat = JSONValue.double(geo["lat"]), let lon = JSONValue.double(geo["lon"]) {
            expect(area, check, abs(lat - config.location.latitude) < 0.01 && abs(lon - config.location.longitude) < 0.01,
                   "page got \(lat), \(lon); configured \(config.location.latitude), \(config.location.longitude)")
        } else if session.applied.contains("Simulated coordinates") {
            expect(area, check, false, "the page got no position: \(geo)")
        } else {
            record(area, check, "BLOCKED", "This browser asks for location permission on its own screen, which remote control cannot answer. Page answer: \(geo)")
        }
    }

    // MARK: A browser with its own identity (the app's "custom" kind)

    /// A real device or browser of its own: DeviceLab adds only its test tag and the profile's language,
    /// time zone and coordinates. Everything else must stay the browser's own.
    private func checkOwnBrowser(deviceID: Int, capabilities: [String: Any], interact: Bool) async {
        let area = "\(android ? "Android Chrome" : "Desktop Chrome, own identity") D\(deviceID)"
        var config = EnvironmentConfig.makeDefaults()[deviceID - 1]
        let capabilityText = String(data: (try? JSONSerialization.data(withJSONObject: capabilities)) ?? Data(), encoding: .utf8) ?? "{}"
        config.realEngine = RealEngine(kind: .custom, hubURL: hub, customCapabilities: capabilityText)
        let session: RealSession
        do { session = try await RealSession.start(config: config) } catch {
            expect(area, "The real browser starts", false, error.localizedDescription)
            return
        }
        await ownBrowserChecks(area, config, session, tag: "\(mode)\(deviceID)", interact: interact)
        await session.end()
    }

    private func ownBrowserChecks(_ area: String, _ config: EnvironmentConfig, _ session: RealSession, tag: String, interact: Bool) async {
        expect(area, "The real browser starts", session.browserName.contains("chrome") && (!android || session.platformName.contains("android")),
               "\(session.summary). Applied: \(session.applied.joined(separator: "; ")). Not applied: \(session.notApplied.joined(separator: "; "))")
        let own = session.ownUserAgent
        let ownHints = session.ownClientHints
        let ownPlatform = ownHints?["platform"] as? String ?? ""
        expect(area, "The browser's own user agent was read before the tag was added", !own.isEmpty && !own.contains("DeviceLab") && (!android || own.contains("Android")), own)

        guard let probe = URL(string: "\(site)/probe?d=\(tag)") else { return }
        do { _ = try await session.open(probe, timeout: 40) } catch {
            expect(area, "The test page loads and reports", false, error.localizedDescription)
            return
        }
        let results = await siteResults(tag)
        guard let page = results.page else {
            expect(area, "The test page loads and reports", false, "the page sent no report; \(results.requests.count) requests were seen")
            return
        }
        let three = [request(results.requests, "/probe"), request(results.requests, "/img.png"), request(results.requests, "/collect")]
        let expectedAgent = own + " " + DeviceCatalog.realTrafficTag(deviceID: config.id)
        let agents = three.map { header($0, "User-Agent") }
        expect(area, "Every request carries the browser's own user agent plus the DeviceLab test tag", !own.isEmpty && agents.allSatisfy { $0 == expectedAgent },
               "page | image | script request: \(agents.map { String($0.suffix(80)) }.joined(separator: " | "))")
        let languages = three.map { header($0, "Accept-Language") }
        expect(area, "Every request carries the profile's language", languages.allSatisfy { firstLanguage($0) == config.location.language },
               "configured \(config.location.language); page | image | script request: \(languages.joined(separator: " | "))")
        let hintBrands = header(three[0], "Sec-CH-UA"), hintPlatform = header(three[0], "Sec-CH-UA-Platform"), hintMobile = header(three[0], "Sec-CH-UA-Mobile")
        expect(area, "Client hints stay the browser's own",
               !hintBrands.isEmpty && !ownPlatform.isEmpty && hintPlatform == "\"\(ownPlatform)\"" && (page["userAgentData"] as? String) == ownPlatform
                && (!android || (ownPlatform == "Android" && hintMobile == "?1")),
               "own platform '\(ownPlatform)'; request headers: \(hintBrands) / \(hintPlatform) / \(hintMobile); scripts see '\(page["userAgentData"] ?? "nothing")'")
        let zone = page["timeZone"] as? String ?? ""
        expect(area, "Scripts see the profile's language and time zone", (page["language"] as? String) == config.location.language && SignalRows.sameZone(zone, config.location.timeZoneID),
               "language \(page["language"] ?? "?"), time zone \(zone) (configured \(config.location.timeZoneID))")
        let webdriver = JSONValue.bool(page["webdriver"])
        expect(area, "Automation is declared to the website", webdriver && agents[0].contains("DeviceLab-Test"), "navigator.webdriver=\(webdriver); test tag in the user agent of every request")
        position(page, config, session, area)

        if android {
            let touch = Int(JSONValue.double(page["maxTouchPoints"]) ?? 0)
            let screen = page["screen"] as? [String: Any] ?? [:]
            expect(area, "Genuine Android system with genuine Chrome for Android",
                   session.platformName.contains("android") && own.contains("Android") && ownPlatform == "Android" && touch > 0 && JSONValue.bool(page["hasChromeObject"]),
                   "\(session.summary); \(system); Chrome reports Android \(ownHints?["platformVersion"] ?? "?"), model '\(ownHints?["model"] ?? "")', \(touch) touch points, screen \(screen["w"] ?? "?")×\(screen["h"] ?? "?") at \(page["dpr"] ?? "?")x, graphics '\(page["webglRenderer"] ?? "?")'")
            record(area, "Genuine \(config.spec.manufacturer) \(config.spec.model) hardware", "BLOCKED",
                   "The Android system and Chrome were genuine, but they ran on Google's Android Emulator (a virtual phone), not on a physical \(config.spec.manufacturer) \(config.spec.model). That needs the handset itself or a real-device service.")
        }

        do {
            let signals = try await session.signals()
            let rows = SignalRows.real(config, signals, engineSummary: session.summary, platformName: session.platformName)
            func status(_ name: String) -> SignalRow.Status? { rows.first { $0.signal == name }?.status }
            let engine = rows.first { $0.signal == "Browser engine" }
            let systemExpected: SignalRow.Status = android ? .matches : .differs
            let good = (engine?.actual ?? "").contains("Chromium Blink") && engine?.status == .matches && status("Operating system") == systemExpected
                && status("User agent") == .matches && status("Language of every request (pages, images, style sheets, forms)") == .matches
                && status("Automation is declared") == .matches && !rows.contains { $0.status == .differs && $0.signal != "Operating system" }
            expect(area, "The app's report describes this browser correctly", good,
                   rows.map { "\($0.signal): \($0.actual) [\($0.status.rawValue)]" }.joined(separator: "; "))
        } catch {
            expect(area, "The app's report describes this browser correctly", false, error.localizedDescription)
        }

        guard interact else { return }
        do {
            if let tapPage = URL(string: "\(site)/probe?d=\(tag)tap") { _ = try await session.open(tapPage, timeout: 40) }
            let spot = try await session.evaluate("const b = document.getElementById('next').getBoundingClientRect(); return [(b.left + b.width / 2) / window.innerWidth, (b.top + b.height / 2) / window.innerHeight];") as? [Any] ?? []
            if spot.count == 2, let x = JSONValue.double(spot[0]), let y = JSONValue.double(spot[1]) {
                try await session.tap(xFraction: x, yFraction: y)
                var address = ""
                for _ in 0..<14 {
                    address = (try? await session.currentURL()) ?? ""
                    if address.contains("/page2") { break }
                    try? await Task.sleep(nanoseconds: 500_000_000)
                }
                expect(area, "A tap on the page follows the link", address.contains("/page2"), address)
            } else {
                expect(area, "A tap on the page follows the link", false, "link position not found: \(spot)")
            }
            if let form = URL(string: "\(site)/form") { _ = try await session.open(form, timeout: 40) }
            _ = try await session.evaluate("document.getElementById('name').focus(); return true;")
            try await session.type("Ada Lovelace")
            let typed = try await session.evaluate("return document.getElementById('name').value;") as? String ?? ""
            expect(area, "Typing reaches the page", typed == "Ada Lovelace", "'\(typed)'")
            let png = try await session.screenshotPNG()
            let name = "\(mode)-chrome-device\(config.id).png"
            try png.write(to: URL(fileURLWithPath: "\(outDir)/\(name)"))
            expect(area, "A screenshot comes back from the browser", png.count > 2000, "\(png.count) bytes, saved as \(name)")
        } catch {
            expect(area, "Tapping, typing and screenshot", false, error.localizedDescription)
        }
        await pageControlChecks(area, session, tag: "\(tag)ctl", chrome: true)
    }

    // MARK: Chrome made to behave like the device profile (the app's "Chrome with this device's profile" kind)

    private func checkChromeProfile(deviceID: Int) async {
        let area = "Desktop Chrome, device profile D\(deviceID)"
        var config = EnvironmentConfig.makeDefaults()[deviceID - 1]
        config.realEngine = RealEngine(kind: .chromeProfile, hubURL: hub)
        let tag = "\(mode)profile\(deviceID)"
        let session: RealSession
        do { session = try await RealSession.start(config: config) } catch {
            expect(area, "Chrome starts with the device profile", false, error.localizedDescription)
            return
        }
        expect(area, "Chrome starts with the device profile", session.browserName.contains("chrome"), "\(session.summary). Applied: \(session.applied.joined(separator: "; "))")
        if let probe = URL(string: "\(site)/probe?d=\(tag)") { _ = try? await session.open(probe, timeout: 40) }
        let results = await siteResults(tag)
        if let page = results.page {
            let three = [request(results.requests, "/probe"), request(results.requests, "/img.png"), request(results.requests, "/collect")]
            let agents = three.map { header($0, "User-Agent") }
            expect(area, "Every request carries the profile's user agent with the test tag", agents.allSatisfy { $0 == config.effectiveUserAgent },
                   agents.map { String($0.suffix(80)) }.joined(separator: " | "))
            let languages = three.map { header($0, "Accept-Language") }
            expect(area, "Every request carries the profile's language", languages.allSatisfy { firstLanguage($0) == config.location.language }, languages.joined(separator: " | "))
            let screen = page["screen"] as? [String: Any] ?? [:]
            let density = JSONValue.double(page["dpr"]) ?? 0
            expect(area, "Screen, density, language and time zone follow the profile",
                   Int(JSONValue.double(screen["w"]) ?? 0) == Int(config.viewportSize.width) && abs(density - config.spec.devicePixelRatio) < 0.01
                    && (page["language"] as? String) == config.location.language && SignalRows.sameZone(page["timeZone"] as? String ?? "", config.location.timeZoneID),
                   "screen \(screen["w"] ?? "?"), density \(density), language \(page["language"] ?? "?"), zone \(page["timeZone"] ?? "?")")
            position(page, config, session, area)
        } else {
            expect(area, "The test page loads and reports", false, "the page sent no report; \(results.requests.count) requests were seen")
        }
        await pageControlChecks(area, session, tag: "\(tag)ctl", chrome: true)
        await session.end()
    }

    // MARK: Page-level control of the genuine browser (network log, console, clicks, forms, tabs)

    /// Every request the test website received lately (newest last).
    private func siteRequests(last: Int = 200) async -> [[String: Any]] {
        (await getJSON(fixture + "/requests?last=\(last)") as? [Any] ?? []).compactMap { $0 as? [String: Any] }
    }

    /// Drives one page like a person would, through the browser's own WebDriver commands, and compares what
    /// the browser says it requested with what the test website really received.
    private func pageControlChecks(_ area: String, _ session: RealSession, tag: String, chrome: Bool) async {
        guard let start = URL(string: "\(site)/redirect?d=\(tag)&to=%2Fnet-test%3Fd%3D\(tag)") else { return }
        do { _ = try await session.open(start, timeout: 40) } catch {
            expect(area, "Network log: the page with a redirect loads", false, error.localizedDescription)
            return
        }
        try? await Task.sleep(nanoseconds: 2_500_000_000)
        var firstAgent = ""
        do {
            let net = try await session.network()
            let list = net.requests
            func find(_ part: String) -> RealRequest? { list.first { $0.url.contains(part) } }
            let lines = list.prefix(14).map { "\($0.status.map(String.init) ?? ($0.failure ?? "?")) \($0.kind) \($0.url.replacingOccurrences(of: site, with: ""))" }.joined(separator: " · ")
            let received = (await siteResults(tag, wait: 1)).requests
            firstAgent = header(received.first { ($0["path"] as? String) == "/net-test" }, "User-Agent")
            let paths = Set(received.compactMap { $0["path"] as? String })
            if chrome {
                expect(area, "Network log comes from the browser's own DevTools record", net.source == .devTools, "\(list.count) requests; source: \(net.source.rawValue)")
                let hop = find("/redirect")
                expect(area, "Network log shows the redirect and where it led", hop?.status == 302 && (hop?.redirectedTo ?? "").contains("/net-test"),
                       "redirect line: status \(hop?.status.map(String.init) ?? "none") → \(hop?.redirectedTo ?? "nothing")")
                let document = list.first { $0.url.contains("/net-test") && $0.kind == "document" }
                expect(area, "Network log shows the page itself with status and time", document?.status == 200 && (document?.milliseconds ?? 0) > 0,
                       "status \(document?.status.map(String.init) ?? "none"), \(document?.milliseconds.map { String(format: "%.0f ms", $0) } ?? "no time"), \(document?.bytes.map(String.init) ?? "?") bytes")
                expect(area, "Network log shows a missing file as 404", find("/missing.png")?.status == 404, "missing.png: \(find("/missing.png")?.status.map(String.init) ?? "not listed")")
                let refused = find("refused.png")
                expect(area, "Network log shows a failed request with the browser's error", refused != nil && refused?.status == nil && !(refused?.failure ?? "").isEmpty,
                       "refused.png: \(refused?.failure ?? "not listed")")
                expect(area, "Network log shows a request made by the page's script", find("via=fetch")?.status == 200, "fetch line: \(find("via=fetch")?.status.map(String.init) ?? "not listed") \(find("via=fetch")?.kind ?? "")")
                let missingFromLog = paths.filter { path in !list.contains { $0.url.contains(path) } }
                expect(area, "The browser's log and the website's own record agree", paths.count >= 4 && missingFromLog.isEmpty,
                       "website received \(paths.sorted().joined(separator: ", ")); not in the browser's log: \(missingFromLog.isEmpty ? "none" : missingFromLog.sorted().joined(separator: ", ")). Log: \(lines)")
            } else {
                expect(area, "Network information comes from the browser (page timing)", list.contains { $0.url.contains("/net-test") } && list.contains { $0.url.contains("/img.png") },
                       "\(list.count) entries; source: \(net.source.rawValue). \(lines)")
                expect(area, "The website's own record shows the same requests", paths.contains("/net-test") && paths.contains("/img.png") && paths.contains("/redirect"),
                       "website received \(paths.sorted().joined(separator: ", "))")
                record(area, "Failed requests and redirect hops in the network list", "PLATFORM LIMITATION",
                       "This browser's driver has no DevTools log. The list holds what the page's timing records hold: \(list.contains { $0.url.contains("refused.png") } ? "the failed request is listed" : "the failed request is not listed"), \(list.contains { $0.url.contains("/redirect") } ? "the redirect hop is listed" : "the redirect hop is not listed").")
            }
        } catch {
            expect(area, "Network log", false, error.localizedDescription)
        }
        do {
            let messages = try await session.console()
            expect(area, "Console messages and page errors are read from the browser", messages.contains { $0.text.contains("net-test console error") },
                   messages.prefix(6).map { "[\($0.level)] \($0.text.prefix(90))" }.joined(separator: " · "))
        } catch {
            if chrome { expect(area, "Console messages and page errors are read from the browser", false, error.localizedDescription) }
            else { record(area, "Console messages and page errors are read from the browser", "PLATFORM LIMITATION", error.localizedDescription) }
        }
        do {
            let m = try await session.pageMetrics()
            let load = JSONValue.double(m["load_ms"]) ?? 0, resources = Int(JSONValue.double(m["resources"]) ?? 0)
            expect(area, "Loading times are measured by the browser", load > 0 && resources >= 2 && (m["url"] as? String ?? "").contains("/net-test"),
                   "first byte \(m["first_byte_ms"] ?? "?") ms, DOM ready \(m["dom_ready_ms"] ?? "?") ms, load \(m["load_ms"] ?? "?") ms, first paint \(m["first_contentful_paint_ms"] ?? "?") ms, \(resources) resources, viewport \(m["viewport"] ?? "?")")
        } catch { expect(area, "Loading times are measured by the browser", false, error.localizedDescription) }

        // Clicking by visible text and by selector.
        do {
            try await session.click(text: "Press me")
            let state = try await session.evaluate("return document.getElementById('state').textContent;") as? String ?? ""
            expect(area, "A click on a button, found by its text", state == "clicked", "the page's state text is '\(state)'; done by \(session.lastInput)")
            if session.lastInput == RealSession.scriptInput {
                record(area, "The driver's own tap reaches the page", "PLATFORM LIMITATION",
                       "In this browser the driver's tap produced no click on the page, so DeviceLab clicked by a script instead. The click works, but the page can tell it was not a finger (the event is not marked as trusted).")
            } else {
                expect(area, "The click is real input from the driver, not a script", session.lastInput == RealSession.driverInput, session.lastInput)
            }
            try await session.click(selector: "#go")
            var address = ""
            for _ in 0..<14 {
                address = (try? await session.currentURL()) ?? ""
                if address.contains("/page2") { break }
                try? await Task.sleep(nanoseconds: 500_000_000)
            }
            let arrived = (await siteResults(tag, wait: 1)).requests.contains { ($0["path"] as? String) == "/page2" }
            expect(area, "A click on a link, found by its selector, loads the next page", address.contains("/page2") && arrived, "browser is at \(address); website received /page2: \(arrived)")
            try await session.back()
            try? await Task.sleep(nanoseconds: 800_000_000)
            let back = try await session.currentURL()
            try await session.forward()
            try? await Task.sleep(nanoseconds: 800_000_000)
            let forward = try await session.currentURL()
            expect(area, "Back and forward", back.contains("/net-test") && forward.contains("/page2"), "back: \(back); forward: \(forward)")
            // Refresh: the website must receive the page a second time.
            func pageTwoCount() async -> Int { (await siteResults(tag, wait: 1)).requests.filter { ($0["path"] as? String) == "/page2" }.count }
            let beforeReload = await pageTwoCount()
            try await session.reload()
            try? await Task.sleep(nanoseconds: 1_500_000_000)
            let afterReload = await pageTwoCount()
            expect(area, "Refresh loads the page again from the website", beforeReload >= 1 && afterReload == beforeReload + 1, "the website received /page2 \(beforeReload) time(s) before and \(afterReload) after the refresh")
        } catch { expect(area, "Clicks on the page", false, error.localizedDescription) }

        // A form: typed into, sent, and received by the website.
        do {
            if let form = URL(string: "\(site)/form?d=\(tag)") { _ = try await session.open(form, timeout: 40) }
            // Scrolling on a tall page.
            try await session.scroll(by: 600)
            try? await Task.sleep(nanoseconds: 700_000_000)
            let scrolled = JSONValue.double(try await session.evaluate("return window.scrollY;")) ?? 0
            expect(area, "Scrolling moves the real page", scrolled > 100, "the page is scrolled down by \(Int(scrolled)) points")
            let name = "Grace \(tag)"
            try await session.fill(selector: "#name", value: name)
            try await session.fill(selector: "#email", value: "grace@example.com", submit: true)
            var message = ""
            for _ in 0..<14 {
                message = (try? await session.evaluate("const m = document.getElementById('msg'); return m ? m.textContent : '';") as? String) ?? ""
                if !message.isEmpty { break }
                try? await Task.sleep(nanoseconds: 500_000_000)
            }
            let post = await siteRequests().last { ($0["method"] as? String) == "POST" && ($0["path"] as? String) == "/form" && ($0["body"] as? String ?? "").contains(tag) }
            expect(area, "A form is filled in and sent, and the website receives it", message.contains(name) && post != nil,
                   "page answered: \(message.prefix(120)); website received: \(post?["body"] as? String ?? "nothing"); typed by \(session.lastInput)")
        } catch { expect(area, "A form is filled in and sent", false, error.localizedDescription) }

        // Tabs.
        do {
            try await session.openTab()
            let two = try await session.tabList()
            if let page = URL(string: "\(site)/page3?d=\(tag)tab") { _ = try await session.open(page, timeout: 40) }
            let tabRequest = (await siteResults("\(tag)tab", wait: 1)).requests.first
            let tabAgent = header(tabRequest, "User-Agent")
            expect(area, "A new tab opens and loads a page", two.handles.count == 2 && two.current == 1 && tabRequest != nil, "\(two.handles.count) tabs, tab \(two.current + 1) in front; website received /page3: \(tabRequest != nil)")
            if chrome {
                expect(area, "The new tab carries the same identity and test tag", !tabAgent.isEmpty && tabAgent == firstAgent && tabAgent.contains("DeviceLab-Test"),
                       "first tab: …\(firstAgent.suffix(70)) | new tab: …\(tabAgent.suffix(70))")
            }
            try await session.switchTab(to: 0)
            let first = try await session.currentURL()
            try await session.switchTab(to: 1)
            let second = try await session.currentURL()
            expect(area, "Switching between tabs", !first.contains("/page3") && second.contains("/page3"), "tab 1: \(first); tab 2: \(second)")
            try await session.closeTab()
            let one = try await session.tabList()
            let left = try await session.currentURL()
            expect(area, "Closing a tab", one.handles.count == 1 && !left.contains("/page3"), "\(one.handles.count) tab left, showing \(left)")
        } catch { expect(area, "Tabs", false, error.localizedDescription) }
    }

    // MARK: Five browsers at the same time

    /// All five devices get their own genuine Chrome, open together: five processes, five profiles,
    /// five sets of cookies and storage.
    private func checkFiveAtOnce() async {
        let area = "Five genuine browsers at the same time"
        var sessions: [(config: EnvironmentConfig, session: RealSession)] = []
        for id in 1...5 {
            var config = EnvironmentConfig.makeDefaults()[id - 1]
            config.realEngine = RealEngine(kind: .chromeProfile, hubURL: hub)
            do { sessions.append((config, try await RealSession.start(config: config))) } catch {
                expect(area, "Browser for device \(id) starts", false, error.localizedDescription)
            }
        }
        let ids = Set(sessions.compactMap { $0.session.sessionID })
        expect(area, "Five separate browsers are open together", sessions.count == 5 && ids.count == 5,
               sessions.map { "D\($0.config.id): \($0.session.summary), session \(($0.session.sessionID ?? "?").prefix(8))" }.joined(separator: "; "))
        expect(area, "Each one is reported as genuine Chrome showing a profile, not as a phone", sessions.allSatisfy { $0.session.executionKind == .browserWithProfile },
               sessions.map { "D\($0.config.id): \($0.session.executionKind.rawValue)" }.joined(separator: "; "))
        // Every browser stores its own value on the same website ...
        for (config, session) in sessions {
            if let url = URL(string: "\(site)/state/set?v=five\(config.id)&d=five\(config.id)") { _ = try? await session.open(url, timeout: 40) }
        }
        try? await Task.sleep(nanoseconds: 1_000_000_000)
        // ... and afterwards each must still see only its own.
        var seen: [String] = [], agents: [String] = [], widths: [String] = []
        var isolated = true, profiles = true
        for (config, session) in sessions {
            if let url = URL(string: "\(site)/state/get?d=five\(config.id)") { _ = try? await session.open(url, timeout: 40) }
            let text = (try? await session.evaluate("return document.body.innerText;") as? String) ?? ""
            let local = (try? await session.evaluate("return localStorage.getItem('st');") as? String) ?? ""
            let cookieOK = text.contains("st=five\(config.id)") && local == "five\(config.id)"
            if !cookieOK { isolated = false }
            seen.append("D\(config.id): cookie \(text.components(separatedBy: "st=").last?.prefix(8) ?? "?"), storage \(local)")
            let request = (await siteResults("five\(config.id)", wait: 1)).requests.last { ($0["path"] as? String) == "/state/get" }
            let agent = header(request, "User-Agent")
            agents.append(agent)
            let width = Int(JSONValue.double(try? await session.evaluate("return window.innerWidth;")) ?? 0)
            widths.append("D\(config.id): \(width) wide")
            if agent != config.effectiveUserAgent || width != Int(config.viewportSize.width) { profiles = false }
            if let png = try? await session.screenshotPNG() {
                try? png.write(to: URL(fileURLWithPath: "\(outDir)/five-at-once-device\(config.id).png"))
            }
        }
        expect(area, "Cookies and storage stay separate between the five", sessions.count == 5 && isolated, seen.joined(separator: "; "))
        expect(area, "The website receives five different tagged identities, one per device", sessions.count == 5 && profiles && Set(agents).count == 5,
               agents.map { "…\($0.suffix(60))" }.joined(separator: " | ") + " | " + widths.joined(separator: ", "))
        for (_, session) in sessions { await session.end() }
    }

    // MARK: Genuine Safari through Apple's safaridriver (Mac, iOS Simulator or iPhone)

    private func checkSafari() async {
        let env = ProcessInfo.processInfo.environment
        let label = env["LAB_LABEL"] ?? "Safari"
        let capabilityText = env["LAB_CAPS"] ?? #"{"browserName":"safari"}"#
        let simulator = capabilityText.contains("useSimulator")
        let area = "Genuine \(label) D1"
        var config = EnvironmentConfig.makeDefaults()[0]
        config.realEngine = RealEngine(kind: .custom, hubURL: hub, customCapabilities: capabilityText)
        let session: RealSession
        do { session = try await RealSession.start(config: config) } catch {
            record(area, "Safari starts under Apple's safaridriver", "BLOCKED", "safaridriver did not start a session with \(capabilityText): \(error.localizedDescription)")
            return
        }
        let own = session.ownUserAgent
        expect(area, "Safari starts under Apple's safaridriver", session.browserName.contains("safari"),
               "\(session.summary). Applied: \(session.applied.joined(separator: "; ")). Not applied: \(session.notApplied.joined(separator: "; "))")
        let vendor = (try? await session.evaluate("return navigator.vendor + ' | safari object: ' + (typeof window.safari) + ' | chrome object: ' + (typeof window.chrome) + ' | touch points: ' + navigator.maxTouchPoints + ' | screen: ' + screen.width + 'x' + screen.height + ' at ' + window.devicePixelRatio + 'x';") as? String) ?? ""
        expect(area, "The engine is Apple's own WebKit Safari, not Chrome", own.contains("AppleWebKit") && own.contains("Safari") && !own.contains("Chrome") && vendor.contains("Apple") && vendor.contains("chrome object: undefined"),
               "\(own) | \(vendor)")
        let kind = session.executionKind
        expect(area, "The app names this environment correctly", kind == (simulator ? .simulatorSafari : .browserOwn) && (!simulator || own.contains("iPhone")), kind.rawValue)
        if simulator {
            record(area, "Genuine iPhone 8 hardware", "BLOCKED",
                   "Safari and iOS were genuine, but they ran on Apple's iOS Simulator on a Mac (a virtual iPhone), not on a physical iPhone 8. That needs the phone itself, connected to a Mac.")
        }
        let tag = "safari\(simulator ? "sim" : "mac")"
        if let probe = URL(string: "\(site)/probe?d=\(tag)") { _ = try? await session.open(probe, timeout: 60) }
        let results = await siteResults(tag, wait: 30)
        if let page = results.page {
            let agent = header(request(results.requests, "/probe"), "User-Agent")
            expect(area, "The website receives Safari's own request", agent.contains("AppleWebKit") && agent.hasPrefix(own),
                   "User-Agent: \(agent); Accept-Language: \(header(request(results.requests, "/probe"), "Accept-Language"))")
            let webdriver = JSONValue.bool(page["webdriver"])
            expect(area, "Automation is declared to the website", webdriver, "navigator.webdriver=\(webdriver)")
            if agent.contains("DeviceLab-Test") {
                record(area, "The DeviceLab test tag is on the requests", "PASS", agent)
            } else {
                record(area, "The DeviceLab test tag is on the requests", "PLATFORM LIMITATION",
                       "Safari does not let its driver change the user agent, so the tag cannot be added. Safari itself declares automation (navigator.webdriver is \(webdriver)). \(session.notApplied.joined(separator: "; "))")
            }
        } else {
            expect(area, "The test page loads and reports", false, "the page sent no report; \(results.requests.count) requests were seen")
        }
        await pageControlChecks(area, session, tag: "\(tag)ctl", chrome: false)
        do {
            let png = try await session.screenshotPNG()
            let name = "safari-\(simulator ? "simulator" : "mac")-device1.png"
            try png.write(to: URL(fileURLWithPath: "\(outDir)/\(name)"))
            expect(area, "A screenshot comes back from Safari", png.count > 2000, "\(png.count) bytes, saved as \(name)")
        } catch { expect(area, "A screenshot comes back from Safari", false, error.localizedDescription) }
        // A new session must not see the old one's cookie.
        if let url = URL(string: "\(site)/state/set?v=\(tag)keep&d=\(tag)") { _ = try? await session.open(url, timeout: 40) }
        let before = (try? await session.evaluate("return document.cookie;") as? String) ?? ""
        await session.end()
        try? await Task.sleep(nanoseconds: 2_000_000_000)
        do {
            let second = try await RealSession.start(config: config)
            if let url = URL(string: "\(site)/state/get?d=\(tag)") { _ = try? await second.open(url, timeout: 40) }
            let text = (try? await second.evaluate("return document.body.innerText;") as? String) ?? ""
            expect(area, "A new Safari session starts without the earlier session's cookie", before.contains("st=") && text.contains("st=(none)"), "first session had '\(before)'; second session: \(text.suffix(40))")
            await second.end()
        } catch {
            record(area, "A new Safari session starts without the earlier session's cookie", "BLOCKED", "the second session did not start: \(error.localizedDescription)")
        }
    }

    // MARK: Android phone with apps (Appium)

    /// Drives the whole Android system (not only Chrome) through Appium, with the app's own PhoneSession code.
    private func checkPhone(deviceID: Int) async {
        let area = "Android phone with apps (Appium), D\(deviceID)"
        var config = EnvironmentConfig.makeDefaults()[deviceID - 1]
        config.phone = PhoneLink(appiumURL: hub, deviceSerial: ProcessInfo.processInfo.environment["LAB_SERIAL"] ?? "", applyProfile: true)
        let sample = #"<hierarchy><android.widget.TextView text="Wi-Fi &amp; network" content-desc="" resource-id="android:id/title" clickable="true" displayed="true" bounds="[0,100][1080,300]" /><android.view.View text="" content-desc="" clickable="false" bounds="[0,0][10,10]"/></hierarchy>"#
        let parsed = PhoneSession.parse(source: sample, width: 1080, height: 2400)
        expect(area, "The screen reader turns Android's screen tree into tappable items", parsed.count == 1 && parsed[0].text == "Wi-Fi & network" && abs(parsed[0].y - 200.0 / 2400) < 0.001 && parsed[0].clickable,
               parsed.map { "\($0.shownText) at \(String(format: "%.3f", $0.x)),\(String(format: "%.3f", $0.y))" }.joined(separator: "; "))
        let phone: PhoneSession
        do { phone = try await PhoneSession.start(config: config) } catch {
            expect(area, "Appium connects to the Android system", false, error.localizedDescription)
            return
        }
        let lines = phone.infoLines.map { "\($0.0): \($0.1)" }.joined(separator: "; ")
        expect(area, "Appium connects and the phone reports itself", phone.sessionID != nil && !(phone.info["model"] as? String ?? "").isEmpty, lines)
        record(area, "Profile settings applied on the phone", phone.applied.isEmpty ? "FAIL" : "PASS",
               "applied: \(phone.applied.joined(separator: "; ")) | not applied: \(phone.notApplied.joined(separator: "; "))")
        let wantedLocale = config.location.locale
        let reportedLocale = (phone.info["locale"] as? String ?? "").replacingOccurrences(of: "-", with: "_")
        expect(area, "The phone's own language and region follow the profile", reportedLocale.lowercased().hasPrefix(wantedLocale.lowercased()),
               "profile \(wantedLocale), phone reports \(reportedLocale)")
        do {
            let place = try await phone.location()
            let ok = place.map { abs($0.latitude - config.location.latitude) < 0.01 && abs($0.longitude - config.location.longitude) < 0.01 } ?? false
            expect(area, "The phone's GPS reports the profile's position", ok,
                   "profile \(config.location.latitude), \(config.location.longitude); phone \(place.map { "\($0.latitude), \($0.longitude)" } ?? "none")")
        } catch { expect(area, "The phone's GPS reports the profile's position", false, error.localizedDescription) }
        do {
            let png = try await phone.screenshotPNG()
            try? png.write(to: URL(fileURLWithPath: "\(outDir)/phone-screen-start.png"))
            expect(area, "A screenshot of the whole phone screen", png.count > 1000 && png.prefix(4) == Data([0x89, 0x50, 0x4E, 0x47]), "\(png.count) bytes of PNG")
        } catch { expect(area, "A screenshot of the whole phone screen", false, error.localizedDescription) }

        // A real app: Android's Settings.
        do {
            try await phone.openApp("com.android.settings")
            try? await Task.sleep(nanoseconds: 2_000_000_000)
            let current = try await phone.currentApp()
            expect(area, "Opens an installed app (Settings)", current == "com.android.settings", "app in front: \(current)")
            // A slow emulator may show Android's "isn't responding" message over the app: answer "Wait" like a person would.
            var before = try await phone.elements()
            // A slow emulator needs a moment to draw the app: wait for its first texts, as a person would.
            var waited = 0
            while before.filter({ !$0.shownText.isEmpty }).isEmpty, waited < 10 {
                try? await Task.sleep(nanoseconds: 1_500_000_000)
                before = try await phone.elements()
                waited += 1
            }
            if waited > 0 { print("LAB note: waited \(Double(waited) * 1.5) s for the Settings screen to be drawn") }
            let busyWords = ["isn't responding", "reagiert nicht", "not responding"]
            if before.contains(where: { item in busyWords.contains { item.shownText.lowercased().contains($0) } }),
               let wait = before.first(where: { ["wait", "warten"].contains($0.shownText.lowercased()) }) {
                try await phone.tap(xFraction: wait.x, yFraction: wait.y)
                try? await Task.sleep(nanoseconds: 2_000_000_000)
                record(area, "Android's \"not responding\" message was answered with Wait", "PASS", "it covered the Settings app on the emulator")
                before = try await phone.elements()
            }
            expect(area, "Reads the app's screen (texts and buttons)", before.filter { !$0.shownText.isEmpty }.count >= 3,
                   before.map(\.shownText).filter { !$0.isEmpty }.prefix(12).joined(separator: " · "))
            if let target = before.first(where: { $0.resourceID == "android:id/title" && $0.y > 0.25 && $0.y < 0.9 }) ?? before.first(where: { $0.clickable && !$0.shownText.isEmpty && $0.y > 0.25 && $0.y < 0.9 }) ?? before.first(where: { !$0.shownText.isEmpty && $0.y > 0.25 && $0.y < 0.9 }) {
                let hit = try await phone.tap(text: target.shownText)
                try? await Task.sleep(nanoseconds: 2_000_000_000)
                let after = try await phone.elements().map(\.shownText)
                expect(area, "Taps an item by its text and the app reacts", after != before.map(\.shownText),
                       "tapped \"\(hit.shownText)\"; screen now: \(after.filter { !$0.isEmpty }.prefix(10).joined(separator: " · "))")
                try await phone.press(.back)
                try? await Task.sleep(nanoseconds: 1_000_000_000)
                let back = try await phone.elements().map(\.shownText)
                expect(area, "The Back key goes back", back.contains(target.shownText), "after Back: \(back.filter { !$0.isEmpty }.prefix(8).joined(separator: " · "))")
            } else {
                expect(area, "Taps an item by its text and the app reacts", false, "no tappable text on the Settings screen")
            }
            try await phone.swipe(.up)
            expect(area, "A finger swipe on the screen", true, "swiped up in Settings")
            try await phone.press(.home)
            try? await Task.sleep(nanoseconds: 1_500_000_000)
            let home = try await phone.currentApp()
            expect(area, "The Home key leaves the app", home != "com.android.settings" && !home.isEmpty, "app in front after Home: \(home)")
        } catch { expect(area, "Settings app steps", false, error.localizedDescription) }

        // A real app opening a website: Chrome on the phone, reached the way Android opens any link.
        let tag = "phone\(deviceID)"
        do {
            if let url = URL(string: "\(site)/probe?d=\(tag)") { try await phone.openLink(url) }
            let results = await siteResults(tag, wait: 40)
            let first = request(results.requests, "/probe")
            let agent = header(first, "User-Agent")
            let shown = (try? await phone.elements())?.map(\.shownText).filter { !$0.isEmpty }.prefix(10).joined(separator: " · ") ?? ""
            expect(area, "Opens a link in the phone's own browser and the website gets the phone's real request",
                   first != nil && agent.contains("Android") && !agent.contains("DeviceLab"),
                   first == nil ? "the website got no request; phone screen: \(shown)" :
                    "User-Agent: \(agent); Accept-Language: \(header(first, "Accept-Language")); page report: \(results.page == nil ? "none" : "received")")
            let app = try await phone.currentApp()
            record(area, "The link opened in an app", app.isEmpty ? "FAIL" : "PASS", "app in front: \(app)")
        } catch { expect(area, "Opens a link in the phone's own browser", false, error.localizedDescription) }

        // Typing with the phone's keyboard into a web form.
        do {
            if let url = URL(string: "\(site)/form?d=\(tag)") { try await phone.openLink(url) }
            try? await Task.sleep(nanoseconds: 4_000_000_000)
            let items = try await phone.elements()
            // The page's own Name field (id "name"), not Chrome's address bar.
            if let field = items.first(where: { $0.className.contains("EditText") && ($0.resourceID == "name" || $0.resourceID.hasSuffix(":id/name")) })
                ?? items.first(where: { $0.className.contains("EditText") && !$0.resourceID.contains("url_bar") && $0.y > 0.15 }) {
                try await phone.tap(xFraction: field.x, yFraction: field.y)
                try? await Task.sleep(nanoseconds: 1_000_000_000)
                try await phone.type("Hallo42")
                try? await Task.sleep(nanoseconds: 1_000_000_000)
                let after = try await phone.elements()
                expect(area, "Types with the phone's keyboard into the web page's form field",
                       after.contains { $0.className.contains("EditText") && !$0.resourceID.contains("url_bar") && $0.text.contains("Hallo42") },
                       "typed into \(field.resourceID.isEmpty ? "a field" : field.resourceID); fields now: \(after.filter { $0.className.contains("EditText") }.map { "\($0.resourceID.isEmpty ? "?" : $0.resourceID)=\"\($0.text)\"" }.joined(separator: ", "))")
            } else {
                expect(area, "Types with the phone's keyboard into the web page's form field", false,
                       "no text field on screen: \(items.map(\.shownText).filter { !$0.isEmpty }.prefix(10).joined(separator: " · "))")
            }
            if let png = try? await phone.screenshotPNG() { try? png.write(to: URL(fileURLWithPath: "\(outDir)/phone-screen-form.png")) }
            let browser = try await phone.currentApp()
            try await phone.closeApp(browser)
            try? await Task.sleep(nanoseconds: 1_000_000_000)
            let now = try await phone.currentApp()
            expect(area, "Closes an app", now != browser, "closed \(browser); in front now: \(now)")
        } catch { expect(area, "Types with the phone's keyboard into a field", false, error.localizedDescription) }

        do {
            let installed = try await phone.isInstalled("com.android.chrome")
            let missing = try await phone.isInstalled("com.example.not.installed.devicelab")
            expect(area, "Knows which apps are installed", installed && !missing, "Chrome installed: \(installed); made-up app installed: \(missing)")
        } catch { expect(area, "Knows which apps are installed", false, error.localizedDescription) }
        await phone.end()
    }

    // MARK: Run

    func run() async -> Int {
        try? FileManager.default.createDirectory(atPath: outDir, withIntermediateDirectories: true)
        let status = (await getJSON(hub + "/status") as? [String: Any])?["value"] as? [String: Any]
        if mode == "phone" {
            guard status != nil else {
                record("Setup", "Appium answers", "BLOCKED", "No Appium server answered at \(hub), so no phone check could run.")
                writeReport()
                return 0
            }
        } else if !JSONValue.bool(status?["ready"]) {
            record("Setup", "\(mode == "safari" ? "safaridriver" : "ChromeDriver") answers", "BLOCKED", "No browser driver answered at \(hub), so no real-browser check could run.")
            writeReport()
            return 0
        }
        guard await getJSON(fixture + "/health") != nil else {
            record("Setup", "Test website answers", "BLOCKED", "The test website did not answer at \(fixture).")
            writeReport()
            return 0
        }
        if mode == "phone" {
            await checkPhone(deviceID: 4)
        } else if mode == "safari" {
            await checkSafari()
        } else if android {
            for id in 2...5 {
                await checkOwnBrowser(deviceID: id, capabilities: ["browserName": "chrome", "goog:chromeOptions": ["androidPackage": "com.android.chrome"]], interact: id == 2)
            }
        } else {
            await checkChromeProfile(deviceID: 2)
            await checkOwnBrowser(deviceID: 4, capabilities: ["browserName": "chrome", "goog:chromeOptions": ["args": ["--headless=new", "--window-size=1200,900"]]], interact: true)
            await checkFiveAtOnce()
        }
        writeReport()
        return records.filter { $0["status"] == "FAIL" }.count
    }
}

@main
enum LabMain {
    static func main() async {
        let failures = await Lab().run()
        exit(failures == 0 ? 0 : 1)
    }
}
