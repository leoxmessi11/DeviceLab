import XCTest
import WebKit
import UIKit
@testable import DeviceLab

/// End-to-end QA of DeviceLab on the iOS Simulator against the fixture website.
/// Tests run in name order and share one app instance, like a real session.
@MainActor
final class DeviceLabQATests: XCTestCase {

    override func setUp() async throws {
        try await Env.setUp()
    }

    // MARK: 1. Five independent configurations

    func test01_FiveIndependentConfigurations() async throws {
        let app = Env.app!
        let configs = app.data.configs
        QA.expect("Independence", "Exactly five device environments", configs.count == 5 && app.runtimes.count == 5, "\(configs.count) configs, \(app.runtimes.count) runtimes")
        let models = configs.map { "\($0.spec.manufacturer) \($0.spec.model)" }
        QA.expect("Devices", "Required models in order", models == ["Apple iPhone 8", "Samsung Galaxy S25 Ultra", "vivo X200 Pro", "Google Pixel 9 Pro", "Xiaomi 15 Ultra"], models.joined(separator: ", "))
        QA.expect("Independence", "Unique website data store per device", Set(configs.map(\.storeID)).count == 5, configs.map { String($0.storeID.uuidString.prefix(8)) }.joined(separator: " "))
        QA.expect("Independence", "Unique user agent per device", Set(configs.map(\.effectiveUserAgent)).count == 5, "\(Set(configs.map(\.effectiveUserAgent)).count) distinct")
        QA.expect("Independence", "Unique viewport per device", Set(configs.map { "\($0.viewportSize)" }).count == 5, configs.map { "\(Int($0.viewportSize.width))x\(Int($0.viewportSize.height))" }.joined(separator: ", "))
        QA.expect("Independence", "Different simulated location per device", Set(configs.map(\.location.city)).count == 5, configs.map(\.location.city).joined(separator: ", "))
        QA.expect("Traffic", "Every user agent carries the test-traffic tag", configs.allSatisfy { $0.effectiveUserAgent.contains("DeviceLab-Test/1.0 (+automated-testing; emulated-device; device \($0.id);") }, configs.map { String($0.effectiveUserAgent.suffix(80)) }.joined(separator: " | "))
    }

    // MARK: 2. What websites receive (all five devices)

    func test02_WebsiteDetectionAllDevices() async throws {
        let app = Env.app!
        var report: [[String: Any]] = []
        var ips = Set<String>()
        for runtime in app.runtimes {
            let id = runtime.id
            let config = runtime.config
            let tag = "det\(id)"
            let started = Date()
            let outcome = try await Env.load(id, "/probe?d=\(tag)")
            let loadSeconds = Date().timeIntervalSince(started)
            let got = await Env.wait(10) { (((try? await Fixture.results(device: tag))?["collected"] as? [Any])?.isEmpty == false) }
            guard got, let res = try? await Fixture.results(device: tag),
                  let js = (res["collected"] as? [[String: Any]])?.first else {
                QA.record("Detection", "Device \(id) page data received", "FAIL", "No data posted by the probe page (load: \(String(describing: outcome?.httpStatus)))")
                XCTFail("device \(id) probe")
                continue
            }
            let server = js["_server"] as? [String: Any] ?? [:]
            let headers = server["headers"] as? [String: String] ?? [:]
            let ua = headers["User-Agent"] ?? ""
            let ip = server["client_ip"] as? String ?? "?"
            ips.insert(ip)
            let screen = js["screen"] as? [String: Any] ?? [:]
            let inner = js["inner"] as? [String: Any] ?? [:]
            let geo = js["geolocation"] as? [String: Any] ?? [:]
            let vp = config.viewportSize
            let expectedOffset = -(TimeZone(identifier: config.location.timeZoneID)?.secondsFromGMT() ?? 0) / 60
            let area = "Detection D\(id)"
            QA.expect(area, "Page load", outcome?.httpStatus == 200, String(format: "HTTP %d in %.2f s", outcome?.httpStatus ?? 0, loadSeconds))
            QA.expect(area, "User-Agent header matches configuration", ua == config.effectiveUserAgent, ua)
            QA.expect(area, "navigator.userAgent matches header", (js["userAgent"] as? String) == ua, js["userAgent"] as? String ?? "")
            QA.expect(area, "screen.width/height = emulated viewport", (screen["w"] as? Int) == Int(vp.width) && (screen["h"] as? Int) == Int(vp.height), "\(screen["w"] ?? "?")x\(screen["h"] ?? "?")")
            QA.expect(area, "Layout viewport (innerWidth) = emulated width", (inner["w"] as? Int) == Int(vp.width), "innerWidth \(inner["w"] ?? "?") vs \(Int(vp.width))")
            QA.expect(area, "devicePixelRatio = profile", abs(((js["dpr"] as? NSNumber)?.doubleValue ?? 0) - config.spec.devicePixelRatio) < 0.01, "\(js["dpr"] ?? "?")")
            QA.expect(area, "navigator.language = simulated language", (js["language"] as? String) == config.location.language, js["language"] as? String ?? "")
            QA.expect(area, "Time zone = simulated", (js["timeZone"] as? String) == config.location.timeZoneID, js["timeZone"] as? String ?? "")
            QA.expect(area, "getTimezoneOffset = simulated zone", (js["tzOffset"] as? Int) == expectedOffset, "\(js["tzOffset"] ?? "?") vs \(expectedOffset)")
            QA.expect(area, "Geolocation = simulated coordinates", abs(((geo["lat"] as? NSNumber)?.doubleValue ?? 999) - config.location.latitude) < 0.0001 && abs(((geo["lon"] as? NSNumber)?.doubleValue ?? 999) - config.location.longitude) < 0.0001, "\(geo)")
            QA.expect(area, "navigator.platform consistent with profile", (js["platform"] as? String) == (config.spec.platform == .iOS ? "iPhone" : "Linux armv81"), js["platform"] as? String ?? "")
            QA.expect(area, "Page can see the DeviceLab emulation flag", (js["deviceLabFlag"] as? [String: Any])?["emulated"] as? Bool == true, "\(js["deviceLabFlag"] ?? "none")")
            // Language sent in request headers.
            let expectedLang = config.acceptLanguage ?? ""
            let all = (try? await Fixture.get("/requests?last=4000")) as? [[String: Any]] ?? []
            func langHeader(_ path: String, _ d: String) -> String {
                let r = all.last { $0["path"] as? String == path && ($0["query"] as? [String: String])?["d"] == d }
                return (r?["headers"] as? [String: String])?["Accept-Language"] ?? "(no request)"
            }
            let docLang = langHeader("/probe", tag)
            QA.expect(area, "Accept-Language of the page load = simulated language", docLang == expectedLang, "'\(docLang)' vs '\(expectedLang)'")
            let fetchLang = headers["Accept-Language"] ?? "(none)"
            QA.expect(area, "Accept-Language of page script requests (fetch) = simulated language", fetchLang == expectedLang, "'\(fetchLang)'")
            _ = try? await Env.js(id, "document.getElementById('next').click(); return 'ok'")
            _ = await Env.waitForPage(id, containing: "/page2")
            let all2 = (try? await Fixture.get("/requests?last=4000")) as? [[String: Any]] ?? []
            let linkReq = all2.last { $0["path"] as? String == "/page2" && ($0["query"] as? [String: String])?["d"] == tag }
            let linkLang = (linkReq?["headers"] as? [String: String])?["Accept-Language"] ?? "(no request)"
            QA.expect(area, "Accept-Language after tapping a link = simulated language", linkLang == expectedLang, "'\(linkLang)'")
            let imgLang = langHeader("/img.png", tag)
            // No image request at all would be a real failure, not a limit of the platform.
            QA.record(area, "Accept-Language of images and style sheets", imgLang == expectedLang ? "PASS" : (imgLang == "(no request)" ? "FAIL" : "PARTLY"),
                      "Built-in browser sent '\(imgLang)', configured '\(expectedLang)'. Verified not working in the built-in browser: WebKit requests sub-resources with the iPhone's own language and iOS gives apps no per-device setting. The real-browser check for this device is in the Real engine section.")
            let dppx3 = ((js["cssResolution"] as? [String: Any])?["dppx3"] as? Bool) ?? false
            QA.expect(area, "matchMedia() resolution follows profile", dppx3 == (config.spec.devicePixelRatio >= 3),
                      "matchMedia('(min-resolution: 3dppx)') = \(dppx3); profile DPR \(config.spec.devicePixelRatio)")
            let cssDppx3 = (js["cssStylesheetDppx3"] as? Bool) ?? false
            QA.record(area, "Stylesheet @media resolution follows profile", cssDppx3 == (config.spec.devicePixelRatio >= 3) ? "PASS" : "PARTLY",
                      "@media (min-resolution: 3dppx) applied = \(cssDppx3); profile DPR \(config.spec.devicePixelRatio). Verified not working in the built-in browser: style sheets use this iPhone's real screen density (\(UIScreen.main.scale)x) and iOS has no setting to change it.")
            if config.spec.platform == .android {
                QA.record(area, "Engine signals consistent with Chrome/Samsung UA", (js["hasChromeObject"] as? Bool == true) ? "PASS" : "PARTLY",
                          "window.chrome=\(js["hasChromeObject"] ?? "?"), userAgentData=\(js["userAgentData"] ?? "null"), WebGL '\(js["webglRenderer"] ?? "?")'. Verified not working in the built-in browser: iOS requires WebKit, and DeviceLab does not fake Chrome's signals. The real-browser check for this device is in the Real engine section.")
            }
            let declared = ua.contains("DeviceLab-Test/1.0 (+automated-testing; emulated-device") && ((js["deviceLabFlag"] as? [String: Any])?["emulated"] as? Bool == true)
            QA.expect(area, "Automation detectable by the website", declared,
                      "Declared: UA tag '\(DeviceCatalog.testTrafficTag)' and window.__deviceLab. webdriver=\(js["webdriver"] ?? "?"); script-made click isTrusted=\(js["syntheticClickIsTrusted"] ?? "?").")
            report.append(["device": id, "configured": ["ua": config.effectiveUserAgent, "viewport": "\(Int(vp.width))x\(Int(vp.height))", "dpr": config.spec.devicePixelRatio,
                                                         "language": config.location.language, "timeZone": config.location.timeZoneID,
                                                         "lat": config.location.latitude, "lon": config.location.longitude] as [String: Any],
                           "observed": js])
        }
        QA.expect("Detection", "Without a proxy route, devices use the iPhone's real connection (not hidden or faked)", ips.count == 1,
                  "All devices reached the site from \(ips.sorted().joined(separator: ", ")). Per-device IP addresses through proxy routes are tested in test 12.")
        // A redirect started by the server also keeps the device's language.
        try await Env.load(1, "/redirect?to=/page3?d=redir1")
        let all3 = (try? await Fixture.get("/requests?last=4000")) as? [[String: Any]] ?? []
        let redirected = all3.last { $0["path"] as? String == "/page3" && ($0["query"] as? [String: String])?["d"] == "redir1" }
        let redirLang = (redirected?["headers"] as? [String: String])?["Accept-Language"] ?? "(no request)"
        QA.expect("Detection D1", "Accept-Language after a server redirect = simulated language", redirLang == (app.config(1)!.acceptLanguage ?? ""), "'\(redirLang)'")
        if let data = try? JSONSerialization.data(withJSONObject: report, options: [.prettyPrinted, .sortedKeys]) {
            await Fixture.upload("detection-report.json", data)
        }
    }

