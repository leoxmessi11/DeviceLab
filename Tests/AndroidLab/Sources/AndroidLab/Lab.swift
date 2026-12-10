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
            try? data.write(to: URL(fileURLWithPath: "\(outDir)/lab-\(mode).json"))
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
                requests = (all["requests"] as? [Any] ?? []).compactMap { $0 as? [String: Any] }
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
        await session.end()
    }

    // MARK: Run

    func run() async -> Int {
        try? FileManager.default.createDirectory(atPath: outDir, withIntermediateDirectories: true)
        let status = (await getJSON(hub + "/status") as? [String: Any])?["value"] as? [String: Any]
        guard JSONValue.bool(status?["ready"]) else {
            record("Setup", "ChromeDriver answers", "BLOCKED", "No ChromeDriver answered at \(hub), so no real-browser check could run.")
            writeReport()
            return 0
        }
        guard await getJSON(fixture + "/health") != nil else {
            record("Setup", "Test website answers", "BLOCKED", "The test website did not answer at \(fixture).")
            writeReport()
            return 0
        }
        if android {
            for id in 2...5 {
                await checkOwnBrowser(deviceID: id, capabilities: ["browserName": "chrome", "goog:chromeOptions": ["androidPackage": "com.android.chrome"]], interact: id == 2)
            }
        } else {
            await checkChromeProfile(deviceID: 2)
            await checkOwnBrowser(deviceID: 4, capabilities: ["browserName": "chrome", "goog:chromeOptions": ["args": ["--headless=new", "--window-size=1200,900"]]], interact: true)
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
