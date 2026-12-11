import XCTest
import SwiftUI
import UIKit
@testable import DeviceLab

/// Five genuine browsers at once, driven through Claude's tools: every device gets its own real Chrome
/// (on the test Mac's ChromeDriver), and the checks compare what the app reports with what the test
/// website really received. A real Chrome on a Mac is never counted as a phone.
extension DeviceLabQATests {

    private func object(_ outcome: ToolOutcome) -> [String: Any] {
        (try? JSONSerialization.jsonObject(with: Data(outcome.json.utf8))) as? [String: Any] ?? [:]
    }

    private func list(_ outcome: ToolOutcome) -> [[String: Any]] {
        (try? JSONSerialization.jsonObject(with: Data(outcome.json.utf8))) as? [[String: Any]] ?? []
    }

    private func received(tag: String) async -> [[String: Any]] {
        ((try? await Fixture.get("/requests?last=3000")) as? [[String: Any]] ?? []).filter { ($0["query"] as? [String: String])?["d"] == tag }
    }

    private func agent(_ request: [String: Any]?) -> String {
        (request?["headers"] as? [String: String])?.first { $0.key.lowercased() == "user-agent" }?.value ?? ""
    }

    func test21_FiveGenuineEnvironments() async throws {
        let app = Env.app!
        let tools = app.claude.tools
        let area = "Five genuine environments"
        let hub = "http://127.0.0.1:9515"
        app.automatedLoads.removeAll()

        var hubUp = false
        if let url = URL(string: hub + "/status"), let answer = try? await URLSession.shared.data(from: url) {
            hubUp = String(decoding: answer.0, as: UTF8.self).contains("ready")
        }
        guard hubUp else {
            QA.record(area, "Five genuine browsers", "BLOCKED", "No ChromeDriver is running at \(hub) on the test machine, so no genuine browser could be started.")
            return
        }

        // Before anything is set up, a device has only its emulation, and says so.
        var r = await tools.execute(name: "navigate", input: ["device_ids": [1, 2, 3, 4, 5], "url": Fixture.base + "/page2?d=gen-none", "engine": "genuine"])
        QA.expect(area, "Without a real browser or phone, 'genuine' is refused instead of quietly using the emulation",
                  !r.success && r.summary.contains("only has the built-in emulation"), r.summary)

        r = await tools.execute(name: "configure_devices", input: ["device_ids": [1, 2, 3, 4, 5], "real_browser_url": hub])
        QA.expect(area, "All five devices get their own real browser", r.success && app.runtimes.allSatisfy { $0.config.realEngine?.isValid == true }, r.summary)

        // The user's "connect all" button.
        let problems = await app.connectAllGenuine(actor: .user)
        let sessions = Set(app.runtimes.compactMap { $0.real.sessionRecord?.sessionID })
        QA.expect(area, "Connect all: five separate browsers run at the same time", problems.isEmpty && app.runtimes.allSatisfy { $0.real.isConnected } && sessions.count == 5,
                  problems.isEmpty ? app.runtimes.map { "D\($0.id): \($0.real.engineSummary), session \(($0.real.sessionRecord?.sessionID ?? "?").prefix(8))" }.joined(separator: "; ") : problems.joined(separator: "; "))

        // Claude is told what each environment really is.
        r = await tools.execute(name: "list_devices", input: [:])
        let kinds = app.runtimes.map { ClaudeTools.environments($0) }
        let honest = kinds.allSatisfy { rows in
            rows.count == 2 && (rows[0]["kind"] as? String) == ExecutionKind.emulated.rawValue && (rows[1]["kind"] as? String) == ExecutionKind.browserWithProfile.rawValue
        }
        QA.expect(area, "Claude is told which environment is emulated and which is a genuine browser, and none is called a phone",
                  r.success && honest && r.json.contains("execution_environments") && r.json.contains("not this phone") && !r.json.contains(ExecutionKind.physicalPhone.rawValue),
                  kinds.first.map { $0.map { "\($0["engine"] ?? "?"): \($0["kind"] ?? "?") [\($0["state"] ?? "?")]" }.joined(separator: " | ") } ?? "")

        // One command, five genuine browsers.
        r = await tools.execute(name: "navigate", input: ["device_ids": [1, 2, 3, 4, 5], "url": Fixture.base + "/probe?d=gen-all", "engine": "genuine"])
        let rows = list(r)
        QA.expect(area, "Claude opens one page in all five genuine browsers",
                  r.success && rows.count == 5 && rows.allSatisfy { ($0["loaded"] as? Bool) == true && ($0["engine"] as? String) == "real_browser" && ($0["kind"] as? String) == ExecutionKind.browserWithProfile.rawValue },
                  r.summary + " · " + rows.map { "D\($0["device_id"] ?? "?") \($0["seconds"] ?? "?")s" }.joined(separator: ", "))
        _ = await Env.wait(8) { await self.received(tag: "gen-all").filter { ($0["path"] as? String) == "/probe" }.count >= 5 }
        let pages = await received(tag: "gen-all").filter { ($0["path"] as? String) == "/probe" }
        let agents = Set(pages.map { agent($0) })
        let expected = Set(app.runtimes.map { $0.config.effectiveUserAgent })
        QA.expect(area, "The website received five requests from five tagged identities", pages.count == 5 && agents == expected && agents.allSatisfy { $0.contains("DeviceLab-Test") },
                  "\(pages.count) page requests; " + agents.sorted().map { "…\($0.suffix(48))" }.joined(separator: " | "))

        // Storage stays apart while all five are open.
        for runtime in app.runtimes {
            _ = try? await app.navigateReal(runtime.id, to: Fixture.url("/state/set?v=gen\(runtime.id)&d=gen-state"), actor: .user)
        }
        var seen: [String] = []
        var apart = true
        for runtime in app.runtimes {
            _ = try? await app.navigateReal(runtime.id, to: Fixture.url("/state/get?d=gen-state"), actor: .user)
            let text = (try? await runtime.real.evaluate("return document.body.innerText + ' | storage ' + localStorage.getItem('st');") as? String) ?? ""
            if !(text.contains("st=gen\(runtime.id)") && text.contains("storage gen\(runtime.id)")) { apart = false }
            seen.append("D\(runtime.id): \(text.suffix(40))")
        }
        QA.expect(area, "Cookies and storage of the five genuine browsers stay apart", apart, seen.joined(separator: "; "))

        // Screenshots from every genuine browser.
        r = await tools.execute(name: "take_screenshots", input: ["device_ids": [1, 2, 3, 4, 5], "engine": "genuine"])
        let shots = list(r)
        let files = shots.compactMap { $0["file"] as? String }
        var sizes: [String] = []
        var real = files.count == 5
        for file in files {
            let data = FileManager.default.contents(atPath: SecureStore.screenshotDirectory.appendingPathComponent(file).path) ?? Data()
            if data.isEmpty || ImageCheck.isBlank(data) { real = false }
            sizes.append("\(file.prefix(8)) \(data.count) bytes")
        }
        QA.expect(area, "Claude gets a screenshot from each genuine browser, and each shows a page", r.success && real && files.allSatisfy { $0.contains("-real-") }, sizes.joined(separator: "; "))

        // Page control on the actual browser of device 2: network log, console, timing, click, form, tabs.
        let id = 2
        r = await tools.execute(name: "real_browser", input: ["device_id": id, "action": "open", "url": Fixture.base + "/redirect?d=gen-net&to=%2Fnet-test%3Fd%3Dgen-net"])
        QA.expect(area, "Claude opens a page that redirects", r.success && r.json.contains("net-test"), r.summary)
        try? await Task.sleep(nanoseconds: 2_000_000_000)
        r = await tools.execute(name: "real_browser", input: ["device_id": id, "action": "network"])
        let net = object(r)
        let lines = net["untrusted_requests"] as? [[String: Any]] ?? []
        func line(_ part: String) -> [String: Any]? { lines.first { ($0["url"] as? String ?? "").contains(part) } }
        let siteSaw = Set(await received(tag: "gen-net").compactMap { $0["path"] as? String })
        let notLogged = siteSaw.filter { path in !lines.contains { ($0["url"] as? String ?? "").contains(path) } }
        QA.expect(area, "Claude reads the real browser's network log: redirect, 404, failed request, script request",
                  r.success && (net["source"] as? String ?? "").contains("DevTools") && (line("/redirect")?["status"] as? Int) == 302 && (line("/redirect")?["redirected_to"] as? String ?? "").contains("/net-test")
                    && (line("/missing.png")?["status"] as? Int) == 404 && line("refused.png")?["failed"] != nil && (line("via=fetch")?["status"] as? Int) == 200,
                  "\(r.summary); redirect \(line("/redirect")?["status"] ?? "?") → \(line("/redirect")?["redirected_to"] ?? "?"); missing.png \(line("/missing.png")?["status"] ?? "?"); refused.png \(line("refused.png")?["failed"] ?? "not listed")")
        QA.expect(area, "The browser's network log matches what the website received", siteSaw.count >= 4 && notLogged.isEmpty,
                  "website received \(siteSaw.sorted().joined(separator: ", ")); missing from the browser's log: \(notLogged.isEmpty ? "none" : notLogged.sorted().joined(separator: ", "))")
        r = await tools.execute(name: "real_browser", input: ["device_id": id, "action": "console"])
        QA.expect(area, "Claude reads console errors from the real browser", r.success && r.json.contains("net-test console error"), r.summary)
        r = await tools.execute(name: "real_browser", input: ["device_id": id, "action": "metrics"])
        let timing = object(r)["untrusted_page_timing"] as? [String: Any] ?? [:]
        QA.expect(area, "Claude reads load timing measured by the real browser", r.success && (JSONValue.double(timing["load_ms"]) ?? 0) > 0 && (JSONValue.double(timing["resources"]) ?? 0) >= 2,
                  "first byte \(timing["first_byte_ms"] ?? "?") ms, load \(timing["load_ms"] ?? "?") ms, \(timing["resources"] ?? "?") resources, viewport \(timing["viewport"] ?? "?")")

        r = await tools.execute(name: "real_browser", input: ["device_id": id, "action": "click", "text": "Press me"])
        let state = (try? await app.runtime(id)!.real.evaluate("return document.getElementById('state').textContent;") as? String) ?? ""
        QA.expect(area, "Claude clicks a button by its text in the real browser, as real input from the driver", r.success && state == "clicked" && r.json.contains("real input events"),
                  "\(r.summary); the page's state text is '\(state)'; done by \(app.runtime(id)!.real.lastInput)")
        r = await tools.execute(name: "real_browser", input: ["device_id": id, "action": "click", "selector": "#go"])
        _ = await Env.wait(6) { await self.received(tag: "gen-net").contains { ($0["path"] as? String) == "/page2" } }
        let arrived = await received(tag: "gen-net").contains { ($0["path"] as? String) == "/page2" }
        QA.expect(area, "Claude clicks a link and the website receives the next page request", r.success && arrived && r.json.contains("page2"), r.summary)

        r = await tools.execute(name: "real_browser", input: ["device_id": id, "action": "open", "url": Fixture.base + "/form?d=gen-form"])
        r = await tools.execute(name: "real_browser", input: ["device_id": id, "action": "fill", "selector": "#name", "value": "Grace gen-form"])
        let filled = r.success
        r = await tools.execute(name: "real_browser", input: ["device_id": id, "action": "fill", "text": "Email", "value": "grace@example.com", "submit": true])
        _ = await Env.wait(6) { ((try? await Fixture.get("/events")) as? [[String: Any]] ?? []).contains { "\($0["fields"] ?? "")".contains("gen-form") } }
        let event = ((try? await Fixture.get("/events")) as? [[String: Any]] ?? []).last { "\($0["fields"] ?? "")".contains("gen-form") }
        QA.expect(area, "Claude fills in a form and sends it; the website receives the values", filled && r.success && "\(event?["fields"] ?? "")".contains("grace@example.com"),
                  "\(r.summary); website received: \(event?["fields"] ?? "nothing")")

        r = await tools.execute(name: "real_browser", input: ["device_id": id, "action": "new_tab", "url": Fixture.base + "/page3?d=gen-tab"])
        let opened = object(r)
        let tabAgent = agent(await received(tag: "gen-tab").first)
        QA.expect(area, "Claude opens a second tab; it keeps the device's identity and test tag",
                  r.success && (opened["tabs"] as? Int) == 2 && (opened["tab_in_front"] as? Int) == 2 && tabAgent == app.config(id)!.effectiveUserAgent,
                  "\(r.summary); new tab's user agent …\(tabAgent.suffix(60))")
        r = await tools.execute(name: "real_browser", input: ["device_id": id, "action": "switch_tab", "tab": 1])
        let firstTab = object(r)["url"] as? String ?? ""
        r = await tools.execute(name: "real_browser", input: ["device_id": id, "action": "close_tab"])
        let afterClose = object(r)
        QA.expect(area, "Claude switches tabs and closes one", !firstTab.contains("page3") && !firstTab.isEmpty && r.success && (afterClose["tabs"] as? Int) == 1,
                  "tab 1 showed \(firstTab); after closing: \(afterClose["tabs"] ?? "?") tab(s), \(r.summary)")
        r = await tools.execute(name: "real_browser", input: ["device_id": id, "action": "close_tab"])
        QA.expect(area, "The last tab can't be closed by mistake", !r.success && r.summary.contains("only tab"), r.summary)

        // Claude does not click on a site that is not authorized, even when the user went there.
        let hadLocalhost = app.data.authorizedDomains.contains("localhost")
        if hadLocalhost { app.removeAuthorizedDomain("localhost") }
        _ = try? await app.navigateReal(id, to: URL(string: "http://localhost:8765/net-test?d=gen-foreign")!, actor: .user)
        r = await tools.execute(name: "real_browser", input: ["device_id": id, "action": "click", "text": "Press me"])
        let untouched = (try? await app.runtime(id)!.real.evaluate("return document.getElementById('state').textContent;") as? String) ?? ""
        QA.expect(area, "Claude does not click in the real browser on a site that is not authorized", !r.success && r.summary.contains("not on your authorized-domains list") && untouched == "idle",
                  "\(r.summary); the page's state text stayed '\(untouched)'")
        if hadLocalhost { _ = app.addAuthorizedDomain("localhost") }

        // What this run was, said plainly.
        QA.record(area, "Five physical phones (iPhone 8, Galaxy S25 Ultra, Vivo X200 Pro, Pixel 9 Pro, Xiaomi 15 Ultra)", "BLOCKED",
                  "This run used five genuine Chrome browsers on the test Mac, each showing one device's profile. No physical handset was connected to the test machine. Physical-phone traffic needs the phones themselves (or a real-device service) linked in the device settings.")

        await app.disconnectAllGenuine(actor: .user)
        let off = await Env.wait(8) { app.runtimes.allSatisfy { !$0.real.isConnected } }
        QA.expect(area, "Disconnect all closes the five browsers", off, app.runtimes.map { "D\($0.id) \($0.real.state.rawValue)" }.joined(separator: ", "))
        r = await tools.execute(name: "configure_devices", input: ["device_ids": [1, 2, 3, 4, 5], "real_browser_url": ""])
        let after = try? await Env.load(3, "/page2?d=aftergenuine")
        QA.expect(area, "The built-in browsers keep working afterwards", r.success && after?.httpStatus == 200, "HTTP \(after?.httpStatus ?? 0)")
        app.automatedLoads.removeAll()
    }