    // MARK: 3. Cookies, storage and data isolation

    func test03_StorageIsolation() async throws {
        let app = Env.app!
        for id in 1...5 {
            try await Env.load(id, "/state/set?v=device-\(id)")
            let stored = await Env.wait(5) { ((try? await Env.js(id, "return document.getElementById('s').textContent")) ?? "") == "stored" }
            QA.expect("Isolation", "Device \(id) stored cookie, localStorage, sessionStorage, IndexedDB", stored, "marker device-\(id)")
        }
        for id in 1...5 {
            try await Env.load(id, "/state/get")
            let probe = """
            const idb = await new Promise(ok => { const r = indexedDB.open('qa', 1);
              r.onupgradeneeded = () => r.result.createObjectStore('kv');
              r.onsuccess = () => { try { const g = r.result.transaction('kv').objectStore('kv').get('st'); g.onsuccess = () => ok(g.result || ''); g.onerror = () => ok(''); } catch (e) { ok(''); } };
              r.onerror = () => ok(''); });
            const c = (document.cookie.match(/(?:^|; )st=([^;]*)/) || [])[1] || '';
            return JSON.stringify({ cookie: decodeURIComponent(c), ls: localStorage.getItem('st') || '', idb: idb, server: document.body.innerText });
            """
            let json = try await Env.js(id, probe)
            let state = (try? JSONSerialization.jsonObject(with: Data(json.utf8))) as? [String: Any] ?? [:]
            let mine = "device-\(id)"
            let ok = (state["cookie"] as? String) == mine && (state["ls"] as? String) == mine && (state["idb"] as? String) == mine
                && ((state["server"] as? String) ?? "").contains("st=\(mine)")
            QA.expect("Isolation", "Device \(id) sees only its own cookie, localStorage, IndexedDB and server cookie", ok, json)
        }
        let run = await app.tests.runIsolation(actor: .user)
        QA.expect("Isolation", "Built-in isolation test (cookie stores)", run.failedCount == 0, run.summary)

        // Deleting one device's data must not affect the others.
        await app.clearWebsiteData(1, actor: .user)
        try await Env.load(1, "/state/get")
        let after1 = try await Env.js(1, "return document.cookie + '|' + (localStorage.getItem('st') || '')")
        try await Env.load(2, "/state/get")
        let after2 = try await Env.js(2, "return document.cookie + '|' + (localStorage.getItem('st') || '')")
        QA.expect("Isolation", "Deleting device 1 data clears device 1", !after1.contains("device-1"), after1)
        QA.expect("Isolation", "Deleting device 1 data leaves device 2 intact", after2.contains("device-2"), after2)

        // Activity histories are separate.
        let histories = app.runtimes.map { $0.activity.map(\.text).joined(separator: "|") }
        QA.expect("Isolation", "Separate activity history per device", Set(histories).count == 5, histories.map { "\($0.count) chars" }.joined(separator: ", "))
    }

    // MARK: 4. Accounts: register, login, settings, logout (fixture service)

    private func fill(_ id: Int, _ fields: [String: String], click button: String) async throws {
        var script = ""
        for (field, value) in fields {
            script += "{ const e = document.getElementById('\(field)'); e.focus(); e.value = \(String(reflecting: value)); e.dispatchEvent(new Event('input', {bubbles: true})); e.dispatchEvent(new Event('change', {bubbles: true})); }\n"
        }
        script += "document.getElementById('\(button)').click(); return 'ok';"
        _ = try await Env.js(id, script)
    }

    func test04_AccountsOnEachDevice() async throws {
        for id in 1...5 {
            let user = "qa-user-\(id)-\(Int(Date().timeIntervalSince1970))"
            let area = "Accounts D\(id)"
            try await Env.load(id, "/register")
            try await fill(id, ["username": user, "password": "pw-\(id)"], click: "submit")
            let registered = await Env.wait(8) { ((try? await Env.js(id, "return (document.getElementById('msg')||{}).textContent || ''")) ?? "").contains("Account created") }
            QA.expect(area, "Register through the page form", registered, user)

            try await Env.load(id, "/account")
            let who = try await Env.js(id, "return document.getElementById('who').textContent")
            QA.expect(area, "Signed in after registering", who.contains(user), who)

            try await fill(id, ["display_input": "Tester \(id)"], click: "save")
            let saved = await Env.wait(8) { ((try? await Env.js(id, "return (document.getElementById('msg')||{}).textContent || ''")) ?? "").contains("Tester \(id)") }
            QA.expect(area, "Change account settings", saved, "display name Tester \(id)")

            if id > 1 {
                // Another device must not be signed in as this user.
                try await Env.load(id - 1, "/account")
                let other = try await Env.js(id - 1, "return document.getElementById('who').textContent")
                QA.expect(area, "Device \(id - 1) not signed in as device \(id)'s user", !other.contains(user), other)
            }

            try await Env.load(id, "/account")
            _ = try await Env.js(id, "document.getElementById('logout').click(); return 'ok'")
            _ = await Env.wait(8) { ((try? await Env.js(id, "return (document.getElementById('msg')||{}).textContent || ''")) ?? "").contains("Signed out") }
            try await Env.load(id, "/account")
            let afterLogout = try await Env.js(id, "return document.getElementById('who').textContent")
            QA.expect(area, "Sign out", afterLogout.contains("Not signed in"), afterLogout)

            try await Env.load(id, "/login")
            try await fill(id, ["username": user, "password": "pw-\(id)"], click: "submit")
            let loggedIn = await Env.wait(8) { ((try? await Env.js(id, "return (document.getElementById('msg')||{}).textContent || ''")) ?? "").contains("Signed in as") }
            QA.expect(area, "Sign in again", loggedIn, user)
        }
    }

    // MARK: 5. Interactivity: forms, navigation, tabs, scroll, dialogs, downloads, uploads

