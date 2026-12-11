import Foundation
import Network
import UIKit
import WebKit

private struct PageMetrics: Decodable {
    var title: String?
    var href: String?
    var ttfb: Double?
    var dcl: Double?
    var load: Double?
    var transferKB: Double?
    var resourceCount: Int?
    var viewportWidth: Int?
    var docWidth: Int?
    var docHeight: Int?
    var viewportMeta: Bool?
    var smallTapTargets: Int?
    var smallText: Int?
    var forms: Int?
    var unlabeledInputs: Int?
    var links: [String]?
    var failedResources: Int?
    var slowest: [ResourceEntry]?
}

/// Runs real website tests inside the device environments. Only domains the
/// user has confirmed they own or may test are allowed.
@MainActor
final class TestRunner: ObservableObject {
    unowned let app: AppState
    @Published var isRunning = false
    @Published var progress: [Int: String] = [:]
    /// False while a test runs for Claude with the user's "Take screenshots" permission switched off.
    private var savesScreenshots = true

    init(app: AppState) { self.app = app }

    func authorizedURL(_ text: String) throws -> URL {
        guard let url = BrowserTab.normalize(text), url.scheme?.hasPrefix("http") == true else {
            throw LabError("\"\(text)\" is not a valid http(s) web address.")
        }
        guard app.isAuthorized(url) else {
            throw LabError("\(url.host ?? text) is not on your authorized-domains list. Add it in Privacy → Authorized domains after confirming you own it or have permission to test it.")
        }
        return url
    }

    // MARK: Compatibility test

    func runCompatibility(url text: String, deviceIDs: [Int], actor: Actor, screenshots: Bool = true) async throws -> TestRun {
        guard !isRunning else { throw LabError("A test is already running. Wait for it to finish.", recoverable: true) }
        let url = try authorizedURL(text)
        let ids = deviceIDs.isEmpty ? app.runtimes.map(\.id) : Array(Set(deviceIDs)).sorted()
        for id in ids { _ = try app.requireRuntime(id) }
        isRunning = true
        progress = [:]
        savesScreenshots = screenshots
        defer { isRunning = false; progress = [:]; savesScreenshots = true }
        app.log(actor, "Compatibility test", "Started on devices \(ids.map(String.init).joined(separator: ", ")) for \(url.absoluteString.withoutLogin)")

        let baselines = latestBaselines(for: url.absoluteString.withoutLogin)
        var results: [DeviceTestResult] = []
        await withTaskGroup(of: DeviceTestResult.self) { group in
            for id in ids {
                group.addTask { @MainActor in await self.testDevice(id, url: url, baseline: baselines[id]) }
            }
            for await result in group { results.append(result) }
        }
        // Stopped (for example with Claude's Stop button): nothing half-finished is saved.
        if Task.isCancelled {
            app.log(actor, "Compatibility test", "Stopped before it finished", success: false)
            throw LabError("The test was stopped before it finished.")
        }
        results.sort { $0.deviceID < $1.deviceID }
        let notes = crossDeviceNotes(results)
        let failed = results.filter { $0.verdict == .failed }.count
        let warned = results.filter { $0.verdict == .warning }.count
        let summary = "\(results.count) device(s): \(results.count - failed - warned) passed, \(warned) with warnings, \(failed) failed."
        let run = TestRun(kind: "Compatibility", url: url.absoluteString.withoutLogin, requestedBy: actor, results: results,
                          crossDeviceNotes: notes, summary: summary)
        app.data.testRuns.insert(run, at: 0)
        app.log(actor, "Compatibility test", summary, success: failed == 0)
        return run
    }

    private func latestBaselines(for url: String) -> [Int: String] {
        var map: [Int: String] = [:]
        for run in app.data.testRuns where run.url == url {
            for r in run.results where map[r.deviceID] == nil {
                if let file = r.screenshotFile { map[r.deviceID] = file }
            }
        }
        return map
    }