    /// The real Claude API, with a real key. The key comes from the repository secret ANTHROPIC_API_KEY;
    /// without it this is BLOCKED. The stand-in used by the other Claude tests is never counted here.
    func test22_RealClaudeAPI() async throws {
        let app = Env.app!
        let claude = app.claude
        let area = "Real Claude API"
        let key = (ProcessInfo.processInfo.environment["DEVICELAB_ANTHROPIC_KEY"] ?? "").trimmingCharacters(in: .whitespacesAndNewlines)
        guard key.count > 20 else {
            QA.record(area, "A real command through the real Anthropic API", "BLOCKED",
                      "No API key was given to the test run (repository secret ANTHROPIC_API_KEY is not set). The other Claude checks use a stand-in for the API and do not prove the real service works.")
            return
        }
        let before = (session: claude.urlSession, key: claude.apiKeyOverride, consent: app.data.settings.claudeConsentGiven)
        claude.urlSession = URLSession(configuration: .ephemeral)
        claude.apiKeyOverride = key
        app.data.settings.claudeConsentGiven = true
        claude.clearConversation()
        let wasRunning = app.runtime(5)!.isActive
        if wasRunning { try? app.stopSession(5, actor: .user) }
        claude.send("Start the session of device 5, then tell me in one short sentence which devices are running. Use your tools.")
        await claude.waitUntilIdle()
        let toolItems = claude.items.filter { $0.kind == .tool }
        let errors = claude.items.filter { $0.kind == .error }.map(\.text)
        let answer = claude.items.last { $0.kind == .assistant }?.text ?? ""
        QA.expect(area, "The real API answers and asks for tools", errors.isEmpty && !toolItems.isEmpty,
                  errors.isEmpty ? "tools asked for: \(toolItems.compactMap(\.toolName).joined(separator: ", "))" : String(errors.joined(separator: " | ").prefix(300)))
        QA.expect(area, "The tool Claude asked for really ran (device 5 started)", app.runtime(5)!.isActive && toolItems.contains { $0.toolName == "start_sessions" && $0.success },
                  "device 5 is \(app.runtime(5)!.status.rawValue)")
        QA.expect(area, "Claude finishes with a written answer", !answer.isEmpty, String(answer.prefix(240)))
        QA.expect(area, "The real answer arrived as a stream and was put together correctly", claude.lastAnswerWasStreamed, "streamed: \(claude.lastAnswerWasStreamed)")
        let test = await claude.testConnection()
        QA.expect(area, "The key test accepts the real key and names the model", test.ok, String(test.message.prefix(200)))
        claude.apiKeyOverride = "sk-ant-wrong-key-for-the-test-000000000000"
        let wrong = await claude.testConnection()
        QA.expect(area, "The real service refuses a wrong key and the app says so plainly", !wrong.ok && !wrong.message.contains("sk-ant-wrong"), String(wrong.message.prefix(200)))
        let shown = claude.items.map(\.text).joined(separator: " ") + test.message + wrong.message
        QA.expect(area, "The real key appears in nothing the app shows", !shown.contains(key), "\(shown.count) characters searched")
        claude.clearConversation()
        claude.urlSession = before.session
        claude.apiKeyOverride = before.key
        app.data.settings.claudeConsentGiven = before.consent
    }
}