    func test05_Interactivity() async throws {
        let app = Env.app!
        let id = 3
        let runtime = try app.requireRuntime(id)
        try await Env.load(id, "/form")
        _ = try await Env.js(id, """
            const set = (i, v) => { const e = document.getElementById(i); e.focus(); e.value = v; e.dispatchEvent(new Event('input', {bubbles: true})); };
            set('name', 'Ada'); set('email', 'ada@example.com'); set('message', 'Hello from device 3');
            document.getElementById('topic').value = 'Bug'; document.getElementById('agree').checked = true;
            return 'ok';
            """)
        // Let the focused field settle first: iOS scrolls a focused field into view a moment later, which would undo our scroll.
        _ = try await Env.js(id, "if (document.activeElement) document.activeElement.blur(); return 'ok'")
        try await Task.sleep(nanoseconds: 700_000_000)
        var scrollY = 0, maxScroll = 0
        for _ in 0..<3 {
            _ = try await Env.js(id, "window.scrollTo(0, 0); window.scrollBy(0, 1500); return 'ok'")
            try await Task.sleep(nanoseconds: 500_000_000)
            let parts = (try await Env.js(id, "return Math.round(window.scrollY) + ',' + Math.max(0, document.documentElement.scrollHeight - window.innerHeight)")).split(separator: ",").compactMap { Int($0) }
            scrollY = parts.first ?? 0; maxScroll = parts.last ?? 0
            if scrollY >= min(1500, maxScroll) - 2 && scrollY > 100 { break }
        }
        QA.expect("Interactivity", "Scrolling", scrollY > 100 && scrollY >= min(1500, maxScroll) - 2, "scrollY \(scrollY) of \(maxScroll) possible")
        _ = try await Env.js(id, "document.getElementById('send').click(); return 'ok'")
        let submitted = await Env.wait(8) { ((try? await Env.js(id, "return (document.getElementById('msg')||{}).textContent || ''")) ?? "").contains("Ada") }
        let events = (try? await Fixture.get("/events")) as? [[String: Any]] ?? []
        let form = events.last { $0["event"] as? String == "form" }?["fields"] as? [String: Any] ?? [:]
        QA.expect("Interactivity", "Type into fields, pick option, tick checkbox, submit form",
                  submitted && form["name"] as? String == "Ada" && form["topic"] as? String == "Bug" && form["agree"] as? String == "yes", "\(form)")

        let tab = runtime.activeTab!
        tab.goBack()
        // Both pages are /form (GET form, then POST result), so wait for history to move.
        let back = await Env.wait(10) { tab.canGoForward && !tab.isLoading && tab.urlText.contains("/form") }
        QA.expect("Interactivity", "Back button", back && tab.canGoForward, tab.urlText)
        tab.goForward()
        _ = await Env.wait(5) { !tab.canGoForward && !tab.isLoading }
        QA.expect("Interactivity", "Forward button", !tab.canGoForward, tab.urlText)
        try await Env.load(id, "/links")
        // Proof of a real reload: a mark left in the page is gone afterwards and the site got a second request.
        func linksRequests() async -> Int {
            ((try? await Fixture.get("/requests?last=6000")) as? [[String: Any]] ?? []).filter { $0["path"] as? String == "/links" }.count
        }
        _ = try await Env.js(id, "window.__qaReloadMark = 'set'; return 'ok'")
        let requestsBefore = await linksRequests()
        tab.reload()
        let reloaded = await Env.wait(8) {
            guard !tab.isLoading, tab.urlText.contains("/links") else { return false }
            return ((try? await Env.js(id, "return typeof window.__qaReloadMark")) ?? "") == "undefined"
        }
        let requestsAfter = await linksRequests()
        QA.expect("Interactivity", "Reload", reloaded && requestsAfter > requestsBefore, "\(tab.urlText); page mark gone: \(reloaded); requests to the site \(requestsBefore) → \(requestsAfter)")
        _ = try await Env.js(id, "document.querySelector('a[href=\"/page2\"]').click(); return 'ok'")
        let clicked = await Env.waitForPage(id, containing: "/page2")
        QA.expect("Interactivity", "Tap a link", clicked, tab.urlText)

        // Tabs: new, switch, close; target=_blank opens a new tab.
        let before = runtime.tabs.count
        let newTab = runtime.newTab()
        newTab.open(Fixture.url("/page3"))
        let opened = await Env.wait(6) { newTab.urlText.contains("/page3") && !newTab.isLoading }
        QA.expect("Interactivity", "Open a new tab", opened && runtime.tabs.count == before + 1 && runtime.activeTabID == newTab.id,
                  "\(runtime.tabs.count) tabs (before \(before)); new tab at '\(newTab.urlText)', still loading: \(newTab.isLoading), in front: \(runtime.activeTabID == newTab.id), error: \(newTab.lastError ?? "none")")
        runtime.closeTab(newTab.id)
        QA.expect("Interactivity", "Close a tab", runtime.tabs.count == before, "\(runtime.tabs.count) tabs")
        try await Env.load(id, "/form")
        let countBeforePopup = runtime.tabs.count
        _ = try await Env.js(id, "document.getElementById('newwin').click(); return 'ok'")
        let popup = await Env.wait(6) { runtime.tabs.count == countBeforePopup + 1 }
        QA.expect("Interactivity", "Link with target=_blank opens a new tab", popup, "\(runtime.tabs.count) tabs")
        if popup, let extra = runtime.tabs.last { runtime.closeTab(extra.id) }

        // JavaScript alert reaches the app's dialog.
        try await Env.load(id, "/form")
        _ = try? await Env.js(id, "setTimeout(() => document.getElementById('alertbtn').click(), 10); return 'ok'")
        let dialog = await Env.wait(5) { runtime.pendingDialog != nil }
        QA.expect("Interactivity", "Page alert shown as a native dialog", dialog && runtime.pendingDialog?.message == "Hello from the page", runtime.pendingDialog?.message ?? "none")
        runtime.pendingDialog?.respond(true)
        runtime.pendingDialog = nil

        // Download.
        let downloadsBefore = runtime.downloads.count
        runtime.activeTab?.open(Fixture.url("/download.txt"))
        let downloaded = await Env.wait(10) { runtime.downloads.count > downloadsBefore }
        let content = runtime.downloads.first.flatMap { try? String(contentsOf: $0, encoding: .utf8) } ?? ""
        QA.expect("Interactivity", "Download a file", downloaded && content.contains("DeviceLab download test file"), runtime.downloads.first?.lastPathComponent ?? "none")

        // Upload (page-driven multipart upload; the iOS file picker itself needs a person).
        try await Env.load(id, "/form")
        let uploaded = try await Env.js(id, """
            const fd = new FormData(); fd.append('file', new Blob(['DeviceLab upload payload'], {type: 'text/plain'}), 'note.txt');
            const r = await fetch('/upload', {method: 'POST', body: fd}); return String(r.status);
            """)
        let uploadEvent = ((try? await Fixture.get("/events")) as? [[String: Any]] ?? []).last { $0["event"] as? String == "upload" }
        QA.expect("Interactivity", "Upload a file (multipart from the page)", uploaded == "200" && uploadEvent?["contains_payload"] as? Bool == true, "\(uploadEvent ?? [:])")
        QA.record("Interactivity", "Choosing a file in the iOS file picker", "BLOCKED", "WebKit shows the system picker for <input type=file>; it needs a person to choose a file and cannot be automated in this test.")
        QA.record("Interactivity", "Run ordinary mobile apps inside a device", "NOT TESTED", "No test was run, because the built-in devices cannot do this by design. Each device is a browser environment, not a phone operating system. Native Android/iOS apps cannot run in it.")
    }

    // MARK: 6. Network profiles and JavaScript switch

    func test06_NetworkProfilesAndSettings() async throws {
        let app = Env.app!
        func set(_ id: Int, _ change: (inout EnvironmentConfig) -> Void) async {
            var c = app.config(id)!
            change(&c)
            await app.updateConfig(c, actor: .user, summary: "QA")
        }
        func requests(_ np: String) async -> [[String: Any]] {
            ((try? await Fixture.get("/requests?last=2000")) as? [[String: Any]] ?? []).filter { ($0["query"] as? [String: String])?["np"] == np }
        }
        // Control: standard profile loads both images.
        try await Env.load(2, "/probe?d=np-std&np=std")
        try await Task.sleep(nanoseconds: 1_500_000_000)
        let std = await requests("std")
        let stdImg = std.filter { $0["path"] as? String == "/img.png" }.count
        QA.record("Network", "Control: standard profile loads page images", stdImg >= 1 ? "PASS" : "FAIL", "\(stdImg) image request(s)")

        await set(4) { $0.network = .blockImages }
        try await Env.load(4, "/probe?d=np-img&np=img")
        try await Task.sleep(nanoseconds: 1_500_000_000)
        let img = await requests("img")
        QA.expect("Network", "Block images profile blocks image requests", img.contains { $0["path"] as? String == "/probe" } && !img.contains { $0["path"] as? String == "/img.png" },
                  "\(img.map { $0["path"] as? String ?? "" })")

        let stdThirdParty = std.contains { ($0["query"] as? [String: String])?["tp"] == "1" }
        await set(4) { $0.network = .blockThirdParty }
        try await Env.load(4, "/probe?d=np-3p&np=3p")
        try await Task.sleep(nanoseconds: 1_500_000_000)
        let tp = await requests("3p")
        if stdThirdParty {
            QA.expect("Network", "Block third-party profile blocks other-domain requests",
                      !tp.contains { ($0["query"] as? [String: String])?["tp"] == "1" } && tp.contains { $0["path"] as? String == "/img.png" },
                      "\(tp.map { ($0["path"] as? String ?? "") + (($0["query"] as? [String: String])?["tp"] == "1" ? "(3rd)" : "") })")
        } else {
            QA.record("Network", "Block third-party profile", "BLOCKED", "Control device could not reach the second host name (localhost) in this test setup.")
        }

        await set(5) { $0.network = .offline }
        var offlineError = ""
        do { try await Env.load(5, "/probe?d=np-off&np=off") } catch { offlineError = error.localizedDescription }
        let off = await requests("off")
        QA.expect("Network", "Offline profile blocks all requests", off.isEmpty && !offlineError.isEmpty, offlineError)

        await set(1) { $0.javaScriptEnabled = false }
        try await Env.load(1, "/probe?d=nojs&np=nojs")
        try await Task.sleep(nanoseconds: 1_500_000_000)
        let nojs = ((try? await Fixture.results(device: "nojs"))?["collected"] as? [Any]) ?? []
        QA.expect("Network", "JavaScript off stops page scripts", nojs.isEmpty, "\(nojs.count) script posts")

        // Restore.
        await set(1) { $0.javaScriptEnabled = true }
        await set(4) { $0.network = .standard }
        await set(5) { $0.network = .standard }
        try await Env.load(5, "/probe?d=np-back&np=back")
        let back = await requests("back")
        QA.expect("Network", "Back to standard after offline", back.contains { $0["path"] as? String == "/probe" }, "device 5 online again")

        // Orientation and location change take effect in the page.
        await set(2) { $0.orientation = .landscape; $0.location = LocationConfig.presets.first { $0.city == "Sydney" }! }
        try await Env.load(2, "/probe?d=land")
        _ = await Env.wait(8) { (((try? await Fixture.results(device: "land"))?["collected"] as? [Any])?.isEmpty == false) }
        let land = (((try? await Fixture.results(device: "land"))?["collected"] as? [[String: Any]])?.first) ?? [:]
        let w = ((land["inner"] as? [String: Any])?["w"] as? Int) ?? 0
        QA.expect("Location", "Location change applies (Sydney)", land["timeZone"] as? String == "Australia/Sydney", "\(land["timeZone"] ?? "?")")
        QA.expect("Devices", "Landscape orientation swaps the viewport", w == Int(app.config(2)!.viewportSize.width) && w > 800, "innerWidth \(w)")
        await set(2) { $0.orientation = .portrait }
    }

    // MARK: 7. Claude's tools: the exact commands from the brief