    private func testDevice(_ id: Int, url: URL, baseline: String?) async -> DeviceTestResult {
        let started = Date()
        guard let runtime = app.runtime(id) else {
            return failure(id, name: "Device \(id)", url: url, message: "Device not found", started: started, attempts: 0)
        }
        let config = runtime.config
        var result = DeviceTestResult(deviceID: id, deviceName: config.title, url: url.absoluteString.withoutLogin, verdict: .passed,
                                      issues: [], brokenLinks: [], jsErrors: [], slowestResources: [], durationSeconds: 0, attempts: 0)
        progress[id] = "Starting session"
        let tab: BrowserTab
        do { tab = try await runtime.ensureTab() } catch {
            return failure(id, name: config.title, url: url, message: "Session could not start: \(error.localizedDescription)", started: started, attempts: 0)
        }
        runtime.status = .testing
        defer { if runtime.status == .testing { runtime.status = .active } }
        // The test stays on authorized domains, also when the page redirects somewhere else.
        app.guardAutomation(tab, seconds: config.testingProfile.loadTimeout * 2 + 90)

        // Load, retrying once when the failure looks temporary.
        var outcome: LoadOutcome?
        var lastError: Error?
        for attempt in 1...2 {
            result.attempts = attempt
            progress[id] = attempt == 1 ? "Loading page" : "Retrying load"
            do {
                // Automated loads keep a polite pace, also when the user started the test.
                try app.checkAutomatedRate(url, actor: .system)
                outcome = try await tab.load(url, timeout: config.testingProfile.loadTimeout)
                break
            } catch {
                lastError = error
                if Task.isCancelled || (error as? LabError)?.recoverable != true { break }
            }
        }
        if Task.isCancelled {
            return failure(id, name: config.title, url: url, message: "The test was stopped.", started: started, attempts: result.attempts)
        }
        guard let outcome else {
            var r = failure(id, name: config.title, url: url, message: "Page did not load: \(lastError?.localizedDescription ?? "unknown error")",
                            started: started, attempts: result.attempts)
            r.jsErrors = tab.jsErrors
            return r
        }
        result.finalURL = outcome.finalURL?.withoutLogin
        result.pageTitle = outcome.title
        result.httpStatus = outcome.httpStatus
        // Safety net: a page that ended up on a site that is not authorized is not measured.
        if let landed = outcome.finalURL.flatMap({ URL(string: $0) }), landed.scheme?.hasPrefix("http") == true, !app.isAuthorized(landed) {
            tab.open(URL(string: "about:blank")!)
            return failure(id, name: config.title, url: url,
                           message: "The page moved on to \(landed.host ?? landed.absoluteString), which is not on your authorized-domains list. The test was stopped there.",
                           started: started, attempts: result.attempts)
        }

        // Let late scripts and resources settle, then measure inside the page.
        progress[id] = "Measuring"
        try? await Task.sleep(nanoseconds: 1_500_000_000)
        // WebKit can report "finished" before the title is set; read it again once settled.
        if let settled = tab.webView.title, !settled.isEmpty { result.pageTitle = settled }
        var metrics: PageMetrics?
        var linkCheckNote: String?
        if config.javaScriptEnabled {
            if let json = try? await tab.runJS(WebScripts.collectMetrics), let data = json.data(using: .utf8) {
                metrics = try? JSONDecoder().decode(PageMetrics.self, from: data)
            }
        }
        if let m = metrics {
            result.ttfbMs = m.ttfb; result.domContentLoadedMs = m.dcl; result.loadMs = m.load
            result.transferKB = m.transferKB; result.resourceCount = m.resourceCount
            result.viewportWidth = m.viewportWidth; result.documentWidth = m.docWidth; result.documentHeight = m.docHeight
            result.hasViewportMeta = m.viewportMeta; result.smallTapTargets = m.smallTapTargets; result.smallTextElements = m.smallText
            result.formCount = m.forms; result.unlabeledInputs = m.unlabeledInputs
            result.failedResources = m.failedResources; result.slowestResources = m.slowest ?? []
        }
        result.jsErrors = tab.jsErrors

        // Screenshot and comparison with this device's previous run of the same URL.
        if savesScreenshots { progress[id] = "Screenshot" }
        if savesScreenshots, let image = await tab.snapshot(), let png = image.pngData() {
            let name = "D\(id)-\(AppState.fileStamp()).png"
            if (try? SecureStore.writeProtected(png, to: SecureStore.screenshotDirectory.appendingPathComponent(name))) != nil {
                result.screenshotFile = name
            }
            if let baseline, let old = UIImage(contentsOfFile: SecureStore.screenshotDirectory.appendingPathComponent(baseline).path) {
                result.baselineDiffPercent = ImageDiff.percentDifference(old, image)
            }
        }

        // Navigation test: check same-site links with clearly labelled requests. They take the same
        // network route as the device's pages (its proxy, if it has one) and only go to authorized domains.
        let links = Array((metrics?.links ?? []).filter { link in URL(string: link).map { app.isAuthorized($0) } ?? false }
            .prefix(config.testingProfile.linksToCheck))
        if !links.isEmpty, !Task.isCancelled {
            if runtime.routeBlocked {
                linkCheckNote = "Links were not checked: this device's proxy can't be reached, and its traffic never uses the iPhone's own connection."
            } else if let proxy = config.proxy, proxy.configuration == nil {
                linkCheckNote = "Links were not checked: this device's proxy settings are incomplete."
            } else {
                progress[id] = "Checking \(links.count) links"
                result.linksChecked = links.count
                // First from inside the page: those requests take exactly the page's own route (proxy,
                // cookies, language). Links the page could not ask about are checked by the app itself.
                var broken: [String] = []
                var unanswered = links
                if let statuses = await checkLinksInPage(links, tab: tab) {
                    unanswered = []
                    for link in links {
                        let status = statuses[link] ?? 0
                        if status == 0 { unanswered.append(link) } else if status >= 400 { broken.append("\(link) → HTTP \(status)") }
                    }
                }
                if !unanswered.isEmpty, !Task.isCancelled { broken += await checkLinks(unanswered, config: config) }
                result.brokenLinks = broken
            }
        }
        if Task.isCancelled {
            return failure(id, name: config.title, url: url, message: "The test was stopped.", started: started, attempts: result.attempts)
        }

        // The same page in this device's genuine remote browser, when one is set up.
        if config.realEngine?.isValid == true {
            progress[id] = "Real browser"
            result.realEngine = await testReal(id, runtime: runtime, url: url, builtIn: result)
        }

        result.issues = evaluate(result, config: config, jsDisabled: !config.javaScriptEnabled)
        if let linkCheckNote { result.issues.append(TestIssue(severity: .info, category: "Navigation", message: linkCheckNote)) }
        result.verdict = result.issues.contains { $0.severity == .error } ? .failed
            : (result.issues.contains { $0.severity == .warning } ? .warning : .passed)
        result.durationSeconds = Date().timeIntervalSince(started)
        runtime.touch("Test \(result.verdict.rawValue.lowercased()): \(url.host ?? "")")
        progress[id] = "Done"
        return result
    }

