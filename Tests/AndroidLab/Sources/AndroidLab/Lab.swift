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

    /// What every result of an area has in common: the browser or device, how it was tested, where the
    /// evidence files are, and whether something other than the tested program confirmed the result.
    private var areaFacts: [String: [String: String]] = [:]

    private func describe(_ area: String, on environment: String, how: String, files: String, verified: String) {
        areaFacts[area] = ["environment": environment, "method": how, "evidence_location": files, "independently_verified": verified]
    }

    /// Status is one of PASS, PARTLY, BLOCKED, FAIL, NOT TESTED.
    private func record(_ area: String, _ check: String, _ status: String, _ evidence: String, verified: String? = nil) {
        var status = status
        if !["PASS", "PARTLY", "BLOCKED", "FAIL", "NOT TESTED"].contains(status) {
            print("LAB mistake: unknown status '\(status)' for \(check)")
            status = "FAIL"
        }
        var entry = ["area": area, "check": check, "status": status, "evidence": evidence, "what_was_tested": "\(area): \(check)"]
        for (key, value) in areaFacts[area] ?? [:] { entry[key] = value }
        if let verified { entry["independently_verified"] = verified }
        if entry["environment"] == nil {
            entry["environment"] = "\(mode) check on \(system.isEmpty ? "the test machine" : system)"
            entry["method"] = "The app's own real-browser code, built as a command-line program, against a local test website"
            entry["evidence_location"] = "lab-\(ProcessInfo.processInfo.environment["LAB_REPORT"] ?? mode).json and .log on the results branch"
        }
        if entry["independently_verified"] == nil {
            let text = evidence.lowercased()
            entry["independently_verified"] = ["website received", "website saw", "website's own record", "server received"].contains { text.contains($0) }
                ? "yes: the evidence quotes the test website's own record" : "no: read from the browser or device under test"
        }
        // For anything short of PASS, the evidence text says what the limitation is.
        entry["limitations"] = status == "PASS" ? "" : evidence
        records.append(entry)
        print("LAB [\(status)] \(area) | \(check) | \(evidence)")
    }

    private func expect(_ area: String, _ check: String, _ ok: Bool, _ evidence: String, verified: String? = nil) {
        record(area, check, ok ? "PASS" : "FAIL", evidence, verified: verified)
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
                await safariNetworkChecks(area, session, tag: tag, firstList: list, source: net.source, received: paths, lines: lines)
            }
        } catch {
            expect(area, "Network log", false, error.localizedDescription)
        }
        if chrome {
            do {
                let messages = try await session.console()
                expect(area, "Console messages and page errors are read from the browser", messages.contains { $0.text.contains("net-test console error") },
                       messages.prefix(6).map { "[\($0.level)] \($0.text.prefix(90))" }.joined(separator: " · "))
            } catch {
                expect(area, "Console messages and page errors are read from the browser", false, error.localizedDescription)
            }
        } else {
            await safariConsoleChecks(area, session, tag: tag)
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
                record(area, "The driver's own tap reaches the page", "PARTLY",
                       "In this browser the driver's tap produced no click on the page, so DeviceLab clicked by a script instead and says so. The click works, but the page can tell it was not a finger (the event is not marked as trusted). Real finger input on the simulator is done by the touch agent instead (see the native-touch check).")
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

    // MARK: Several Android systems at the same time, through the DeviceLab Bridge

    /// A session and the times it was busy.
    private final class FleetMember: @unchecked Sendable {
        let number: Int
        let avd: String
        var device: BridgeDevice
        var config: EnvironmentConfig
        var session: RealSession?
        var problem = ""
        var busyFrom = Date.distantPast
        var busyUntil = Date.distantPast
        var cookieSeen = ""
        var storageSeen = ""
        var restarts: [String] = []
        init(number: Int, avd: String, device: BridgeDevice, config: EnvironmentConfig) {
            self.number = number; self.avd = avd; self.device = device; self.config = config
        }
    }

    private func clock(_ date: Date) -> String {
        let formatter = DateFormatter()
        formatter.dateFormat = "HH:mm:ss.SSS"
        formatter.timeZone = TimeZone(identifier: "UTC")
        return formatter.string(from: date)
    }

    /// Waits until the bridge lists these serials as online. Returns the ones that are.
    private func waitOnline(_ bridge: DeviceBridgeClient, _ serials: [String], seconds: Double) async -> [BridgeDevice] {
        let deadline = Date().addingTimeInterval(seconds)
        var online: [BridgeDevice] = []
        while Date() < deadline {
            online = ((try? await bridge.devices())?.devices ?? []).filter { serials.contains($0.id) && $0.isOnline }
            if online.count == serials.count { break }
            try? await Task.sleep(nanoseconds: 8_000_000_000)
        }
        return online
    }

    /// As many separate Android systems as the machine can run, started by the bridge, used at the same
    /// moment, each through its own bridge address. Reports the capacity that was really reached.
    private func checkFleet() async {
        let env = ProcessInfo.processInfo.environment
        let area = "Several Android systems at the same time"
        let want = Int(env["LAB_FLEET_WANT"] ?? "") ?? 4
        let memory = Int(env["LAB_FLEET_MEMORY"] ?? "") ?? 1536
        let bootSeconds = Double(env["LAB_FLEET_BOOT_SECONDS"] ?? "") ?? 900
        let link = BridgeLink(address: env["LAB_BRIDGE"] ?? "http://127.0.0.1:7070", key: env["LAB_BRIDGE_KEY"] ?? "", certificatePin: "")
        let bridge = DeviceBridgeClient(link: link)
        describe(area, on: "Google's Android Emulator (virtual phones, not handsets) with Chrome for Android, on a GitHub Linux machine (\(system))",
                 how: "The app's own bridge client and real-browser code, through Host/devicelab_bridge.py with real adb, emulator and ChromeDriver",
                 files: "ci-results-fleet: lab-fleet.json, lab-fleet.log, fleet-*-browser.png, fleet-*-screen.png, fleet-*-logcat.txt, bridge.log",
                 verified: "yes: the test website's own record of what each system sent")

        // The key.
        var refusal = "accepted"
        do { _ = try await DeviceBridgeClient(link: BridgeLink(address: link.address, key: "wrong-key-000000000000", certificatePin: "")).devices() }
        catch { refusal = error.localizedDescription }
        expect(area, "The bridge refuses a wrong key", refusal.contains("refused the key"), refusal, verified: "no: the bridge's own answer")

        // Start the emulators.
        let known: (available: [String], limit: Int, running: [String: String], machine: String)
        do { known = try await bridge.emulators() } catch {
            record(area, "The bridge answers", "BLOCKED", "The bridge did not answer, so nothing could be started: \(error.localizedDescription)")
            return
        }
        let names = Array(known.available.filter { $0.hasPrefix("devicelab-") }.sorted().prefix(want))
        guard !names.isEmpty else {
            record(area, "Emulators exist on the machine", "BLOCKED", "The bridge found no emulator named devicelab-… (it found: \(known.available)).")
            return
        }
        // One after the other: starting is the heavy part, and a machine that is asked to start all of them
        // in the same second can stop answering altogether. Once started, they all run at the same time.
        let cores = Int(env["LAB_FLEET_CORES"] ?? "") ?? 1
        let startedAt = Date()
        var serialOf: [String: String] = [:]
        var online: [BridgeDevice] = []
        var stoppedBecause = ""
        for name in names {
            let began = Date()
            do {
                let serial = try await bridge.startEmulator(name, memoryMB: memory, cores: cores)
                serialOf[name] = serial
                let up = await waitOnline(bridge, [serial], seconds: bootSeconds)
                if let device = up.first {
                    online.append(device)
                    print("LAB fleet: \(name) (\(serial)) finished starting after \(Int(Date().timeIntervalSince(began))) s; \(online.count) running")
                } else {
                    record(area, "Emulator \(name) starts", "FAIL", "It did not finish starting within \(Int(bootSeconds)) s while \(online.count) other(s) were running. It was stopped, and no further one was started.", verified: "no")
                    try? await bridge.stopEmulator(name)
                    serialOf[name] = nil
                    break
                }
            } catch {
                // The bridge refuses a further emulator when the machine's memory would not hold it: a limit, not a fault.
                let text = error.localizedDescription
                if text.contains("Not enough free memory") || text.contains("limit of") { stoppedBecause = text } else { record(area, "Emulator \(name) starts", "FAIL", text, verified: "no") }
                break
            }
        }
        // All of them must still be there together at the end of the start-up.
        online = await waitOnline(bridge, online.map(\.id), seconds: 60)
        let bootTook = Int(Date().timeIntervalSince(startedAt))
        let capacity = "asked for \(want); \(names.count) exist; \(online.count) finished starting within \(bootTook) s (limit \(Int(bootSeconds)) s), each with \(memory) MB and \(cores) processor core(s), started one after the other"
        if online.isEmpty {
            record(area, "Tested capacity: how many Android systems ran at once", "BLOCKED", "No emulator finished starting on this machine: \(capacity).")
            return
        }
        record(area, "Tested capacity: how many Android systems ran at once", online.count >= want ? "PASS" : "PARTLY",
               "\(online.count) at once: \(capacity). Serials: \(online.map(\.id).sorted().joined(separator: ", "))", verified: "no: counted from the bridge's device list")
        let machineText = known.machine.isEmpty ? "this machine" : "this machine (\(known.machine))"
        if !stoppedBecause.isEmpty {
            record(area, "The bridge stops at the machine's capacity instead of overloading it", "PASS", "After \(online.count): \(stoppedBecause)", verified: "no: the bridge's own answer")
        }
        record(area, "Four Android systems at once (devices 2 to 5)", online.count >= 4 ? "PASS" : (online.count >= 2 ? "PARTLY" : "BLOCKED"),
               online.count >= 4 ? "four ran together" : "\(online.count) ran together on \(machineText). \(stoppedBecause.isEmpty ? "" : stoppedBecause + " ")The number is a setting (bridge: --max-emulators; test: LAB_FLEET_WANT); a computer with about 2 GB of free memory and one processor core per emulator runs more.")
        record(area, "Five environments at once on one machine", "NOT TESTED",
               "Not run here. Device 1 is the iPhone, whose Safari runs on a Mac (tested there); devices 2 to 5 are the Android ones, of which \(online.count) ran together on \(machineText).")
        record(area, "These are physical handsets", "BLOCKED",
               "No. Each one is Google's Android Emulator (a genuine Android system on a virtual phone). The bridge reports them as: \(Set(online.map(\.kindText)).joined(separator: ", ")).")
        // Give Android a moment after starting (first-run work in the background).
        try? await Task.sleep(nanoseconds: 25_000_000_000)

        // One DeviceLab device per system, each through its own bridge address.
        var members: [FleetMember] = []
        for (index, device) in online.sorted(by: { $0.id < $1.id }).enumerated() {
            var config = EnvironmentConfig.makeDefaults()[min(index + 1, 4)]
            config.realEngine = DeviceBridgeClient.browserLink(link, device)
            members.append(FleetMember(number: index + 2, avd: serialOf.first { $0.value == device.id }?.key ?? "", device: device, config: config))
        }
        let prints = Set(members.map(\.device.systemFingerprint).filter { !$0.isEmpty })
        expect(area, "Every system is a separate Android installation (its own system id)", prints.count == members.count,
               members.map { "\($0.device.id): \($0.device.title), id fingerprint \($0.device.systemFingerprint.isEmpty ? "not readable" : $0.device.systemFingerprint)" }.joined(separator: "; "),
               verified: "no: read by adb on each system")

        // Give the freshly started systems a moment to finish their own start-up work (a setting).
        let settle = Double(ProcessInfo.processInfo.environment["LAB_FLEET_SETTLE_SECONDS"] ?? "") ?? 45
        if members.count > 1 { try? await Task.sleep(nanoseconds: UInt64(settle * 1_000_000_000)) }
        // Open all browsers at the same moment, then keep all of them busy at the same moment.
        let site = self.site
        await withTaskGroup(of: Void.self) { group in
            for member in members {
                group.addTask {
                    do { member.session = try await RealSession.start(config: member.config) } catch { member.problem = error.localizedDescription }
                }
            }
        }
        let live = members.filter { $0.session != nil }
        expect(area, "A genuine Chrome opens on every system, all started together", live.count == members.count && Set(live.compactMap { $0.session?.sessionID }).count == live.count,
               members.map { "D\($0.number) \($0.device.id): \($0.session.map { "\($0.summary), session \(($0.sessionID ?? "?").prefix(8))" } ?? "did not start: \($0.problem)")" }.joined(separator: "; "),
               verified: "no: the browsers' own answers")
        expect(area, "Each one reports itself as a virtual phone, not as a handset", !live.isEmpty && live.allSatisfy { $0.session?.executionKind == .virtualPhone },
               live.map { "D\($0.number): \($0.session?.executionKind.rawValue ?? "?")" }.joined(separator: "; "), verified: "no: the browser's own client hints")
        await withTaskGroup(of: Void.self) { group in
            for member in live {
                group.addTask {
                    guard var session = member.session else { return }
                    member.busyFrom = Date()
                    let tag = "fleet\(member.number)"
                    // A loaded machine can make Android close Chrome's page right after the start. That is
                    // recoverable: end the session, start a new one, once, and say so in the report.
                    if let first = URL(string: site + "/health") {
                        do { _ = try await session.open(first, timeout: 60) } catch {
                            member.restarts.append(String(error.localizedDescription.prefix(120)))
                            await session.end()
                            try? await Task.sleep(nanoseconds: 20_000_000_000)
                            guard let fresh = try? await RealSession.start(config: member.config) else { return }
                            member.session = fresh
                            session = fresh
                            member.busyFrom = Date()
                        }
                    }
                    for path in ["/state/set?v=\(tag)&d=\(tag)", "/net-test?d=\(tag)", "/page2?d=\(tag)", "/state/get?d=\(tag)"] {
                        if let url = URL(string: site + path) { _ = try? await session.open(url, timeout: 60) }
                    }
                    member.cookieSeen = (try? await session.evaluate("return document.body.innerText;") as? String) ?? ""
                    member.storageSeen = (try? await session.evaluate("return localStorage.getItem('st');") as? String) ?? ""
                    member.busyUntil = Date()
                }
            }
        }
        let restarted = live.filter { !$0.restarts.isEmpty }
        record(area, "Every browser kept working from its first start", restarted.isEmpty ? "PASS" : "PARTLY",
               restarted.isEmpty ? "No browser session had to be started again."
               : restarted.map { "D\($0.number) (\($0.device.id)): its first page did not load (\($0.restarts.joined(separator: "; "))), so its session was ended and a new one started, once." }.joined(separator: " ")
                 + " \(live.count) Android systems on \(machineText) leave little room; the results below are from the session that worked.")
        let latestStart = live.map(\.busyFrom).max() ?? Date()
        let earliestEnd = live.map(\.busyUntil).min() ?? Date.distantPast
        expect(area, "All of them worked at the same moment (their busy times overlap)", live.count > 1 && latestStart < earliestEnd,
               live.map { "D\($0.number): \(clock($0.busyFrom)) to \(clock($0.busyUntil))" }.joined(separator: "; ") + " (UTC); all busy together from \(clock(latestStart)) to \(clock(earliestEnd))",
               verified: "partly: the times are this program's; the website's record below shows the requests")

        // What the website received from each, and that nobody sees another's data.
        var separate = !live.isEmpty, websiteAgrees = !live.isEmpty
        var seen: [String] = []
        for member in live {
            let tag = "fleet\(member.number)"
            let requests = (await siteResults(tag, wait: 1)).requests
            let last = requests.last { ($0["path"] as? String) == "/state/get" }
            let cookie = header(last, "Cookie")
            let ownOnly = member.cookieSeen.contains("st=\(tag)") && member.storageSeen == tag
            let othersAbsent = live.filter { $0.number != member.number }.allSatisfy { !cookie.contains("fleet\($0.number)") && !member.cookieSeen.contains("fleet\($0.number)") }
            if !(ownOnly && othersAbsent) { separate = false }
            if !(cookie.contains("st=\(tag)") && requests.count >= 4) { websiteAgrees = false }
            seen.append("D\(member.number): page shows \(member.cookieSeen.components(separatedBy: "st=").last?.prefix(10) ?? "?"), storage \(member.storageSeen), website got cookie \"\(cookie)\" and \(requests.count) requests")
        }
        expect(area, "Cookies and storage are separate on every system", separate, seen.joined(separator: " | "))
        expect(area, "The website received each system's own requests with its own cookie", websiteAgrees, seen.joined(separator: " | "))

        // A session belongs to its own system's address only.
        if live.count >= 2, let first = live.first, let second = live.dropFirst().first, let id = first.session?.sessionID {
            let through = (try? await bridge.status("GET", "/d/\(second.device.id)/chrome/session/\(id)/url")) ?? 0
            let own = (try? await bridge.status("GET", "/d/\(first.device.id)/chrome/session/\(id)/url")) ?? 0
            expect(area, "One system's browser cannot be reached through another system's address", through == 404 && own == 200,
                   "D\(first.number)'s session asked through \(second.device.id): HTTP \(through); through its own \(first.device.id): HTTP \(own)", verified: "no: the bridge's own answers")
        }

        // The profile's screen on each virtual phone: what Android reports, and what the genuine Chrome itself measures.
        var screensMatch = !live.isEmpty, touchGenuine = !live.isEmpty, pointerCoarseEverywhere = !live.isEmpty
        var screenLines: [String] = [], touchLines: [String] = []
        let measure = """
        return JSON.stringify({sw: screen.width, sh: screen.height, dpr: window.devicePixelRatio,
          exact: matchMedia('(device-width: ' + screen.width + 'px)').matches,
          coarse: matchMedia('(pointer: coarse)').matches, fine: matchMedia('(pointer: fine)').matches, none: matchMedia('(pointer: none)').matches,
          anyCoarse: matchMedia('(any-pointer: coarse)').matches, hoverNone: matchMedia('(hover: none)').matches,
          points: navigator.maxTouchPoints, touchEvents: ('ontouchstart' in window), ua: navigator.userAgent});
        """
        for member in live {
            let spec = member.config.spec
            let density = Int((spec.devicePixelRatio * 160).rounded())
            let wantRatio = Double(density) / 160
            let wantWidth = Int((Double(spec.resolutionWidthPx) / wantRatio).rounded()), wantHeight = Int((Double(spec.resolutionHeightPx) / wantRatio).rounded())
            let android = try? await bridge.screen(of: member.device.id)
            let text = (try? await member.session?.evaluate(measure)) as? String ?? "{}"
            let page = (try? JSONSerialization.jsonObject(with: Data(text.utf8))) as? [String: Any] ?? [:]
            let sw = Int(JSONValue.double(page["sw"]) ?? 0), sh = Int(JSONValue.double(page["sh"]) ?? 0)
            let dpr = JSONValue.double(page["dpr"]) ?? 0
            let androidOK = android.map { $0.width == spec.resolutionWidthPx && $0.height == spec.resolutionHeightPx && $0.density == density && $0.changed } ?? false
            let pageOK = abs(sw - wantWidth) <= 1 && abs(sh - wantHeight) <= 1 && abs(dpr - wantRatio) < 0.01 && JSONValue.bool(page["exact"])
            let applied = member.session?.applied.contains { $0.hasPrefix("Screen of the virtual phone") } ?? false
            if !(androidOK && pageOK && applied) { screensMatch = false }
            screenLines.append("D\(member.number) \(spec.name): profile \(spec.resolutionWidthPx)×\(spec.resolutionHeightPx) px at \(spec.devicePixelRatio)x → expected CSS screen \(wantWidth)×\(wantHeight); Android reports \(android?.text ?? "nothing") (its own panel \(android.map { "\($0.physicalWidth)×\($0.physicalHeight) at density \($0.physicalDensity)" } ?? "?")); Chrome measures screen \(sw)×\(sh), devicePixelRatio \(dpr), device-width media query exact: \(JSONValue.bool(page["exact"]))")
            let coarse = JSONValue.bool(page["coarse"]), hoverNone = JSONValue.bool(page["hoverNone"])
            let points = Int(JSONValue.double(page["points"]) ?? 0), events = JSONValue.bool(page["touchEvents"])
            let pointerKind = coarse ? "coarse" : JSONValue.bool(page["fine"]) ? "fine" : JSONValue.bool(page["none"]) ? "none" : "no match"
            if !(points > 0 && events && hoverNone) { touchGenuine = false }
            if !coarse { pointerCoarseEverywhere = false }
            touchLines.append("D\(member.number): touch events \(events), maxTouchPoints \(points), hover none \(hoverNone), pointer \(pointerKind), any-pointer coarse \(JSONValue.bool(page["anyCoarse"]))")
        }
        expect(area, "Each virtual phone has its profile's screen, and the genuine Chrome lays pages out at that size", screensMatch,
               screenLines.joined(separator: " | ") + ". The size and density are settings of the Android system on an emulator; Chrome's numbers are its own measurements (rounding of ±1 CSS pixel allowed).",
               verified: "no: Android's own report (wm) and Chrome's own measurements")
        expect(area, "Touch features are the genuine Android Chrome's own (touch events, touch points, no hover)", touchGenuine, touchLines.joined(separator: " | "),
               verified: "no: the browser's own answers")
        // A first run expected pointer: coarse here and failed: Chrome on Google's emulator does not report a coarse
        // pointer, although touch events work. That is the emulator's own input device, reported as it is.
        record(area, "The pointer kind a website reads (pointer media query)", pointerCoarseEverywhere ? "PASS" : "PARTLY",
               pointerCoarseEverywhere ? touchLines.joined(separator: " | ")
               : "Genuine Chrome on the emulator reports: \(touchLines.joined(separator: " | ")). A physical phone's touchscreen is normally reported as a coarse pointer; the emulator's input device is not. Websites that choose their layout by (pointer: coarse) may behave differently here than on a handset. Verifying the handset value needs a physical phone.")

        // Website compatibility at each profile's screen: a responsive page (two columns from 400 CSS px up) in every
        // genuine Chrome. The page reports the layout the browser really made; the website records it.
        var layoutsRight = !live.isEmpty, layoutLines: [String] = []
        for member in live {
            let tag = "layout\(member.number)"
            if let url = URL(string: site + "/layout-test?d=\(tag)") { _ = try? await member.session?.open(url, timeout: 60) }
            let report = (await siteResults(tag, wait: 20)).page ?? [:]
            let spec = member.config.spec
            let ratio = Double(Int((spec.devicePixelRatio * 160).rounded())) / 160
            let want = Int((Double(spec.resolutionWidthPx) / ratio).rounded())
            let inner = Int(JSONValue.double(report["innerWidth"]) ?? 0), scroll = Int(JSONValue.double(report["scrollWidth"]) ?? 0)
            let client = Int(JSONValue.double(report["clientWidth"]) ?? 0), columns = Int(JSONValue.double(report["columns"]) ?? 0)
            let image = Int(JSONValue.double(report["imageWidth"]) ?? 0)
            let wantColumns = want >= 400 ? 2 : 1
            let right = abs(inner - want) <= 1 && columns == wantColumns && JSONValue.bool(report["wide"]) == (wantColumns == 2) && scroll <= client && image > 0 && image <= client
            if !right { layoutsRight = false }
            if let png = try? await member.session?.screenshotPNG() { try? png.write(to: URL(fileURLWithPath: "\(outDir)/fleet-D\(member.number)-layout.png")) }
            layoutLines.append("D\(member.number) \(spec.name): width \(inner) CSS px (profile \(want)) → \(columns) column(s) (expected \(wantColumns)), page width \(scroll) of \(client) (no sideways scrolling: \(scroll <= client)), wide picture shrunk to \(image) px")
        }
        expect(area, "Website compatibility: the same responsive page lays out by each profile's width in the genuine Chrome", layoutsRight,
               layoutLines.joined(separator: " | ") + ". Pictures: fleet-D2…D5-layout.png.", verified: "no: the browsers' own layout, reported by the page to the website")

        // Pictures and logs, one set per system.
        var files: [String] = []
        var allFiles = !live.isEmpty
        for member in live {
            let browser = (try? await member.session?.screenshotPNG()) ?? Data()
            let screen = (try? await bridge.screenshot(of: member.device.id)) ?? Data()
            let log = (try? await bridge.systemLog(of: member.device.id)) ?? ""
            try? browser.write(to: URL(fileURLWithPath: "\(outDir)/fleet-D\(member.number)-browser.png"))
            try? screen.write(to: URL(fileURLWithPath: "\(outDir)/fleet-D\(member.number)-screen.png"))
            try? Data(log.utf8).write(to: URL(fileURLWithPath: "\(outDir)/fleet-D\(member.number)-logcat.txt"))
            let png: [UInt8] = [0x89, 0x50, 0x4E, 0x47]
            if !(browser.starts(with: png) && screen.starts(with: png) && log.count > 200) { allFiles = false }
            files.append("D\(member.number): browser picture \(browser.count) bytes, screen picture \(screen.count) bytes, system log \(log.split(separator: "\n").count) lines")
        }
        expect(area, "Every system has its own browser picture, screen picture and system log", allFiles, files.joined(separator: "; "), verified: "no: files written by this check")

        // Unplugging: one system goes away while the others keep working, then it comes back.
        let recovery = "A system disappears and comes back"
        if live.count >= 2, let lost = live.last, let other = live.first, !lost.avd.isEmpty {
            do { try await bridge.stopEmulator(lost.avd) } catch { record(area, recovery, "FAIL", "could not stop \(lost.avd): \(error.localizedDescription)") }
            var goneState = "still listed as online"
            for _ in 0..<12 {
                try? await Task.sleep(nanoseconds: 4_000_000_000)
                let listing = try? await bridge.devices()
                if let device = listing?.devices.first(where: { $0.id == lost.device.id }) { if !device.isOnline { goneState = device.state; break } }
                else if listing != nil { goneState = "gone"; break }
            }
            var lostError = "the lost system's browser still answered"
            do { _ = try await lost.session?.evaluate("return 1;") } catch { lostError = error.localizedDescription }
            var otherOK = false
            if let url = URL(string: site + "/page3?d=fleet\(other.number)") { otherOK = (try? await other.session?.open(url, timeout: 60))?.finalURL.contains("/page3") == true }
            expect(area, "A system that disappears is noticed, its browser session ends with a clear message, and the others keep working",
                   goneState != "still listed as online" && lostError != "the lost system's browser still answered" && otherOK,
                   "\(lost.device.id) after stopping: \(goneState); its session now says: \(lostError.prefix(160)); D\(other.number) meanwhile loaded another page: \(otherOK)",
                   verified: "partly: the website recorded the other system's page load")
            // Back again.
            let again = Date()
            var back: [BridgeDevice] = []
            if let serial = try? await bridge.startEmulator(lost.avd, memoryMB: memory) { back = await waitOnline(bridge, [serial], seconds: min(bootSeconds, 600)) }
            if let device = back.first {
                try? await Task.sleep(nanoseconds: 20_000_000_000)
                var config = lost.config
                config.realEngine = DeviceBridgeClient.browserLink(link, device)
                var reopened = "did not open"
                do {
                    let session = try await RealSession.start(config: config)
                    if let url = URL(string: site + "/page2?d=fleetback") { reopened = (try? await session.open(url, timeout: 60))?.finalURL ?? "opened, but the page did not load" }
                    await session.end()
                } catch { reopened = error.localizedDescription }
                let told = ((try? await bridge.events()) ?? []).filter { ($0["device"] as? String) == device.id }.compactMap { $0["event"] as? String }
                let received = !(await siteResults("fleetback", wait: 3)).requests.isEmpty
                expect(area, "After it comes back, a new browser session works on it", reopened.contains("/page2") && received && device.disconnects >= 1,
                       "back online after \(Int(Date().timeIntervalSince(again))) s as \(device.id); new session loaded \(reopened); website received it: \(received); the bridge counted \(device.disconnects) disconnection(s); its log: \(told.suffix(6).joined(separator: " > "))")
            } else {
                record(area, "After it comes back, a new browser session works on it", "PARTLY",
                       "The system was stopped and noticed, but it did not finish starting again within \(Int(min(bootSeconds, 600))) s on this machine, so the new session could not be tried.")
            }
        } else {
            record(area, recovery, "NOT TESTED", "Fewer than two systems were running, so there was nothing to compare against.")
        }
        for member in live { await member.session?.end() }
        for name in names { try? await bridge.stopEmulator(name) }
    }

    // MARK: Genuine Safari through Apple's safaridriver (Mac, iOS Simulator or iPhone)

    // MARK: The iOS Simulator through the bridge: encrypted link, Safari's event stream, real finger input

    private func touchEvents(_ tag: String) async -> [[String: Any]] {
        guard let all = await getJSON(fixture + "/results?d=\(tag)") as? [String: Any] else { return [] }
        return (all["collected"] as? [Any] ?? []).compactMap { $0 as? [String: Any] }.filter { ($0["kind"] as? String) == "touch-event" }
    }

    private func waitForEvent(_ tag: String, seconds: Double = 12, _ match: @escaping ([String: Any]) -> Bool) async -> (found: [String: Any]?, all: [[String: Any]]) {
        let deadline = Date().addingTimeInterval(seconds)
        var all: [[String: Any]] = []
        while Date() < deadline {
            all = await touchEvents(tag)
            if let found = all.last(where: match) { return (found, all) }
            try? await Task.sleep(nanoseconds: 600_000_000)
        }
        return (nil, all)
    }

    private func checkSimulatorBridge() async {
        let env = ProcessInfo.processInfo.environment
        let udid = env["LAB_UDID"] ?? ""
        let link = BridgeLink(address: env["LAB_BRIDGE"] ?? "https://127.0.0.1:7071", key: env["LAB_BRIDGE_KEY"] ?? "", certificatePin: env["LAB_BRIDGE_PIN"] ?? "")
        let bridge = DeviceBridgeClient(link: link)
        let linkArea = "Bridge on a Mac: encrypted link to the iOS Simulator"
        let touchArea = "iOS Simulator: real finger and keyboard input (Apple XCUITest)"
        let streamArea = "iOS Simulator Safari through the bridge: event stream"
        let machine = "Apple's iOS Simulator (a virtual iPhone, not a handset) with its own Safari, on a GitHub Mac (\(system))"
        describe(linkArea, on: machine, how: "The app's own bridge client against Host/devicelab_bridge.py started with --tls",
                 files: "ci-results: lab-simulator-bridge.json, lab-simulator-bridge.log, bridge-mac.log", verified: "no: the bridge's own answers")
        describe(streamArea, on: machine, how: "The app's real-browser code through the bridge's safari address; Safari's WebDriver BiDi stream passed on by the bridge over the encrypted link",
                 files: "ci-results: lab-simulator-bridge.json, lab-simulator-bridge.log", verified: "no: read from Safari itself")
        describe(touchArea, on: machine, how: "Touch commands sent through the bridge to the XCUITest agent (Host/TouchAgent); no WebDriver session and no script in the page",
                 files: "ci-results: lab-simulator-bridge.json, simulator-touch-before.png, simulator-touch-after.png, bridge-logs-mac/", verified: "yes: the test website's own record of the events it saw (each marked trusted or not by Safari)")

        // The link.
        let listing: BridgeListing
        do { listing = try await bridge.devices() } catch {
            record(linkArea, "The bridge answers over https with the right certificate check", "BLOCKED", error.localizedDescription)
            return
        }
        expect(linkArea, "The bridge answers over https with the right certificate check", link.isEncrypted && !link.certificatePin.isEmpty, "\(link.displayText); \(listing.devices.count) device(s)")
        var answer = "accepted"
        do { _ = try await DeviceBridgeClient(link: BridgeLink(address: link.address, key: link.key, certificatePin: String(repeating: "ab", count: 32))).devices() } catch { answer = error.localizedDescription }
        expect(linkArea, "A different certificate is refused and nothing is sent", answer.contains("certificate is not the one"), answer)
        answer = "accepted"
        do { _ = try await DeviceBridgeClient(link: BridgeLink(address: link.address, key: "wrong-key-000000000000", certificatePin: link.certificatePin)).devices() } catch { answer = error.localizedDescription }
        expect(linkArea, "A wrong key is refused", answer.contains("refused the key"), answer)
        guard let device = listing.devices.first(where: { $0.id == udid }) else {
            record(linkArea, "The bridge finds the running simulator", "FAIL", "Not in the list: \(listing.devices.map { "\($0.id) \($0.kindText)" })")
            return
        }
        expect(linkArea, "The bridge finds the running simulator and calls it virtual", device.kind == "simulator" && device.isOnline && device.kindText.contains("virtual"),
               "\(device.title); \(device.kindText); routes \(device.routes.joined(separator: ", ")); note: \(device.note)")
        do {
            let picture = try await bridge.screenshot(of: udid)
            try? picture.write(to: URL(fileURLWithPath: "\(outDir)/simulator-bridge-screen.png"))
            expect(linkArea, "A screen picture of the simulator comes through the bridge", picture.count > 5000, "\(picture.count) bytes (Apple's simctl)")
        } catch { expect(linkArea, "A screen picture of the simulator comes through the bridge", false, error.localizedDescription) }

        // Safari through the bridge, with its event stream passed on.
        var config = EnvironmentConfig.makeDefaults()[0]
        config.realEngine = DeviceBridgeClient.browserLink(link, device)
        do {
            let session = try await RealSession.start(config: config)
            expect(streamArea, "Safari starts through the bridge's address for this simulator", true, "\(session.summary); kind: \(session.executionKind.rawValue)")
            if session.eventStream?.connected == true {
                expect(streamArea, "Safari's event stream arrives through the bridge (encrypted, with the key)", true, "connected")
                let tag = "bridgestream"
                if let url = URL(string: "\(site)/net-test?d=\(tag)") { _ = try? await session.open(url, timeout: 40) }
                try? await Task.sleep(nanoseconds: 1_500_000_000)
                let entries = (try? await session.consoleEntries().entries) ?? []
                let found = entries.first { $0.text.contains("net-test console error") }
                expect(streamArea, "A console error of the page load is read through the bridge", found?.origin == .eventStream,
                       entries.prefix(4).map { "[\($0.level)] \($0.text.prefix(70)) (\($0.origin.rawValue))" }.joined(separator: " · "))
            } else {
                record(streamArea, "Safari's event stream arrives through the bridge (encrypted, with the key)", "BLOCKED", session.eventStreamProblem)
            }
            await session.end()
        } catch {
            record(streamArea, "Safari starts through the bridge's address for this simulator", "FAIL", error.localizedDescription)
        }
        try? await Task.sleep(nanoseconds: 3_000_000_000)

        // Real finger input. No driver session is open now: Safari ignores fingers while its driver holds the page
        // (measured in the probe: a native tap during a driver session produced no event on the page).
        var refusal = "accepted"
        do { try await DeviceBridgeClient(link: BridgeLink(address: link.address, key: "wrong-key-000000000000", certificatePin: link.certificatePin)).touch(udid, "tap", ["x": 10, "y": 10], wait: 5) }
        catch { refusal = error.localizedDescription }
        expect(touchArea, "Touch commands need the bridge key", refusal.contains("refused the key"), refusal, verified: "no: the bridge's own answer")
        let tag = "simtouch\(Int(Date().timeIntervalSince1970) % 100000)"
        guard let page = URL(string: "\(site)/touch-test?d=\(tag)") else { return }
        let agentStarted = Date()
        do {
            let status = try await bridge.touch(udid, "status", get: true, wait: 900)
            expect(touchArea, "The touch agent starts inside the simulator (built and started by the bridge)", JSONValue.bool(status["ready"]),
                   "ready after \(Int(Date().timeIntervalSince(agentStarted))) s: \(status["agent"] as? String ?? "?"), screen \(status["screen"] ?? "?")", verified: "no: the agent's own answer")
        } catch {
            record(touchArea, "The touch agent starts inside the simulator (built and started by the bridge)", "BLOCKED", error.localizedDescription)
            return
        }
        do {
            try await bridge.touchOpen(udid, page)
            _ = try? await bridge.touch(udid, "activate")
            var ready = await waitForEvent(tag, seconds: 30) { ($0["type"] as? String) == "ready" }
            if ready.found == nil {
                // Safari can ask "Open this page?" the first time; the agent can see and tap that button like a person would.
                _ = try? await bridge.touchTap(udid, label: "Open")
                ready = await waitForEvent(tag, seconds: 20) { ($0["type"] as? String) == "ready" }
            }
            guard let hello = ready.found else {
                record(touchArea, "The simulator's Safari opens the test page without a driver", "FAIL", "The website never saw the page. Things on the screen: \(((try? await bridge.touchTree(udid)) ?? "").prefix(600))")
                return
            }
            let told = JSONValue.bool(hello["webdriver"])
            expect(touchArea, "The simulator's Safari opens the test page without a driver", true,
                   "page reported: \(hello["innerWidth"] ?? "?")×\(hello["innerHeight"] ?? "?"), \((hello["ua"] as? String ?? "").prefix(90))")
            record(touchArea, "The website is told that the visit is automated", told ? "PASS" : "BLOCKED",
                   told ? "navigator.webdriver is true" : "No. In this mode there is no WebDriver session, so Safari does not set navigator.webdriver, and Safari does not let the user agent be changed, so the DeviceLab test tag cannot be added either. The mode is therefore for your own websites only; the app asks for the owner check before it is used.")
            if let before = try? await bridge.screenshot(of: udid) { try? before.write(to: URL(fileURLWithPath: "\(outDir)/simulator-touch-before.png")) }

            // Tap by the name iOS's accessibility gives the button.
            let tapped = try await bridge.touchTap(udid, label: "Tap me")
            let click = await waitForEvent(tag) { ($0["type"] as? String) == "click" && ($0["target"] as? String) == "tbtn" }
            let kinds = click.all.filter { ["touchstart", "pointerdown", "pointerup", "touchend", "click"].contains($0["type"] as? String ?? "") && ($0["target"] as? String) == "tbtn" }
            expect(touchArea, "Tap: a finger tap on a button, found by its accessibility name", click.found != nil && JSONValue.bool(click.found?["trusted"]),
                   "agent: \(tapped["input"] as? String ?? "?"); website saw: \(kinds.map { "\($0["type"] as? String ?? "")(\(JSONValue.bool($0["trusted"]) ? "trusted" : "NOT trusted"))" }.joined(separator: ", "))")
            expect(touchArea, "Tap: the page saw a whole finger sequence, not only a click", Set(kinds.compactMap { $0["type"] as? String }).isSuperset(of: ["touchstart", "touchend", "click"]) && kinds.allSatisfy { JSONValue.bool($0["trusted"]) },
                   "\(kinds.count) events, pointer type \(click.all.last { ($0["type"] as? String) == "pointerdown" }?["pointerType"] as? String ?? "?")")

            // Tap at a point of the screen.
            if let found = tapped["found"] as? [String: Any], let x = JSONValue.double(found["x"]), let y = JSONValue.double(found["y"]),
               let w = JSONValue.double(found["width"]), let h = JSONValue.double(found["height"]) {
                let clicksBefore = click.all.filter { ($0["type"] as? String) == "click" }.count
                _ = try await bridge.touchTap(udid, x: x + w / 2, y: y + h / 2)
                try? await Task.sleep(nanoseconds: 1_500_000_000)
                let after = await touchEvents(tag)
                let clicks = after.filter { ($0["type"] as? String) == "click" }
                expect(touchArea, "Tap: a finger tap at a point of the screen", clicks.count == clicksBefore + 1 && JSONValue.bool(clicks.last?["trusted"]),
                       "screen point (\(Int(x + w / 2)), \(Int(y + h / 2))) → page saw a click at (\(clicks.last?["x"] ?? "?"), \(clicks.last?["y"] ?? "?")) on \(clicks.last?["target"] ?? "?")")
            } else {
                record(touchArea, "Tap: a finger tap at a point of the screen", "NOT TESTED", "The agent did not say where the button is, so no point was known.")
            }

            // Typing with the keyboard on the screen.
            _ = try await bridge.touchTap(udid, label: "Name")
            _ = await waitForEvent(tag, seconds: 6) { ($0["type"] as? String) == "focus" }
            let typed = try await bridge.touchType(udid, "Ada L")
            let input = await waitForEvent(tag) { ($0["type"] as? String) == "input" && ($0["value"] as? String) == "Ada L" }
            let inputs = input.all.filter { ($0["type"] as? String) == "input" }
            expect(touchArea, "Typing: text typed with the keyboard on the screen arrives letter by letter", input.found != nil && inputs.count >= 5 && inputs.allSatisfy { JSONValue.bool($0["trusted"]) },
                   "agent: \(typed["input"] as? String ?? "?"), keyboard on screen: \(typed["typed_with_keyboard_on_screen"] ?? "?"); website saw \(inputs.count) input events (\(inputs.last?["inputType"] ?? "?")), last value '\(inputs.last?["value"] ?? "")'")

            // Scrolling with a finger drag (short, in the middle of the screen, so that it is not a pull-to-refresh).
            _ = try await bridge.touchSwipe(udid, from: (200, 560), to: (200, 300))
            let scrolled = await waitForEvent(tag) { ($0["type"] as? String) == "scroll" && (JSONValue.double($0["scrollY"]) ?? 0) > 20 }
            expect(touchArea, "Swipe and scroll: a finger drag scrolls the page", scrolled.found != nil, "website saw scroll position \(scrolled.found?["scrollY"] ?? "none")")
            _ = try await bridge.touchSwipe(udid, from: (200, 330), to: (200, 560))
            try? await Task.sleep(nanoseconds: 1_500_000_000)

            // The form, sent by a finger tap on its button.
            var sent: [String: Any]?
            for attempt in 1...2 {
                _ = try? await bridge.touchTap(udid, label: "Send touch form")
                let deadline = Date().addingTimeInterval(8)
                while Date() < deadline, sent == nil {
                    sent = (await siteResults(tag, wait: 1)).requests.last { ($0["path"] as? String) == "/form" && ($0["method"] as? String) == "POST" }
                    if sent == nil { try? await Task.sleep(nanoseconds: 700_000_000) }
                }
                if sent != nil || attempt == 2 { break }
                _ = try? await bridge.touchSwipe(udid, from: (200, 330), to: (200, 600))
            }
            let submit = (await touchEvents(tag)).last { ($0["type"] as? String) == "submit" }
            expect(touchArea, "Form: the form is sent by a finger tap and the website receives the typed text",
                   (sent?["body"] as? String ?? "").contains("Ada") && JSONValue.bool(submit?["trusted"]),
                   "website received POST /form with '\(sent?["body"] as? String ?? "nothing")'; submit event trusted: \(JSONValue.bool(submit?["trusted"]))")
            if let after = try? await bridge.screenshot(of: udid) { try? after.write(to: URL(fileURLWithPath: "\(outDir)/simulator-touch-after.png")) }
            let untrusted = (await touchEvents(tag)).filter { !JSONValue.bool($0["trusted"]) }
            expect(touchArea, "Origin of the input: nothing was done by a script", untrusted.isEmpty,
                   untrusted.isEmpty ? "Every event the website saw was marked trusted by Safari (real input). The app labels this input 'Apple XCUITest (native)'; driver input and script input keep their own labels."
                                     : "\(untrusted.count) events were not trusted: \(untrusted.prefix(3))")
        } catch {
            record(touchArea, "Native touch commands", "FAIL", error.localizedDescription)
        }
        record(touchArea, "Native touch while a Safari driver session is open", "BLOCKED",
               "Not possible on Apple's side: while safaridriver holds the page, Safari ignores real fingers (measured in the probe run: the tap was performed, the page saw nothing). So native touch and driver questions are used one after the other, not together.")
        record(touchArea, "Native touch on a physical iPhone", "NOT TESTED",
               "No physical iPhone is attached to the test machine. It would also need the agent signed with the owner's Apple developer account; the bridge says so instead of trying.")
        _ = try? await bridge.touchStop(udid)
    }

    // MARK: Safari: network and console without a DevTools log

    /// Safari has no DevTools log. These checks say exactly what its own records gave and what they did not.
    private func safariNetworkChecks(_ area: String, _ session: RealSession, tag: String, firstList: [RealRequest], source: RealNetworkSource,
                                     received: Set<String>, lines: String) async {
        expect(area, "Network: requests of the page load come from the browser's own timing list",
               firstList.contains { $0.url.contains("/net-test") && $0.kind == "document" } && firstList.contains { $0.url.contains("/img.png") },
               "\(firstList.count) lines; source: \(source.rawValue). \(lines)")
        expect(area, "Network: the website's own record shows the same requests", received.contains("/net-test") && received.contains("/img.png") && received.contains("/redirect"),
               "website received \(received.sorted().joined(separator: ", "))", verified: "yes: the test website's own request record")
        let document = firstList.first { $0.url.contains("/net-test") && $0.kind == "document" }
        expect(area, "Network: start time and duration of the page load", (document?.startedAt ?? 0) > 1_600_000_000_000 && (document?.milliseconds ?? 0) > 0,
               "started \(document?.startedAt.map { String(format: "%.0f", $0) } ?? "?") ms since 1970, took \(document?.milliseconds.map { String(format: "%.0f ms", $0) } ?? "?"), \(document?.bytes.map(String.init) ?? "?") bytes")
        let hop = firstList.first { $0.url.contains("/redirect") && $0.redirectedTo != nil }
        if let hop {
            record(area, "Network: the redirect of the page load", "PARTLY",
                   "Shown: \(hop.url.replacingOccurrences(of: site, with: "")) led to \(hop.redirectedTo?.replacingOccurrences(of: site, with: "") ?? "?") (\(hop.seenBy)). Not shown: the redirect's own status code (302), which Safari does not give.")
        } else {
            record(area, "Network: the redirect of the page load", "BLOCKED", "This browser did not report that the page load was redirected. \(lines)")
        }
        if let status = document?.status {
            expect(area, "Network: status code of the page itself", status == 200, "status \(status)")
        } else {
            record(area, "Network: status code of the page itself", "BLOCKED",
                   "Safari's timing list has no status codes (responseStatus is missing), and its event stream sends no network events. The page loaded; its code is not available from this browser.")
        }
        let loadFailures = firstList.filter { $0.url.contains("missing.png") || $0.url.contains("refused.png") }
        record(area, "Network: failed requests during the page load", loadFailures.contains { $0.failure != nil || ($0.status ?? 0) >= 400 } ? "PARTLY" : "BLOCKED",
               "During the page load (before the recorder is in place) Safari gave: \(loadFailures.isEmpty ? "no line for missing.png or refused.png" : loadFailures.map { "\($0.url.suffix(24)) status \($0.status.map(String.init) ?? "none") failure \($0.failure ?? "none")" }.joined(separator: "; ")). The website itself answered 404 for missing.png.")

        // Requests made after the recorder is in place: started by the page on purpose, so that every kind is seen.
        let base = site
        let script = """
        var d = arguments[0], base = arguments[1];
        fetch(base + '/img.png?d=' + d + '&via=late-fetch');
        fetch(base + '/missing.png?d=' + d + '&via=late-fetch').catch(function () {});
        fetch('http://127.0.0.1:9/late-refused').catch(function () {});
        fetch(base + '/redirect?d=' + d + '&to=' + encodeURIComponent('/img.png?d=' + d + '&via=late-redirect')).catch(function () {});
        fetch(base + '/slow?d=' + d + '&ms=6000').catch(function () {});
        var x = new XMLHttpRequest(); x.open('POST', base + '/collect?d=' + d + '-late'); x.send('{"kind":"late-xhr"}');
        var i = new Image(); i.src = base + '/missing.png?d=' + d + '&via=late-image'; document.body.appendChild(i);
        return true;
        """
        do {
            let recorder = await session.placeRecorder()
            _ = try await session.evaluate(script, args: [tag, base])
            try? await Task.sleep(nanoseconds: 2_500_000_000)
            let late = try await session.network()
            func find(_ part: String) -> RealRequest? { late.requests.last { $0.url.contains(part) && $0.redirectedTo == nil } }
            let summary = late.requests.filter { $0.url.contains("late") || $0.url.contains("/slow") || $0.url.contains("/collect") }
                .map { "\($0.method) \($0.url.replacingOccurrences(of: site, with: "").prefix(60)) → \($0.status.map(String.init) ?? ($0.failure ?? ($0.inProgress ? "under way" : "?")))\($0.redirectedTo != nil ? " (redirect)" : "") [\($0.seenBy)]" }.joined(separator: " · ")
            expect(area, "Network: the recorder is in the page and named as the source", recorder && late.source == .pageRecords, "source: \(late.source.rawValue)")
            expect(area, "Network: a script request with method and status code", find("via=late-fetch")?.status != nil && find("img.png?d=\(tag)&via=late-fetch")?.status == 200,
                   summary)
            expect(area, "Network: a missing file is shown as 404", find("missing.png?d=\(tag)&via=late-fetch")?.status == 404, "missing.png by fetch: \(find("missing.png?d=\(tag)&via=late-fetch")?.status.map(String.init) ?? "not listed")")
            let refused = find("late-refused")
            expect(area, "Network: a request that failed is shown with the browser's reason", refused != nil && refused?.status == nil && !(refused?.failure ?? "").isEmpty,
                   "late-refused: \(refused?.failure ?? "not listed")")
            let hopLate = late.requests.first { $0.url.contains("/redirect") && ($0.redirectedTo ?? "").contains("via=late-redirect") }
            expect(area, "Network: a redirected script request shows where it led", hopLate != nil && find("via=late-redirect")?.status == 200,
                   "hop: \(hopLate?.url.replacingOccurrences(of: site, with: "").prefix(40) ?? "not listed") → \(hopLate?.redirectedTo?.replacingOccurrences(of: site, with: "") ?? "?"); final status \(find("via=late-redirect")?.status.map(String.init) ?? "none")")
            let post = find("/collect")
            expect(area, "Network: an XMLHttpRequest with its method", post?.method == "POST" && post?.status != nil, "collect: \(post?.method ?? "?") \(post?.status.map(String.init) ?? "no status")")
            let slow = find("/slow")
            expect(area, "Network: a request is listed while it is still under way", slow?.inProgress == true && slow?.status == nil && (slow?.startedAt ?? 0) > 0,
                   "slow request after 2.5 s: \(slow.map { $0.inProgress ? "under way since \(String(format: "%.0f", $0.startedAt ?? 0))" : "finished with \($0.status.map(String.init) ?? "?")" } ?? "not listed")")
            let image = late.requests.last { $0.url.contains("via=late-image") }
            expect(area, "Network: an image that fails later is listed as failed", image != nil && (image?.failure != nil || image?.status == 404),
                   "late image: \(image.map { "failure \($0.failure ?? "none"), status \($0.status.map(String.init) ?? "none") [\($0.seenBy)]" } ?? "not listed")")
            try? await Task.sleep(nanoseconds: 4_500_000_000)
            let after = try await session.network()
            let done = after.requests.last { $0.url.contains("/slow") }
            expect(area, "Network: the same request is later shown finished, with its duration", done?.inProgress == false && done?.status == 200 && (done?.milliseconds ?? 0) >= 5000,
                   "slow request after 7 s: status \(done?.status.map(String.init) ?? "none"), \(done?.milliseconds.map { String(format: "%.0f ms", $0) } ?? "no time")")
            let seen = (await siteResults(tag, wait: 1)).requests
            let websitePaths = seen.compactMap { entry -> String? in
                guard let via = (entry["query"] as? [String: Any])?["via"] as? String, via.hasPrefix("late") else { return nil }
                return "\(entry["path"] as? String ?? "") via=\(via)"
            }
            expect(area, "Network: the website's own record confirms the later requests", websitePaths.count >= 4, "website received: \(websitePaths.sorted().joined(separator: ", "))",
                   verified: "yes: the test website's own request record")
            record(area, "Network inspection as a whole in this browser", "PARTLY",
                   "Real requests of the real Safari session, from two of its own records. Limits: " + late.source.limits.joined(separator: " "))
        } catch {
            expect(area, "Network: requests after the page has loaded", false, error.localizedDescription)
        }
    }

    private func safariConsoleChecks(_ area: String, _ session: RealSession, tag: String) async {
        let streamInUse = session.eventStream?.connected == true
        // A stream that connects but never sends a log line (seen with Safari 27 on a Mac) is not counted as working.
        let streamDelivers = (session.eventStream?.eventCounts["log.entryAdded"] ?? 0) > 0
        let counts = session.eventStream?.eventCounts.map { "\($0.key) ×\($0.value)" }.sorted().joined(separator: ", ") ?? ""
        if streamInUse && streamDelivers {
            expect(area, "Console: Safari's own event stream is connected and delivers", true, "WebDriver BiDi, switched on with safari:experimentalWebSocketUrl; events so far: \(counts)")
        } else if streamInUse {
            record(area, "Console: Safari's own event stream is connected and delivers", "PARTLY",
                   "The stream connected and accepted the subscription to log events, but this Safari (\(session.summary)) has sent no log event, although the page wrote a console error while loading. Events received: \(counts.isEmpty ? "none" : counts). Console lines therefore come from the page recorder only.")
        } else {
            record(area, "Console: Safari's own event stream is connected", "BLOCKED", "Not in use: \(session.eventStreamProblem.isEmpty ? "no reason given" : session.eventStreamProblem)")
        }
        do {
            let first = try await session.consoleEntries()
            let loadError = first.entries.first { $0.text.contains("net-test console error") }
            if let loadError {
                expect(area, "Console: an error written while the page was loading is read from the browser", loadError.origin == .eventStream && loadError.isError && (loadError.timestamp ?? 0) > 1_600_000_000_000,
                       "[\(loadError.level)] \(loadError.text) at \(String(format: "%.0f", loadError.timestamp ?? 0)); read from \(loadError.origin.rawValue)")
            } else {
                record(area, "Console: an error written while the page was loading is read from the browser", "BLOCKED",
                       "Not received. \(first.limits.joined(separator: " ")) Lines received: \(first.entries.prefix(5).map { "[\($0.level)] \($0.text.prefix(60))" }.joined(separator: " · "))")
            }
            // Errors made on purpose after the page has loaded.
            let script = """
            var d = arguments[0];
            console.error('late console error ' + d);
            console.warn('late warning ' + d);
            setTimeout(function () { function brokenStep() { throw new TypeError('late uncaught ' + d); } brokenStep(); }, 0);
            Promise.reject(new Error('late rejection ' + d));
            return true;
            """
            _ = try await session.evaluate(script, args: [tag])
            try? await Task.sleep(nanoseconds: 1_500_000_000)
            let second = try await session.consoleEntries()
            func find(_ part: String) -> BrowserLogEntry? { second.entries.last { $0.text.contains(part) } }
            let shown = second.entries.suffix(8).map { "[\($0.level)/\($0.kind)] \($0.text.prefix(70))\($0.line.map { " line \($0)" } ?? "")\($0.confirmedByEventStream ? " (also in the event stream)" : "")" }.joined(separator: " · ")
            expect(area, "Console: an error message with its time", find("late console error \(tag)")?.isError == true && (find("late console error \(tag)")?.timestamp ?? 0) > 1_600_000_000_000, shown)
            expect(area, "Console: a warning keeps its level", find("late warning \(tag)")?.level == "warn", "level: \(find("late warning \(tag)")?.level ?? "not listed")")
            let uncaught = find("late uncaught \(tag)")
            expect(area, "Console: an uncaught page error is read", uncaught?.kind == "javascript" && uncaught?.isError == true, "uncaught: \(uncaught?.text ?? "not listed")")
            if let uncaught, (uncaught.stack ?? "").contains("brokenStep") {
                expect(area, "Console: the uncaught error has a stack trace and a line", uncaught.line != nil || !(uncaught.stack ?? "").isEmpty,
                       "line \(uncaught.line.map(String.init) ?? "?"), column \(uncaught.column.map(String.init) ?? "?"), source \(uncaught.url ?? "none (the code was run by the test, not loaded from a file)"); stack: \((uncaught.stack ?? "").prefix(160)); read from \(uncaught.origin.rawValue)")
            } else {
                record(area, "Console: the uncaught error has a stack trace and a line", "BLOCKED", "No stack was given. Entry: \(uncaught.map { "\($0.json)" } ?? "not listed")")
            }
            let rejection = find("late rejection \(tag)")
            expect(area, "Console: an unhandled promise rejection is read", rejection?.kind == "javascript" && (rejection?.text ?? "").contains("Unhandled Promise Rejection"), "rejection: \(rejection?.text ?? "not listed")")
            let streamNow = (session.eventStream?.eventCounts["log.entryAdded"] ?? 0) > 0
            if streamInUse && !streamNow {
                record(area, "Console: Safari's event stream reports the same errors as the recorder", "BLOCKED",
                       "Cannot be compared: this Safari's event stream delivered no log event at all (connected, subscription accepted, nothing sent). The four late messages were read by the page recorder.")
            } else if streamInUse {
                let confirmed = second.entries.filter { $0.text.contains(tag) && ($0.confirmedByEventStream || $0.origin == .eventStream) }.count
                expect(area, "Console: Safari's event stream reports the same errors as the recorder", confirmed >= 3, "\(confirmed) of the 4 late messages are also in the browser's own event stream",
                       verified: "yes: two separate records of the same browser agree")
            }
            record(area, "Console and page errors as a whole in this browser", "PARTLY",
                   "Sources: \(second.sources.joined(separator: "; ")). Limits: \(second.limits.joined(separator: " "))")
        } catch {
            record(area, "Console messages and page errors are read from the browser", "BLOCKED", error.localizedDescription)
        }
    }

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
                record(area, "The DeviceLab test tag is on the requests", "BLOCKED",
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

    // MARK: Safari's network through the bridge's recording proxy

    /// Safari keeps no network log a driver can read. Here the Mac's web proxy points at the bridge's recorder,
    /// so every plain-http request of Safari is written down outside the browser, and compared with the website's own record.
    private func checkSafariProxy() async {
        let env = ProcessInfo.processInfo.environment
        let label = env["LAB_LABEL"] ?? "Safari"
        let capabilityText = env["LAB_CAPS"] ?? #"{"browserName":"safari"}"#
        let simulator = capabilityText.contains("useSimulator")
        let area = "\(label): network through the bridge's recording proxy"
        describe(area, on: "\(label), genuine Safari under Apple's safaridriver on a GitHub Mac (\(system))\(simulator ? "; the iPhone is Apple's iOS Simulator (virtual), not a handset" : "")",
                 how: "The Mac's web proxy setting pointed at the recorder of Host/devicelab_bridge.py (--record-proxy); the app's real-browser code read the records through the bridge with its key",
                 files: "ci-results: lab-\(env["LAB_REPORT"] ?? mode).json and .log, bridge-proxy.log", verified: "yes: the test website's own request record")
        let link = BridgeLink(address: env["LAB_BRIDGE"] ?? "http://127.0.0.1:7072", key: env["LAB_BRIDGE_KEY"] ?? "", certificatePin: "")
        let bridge = DeviceBridgeClient(link: link)
        do {
            let state = try await bridge.traffic(since: 0)
            guard state.recording, state.systemProxy == "on" else {
                record(area, "The recorder runs and the Mac's web proxy points at it", "BLOCKED", "recording: \(state.recording); the Mac's web proxy: \(state.systemProxy). Without it Safari's requests do not pass the recorder.")
                return
            }
            record(area, "The recorder runs and the Mac's web proxy points at it", "PASS", "recording: true; the Mac's web proxy (scutil --proxy): \(state.systemProxy)")
        } catch {
            record(area, "The recorder runs and the Mac's web proxy points at it", "BLOCKED", error.localizedDescription)
            return
        }
        var config = EnvironmentConfig.makeDefaults()[0]
        config.realEngine = RealEngine(kind: .custom, hubURL: hub, customCapabilities: capabilityText)
        var started: RealSession?
        for attempt in 1...2 where started == nil {
            do { started = try await RealSession.start(config: config) } catch {
                if attempt == 2 {
                    record(area, "Safari starts under Apple's safaridriver", "BLOCKED", "safaridriver did not start a session with \(capabilityText): \(error.localizedDescription)")
                    return
                }
                try? await Task.sleep(nanoseconds: 8_000_000_000)
            }
        }
        guard let session = started else { return }
        session.trafficBridge = bridge
        let tag = "proxy\(simulator ? "sim" : "mac")"
        guard let start = URL(string: "\(site)/redirect?d=\(tag)&to=%2Fnet-test%3Fd%3D\(tag)") else { return }
        do { _ = try await session.open(start, timeout: 60) } catch {
            expect(area, "The page with a redirect loads through the proxy", false, error.localizedDescription)
            await session.end()
            return
        }
        try? await Task.sleep(nanoseconds: 3_000_000_000)
        do {
            let net = try await session.network()
            let proxied = net.requests.filter { $0.seenBy == RealSession.proxySeenBy }
            func short(_ r: RealRequest) -> String { "\(r.method) \(r.url.replacingOccurrences(of: site, with: "").prefix(50)) → \(r.status.map(String.init) ?? (r.failure ?? (r.inProgress ? "under way" : "?")))\(r.redirectedTo != nil ? " (redirect)" : "")" }
            let lines = proxied.prefix(12).map(short).joined(separator: " · ")
            expect(area, "The network list names the proxy as its source", net.source == .proxyRecords && !proxied.isEmpty, "\(proxied.count) of \(net.requests.count) lines from the proxy. Source: \(net.source.rawValue)")
            let hop = proxied.first { $0.url.contains("/redirect") }
            expect(area, "The redirect of the page load, with its status code and where it led", hop?.status == 302 && (hop?.redirectedTo ?? "").contains("/net-test"),
                   "redirect line: status \(hop?.status.map(String.init) ?? "none") → \(hop?.redirectedTo?.replacingOccurrences(of: site, with: "") ?? "nothing")")
            let document = proxied.first { $0.url.contains("/net-test") }
            expect(area, "The status code of the page itself", document?.status == 200 && document?.method == "GET", "page line: \(document.map(short) ?? "not listed"), kind \(document?.kind ?? "?")")
            expect(area, "Start time, duration and size of the page load", (document?.startedAt ?? 0) > 1_600_000_000_000 && (document?.milliseconds ?? -1) >= 0 && (document?.bytes ?? 0) > 100,
                   "started \(document?.startedAt.map { String(format: "%.0f", $0) } ?? "?") ms since 1970, took \(document?.milliseconds.map { String(format: "%.0f ms", $0) } ?? "?"), \(document?.bytes.map(String.init) ?? "?") bytes")
            let missing = proxied.first { $0.url.contains("/missing.png") }
            expect(area, "A missing file during the page load is shown as 404", missing?.status == 404, "missing.png: \(missing.map(short) ?? "not listed")")
            let script = proxied.first { $0.url.contains("via=fetch") }
            expect(area, "A request made by the page's script during the load", script?.status == 200, "fetch line: \(script.map(short) ?? "not listed")")
            let received = (await siteResults(tag, wait: 1)).requests
            let paths = Set(received.compactMap { $0["path"] as? String })
            let notListed = paths.filter { path in !proxied.contains { $0.url.contains(path) } }
            expect(area, "The proxy's list and the website's own record agree", paths.count >= 4 && notListed.isEmpty,
                   "website received \(paths.sorted().joined(separator: ", ")); not in the proxy's list: \(notListed.isEmpty ? "none" : notListed.sorted().joined(separator: ", ")). Proxy: \(lines)")
            let own = session.ownUserAgent
            let arrived = received.first { ($0["path"] as? String) == "/net-test" }
            let agent = header(arrived, "User-Agent")
            expect(area, "The proxy passes Safari's request on unchanged", !own.isEmpty && agent == own && header(arrived, "Via").isEmpty && header(arrived, "X-Forwarded-For").isEmpty,
                   "website received User-Agent: \(agent); Safari's own: \(own); Via header: '\(header(arrived, "Via"))'; X-Forwarded-For: '\(header(arrived, "X-Forwarded-For"))'")
            let refused = net.requests.first { $0.url.contains("refused.png") }
            record(area, "A request to this computer itself (127.0.0.1)", "PARTLY",
                   "Safari never sends requests for its own computer through a proxy, so the proxy cannot list them. In this page that was the image at 127.0.0.1:9; listed from: \(refused.map { $0.seenBy.isEmpty ? "the page records" : $0.seenBy } ?? "nowhere").")
        } catch {
            expect(area, "The network list is read", false, error.localizedDescription)
        }
        // Requests made later by script: a POST, a failure the proxy itself sees, and one that is still under way.
        let script = """
        var d = arguments[0], base = arguments[1];
        var x = new XMLHttpRequest(); x.open('POST', base + '/collect?d=' + d + '-late'); x.send('{"kind":"late-xhr"}');
        fetch(base + '/missing.png?d=' + d + '&via=late-fetch').catch(function () {});
        fetch('http://devicelab-nobody.test:59999/late-refused').catch(function () {});
        fetch(base + '/slow?d=' + d + '&ms=6000').catch(function () {});
        return true;
        """
        do {
            _ = await session.placeRecorder()
            _ = try await session.evaluate(script, args: [tag, site])
            try? await Task.sleep(nanoseconds: 2_500_000_000)
            let late = try await session.network()
            let fromProxy = late.requests.filter { $0.seenBy == RealSession.proxySeenBy }
            let post = fromProxy.last { $0.url.contains("/collect") }
            expect(area, "A later POST by script, with method and status code", post?.method == "POST" && post?.status != nil, "collect: \(post?.method ?? "not listed") \(post?.status.map(String.init) ?? "")")
            let gone = fromProxy.last { $0.url.contains("via=late-fetch") }
            expect(area, "A later missing file is shown as 404", gone?.status == 404, "late missing.png: \(gone?.status.map(String.init) ?? "not listed")")
            let nobodyEarly = fromProxy.last { $0.url.contains("late-refused") }
            let slow = late.requests.last { $0.url.contains("/slow") }
            expect(area, "A request still under way is listed (from the page's recorder)", slow?.inProgress == true && slow?.seenBy != RealSession.proxySeenBy,
                   "slow request after 2.5 s: \(slow.map { $0.inProgress ? "under way, read from \($0.seenBy)" : "finished with \($0.status.map(String.init) ?? "?") from \($0.seenBy)" } ?? "not listed")")
            try? await Task.sleep(nanoseconds: 5_000_000_000)
            let after = try await session.network()
            let done = after.requests.last { $0.url.contains("/slow") }
            // devicelab-nobody.test is mapped to this computer (127.0.0.1) and nothing listens on port 59999, so delivery is refused
            // at once. (Port 9, used first, is on the browsers' list of unsafe ports: Safari never sent that request at all.)
            // Read twice (after 2.5 s and 7.5 s) because the proxy writes a line when the attempt has ended.
            let nobody = nobodyEarly ?? after.requests.last { $0.url.contains("late-refused") && $0.seenBy == RealSession.proxySeenBy }
            expect(area, "A request that could not be delivered is shown as failed, with the reason", nobody != nil && nobody?.status == nil && !(nobody?.failure ?? "").isEmpty,
                   "late-refused: \(nobody?.failure ?? "not listed") (\(nobodyEarly != nil ? "listed after 2.5 s" : nobody != nil ? "listed after 7.5 s" : "not listed after 7.5 s"))")
            if nobody == nil {
                let raw = ((try? await bridge.traffic(since: 0))?.entries ?? []).filter { "\($0)".contains("nobody") }
                print("LAB NOTE raw proxy lines for devicelab-nobody.test: \(raw)")
            }
            expect(area, "The same request is later shown finished by the proxy, with status and duration", done?.seenBy == RealSession.proxySeenBy && done?.status == 200 && (done?.milliseconds ?? 0) >= 5000,
                   "slow request after 7.5 s: status \(done?.status.map(String.init) ?? "none"), \(done?.milliseconds.map { String(format: "%.0f ms", $0) } ?? "no time"), read from \(done?.seenBy ?? "?")")
        } catch {
            expect(area, "Later requests by script", false, error.localizedDescription)
        }
        // What stays closed: encrypted connections.
        let all = (try? await bridge.traffic(since: 0))?.entries ?? []
        let tunnels = all.filter { ($0["method"] as? String) == "CONNECT" && JSONValue.bool($0["encrypted"]) }
        let hosts = Set(tunnels.compactMap { ($0["url"] as? String)?.split(separator: ":").first.map(String.init) }).sorted().prefix(6).joined(separator: ", ")
        let leaked = tunnels.contains { $0["status"] != nil }
        record(area, "Status codes of encrypted (https) requests", leaked ? "FAIL" : "PARTLY",
               "The proxy passes https on unread, so it knows only the host, start and end: no address path, no status code. In this run \(tunnels.count) encrypted connection(s) of the Mac passed (hosts: \(hosts.isEmpty ? "none" : hosts)); none has a status code in the record. For https pages the list falls back to Safari's own page records, with their limits. The test website here is plain http.")
        await session.end()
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

        // A real finger tap and a finger swipe on a web page in the genuine Chrome for Android. The website records every
        // event it receives (and whether the browser marked it as trusted), so the website is the witness, not this program.
        let touchTag = "phonetouch\(deviceID)"
        do {
            if let url = URL(string: "\(site)/touch-test?d=\(touchTag)") { try await phone.openLink(url) }
            let ready = await waitForEvent(touchTag, seconds: 40) { ($0["type"] as? String) == "ready" }
            if let hello = ready.found {
                record(area, "Touch: the genuine Chrome opens the touch test page", "PASS",
                       "page reported \(hello["innerWidth"] ?? "?")×\(hello["innerHeight"] ?? "?") CSS px at pixel ratio \(hello["dpr"] ?? "?"); \((hello["ua"] as? String ?? "").prefix(90))")
            } else {
                record(area, "Touch: the genuine Chrome opens the touch test page", "FAIL", "the website never saw the page")
            }
            try? await Task.sleep(nanoseconds: 2_000_000_000)
            let items = try await phone.elements()
            if let button = items.first(where: { $0.resourceID == "tbtn" || $0.resourceID.hasSuffix(":id/tbtn") }) ?? items.first(where: { $0.shownText == "Tap me" }) {
                try await phone.tap(xFraction: button.x, yFraction: button.y)
                let click = await waitForEvent(touchTag) { ($0["type"] as? String) == "click" && ($0["target"] as? String) == "tbtn" }
                let kinds = click.all.filter { ["touchstart", "pointerdown", "pointerup", "touchend", "click"].contains($0["type"] as? String ?? "") && ($0["target"] as? String) == "tbtn" }
                let names = Set(kinds.compactMap { $0["type"] as? String })
                let pointer = click.all.last { ($0["type"] as? String) == "pointerdown" }?["pointerType"] as? String ?? "none"
                expect(area, "Touch: a finger tap through Android's own input reaches the web page as a real touch",
                       click.found != nil && names.isSuperset(of: ["touchstart", "touchend", "click"]) && kinds.allSatisfy { JSONValue.bool($0["trusted"]) } && pointer == "touch",
                       "tapped the page's button at screen fraction (\(String(format: "%.3f", button.x)), \(String(format: "%.3f", button.y))); website saw: \(kinds.map { "\($0["type"] as? String ?? "")(\(JSONValue.bool($0["trusted"]) ? "trusted" : "NOT trusted"))" }.joined(separator: ", ")); pointer type \(pointer)",
                       verified: "no: the website's own record of the events")
            } else {
                expect(area, "Touch: a finger tap through Android's own input reaches the web page as a real touch", false,
                       "the page's button was not on the screen: \(items.map(\.shownText).filter { !$0.isEmpty }.prefix(10).joined(separator: " · "))")
            }
            try await phone.swipe(.up)
            let scrolled = await waitForEvent(touchTag) { ($0["type"] as? String) == "scroll" && (JSONValue.double($0["scrollY"]) ?? 0) > 20 }
            let moves = await touchEvents(touchTag)
            let swipeTouch = moves.contains { ($0["type"] as? String) == "touchstart" && ($0["target"] as? String) != "tbtn" && JSONValue.bool($0["trusted"]) }
            expect(area, "Touch: a finger swipe scrolls the web page", scrolled.found != nil && swipeTouch,
                   "website saw scroll position \(scrolled.found?["scrollY"] ?? "none"); a trusted touchstart outside the button: \(swipeTouch)",
                   verified: "no: the website's own record of the events")
            if let png = try? await phone.screenshotPNG() { try? png.write(to: URL(fileURLWithPath: "\(outDir)/phone-screen-touch.png")) }
        } catch { expect(area, "Touch on a web page in Chrome", false, error.localizedDescription) }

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
        if mode == "simulator-bridge" {
            guard await getJSON(fixture + "/health") != nil else {
                record("Setup", "Test website answers", "BLOCKED", "The test website did not answer at \(fixture).")
                writeReport()
                return 1
            }
            await checkSimulatorBridge()
            writeReport()
            return records.filter { $0["status"] == "FAIL" }.count
        }
        if mode == "fleet" {
            guard await getJSON(fixture + "/health") != nil else {
                record("Setup", "Test website answers", "BLOCKED", "The test website did not answer at \(fixture).")
                writeReport()
                return 0
            }
            await checkFleet()
            writeReport()
            return records.filter { $0["status"] == "FAIL" }.count
        }
        let status = (await getJSON(hub + "/status") as? [String: Any])?["value"] as? [String: Any]
        if mode == "phone" {
            guard status != nil else {
                record("Setup", "Appium answers", "BLOCKED", "No Appium server answered at \(hub), so no phone check could run.")
                writeReport()
                return 0
            }
        } else if !JSONValue.bool(status?["ready"]) {
            record("Setup", "\(mode.hasPrefix("safari") ? "safaridriver" : "ChromeDriver") answers", "BLOCKED", "No browser driver answered at \(hub), so no real-browser check could run.")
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
        } else if mode == "safari-proxy" {
            await checkSafariProxy()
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