    func test07_ClaudeToolCommands() async throws {
        let app = Env.app!
        let tools = app.claude.tools
        func run(_ name: String, _ input: [String: Any] = [:]) async -> ToolOutcome { await tools.execute(name: name, input: input) }

        _ = await run("stop_sessions", ["device_ids": [1, 2, 3, 4, 5]])
        var r = await run("open_device", ["device_id": 1])
        QA.expect("Claude tools", "Open device 1", r.success && app.devicePath == [1] && app.selectedTab == .devices, r.summary)
        r = await run("open_device", ["device_id": 2])
        QA.expect("Claude tools", "Open device 2", r.success && app.devicePath == [2], r.summary)
        r = await run("start_sessions", ["device_ids": [3]])
        QA.expect("Claude tools", "Launch the browser on device 3 (only device 3 starts)", r.success && app.runtime(3)!.isActive && app.runtimes.filter { $0.isActive }.count == 1, r.summary)

        let t0 = Date()
        r = await run("navigate", ["device_ids": [1, 2, 3, 4, 5], "url": Fixture.base + "/probe?d=claude"])
        let navSeconds = Date().timeIntervalSince(t0)
        let claudeReqs = ((try? await Fixture.get("/results?d=claude"))as? [String: Any])?["requests"] as? [[String: Any]] ?? []
        let uas = Set(claudeReqs.filter { $0["path"] as? String == "/probe" }.compactMap { ($0["headers"] as? [String: String])?["User-Agent"] })
        QA.expect("Claude tools", "Visit a test website on all five devices at once", r.success && uas.count == 5, String(format: "%@; %d distinct user agents; %.1f s for all five", r.summary, uas.count, navSeconds))

        r = await run("configure_devices", ["device_ids": [4], "testing_profile": "Thorough", "network_profile": "Block images & media"])
        QA.expect("Claude tools", "Change device 4's configuration", r.success && app.config(4)!.testingProfile == .thorough && app.config(4)!.network == .blockImages && app.config(3)!.network == .standard, r.summary)
        _ = await run("configure_devices", ["device_ids": [4], "network_profile": "Standard"])

        r = await run("configure_devices", ["device_ids": [5], "location_preset": "Tokyo"])
        _ = await run("navigate", ["device_ids": [5], "url": Fixture.base + "/probe?d=claude-tokyo"])
        _ = await Env.wait(8) { (((try? await Fixture.results(device: "claude-tokyo"))?["collected"] as? [Any])?.isEmpty == false) }
        let tokyo = (((try? await Fixture.results(device: "claude-tokyo"))?["collected"] as? [[String: Any]])?.first) ?? [:]
        QA.expect("Claude tools", "Change device 5's location (website sees Tokyo)", r.success && app.config(5)!.location.city == "Tokyo" && tokyo["timeZone"] as? String == "Asia/Tokyo" && app.config(1)!.location.city != "Tokyo", "\(r.summary); page saw \(tokyo["timeZone"] ?? "?")")

        r = await run("take_screenshots", ["device_ids": [1, 2, 3, 4, 5]])
        let shots = (try? FileManager.default.contentsOfDirectory(atPath: SecureStore.screenshotDirectory.path)) ?? []
        // Inside a real app window screenshots must work; only a window-less test host counts as BLOCKED.
        QA.record("Claude tools", "Take screenshots of all devices", r.success && r.summary.hasPrefix("Saved 5/5") ? "PASS" : (r.success || Env.hasRealWindow ? "FAIL" : "BLOCKED"),
                  "\(r.summary); \(shots.count) files. \(r.success ? "" : "WebKit snapshots need an on-screen window; real app window present: \(Env.hasRealWindow).")")
        var blankShots = 0
        for (i, name) in shots.sorted().enumerated() {
            guard let data = FileManager.default.contents(atPath: SecureStore.screenshotDirectory.appendingPathComponent(name).path) else { continue }
            if ImageCheck.isBlank(data) { blankShots += 1 }
            await Fixture.upload("device-screenshot-\(i + 1).png", data)
        }
        QA.expect("Claude tools", "Device screenshots show the page (not blank)", !shots.isEmpty && blankShots == 0, "\(blankShots) of \(shots.count) blank")

        r = await run("stop_sessions", ["device_ids": [2]])
        QA.expect("Claude tools", "Close device 2 (others keep running)", r.success && !app.runtime(2)!.isActive && app.runtime(1)!.isActive && app.runtime(3)!.isActive, r.summary)

        let startedBefore = app.runtime(3)!.sessionStarted
        try await Task.sleep(nanoseconds: 100_000_000)
        r = await run("restart_sessions", ["device_ids": [3]])
        QA.expect("Claude tools", "Restart device 3", r.success && app.runtime(3)!.isActive && app.runtime(3)!.sessionStarted != startedBefore, r.summary)

        r = await run("list_devices")
        let listed = (try? JSONSerialization.jsonObject(with: Data(r.json.utf8))) as? [[String: Any]] ?? []
        let statusesMatch = listed.count == 5 && listed.allSatisfy { row in
            guard let id = row["device_id"] as? Int, let rt = app.runtime(id) else { return false }
            return row["session"] as? String == rt.status.rawValue
        }
        QA.expect("Claude tools", "Show the status of all devices (matches live state)", r.success && statusesMatch, listed.map { "\($0["device_id"] ?? "?"):\($0["session"] ?? "?")" }.joined(separator: " "))

        // Errors and permissions.
        r = await run("open_device", ["device_id": 9])
        QA.expect("Claude tools", "Invalid device number is refused", !r.success, r.summary)
        r = await run("navigate", ["device_ids": [1], "url": "https://not-authorized.example.org/"])
        QA.expect("Claude tools", "Unauthorized domain is refused", !r.success && r.summary.contains("authorized"), r.summary)
        app.data.settings.permissions.allowTests = false
        r = await run("run_compatibility_test", ["url": Fixture.base + "/links"])
        QA.expect("Claude tools", "Permission switch blocks Claude", !r.success && r.summary.contains("permission"), r.summary)
        app.data.settings.permissions.allowTests = true

        // Simultaneous operations from two commands at once.
        let t1 = Date()
        async let a = run("navigate", ["device_ids": [1, 4], "url": Fixture.base + "/page2?d=sim"])
        async let b = run("get_device_status", ["device_id": 3])
        async let c = run("navigate", ["device_ids": [5], "url": Fixture.base + "/page3?d=sim"])
        let (ra, rb, rc) = await (a, b, c)
        QA.expect("Simultaneous", "Three overlapping commands all succeed", ra.success && rb.success && rc.success,
                  String(format: "%@ | %@ | %@ in %.1f s", ra.summary, rb.summary, rc.summary, Date().timeIntervalSince(t1)))
        QA.expect("Simultaneous", "Correct device responded to each", app.runtime(1)!.activeTab!.urlText.contains("page2") && app.runtime(4)!.activeTab!.urlText.contains("page2") && app.runtime(5)!.activeTab!.urlText.contains("page3"),
                  "D1 \(app.runtime(1)!.activeTab!.urlText) · D4 \(app.runtime(4)!.activeTab!.urlText) · D5 \(app.runtime(5)!.activeTab!.urlText)")

        // Reliability: repeat a five-device navigation ten times.
        var successes = 0
        for i in 0..<10 {
            let rr = await run("navigate", ["device_ids": [1, 2, 3, 4, 5], "url": Fixture.base + "/page2?d=rep\(i)"])
            if rr.success && rr.summary.contains("5/5") { successes += 1 }
        }
        QA.expect("Reliability", "10 repeated five-device navigations", successes == 10, "\(successes)/10 fully succeeded")
    }

    // MARK: 8. Claude control loop (scripted API; no real key available)