    /// Loads the page in the real browser, measures it there and compares it with the built-in result.
    private func testReal(_ id: Int, runtime: DeviceRuntime, url: URL, builtIn: DeviceTestResult) async -> RealEngineResult {
        var real = RealEngineResult(engine: runtime.config.realEngine?.displayText ?? "real browser")
        do {
            let load = try await app.navigateReal(id, to: url, actor: .system)
            real.engine = runtime.real.engineSummary
            real.title = load.title; real.finalURL = load.finalURL; real.loadSeconds = load.seconds
            try? await Task.sleep(nanoseconds: 800_000_000)
            let script = "return [window.innerWidth, document.documentElement.scrollWidth, document.documentElement.scrollHeight];"
            if let sizes = try await runtime.real.evaluate(script) as? [Any] {
                let numbers = sizes.map { ($0 as? NSNumber)?.intValue }
                if numbers.count == 3 { real.viewportWidth = numbers[0]; real.documentWidth = numbers[1]; real.documentHeight = numbers[2] }
            }
            if savesScreenshots, let png = try? await runtime.real.screenshotPNG() {
                let name = "D\(id)-real-\(AppState.fileStamp()).png"
                if (try? SecureStore.writeProtected(png, to: SecureStore.screenshotDirectory.appendingPathComponent(name))) != nil {
                    real.screenshotFile = name
                }
            }
            if let a = builtIn.pageTitle, let b = real.title, a != b { real.differences.append("Page title: built-in \"\(a)\", real browser \"\(b)\".") }
            let realOverflow = Self.overflows(document: real.documentWidth, viewport: real.viewportWidth)
            let builtInOverflow = Self.overflows(document: builtIn.documentWidth, viewport: builtIn.viewportWidth)
            // Only compare when both browsers measured the page (JavaScript off or a failed load gives no numbers).
            if real.viewportWidth != nil, builtIn.viewportWidth != nil, realOverflow != builtInOverflow {
                real.differences.append("Horizontal scrolling only in the \(realOverflow ? "real browser" : "built-in browser") (\(real.documentWidth ?? 0) px vs \(builtIn.documentWidth ?? 0) px wide).")
            }
            if let a = builtIn.documentHeight, let b = real.documentHeight, a > 0, abs(Double(a - b)) / Double(a) > 0.15 {
                real.differences.append("Page height: built-in \(a) px, real browser \(b) px.")
            }
        } catch {
            real.error = error.localizedDescription
        }
        return real
    }