    func test08_ClaudeControlLoop() async throws {
        let app = Env.app!
        let claude = app.claude
        let config = URLSessionConfiguration.ephemeral
        config.protocolClasses = [MockClaudeAPI.self]
        claude.urlSession = URLSession(configuration: config)
        claude.apiKeyOverride = "sk-ant-test-key"

        // Consent is required first.
        app.data.settings.claudeConsentGiven = false
        claude.clearConversation()
        claude.send("Show me which devices are active")
        QA.expect("Claude loop", "Blocked until the user consents to data sharing", claude.items.last?.kind == .error && MockClaudeAPI.requests.isEmpty, claude.items.last?.text ?? "")
        app.data.settings.claudeConsentGiven = true

        // A two-step tool conversation.
        MockClaudeAPI.requests = []
        MockClaudeAPI.replies = [
            MockClaudeAPI.toolUse([(id: "toolu_1", name: "list_devices", input: [:]),
                                   (id: "toolu_2", name: "start_sessions", input: ["device_ids": [2]])]),
            MockClaudeAPI.text("Device 2 is now running."),
        ]
        claude.clearConversation()
        claude.send("Start device 2 and tell me the status")
        await claude.waitUntilIdle()
        let reqs = MockClaudeAPI.requests
        QA.expect("Claude loop", "Two API rounds", reqs.count == 2, "\(reqs.count) requests")
        if reqs.count == 2 {
            let h = reqs[0].headers
            QA.expect("Claude loop", "Headers: key, API version, fallback beta", h["x-api-key"] == "sk-ant-test-key" && h["anthropic-version"] == ClaudeController.apiVersion && (h["anthropic-beta"] ?? "").contains("server-side-fallback"), "\(h.filter { $0.key != "x-api-key" })")
            let body = reqs[0].body
            let effort = (body["output_config"] as? [String: Any])?["effort"] as? String
            QA.expect("Claude loop", "Request has model, adaptive thinking, effort, all tools", body["model"] as? String == app.data.settings.claudeModel && (body["thinking"] as? [String: Any])?["type"] as? String == "adaptive"
                        && effort == app.data.settings.claudeEffort && effort?.isEmpty == false && (body["tools"] as? [Any])?.count == ClaudeTools.definitions.count,
                      "model \(body["model"] ?? "?"), effort \(effort ?? "missing"), \((body["tools"] as? [Any])?.count ?? 0) tools")
            let msgs = reqs[1].body["messages"] as? [[String: Any]] ?? []
            let results = (msgs.last?["content"] as? [[String: Any]]) ?? []
            QA.expect("Claude loop", "Both tool results returned together, ids matched", results.count == 2 && results.map { $0["tool_use_id"] as? String ?? "" } == ["toolu_1", "toolu_2"] && msgs.last?["role"] as? String == "user",
                      "\(results.map { $0["tool_use_id"] ?? "" })")
        }
        QA.expect("Claude loop", "Tool really ran (device 2 started)", app.runtime(2)!.isActive, app.runtime(2)!.status.rawValue)
        QA.expect("Claude loop", "Final answer shown", claude.items.contains { $0.kind == .assistant && $0.text.contains("Device 2") }, claude.items.map { "\($0.kind)" }.joined(separator: ","))
        QA.expect("Claude loop", "Command recorded in history", app.data.commands.first?.text == "Start device 2 and tell me the status", app.data.commands.first?.outcome ?? "")

        // Retry on overload (529), then success.
        MockClaudeAPI.requests = []
        MockClaudeAPI.replies = [MockClaudeAPI.Reply(status: 529, json: ["type": "error", "error": ["type": "overloaded_error", "message": "Overloaded"]]),
                                 MockClaudeAPI.text("Done after retry.")]
        claude.send("Ping")
        await claude.waitUntilIdle()
        QA.expect("Claude loop", "Retries a 529 overload and succeeds", MockClaudeAPI.requests.count == 2 && claude.items.last?.text == "Done after retry.", "\(MockClaudeAPI.requests.count) requests")

        // Bad key.
        MockClaudeAPI.replies = [MockClaudeAPI.Reply(status: 401, json: ["type": "error", "error": ["type": "authentication_error", "message": "invalid x-api-key"]])]
        claude.send("Ping again")
        await claude.waitUntilIdle()
        QA.expect("Claude loop", "Clear message for a rejected key", claude.items.last?.kind == .error && (claude.items.last?.text ?? "").contains("401"), claude.items.last?.text ?? "")
        let lastRole = claude.messages.last?["role"] as? String
        QA.expect("Claude loop", "History stays valid after an error", lastRole == "assistant", "last role \(lastRole ?? "none"), \(claude.messages.count) messages")

        // Refusal.
        MockClaudeAPI.replies = [MockClaudeAPI.Reply(status: 200, json: ["id": "m", "type": "message", "role": "assistant", "stop_reason": "refusal", "content": []])]
        claude.send("Something declined")
        await claude.waitUntilIdle()
        QA.expect("Claude loop", "Refusal reported, history rolled back", (claude.items.last?.text ?? "").contains("declined") && claude.messages.last?["role"] as? String == "assistant", claude.items.last?.text ?? "")

        // A failing tool is reported back to Claude with is_error.
        MockClaudeAPI.requests = []
        MockClaudeAPI.replies = [MockClaudeAPI.toolUse([(id: "toolu_x", name: "navigate", input: ["url": "https://blocked.example.org"])]),
                                 MockClaudeAPI.text("That domain is not authorized.")]
        claude.send("Open blocked.example.org")
        await claude.waitUntilIdle()
        let errBlock = ((MockClaudeAPI.requests.last?.body["messages"] as? [[String: Any]])?.last?["content"] as? [[String: Any]])?.first
        QA.expect("Claude loop", "Tool errors sent back with is_error", errBlock?["is_error"] as? Bool == true, "\(errBlock?["content"] ?? "")")
        // This group uses a scripted API. The live check is group 22, which runs only when the key is given to the test run.
        let liveKey = (ProcessInfo.processInfo.environment["DEVICELAB_ANTHROPIC_KEY"] ?? "").trimmingCharacters(in: .whitespacesAndNewlines).count > 20
        QA.record("Claude loop", "Live natural-language control with the real Claude API", liveKey ? "NOT TESTED" : "BLOCKED",
                  liveKey ? "Not tested in this group: the loop, tools and error handling above use a scripted API. The live test with the real key ran in group 22 (\"Real Claude API\") of the same run; see those results."
                          : "No Anthropic API key is available in the test environment. Add your key in the app to run the live commands; the loop, tools and error handling above are tested with a scripted API.")
        claude.urlSession = .shared
        claude.apiKeyOverride = nil
    }

    // MARK: 9. Compatibility test engine, performance and stability

    func test09_CompatibilityAndPerformance() async throws {
        let app = Env.app!
        for r in app.runtimes { r.stop() }
        let mem0 = ProcessStats.footprintMB()
        let cpu0 = ProcessStats.cpuSeconds()
        let t0 = Date()
        for id in 1...5 { try await app.startSession(id, actor: .user) }
        let startSeconds = Date().timeIntervalSince(t0)
        QA.record("Performance", "Start all five sessions", startSeconds < 10 ? "PASS" : "FAIL", String(format: "%.2f s", startSeconds))

        let t1 = Date()
        let run = try await app.tests.runCompatibility(url: Fixture.base + "/links", deviceIDs: [], actor: .user)
        let runSeconds = Date().timeIntervalSince(t1)
        QA.expect("Tests", "Compatibility test ran on all five", run.results.count == 5, run.summary)
        let broken = run.results.allSatisfy { $0.brokenLinks.contains { $0.contains("/missing") } }
        QA.expect("Tests", "Every device reports the page title", run.results.allSatisfy { $0.pageTitle == "Links" } && !run.crossDeviceNotes.contains { $0.contains("different page titles") },
                  run.results.map { "\($0.deviceID): '\($0.pageTitle ?? "nil")'" }.joined(separator: " "))
        QA.expect("Tests", "Broken link found on every device", broken, run.results.map { "\($0.deviceID): \($0.brokenLinks.count)" }.joined(separator: " "))
        QA.expect("Tests", "Measurements collected (timing, widths, forms)", run.results.allSatisfy { $0.domContentLoadedMs != nil && $0.documentWidth != nil && $0.formCount != nil }, run.results.map { "\($0.deviceID): dcl \($0.domContentLoadedMs ?? -1)" }.joined(separator: " "))
        QA.record("Performance", "Five-device compatibility test", runSeconds < 60 ? "PASS" : "FAIL", String(format: "%.1f s total", runSeconds))
        let shotFiles = run.results.compactMap(\.screenshotFile)
        let blankCount = shotFiles.filter { ImageCheck.isBlank(FileManager.default.contents(atPath: SecureStore.screenshotDirectory.appendingPathComponent($0).path) ?? Data()) }.count
        QA.expect("Tests", "Test screenshots are not blank", !shotFiles.isEmpty && blankCount == 0, "\(blankCount) of \(shotFiles.count) blank")
        let withShots = shotFiles.count
        QA.record("Tests", "Screenshots captured during test", withShots == 5 ? "PASS" : (Env.hasRealWindow ? "FAIL" : "BLOCKED"), "\(withShots)/5 (snapshots need an on-screen window; real app window present: \(Env.hasRealWindow))")
        let run2 = try await app.tests.runCompatibility(url: Fixture.base + "/links", deviceIDs: [], actor: .user)
        let diffs = run2.results.compactMap(\.baselineDiffPercent)
        QA.record("Tests", "Screenshot comparison with previous run", diffs.count == 5 ? "PASS" : (withShots == 0 && !Env.hasRealWindow ? "BLOCKED" : "FAIL"), diffs.map { String(format: "%.1f%%", $0) }.joined(separator: " "))
        // The comparison must notice a real difference: this page gives Android and iPhone visitors different titles.
        let split = try await app.tests.runCompatibility(url: Fixture.base + "/ua-title", deviceIDs: [1, 2], actor: .user)
        let titleNote = split.crossDeviceNotes.first { $0.contains("different page titles") } ?? ""
        QA.expect("Tests", "Cross-device comparison reports a real difference between devices",
                  titleNote.contains("Android visitor") && titleNote.contains("iPhone visitor") && !run.crossDeviceNotes.contains { $0.contains("different page titles") },
                  "different-title page: \(split.crossDeviceNotes.joined(separator: " | ")) || same-title page: \(run.crossDeviceNotes.joined(separator: " | "))")

        // Three tabs per device = 15 web views.
        for r in app.runtimes { for p in ["/page2", "/page3"] { r.newTab().open(Fixture.url(p)) } }
        try await Task.sleep(nanoseconds: 3_000_000_000)
        let mem1 = ProcessStats.footprintMB()
        // Limits: the app process itself must stay under 600 MB (iOS ends apps that use far more),
        // and must not keep more than one processor core busy on average over the whole sequence.
        QA.expect("Performance", "App memory with 5 devices × 3 tabs", mem1 > 0 && mem1 < 600, String(format: "app process %.0f MB (was %.0f MB), limit 600 MB. Web pages run in separate WebKit processes not counted here.", mem1, mem0))
        let cpu = ProcessStats.cpuSeconds() - cpu0
        let elapsed = Date().timeIntervalSince(t0)
        QA.expect("Performance", "App CPU time for the whole sequence", cpu > 0 && cpu < elapsed, String(format: "%.1f s CPU over %.1f s (limit: less CPU time than elapsed time)", cpu, elapsed))
        QA.expect("Stability", "All devices still active after load", app.runtimes.allSatisfy { $0.isActive }, app.runtimes.map { "\($0.id):\($0.status.rawValue)" }.joined(separator: " "))
        for r in app.runtimes { while r.tabs.count > 1, let t = r.tabs.last { r.closeTab(t.id) } }

        // Encrypted persistence at scale.
        var data = app.data
        let sample = run.results
        for _ in 0..<200 { data.testRuns.append(TestRun(kind: "Compatibility", url: run.url, requestedBy: .user, results: sample, crossDeviceNotes: run.crossDeviceNotes, summary: run.summary)) }
        let ts = Date()
        try SecureStore.save(data)
        let saveSeconds = Date().timeIntervalSince(ts)
        let tl = Date()
        let loaded = SecureStore.load()
        let loadSeconds = Date().timeIntervalSince(tl)
        let size = (try? FileManager.default.attributesOfItem(atPath: SecureStore.stateFile.path)[.size] as? NSNumber)?.intValue ?? 0
        QA.expect("Performance", "Save + load 200 test runs (encrypted)", loaded.testRuns.count == data.testRuns.count && saveSeconds < 2 && loadSeconds < 2,
                  String(format: "save %.2f s, load %.2f s, %.1f MB", saveSeconds, loadSeconds, Double(size) / 1_048_576))
        app.saveNow()
    }

    // MARK: 10. Privacy and security

    func test10_PrivacyAndSecurity() async throws {
        let app = Env.app!
        app.saveNow()
        let raw = (try? Data(contentsOf: SecureStore.stateFile)) ?? Data()
        let plain = String(decoding: raw, as: UTF8.self)
        QA.expect("Security", "App data file is encrypted (no readable content)", !raw.isEmpty && !plain.contains("Galaxy") && !plain.contains("127.0.0.1"), "\(raw.count) bytes, no plaintext found")
        let keychainWorks = SecureStore.keyOverrideForTesting == nil && Keychain.get("state-encryption-key") != nil
        // BLOCKED only when this test host has no Keychain at all (then setUp switched to a test key).
        QA.record("Security", "Encryption key stored in Keychain", keychainWorks ? "PASS" : (SecureStore.keyOverrideForTesting != nil ? "BLOCKED" : "FAIL"),
                  keychainWorks ? "key present in the Keychain" : (SecureStore.keyOverrideForTesting != nil ? "Keychain not available to this test host; a test key was used for the encryption checks" : "the Keychain works here, but the key is not in it"))
        let reloaded = SecureStore.load()
        QA.expect("Security", "Encrypted data reloads correctly", reloaded.authorizedDomains == app.data.authorizedDomains && !reloaded.authorizedDomains.isEmpty, "\(reloaded.authorizedDomains)")
        let attrs = try? FileManager.default.attributesOfItem(atPath: SecureStore.stateFile.path)
        // A wrong protection class is a failure; BLOCKED only when the system reports no class at all (the simulator often does not).
        let protection = attrs?[.protectionKey] as? FileProtectionType
        QA.record("Security", "File protection set on app data", protection == .complete ? "PASS" : (protection == nil ? "BLOCKED" : "FAIL"),
                  "\(protection?.rawValue ?? "not reported") (the simulator does not always report Data Protection)")

        // Retention purge.
        var old = TestRun(kind: "Compatibility", url: "http://127.0.0.1:8765/old", requestedBy: .user, results: [], crossDeviceNotes: [], summary: "old")
        old.date = Date().addingTimeInterval(-40 * 86_400)
        app.data.testRuns.append(old)
        app.data.settings.retentionDays = 30
        app.purgeExpired()
        QA.expect("Privacy", "Retention deletes data older than the limit", !app.data.testRuns.contains { $0.id == old.id }, "40-day-old run removed with 30-day retention")

        app.deleteAllTestResults()
        QA.expect("Privacy", "Delete all test results and files", app.data.testRuns.isEmpty && SecureStore.fileCount(SecureStore.screenshotDirectory) == 0 && SecureStore.fileCount(SecureStore.downloadDirectory) == 0, "runs 0, screenshots \(SecureStore.fileCount(SecureStore.screenshotDirectory))")
        QA.expect("Privacy", "Audit log records who did what", app.data.audit.contains { $0.actor == .claude } && app.data.audit.contains { $0.actor == .user }, "\(app.data.audit.count) entries")
        QA.expect("Privacy", "Claude requests counted for the privacy screen", app.data.claudeRequestCount > 0, "\(app.data.claudeRequestCount) requests, \(app.data.claudeBytesSent) bytes")

        // No requests to unexpected hosts: everything the fixture saw came from the devices or the harness.
        let reqs = (try? await Fixture.get("/requests?last=5000")) as? [[String: Any]] ?? []
        // Exclude the test harness itself (X-Harness header) and the CI machine's curl health check.
        let deviceReqs = reqs.filter {
            let h = $0["headers"] as? [String: String] ?? [:]
            return h["X-Harness"] == nil && !(h["User-Agent"] ?? "").hasPrefix("curl/")
        }
        let untagged = deviceReqs.filter { !((($0["headers"] as? [String: String])?["User-Agent"] ?? "").contains("DeviceLab-Test")) }
        QA.expect("Traffic", "Every device request carries the test tag", !deviceReqs.isEmpty && untagged.isEmpty, "\(deviceReqs.count) device requests, \(untagged.count) untagged")
    }

    // MARK: 11. Screens render (light and dark)

    func test11_ScreensRender() async throws {
        let app = Env.app!
        try? await app.startSession(1, actor: .user)
        try await Env.load(1, "/probe?d=ui")
        let tabs: [(AppTab, String)] = [(.dashboard, "dashboard"), (.devices, "devices"), (.claude, "claude"), (.tests, "tests"), (.privacy, "privacy")]
        var shots: [(String, Data)] = []
        for style in [UIUserInterfaceStyle.light, .dark] {
            Env.window?.overrideUserInterfaceStyle = style
            for (tab, name) in tabs {
                app.devicePath = []
                app.selectedTab = tab
                if let d = await Env.screenshotWindow("screen-\(name)-\(style == .dark ? "dark" : "light").png") { shots.append((name, d)) }
            }
        }
        Env.window?.overrideUserInterfaceStyle = .light
        app.openDevice(1)
        if let d = await Env.screenshotWindow("screen-device1-browser.png") { shots.append(("device1", d)) }
        app.openDevice(5)
        if let d = await Env.screenshotWindow("screen-device5.png") { shots.append(("device5", d)) }
        let blank = shots.filter { ImageCheck.isBlank($0.1) }.map(\.0)
        let distinct = Set(shots.map { $0.1 }).count
        QA.expect("UI", "Every main screen draws real content (light and dark)", shots.count == 12 && blank.isEmpty && distinct >= 10,
                  "\(shots.count) screenshots, \(distinct) different, blank: \(blank.isEmpty ? "none" : blank.joined(separator: ", "))")
    }

    // MARK: 12. Per-device network routes (proxies give a device its own IP address)

    private func clientIP(_ tag: String) async -> String? {
        let reqs = (try? await Fixture.get("/requests?last=5000")) as? [[String: Any]] ?? []
        return reqs.last { $0["path"] as? String == "/probe" && ($0["query"] as? [String: String])?["d"] == tag }?["client_ip"] as? String
    }

    private func proxyLog() async -> [[String: Any]] {
        (try? await Fixture.get("/proxylog")) as? [[String: Any]] ?? []
    }

    /// Loads a probe page on a device and reports which proxy (if any) carried it and the IP the site saw.
    /// Only proxy-log entries whose target is the page's own host count, so third-party images on the page can't fool it.
    private func routeCheck(_ id: Int, base: String, tag: String, proxyPort: Int?) async -> (proxied: Bool, ip: String?, detail: String) {
        let target = URL(string: base).map { "\($0.host ?? ""):\($0.port ?? 80)" } ?? ""
        let before = await proxyLog()
        var loadError = ""
        do { _ = try await Env.app.navigate(id, to: URL(string: base + "/probe?d=\(tag)")!, actor: .user, wait: true) }
        catch { loadError = error.localizedDescription }
        _ = await Env.wait(4) { await self.clientIP(tag) != nil }
        let after = await proxyLog()
        let added = after.dropFirst(before.count).filter { entry in
            entry["target"] as? String == target && (proxyPort.map { $0 == (entry["port"] as? Int) } ?? true)
        }
        let ip = await clientIP(tag)
        let detail = "\(target): site saw \(ip ?? "no request"); proxy log +\(added.count) \(added.map { "\($0["kind"] ?? "?")/\($0["auth"] ?? "?")" }.joined(separator: ","))\(loadError.isEmpty ? "" : "; error: " + loadError)"
        return (!added.isEmpty, ip, detail)
    }