    /// True when a page is wider than its viewport. A page that was not measured does not count.
    static func overflows(document: Int?, viewport: Int?) -> Bool {
        guard let document, let viewport else { return false }
        return document > viewport + 2
    }

    private func failure(_ id: Int, name: String, url: URL, message: String, started: Date, attempts: Int) -> DeviceTestResult {
        DeviceTestResult(deviceID: id, deviceName: name, url: url.absoluteString.withoutLogin, verdict: .failed,
                         issues: [TestIssue(severity: .error, category: "Loading", message: message)],
                         brokenLinks: [], jsErrors: [], slowestResources: [],
                         durationSeconds: Date().timeIntervalSince(started), attempts: attempts)
    }

    /// Asks for each link once (HEAD, or GET when HEAD is not allowed). The requests are labelled as
    /// link checks and go through the device's own proxy when it has one, never around it.
    /// Asks for each link from inside the page (clearly labelled HEAD requests, redirects not followed).
    /// Gives the HTTP status per link, 300 for a redirect and 0 when there was no answer; nil when the
    /// page could not run the check at all (for example JavaScript is off).
    private func checkLinksInPage(_ links: [String], tab: BrowserTab) async -> [String: Int]? {
        guard let data = try? JSONSerialization.data(withJSONObject: links), let list = String(data: data, encoding: .utf8) else { return nil }
        let script = """
        const urls = \(list);
        const out = {};
        const ask = async (u, method) => {
          const stop = new AbortController();
          const timer = setTimeout(() => stop.abort(), 15000);
          try {
            const r = await fetch(u, { method: method, redirect: 'manual', credentials: 'include', cache: 'no-store',
                                       headers: { 'X-DeviceLab-Test': 'link-check' }, signal: stop.signal });
            return r.type === 'opaqueredirect' ? 300 : r.status;
          } catch (e) { return 0; } finally { clearTimeout(timer); }
        };
        await Promise.all(urls.map(async (u) => {
          let s = await ask(u, 'HEAD');
          if (s === 405 || s === 501) s = await ask(u, 'GET');
          out[u] = s;
        }));
        return JSON.stringify(out);
        """
        guard let text = try? await tab.runJS(script, timeout: 40),
              let json = (try? JSONSerialization.jsonObject(with: Data(text.utf8))) as? [String: Any] else { return nil }
        var statuses: [String: Int] = [:]
        for (link, value) in json { statuses[link] = (value as? NSNumber)?.intValue ?? 0 }
        return statuses
    }

    private func checkLinks(_ links: [String], config: EnvironmentConfig) async -> [String] {
        let configuration = URLSessionConfiguration.ephemeral
        configuration.timeoutIntervalForRequest = 15
        var headers = ["User-Agent": config.effectiveUserAgent, "X-DeviceLab-Test": "link-check"]
        if let language = config.acceptLanguage { headers["Accept-Language"] = language }
        configuration.httpAdditionalHeaders = headers
        if let route = config.proxy?.configuration { configuration.proxyConfigurations = [route] }
        let session = URLSession(configuration: configuration)
        defer { session.finishTasksAndInvalidate() }
        var broken: [String] = []
        for link in links {
            if Task.isCancelled { break }
            guard let url = URL(string: link) else { continue }
            var request = URLRequest(url: url)
            request.httpMethod = "HEAD"
            var status = (try? await session.data(for: request).1 as? HTTPURLResponse)?.statusCode
            if status == 405 || status == 501 {
                request.httpMethod = "GET"
                status = (try? await session.data(for: request).1 as? HTTPURLResponse)?.statusCode
            }
            if let s = status, s < 400 { continue }
            broken.append("\(link) → \(status.map { "HTTP \($0)" } ?? "no response")")
        }
        return broken
    }