    func test12_PerDeviceNetworkRoutes() async throws {
        let app = Env.app!
        let tools = app.claude.tools
        func set(_ id: Int, _ change: (inout EnvironmentConfig) -> Void) async {
            var c = app.config(id)!
            change(&c)
            await app.updateConfig(c, actor: .user, summary: "QA route")
        }
        for id in 1...5 { try? await app.startSession(id, actor: .user) }

        // HTTP CONNECT proxy for device 4, set by Claude's tool.
        var r = await tools.execute(name: "configure_devices", input: ["device_ids": [4], "proxy": "http://127.0.0.1:8766"])
        QA.expect("Network route", "Claude sets device 4's proxy route", r.success && app.config(4)!.proxy?.kind == .http, r.summary)
        // iOS sends traffic for the raw loopback address 127.0.0.1 straight to the Mac and skips proxies.
        // That traffic never leaves the phone, so it is recorded as information; route checks use a host name instead.
        let loop = await routeCheck(4, base: Fixture.base, tag: "route-loopback", proxyPort: 8766)
        QA.record("Network route", "Raw 127.0.0.1 address uses the proxy", loop.proxied ? "PASS" : "PARTLY",
                  loop.proxied ? loop.detail : "iOS sends 127.0.0.1 traffic directly; it never leaves the phone, so no IP address is exposed (\(loop.detail))")
        var candidates = ["http://localhost:8765"]
        if let lan = LocalNetwork.lanIPv4() { candidates.append("http://\(lan):8765") }
        var base = candidates[0]
        var http = (proxied: false, ip: String?.none, detail: "no host name tried")
        for (n, candidate) in candidates.enumerated() {
            _ = app.addAuthorizedDomain(URL(string: candidate)!.host!)
            let attempt = await routeCheck(4, base: candidate, tag: "route-http\(n)", proxyPort: 8766)
            base = candidate; http = attempt
            if attempt.proxied { break }
        }
        let direct = await routeCheck(3, base: base, tag: "route-direct", proxyPort: nil)
        QA.expect("Network route", "Device without a route goes direct", !direct.proxied && direct.ip != nil, direct.detail)
        QA.expect("Network route", "Device 4 traffic goes through its HTTP proxy", http.proxied, http.detail)
        QA.expect("Network route", "Website sees a different IP for device 4", http.ip != nil && http.ip != direct.ip, "direct \(direct.ip ?? "?") vs device 4 \(http.ip ?? "?")")
        let again = await routeCheck(3, base: base, tag: "route-direct2", proxyPort: nil)
        QA.expect("Network route", "Device 3 is unaffected by device 4's route", !again.proxied && again.ip == direct.ip, again.detail)

        // SOCKS5 proxy, set in device settings.
        await set(5) { $0.proxy = DeviceProxy(kind: .socks5, host: "127.0.0.1", port: 8767) }
        let socks = await routeCheck(5, base: base, tag: "route-socks", proxyPort: 8767)
        QA.expect("Network route", "Device 5 traffic goes through its SOCKS5 proxy", socks.proxied && socks.ip != nil && socks.ip != direct.ip, socks.detail)

        // Proxy that needs a user name and password.
        await set(1) { $0.proxy = DeviceProxy(kind: .http, host: "127.0.0.1", port: 8768, username: "qa", password: "qa-secret") }
        let auth = await routeCheck(1, base: base, tag: "route-auth", proxyPort: 8768)
        let authOK = (await proxyLog()).contains { $0["port"] as? Int == 8768 && $0["auth"] as? String == "ok" }
        QA.expect("Network route", "Device 1 signs in to a password-protected proxy", authOK && auth.ip != nil && auth.ip != direct.ip, auth.detail)
        app.saveNow()
        let stored = String(decoding: (try? Data(contentsOf: SecureStore.stateFile)) ?? Data(), as: UTF8.self)
        QA.expect("Network route", "Proxy password is encrypted at rest and kept out of the audit log",
                  !stored.isEmpty && !stored.contains("qa-secret") && !app.data.audit.contains { $0.detail.contains("qa-secret") || $0.action.contains("qa-secret") },
                  "searched the data file and \(app.data.audit.count) audit entries")

        // A broken route must fail closed: no silent fallback to the real connection.
        await set(2) { $0.proxy = DeviceProxy(kind: .http, host: "127.0.0.1", port: 9) }
        let dead = await routeCheck(2, base: base, tag: "route-dead", proxyPort: nil)
        QA.expect("Network route", "Unreachable proxy blocks traffic instead of leaking the real IP", dead.ip == nil, dead.detail)
        QA.expect("Network route", "App detects the unreachable proxy and warns", app.runtime(2)?.routeBlocked == true && (app.runtime(2)?.lastError ?? "").contains("proxy"), app.runtime(2)?.lastError ?? "no warning")
        // Pages opened another way (address bar, links) are blocked too, not only the app's own navigation.
        if let tab = try? await Env.tab(2) {
            tab.open(URL(string: base + "/probe?d=route-dead-open")!)
            try? await Task.sleep(nanoseconds: 3_000_000_000)
        }
        let openIP = await clientIP("route-dead-open")
        QA.expect("Network route", "Address-bar loads are blocked too while the proxy is down", openIP == nil, "site saw \(openIP ?? "no request")")

        // Claude may not hand over proxy passwords, and status shows the route.
        r = await tools.execute(name: "configure_devices", input: ["device_ids": [3], "proxy": "http://user:pw@127.0.0.1:8766"])
        QA.expect("Network route", "Claude cannot set proxy passwords", !r.success && app.config(3)!.proxy == nil, r.summary)
        r = await tools.execute(name: "list_devices", input: [:])
        QA.expect("Network route", "Status shows each device's route without passwords", r.json.contains("proxy http://127.0.0.1:8766") && !r.json.contains("qa-secret"), String(r.json.prefix(200)))

        // Back to direct for everything.
        r = await tools.execute(name: "configure_devices", input: ["device_ids": [1, 2, 4, 5], "proxy": ""])
        let back = await routeCheck(4, base: base, tag: "route-back", proxyPort: nil)
        QA.expect("Network route", "Removing the route returns device 4 to the direct connection", r.success && !back.proxied && back.ip == direct.ip, back.detail)
    }

    // MARK: 13. Real browser engine (genuine Chrome over WebDriver) and the "What websites see" report

    private func probeData(_ tag: String) async -> [String: Any]? {
        _ = await Env.wait(12) { (((try? await Fixture.results(device: tag))?["collected"] as? [Any])?.isEmpty == false) }
        return ((try? await Fixture.results(device: tag))?["collected"] as? [[String: Any]])?.first
    }

    private func headerLanguage(_ path: String, _ tag: String) async -> String {
        let all = (try? await Fixture.get("/requests?last=6000")) as? [[String: Any]] ?? []
        let r = all.last { $0["path"] as? String == path && ($0["query"] as? [String: String])?["d"] == tag }
        return (r?["headers"] as? [String: String])?["Accept-Language"] ?? "(no request)"
    }

    func test13_RealEngineAndSignalReport() async throws {
        let app = Env.app!
        let tools = app.claude.tools
        let hub = "http://127.0.0.1:9515"

        // Part 1: the report measures the built-in browser and names its limits instead of hiding them.
        for id in 1...5 { try? await app.startSession(id, actor: .user) }
        for id in [1, 2] {
            _ = try? await Env.load(id, "/probe?d=sig\(id)")
            let runtime = try app.requireRuntime(id)
            let report = try? await SignalAudit.builtIn(runtime)
            let rows = report?.rows ?? []
            func row(_ name: String) -> SignalRow? { rows.first { $0.signal == name } }
            let density = row("Pixel density for style sheets")
            let realScale = Double(UIScreen.main.scale)
            QA.expect("Signal report D\(id)", "Style-sheet density is measured and shown next to the profile value",
                      density != nil && density?.actual == (realScale == realScale.rounded() ? "\(Int(realScale))x" : "\(realScale)x")
                        && (density?.status == .limitation) == (realScale != runtime.config.spec.devicePixelRatio),
                      "configured \(density?.configured ?? "?"), measured \(density?.actual ?? "?"), status \(density?.status.rawValue ?? "?")")
            let engine = row("Browser engine")
            QA.expect("Signal report D\(id)", "Engine is reported as it really is",
                      engine?.actual == "Apple WebKit" && engine?.status == (id == 1 ? SignalRow.Status.matches : SignalRow.Status.limitation),
                      "configured \(engine?.configured ?? "?"), measured \(engine?.actual ?? "?"), status \(engine?.status.rawValue ?? "?")")
            let ua = row("User agent")
            QA.expect("Signal report D\(id)", "Measured user agent matches the configured one", ua?.status == .matches, String((ua?.actual ?? "?").suffix(70)))
            let language = row("Language of images, style sheets and form posts")
            QA.expect("Signal report D\(id)", "Sub-resource language shows the iPhone's own value, not the profile's",
                      language?.actual == SignalAudit.systemAcceptLanguage, "configured \(language?.configured ?? "?"), actual \(language?.actual ?? "?"), status \(language?.status.rawValue ?? "?")")
        }
        var r = await tools.execute(name: "signal_report", input: ["device_id": 2])
        QA.expect("Signal report", "Claude can read the report (signal_report tool)", r.success && r.json.contains("Platform limitation") && r.json.contains("Apple WebKit"), r.summary)

        // Part 2: genuine Chrome. Needs ChromeDriver on the test Mac; without it these checks are BLOCKED, not passed.
        var hubUp = false
        if let url = URL(string: hub + "/status"), let answer = try? await URLSession.shared.data(from: url) {
            hubUp = String(decoding: answer.0, as: UTF8.self).contains("ready")
        }
        guard hubUp else {
            QA.record("Real engine", "Genuine Chrome engine checks", "BLOCKED", "No ChromeDriver is running at \(hub) on the test machine, so the real-browser checks could not run.")
            return
        }
        r = await tools.execute(name: "configure_devices", input: ["device_ids": [3], "real_browser_url": "http://user:key@127.0.0.1:9515"])
        QA.expect("Real engine", "Claude cannot set real-browser credentials", !r.success && app.config(3)!.realEngine == nil, r.summary)
        r = await tools.execute(name: "configure_devices", input: ["device_ids": [2, 3, 4, 5], "real_browser_url": hub])
        QA.expect("Real engine", "Claude sets the real browser for devices 2-5", r.success && app.config(4)!.realEngine?.isValid == true, r.summary)
        var first = app.config(1)!
        first.realEngine = RealEngine(kind: .chromeProfile, hubURL: hub, username: "qa-user", accessKey: "qa-access-key-123")
        await app.updateConfig(first, actor: .user, summary: "QA real browser")

        for id in 1...5 {
            let runtime = try app.requireRuntime(id)
            let config = runtime.config
            let area = "Real engine D\(id)"
            let tag = "real\(id)"
            do { try await app.connectReal(id, actor: .user) } catch {
                QA.expect(area, "Real Chrome starts with this device's profile", false, error.localizedDescription)
                continue
            }
            QA.expect(area, "Real Chrome starts with this device's profile", runtime.real.isConnected && runtime.real.browserName.contains("chrome"),
                      "\(runtime.real.engineSummary); applied: \(runtime.real.applied.joined(separator: "; "))")
            let load = try? await app.navigateReal(id, to: Fixture.url("/probe?d=\(tag)"), actor: .user)
            guard let js = await probeData(tag) else {
                QA.expect(area, "Probe page reports from the real browser", false, "no data; load \(load?.title ?? "failed"); \(runtime.real.lastError ?? "")")
                continue
            }
            let server = js["_server"] as? [String: Any] ?? [:]
            let headers = server["headers"] as? [String: String] ?? [:]
            let expectedLang = config.acceptLanguage ?? ""
            QA.expect(area, "User-Agent header = profile, with the test tag", headers["User-Agent"] == config.effectiveUserAgent && (headers["User-Agent"] ?? "").contains("DeviceLab-Test"), String((headers["User-Agent"] ?? "").suffix(90)))
            // The three checks that are platform limitations in the built-in browser, run unchanged here.
            let imgLang = await headerLanguage("/img.png", tag)
            // Chrome may send the full list or only the first language; the first language must be the configured one.
            func firstLanguage(_ header: String) -> String { header.split(separator: ",").first.map { String($0.split(separator: ";")[0]) } ?? "" }
            QA.expect(area, "Accept-Language of images and style sheets", firstLanguage(imgLang) == config.location.language, "'\(imgLang)' vs configured '\(expectedLang)'")
            let docLang = await headerLanguage("/probe", tag)
            QA.expect(area, "Accept-Language of the page load", firstLanguage(docLang) == config.location.language, "'\(docLang)'")
            let cssDppx3 = (js["cssStylesheetDppx3"] as? Bool) ?? false
            QA.expect(area, "Stylesheet @media resolution follows profile", cssDppx3 == (config.spec.devicePixelRatio >= 3),
                      "@media (min-resolution: 3dppx) applied = \(cssDppx3); profile DPR \(config.spec.devicePixelRatio)")
            let hasChrome = js["hasChromeObject"] as? Bool == true
            let uaData = js["userAgentData"]
            if config.spec.platform == .android {
                QA.expect(area, "Engine signals consistent with Chrome/Samsung UA", hasChrome && uaData != nil && !(uaData is NSNull),
                          "window.chrome=\(hasChrome), userAgentData=\(uaData ?? "null"), WebGL '\(js["webglRenderer"] ?? "?")'. These are Chrome's own signals; nothing is imitated.")
                QA.record(area, "Genuine Android operating system and hardware", "BLOCKED",
                          "This run used real Chrome (\(runtime.real.engineSummary)) in phone mode on the test Mac: a genuine Blink engine, not an Android phone. A real \(config.spec.manufacturer) \(config.spec.model) needs your own Android device or a device service (custom kind); none was available to the test.")
            } else {
                QA.record(area, "Genuine Safari on a real iPhone 8 (2x screen)", "BLOCKED",
                          "Chrome can show this profile's 2x density to style sheets (checked above), but it is not Safari. A real iPhone 8 needs a physical device or a device service (custom kind); none was available to the test.")
            }
            let screen = js["screen"] as? [String: Any] ?? [:]
            QA.expect(area, "Screen, density, language and time zone = profile",
                      (screen["w"] as? Int) == Int(config.viewportSize.width) && abs(((js["dpr"] as? NSNumber)?.doubleValue ?? 0) - config.spec.devicePixelRatio) < 0.01
                        && (js["language"] as? String) == config.location.language && SignalAudit.sameZone(js["timeZone"] as? String ?? "", config.location.timeZoneID),
                      "screen \(screen["w"] ?? "?"), dpr \(js["dpr"] ?? "?"), language \(js["language"] ?? "?"), zone \(js["timeZone"] ?? "?") (configured \(config.location.timeZoneID); two names of one zone count as equal)")
            QA.record(area, "Automation detectable by the website", (js["webdriver"] as? Bool == true) ? "PASS" : "FAIL",
                      "navigator.webdriver=\(js["webdriver"] ?? "?") and the DeviceLab tag in the user agent. Nothing is hidden.")
            if let report = try? await SignalAudit.real(runtime) {
                let engine = report.rows.first { $0.signal == "Browser engine" }
                let system = report.rows.first { $0.signal == "Operating system" }
                QA.expect(area, "Report tells real engine from real phone",
                          (engine?.actual ?? "").contains("Chromium Blink") && system?.status == .differs && report.rows.first { $0.signal == "Pixel density for style sheets" }?.status == .matches,
                          "engine: \(engine?.actual ?? "?") [\(engine?.status.rawValue ?? "?")]; system: \(system?.actual ?? "?") [\(system?.status.rawValue ?? "?")]")
            } else {
                QA.expect(area, "Report tells real engine from real phone", false, "no report")
            }
        }

        // Interaction in the real browser: tap a link, type into a field, screenshot.
        let two = try app.requireRuntime(2)
        if two.real.isConnected {
            _ = try? await app.navigateReal(2, to: Fixture.url("/probe?d=realtap"), actor: .user)
            let spot = (try? await two.real.evaluate("const b = document.getElementById('next').getBoundingClientRect(); return [(b.left + b.width / 2) / window.innerWidth, (b.top + b.height / 2) / window.innerHeight];")) as? [Any] ?? []
            if spot.count == 2, let x = (spot[0] as? NSNumber)?.doubleValue, let y = (spot[1] as? NSNumber)?.doubleValue {
                try? await two.real.tap(xFraction: x, yFraction: y)
                let moved = await Env.wait(6) { await two.real.refreshView(); return two.real.urlText.contains("/page2") }
                QA.expect("Real engine", "Tapping the picture taps the real page", moved, two.real.urlText)
            } else {
                QA.expect("Real engine", "Tapping the picture taps the real page", false, "link position not found: \(spot)")
            }
            _ = try? await app.navigateReal(2, to: Fixture.url("/form"), actor: .user)
            _ = try? await two.real.evaluate("document.getElementById('name').focus(); return true;")
            try? await two.real.type("Ada Lovelace")
            let typed = (try? await two.real.evaluate("return document.getElementById('name').value;")) as? String ?? ""
            QA.expect("Real engine", "Typing reaches the real page", typed == "Ada Lovelace", "'\(typed)'")
            let png = (try? await two.real.screenshotPNG()) ?? Data()
            QA.expect("Real engine", "Real-browser screenshot shows content", !png.isEmpty && !ImageCheck.isBlank(png), "\(png.count) bytes")
            await Fixture.upload("real-browser-device2.png", png)
        }

        // Claude's tools and the compatibility test use the real browser too.
        r = await tools.execute(name: "real_browser", input: ["device_id": 4, "action": "open", "url": Fixture.base + "/page2?d=realclaude"])
        QA.expect("Real engine", "Claude opens a page in the real browser", r.success && r.json.contains("page2"), r.summary)
        r = await tools.execute(name: "real_browser", input: ["device_id": 4, "action": "screenshot"])
        QA.expect("Real engine", "Claude takes a real-browser screenshot", r.success && r.json.contains("-real-"), r.summary)
        r = await tools.execute(name: "signal_report", input: ["device_id": 4, "engine": "real"])
        QA.expect("Real engine", "Claude reads the real-browser signal report", r.success && r.json.contains("Chromium Blink"), r.summary)
        r = await tools.execute(name: "real_browser", input: ["device_id": 4, "action": "open", "url": "https://example.org/"])
        QA.expect("Real engine", "Real browser refuses unauthorized websites", !r.success, r.summary)
        let run = try? await app.tests.runCompatibility(url: Fixture.base + "/page2?d=realcompat", deviceIDs: [3, 5], actor: .user)
        let reals = run?.results.compactMap(\.realEngine) ?? []
        QA.expect("Real engine", "Compatibility test adds real-browser results", reals.count == 2 && reals.allSatisfy { $0.error == nil && $0.title?.isEmpty == false && $0.screenshotFile != nil },
                  reals.map { "\($0.engine): '\($0.title ?? "?")' \($0.documentWidth ?? 0)/\($0.viewportWidth ?? 0) \($0.error ?? "")" }.joined(separator: " | "))
        if let run {
            let md = ReportBuilder.markdown(runs: [run], app: app)
            QA.expect("Real engine", "Report has a real-browser section", md.contains("Real browser results"), "\(md.count) characters")
        }

        // Secrets, list output and cleanup.
        app.saveNow()
        let stored = String(decoding: (try? Data(contentsOf: SecureStore.stateFile)) ?? Data(), as: UTF8.self)
        r = await tools.execute(name: "list_devices", input: [:])
        QA.expect("Real engine", "Access key is encrypted at rest and hidden from Claude and the audit log",
                  !stored.isEmpty && !stored.contains("qa-access-key-123") && !r.json.contains("qa-access-key-123") && !r.json.contains("qa-user")
                    && !app.data.audit.contains { $0.detail.contains("qa-access-key-123") },
                  "searched the data file, list_devices and \(app.data.audit.count) audit entries")
        r = await tools.execute(name: "configure_devices", input: ["device_ids": [1, 2, 3, 4, 5], "real_browser_url": ""])
        let off = await Env.wait(5) { app.runtimes.allSatisfy { $0.real.state == .off } }
        QA.expect("Real engine", "Removing the real browser disconnects it; built-in browsers keep working", r.success && off && app.runtimes.allSatisfy { $0.isActive },
                  app.runtimes.map { "D\($0.id) \($0.real.state.rawValue)/\($0.status.rawValue)" }.joined(separator: ", "))
        let after = try? await Env.load(3, "/page2?d=afterreal")
        QA.expect("Real engine", "Built-in browser still loads pages afterwards", after?.httpStatus == 200, "HTTP \(after?.httpStatus ?? 0)")
    }

    // MARK: 99. Write the report

    func test99_WriteReport() async throws {
        await QA.flush()
    }
}