    private func evaluate(_ r: DeviceTestResult, config: EnvironmentConfig, jsDisabled: Bool) -> [TestIssue] {
        var issues: [TestIssue] = []
        if let s = r.httpStatus, s >= 400 { issues.append(.init(severity: .error, category: "Loading", message: "Server answered HTTP \(s).")) }
        if let vw = r.viewportWidth, let dw = r.documentWidth, dw > vw + 2 {
            issues.append(.init(severity: .error, category: "Responsive", message: "Horizontal scrolling: the page is \(dw) px wide on a \(vw) px viewport."))
        }
        if r.hasViewportMeta == false { issues.append(.init(severity: .warning, category: "Responsive", message: "No <meta name=\"viewport\"> tag; mobile browsers will zoom out.")) }
        if let n = r.smallTapTargets, n > 0 { issues.append(.init(severity: .warning, category: "Usability", message: "\(n) tap target(s) smaller than 24×24 CSS px (WCAG 2.2 minimum).")) }
        if let n = r.smallTextElements, n > 5 { issues.append(.init(severity: .warning, category: "Usability", message: "\(n) text element(s) use a font smaller than 12 px.")) }
        // What the page reported: real script errors fail the test; console.error messages and files that
        // did not load are warnings; files this device's own network profile blocks are only a note.
        let consoleMessages = r.jsErrors.filter { $0.hasPrefix("[console]") }.count
        let failedFiles = r.jsErrors.filter { $0.hasPrefix("[resource]") }.count
        let scriptErrors = r.jsErrors.count - consoleMessages - failedFiles
        if scriptErrors > 0 { issues.append(.init(severity: .error, category: "JavaScript", message: "\(scriptErrors) JavaScript error(s) (uncaught errors or rejected promises).")) }
        if consoleMessages > 0 { issues.append(.init(severity: .warning, category: "JavaScript", message: "\(consoleMessages) message(s) written by the page with console.error.")) }
        if failedFiles > 0 {
            if config.network == .standard {
                issues.append(.init(severity: .warning, category: "Network", message: "\(failedFiles) file(s) of the page (images, scripts or styles) did not load."))
            } else {
                issues.append(.init(severity: .info, category: "Network", message: "\(failedFiles) file(s) did not load. This device's network profile (\(config.network.rawValue)) blocks some files on purpose, so this is expected."))
            }
        }
        if let n = r.failedResources, n > 0 { issues.append(.init(severity: .warning, category: "Network", message: "\(n) sub-resource(s) returned HTTP 400 or higher.")) }
        if let n = r.unlabeledInputs, n > 0 { issues.append(.init(severity: .warning, category: "Forms", message: "\(n) form field(s) have no label.")) }
        if let ms = r.loadMs, ms > 5000 { issues.append(.init(severity: .warning, category: "Performance", message: String(format: "Full load took %.1f s.", ms / 1000))) }
        if let ms = r.ttfbMs, ms > 1800 { issues.append(.init(severity: .warning, category: "Performance", message: "Time to first byte was \(Int(ms)) ms.")) }
        if !r.brokenLinks.isEmpty { issues.append(.init(severity: .error, category: "Navigation", message: "\(r.brokenLinks.count) broken link(s).")) }
        if let d = r.baselineDiffPercent, d > 8 { issues.append(.init(severity: .info, category: "Visual", message: String(format: "Screenshot differs %.1f%% from this device's previous run.", d))) }
        if let real = r.realEngine {
            if let error = real.error {
                issues.append(.init(severity: .warning, category: "Real browser", message: "The real browser check did not run: \(error)"))
            } else {
                if let vw = real.viewportWidth, let dw = real.documentWidth, dw > vw + 2 {
                    issues.append(.init(severity: .error, category: "Real browser", message: "Horizontal scrolling in \(real.engine): the page is \(dw) px wide on a \(vw) px viewport."))
                }
                for difference in real.differences { issues.append(.init(severity: .info, category: "Real browser", message: difference)) }
            }
        }
        if jsDisabled { issues.append(.init(severity: .info, category: "Setup", message: "JavaScript is off for this device, so in-page measurements were skipped.")) }
        if config.network != .standard { issues.append(.init(severity: .info, category: "Setup", message: "Network profile: \(config.network.rawValue).")) }
        return issues
    }

    private func crossDeviceNotes(_ results: [DeviceTestResult]) -> [String] {
        var notes: [String] = []
        let loaded = results.filter { $0.documentHeight != nil }
        let overflow = results.filter { Self.overflows(document: $0.documentWidth, viewport: $0.viewportWidth) }
        if !overflow.isEmpty { notes.append("Horizontal overflow on: " + overflow.map { "Device \($0.deviceID)" }.joined(separator: ", ") + ".") }
        if let tall = loaded.max(by: { ($0.documentHeight ?? 0) < ($1.documentHeight ?? 0) }),
           let short = loaded.min(by: { ($0.documentHeight ?? 0) < ($1.documentHeight ?? 0) }), tall.deviceID != short.deviceID {
            notes.append("Page height ranges from \(short.documentHeight ?? 0) px (Device \(short.deviceID)) to \(tall.documentHeight ?? 0) px (Device \(tall.deviceID)).")
        }
        // Only real script errors count here (not console messages or files a device blocks on purpose).
        let withErrors = results.filter { result in result.jsErrors.contains { !$0.hasPrefix("[console]") && !$0.hasPrefix("[resource]") } }
        if !withErrors.isEmpty && withErrors.count < results.count {
            notes.append("JavaScript errors only on: " + withErrors.map { "Device \($0.deviceID)" }.joined(separator: ", ") + " (possible user-agent or viewport dependent bug).")
        }
        let titles = Set(results.compactMap { $0.pageTitle })
        if titles.count > 1 { notes.append("Devices received different page titles: " + titles.sorted().joined(separator: " | ") + ".") }
        let finals = Set(results.compactMap { $0.finalURL })
        if finals.count > 1 { notes.append("Devices were redirected to different addresses (mobile/desktop or locale redirects).") }
        if let fastest = loaded.filter({ $0.loadMs != nil }).min(by: { $0.loadMs! < $1.loadMs! }),
           let slowest = loaded.filter({ $0.loadMs != nil }).max(by: { $0.loadMs! < $1.loadMs! }), fastest.deviceID != slowest.deviceID {
            notes.append("Load time ranged from \(Int(fastest.loadMs!)) ms (Device \(fastest.deviceID)) to \(Int(slowest.loadMs!)) ms (Device \(slowest.deviceID)).")
        }
        if notes.isEmpty { notes.append("No layout, error or redirect differences were detected between devices.") }
        return notes
    }

    // MARK: Session isolation test

    /// Writes a unique marker cookie into each environment's data store and
    /// checks that no environment can see another environment's marker.
    func runIsolation(actor: Actor) async -> TestRun {
        let domain = "isolation-check.devicelab.invalid"
        let name = "devicelab_isolation"
        for runtime in app.runtimes {
            if let cookie = HTTPCookie(properties: [.domain: domain, .path: "/", .name: name,
                                                    .value: "device-\(runtime.id)", .expires: Date().addingTimeInterval(600)]) {
                await runtime.websiteDataStore.httpCookieStore.setCookie(cookie)
            }
        }
        var results: [DeviceTestResult] = []
        for runtime in app.runtimes {
            let started = Date()
            let cookies = await runtime.websiteDataStore.httpCookieStore.allCookies().filter { $0.domain.contains(domain) }
            let values = cookies.map(\.value).sorted()
            let ok = values == ["device-\(runtime.id)"]
            let issue = ok
                ? TestIssue(severity: .info, category: "Isolation", message: "Sees only its own marker cookie.")
                : TestIssue(severity: .error, category: "Isolation", message: "Saw markers \(values) instead of only device-\(runtime.id).")
            results.append(DeviceTestResult(deviceID: runtime.id, deviceName: runtime.config.title, url: "cookie://\(domain)",
                                            verdict: ok ? .passed : .failed, issues: [issue], brokenLinks: [], jsErrors: [],
                                            slowestResources: [], durationSeconds: Date().timeIntervalSince(started), attempts: 1))
            for cookie in cookies { await runtime.websiteDataStore.httpCookieStore.deleteCookie(cookie) }
        }
        let failed = results.filter { $0.verdict == .failed }.count
        let summary = failed == 0 ? "All 5 environments are isolated: each one saw only its own cookie."
                                  : "\(failed) environment(s) could see another environment's data."
        let run = TestRun(kind: "Session isolation", url: "cookie://\(domain)", requestedBy: actor, results: results,
                          crossDeviceNotes: ["Each environment uses its own persistent WKWebsiteDataStore (cookies, localStorage, IndexedDB, cache)."],
                          summary: summary)
        app.data.testRuns.insert(run, at: 0)
        app.log(actor, "Isolation test", summary, success: failed == 0)
        return run
    }
}
