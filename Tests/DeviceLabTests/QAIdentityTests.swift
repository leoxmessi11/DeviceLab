import XCTest
import SwiftUI
import UIKit
@testable import DeviceLab

/// Device Identity Simulation and Compatibility Testing Mode: phone profiles, what is simulated and what is
/// not, the rule that a profile is only shown to authorized sites and controlled test addresses, and the
/// labels in reports. The fixture website is the witness: it records what really arrived.
extension DeviceLabQATests {

    private func identityHeader(_ request: [String: Any]?, _ name: String) -> String {
        (request?["headers"] as? [String: String])?.first { $0.key.lowercased() == name.lowercased() }?.value ?? ""
    }

    /// The page request the website received for a tag, and what the page itself reported.
    private func identityWitness(_ tag: String) async -> (agent: String, language: String, page: [String: Any]) {
        var result: [String: Any] = [:]
        for _ in 0..<40 {
            result = (try? await Fixture.results(device: tag)) ?? [:]
            if !((result["collected"] as? [Any]) ?? []).isEmpty { break }
            try? await Task.sleep(nanoseconds: 300_000_000)
        }
        let requests = (result["requests"] as? [[String: Any]] ?? []).filter { ($0["path"] as? String) == "/probe" }
        let page = (result["collected"] as? [[String: Any]])?.last ?? [:]
        return (identityHeader(requests.last, "User-Agent"), identityHeader(requests.last, "Accept-Language"), page)
    }

    func test25_DeviceIdentitySimulation() async throws {
        let app = Env.app!
        let tools = app.claude.tools
        let rules = "Device identity: rules"
        let area = "Device identity: simulation on a real page"
        let id = 4
        let original = app.config(id)!

        // ---- Where simulation is allowed (no website needed).
        let authorized = ["shop.example.com"]
        let inside = ["shop.example.com", "m.shop.example.com", "localhost", "app.localhost", "mysite.test", "printer.local", "127.0.0.1", "10.1.2.3", "172.16.0.9", "172.31.255.1", "192.168.1.20", "169.254.3.4", "::1", "fd12::1"]
        let outside = ["example.com", "notshop.example.com", "shop.example.com.attacker.invalid", "8.8.8.8", "203.0.113.9", "172.32.0.1", "11.1.2.3", "192.169.1.1", "999.1.1.1", "testing", "local", ""]
        let wrongIn = inside.filter { !IdentityScope.allows(host: $0, authorized: authorized) }
        let wrongOut = outside.filter { IdentityScope.allows(host: $0, authorized: authorized) }
        QA.expect(rules, "A profile is simulated only for authorized sites and controlled test addresses", wrongIn.isEmpty && wrongOut.isEmpty,
                  "allowed: \(inside.joined(separator: ", ")). Refused: \(outside.map { $0.isEmpty ? "(empty)" : $0 }.joined(separator: ", ")). Wrong: \((wrongIn + wrongOut).isEmpty ? "none" : (wrongIn + wrongOut).joined(separator: ", "))")

        // ---- The profile library.
        let library = DeviceCatalog.profileLibrary
        let makers = Set(library.map(\.manufacturer))
        let broken = library.filter { $0.problem != nil }.map(\.name)
        let unflagged = library.filter { $0.platform == .android && !$0.cssViewportEstimated }.map(\.name)
        QA.expect(rules, "Ready-made Samsung, vivo, Google Pixel and Xiaomi profiles (and more)", library.count >= 12 && ["Samsung", "vivo", "Google", "Xiaomi", "OnePlus", "Apple"].allSatisfy(makers.contains)
                    && Set(library.map(\.name)).count == library.count && broken.isEmpty,
                  "\(library.count) profiles: \(library.map(\.name).joined(separator: ", ")). Not usable: \(broken.isEmpty ? "none" : broken.joined(separator: ", "))")
        QA.expect(rules, "Every Android viewport is marked as an estimate", unflagged.isEmpty, unflagged.isEmpty ? "all \(library.filter { $0.platform == .android }.count) Android profiles say (est.)" : unflagged.joined(separator: ", "))
        var custom = library[5]
        custom.manufacturer = "Nothing"; custom.model = "Phone (2a)"; custom.modelCode = "A142"; custom.cssViewportWidth = 412; custom.cssViewportHeight = 915; custom.devicePixelRatio = 2.625
        custom.resolutionWidthPx = 1080; custom.resolutionHeightPx = 2412
        var tooSmall = custom; tooSmall.cssViewportWidth = 50
        var badRatio = custom; badRatio.devicePixelRatio = 9
        var badCode = custom; badCode.modelCode = "A142\"><script>"
        QA.expect(rules, "A profile typed in by hand is checked before it is used", custom.problem == nil && tooSmall.problem != nil && badRatio.problem != nil && badCode.problem != nil,
                  "good: \(custom.problem ?? "accepted"); width 50: \(tooSmall.problem ?? "accepted"); ratio 9: \(badRatio.problem ?? "accepted"); code with markup: \(badCode.problem ?? "accepted")")

        // ---- The plan: simulated, real, needs Android.
        var s24 = original
        s24.useProfile(library.first { $0.model == "Galaxy S24" }!)
        let plan = IdentityPlan.builtIn(s24, simulationOn: true)
        let needs = plan.needsAndroid.map(\.name).joined(separator: " | ")
        QA.expect(rules, "The plan sorts every property: simulated, real, or needing a real Android engine",
                  plan.simulated.contains { $0.name.contains("User agent") } && plan.simulated.contains { $0.name.contains("Viewport") }
                    && plan.real.contains { $0.name.contains("Graphics") } && plan.real.contains { $0.name.contains("Operating system") }
                    && needs.contains("Browser engine") && needs.contains("client hints") && needs.contains("Connection fingerprint"),
                  "\(plan.simulated.count) simulated, \(plan.real.count) real, \(plan.needsAndroid.count) need Android: \(needs)")
        let statements = IdentityBackend.all.map { IdentityPlan.remote(s24, kind: $0.kind).statement }
        let webkitPlan = plan.json
        QA.expect(rules, "WebKit is never reported as Android Chrome, and a simulated device never as a physical phone",
                  plan.statement.contains("Apple WebKit") && plan.statement.contains("not in Android Chrome") && plan.statement.contains("not on the physical phone")
                    && webkitPlan["genuine_android_engine"] as? Bool == false && webkitPlan["physical_hardware"] as? Bool == false
                    && IdentityBackend.all.filter(\.physicalHardware).map(\.kind) == [.physicalPhone, .physicalIPhone]
                    && IdentityBackend.all.filter(\.genuineAndroidEngine).map(\.kind) == [.virtualPhone, .physicalPhone]
                    && statements[2].contains("virtual phone") && statements[1].contains("Not the physical phone"),
                  plan.statement + " | emulator: " + statements[2])
        QA.expect(rules, "Each real backend says how to switch it on", IdentityBackend.all.allSatisfy { $0.activation.count > 20 } && IdentityBackend.of(.virtualPhone).activation.contains("setup-emulators")
                    && IdentityBackend.of(.physicalPhone).activation.contains("USB"),
                  IdentityBackend.all.map { "\($0.title): \($0.activation.prefix(60))…" }.joined(separator: " · "))
        var old = try JSONSerialization.jsonObject(with: JSONEncoder().encode(original)) as! [String: Any]
        old.removeValue(forKey: "identitySimulation")
        let decoded = try? JSONDecoder().decode(EnvironmentConfig.self, from: JSONSerialization.data(withJSONObject: old))
        QA.expect(rules, "Settings saved by an earlier version still load, with simulation on", decoded?.identitySimulationOn == true, "decoded: \(decoded != nil)")

        // ---- On a real page. Device 4 becomes a Samsung Galaxy S24 through Claude's tool.
        var r = await tools.execute(name: "configure_devices", input: ["device_ids": [id], "device_profile": "Samsung Galaxy S24", "identity_simulation": true, "proxy": "http://127.0.0.1:8766", "location_preset": "Berlin"])
        QA.expect(area, "Claude can switch a device to another phone profile", r.success && app.config(id)?.spec.modelCode == "SM-S921B" && app.config(id)?.browser == .samsungInternet, r.summary)
        try await app.startSession(id, actor: .user)
        try await Env.load(id, "/probe?d=idin")
        var seen = await identityWitness("idin")
        var flag = seen.page["deviceLabFlag"] as? [String: Any] ?? [:]
        var screen = seen.page["screen"] as? [String: Any] ?? [:]
        var inner = seen.page["inner"] as? [String: Any] ?? [:]
        QA.expect(area, "Authorized test address: the website receives the profile's user agent, marked as emulated",
                  seen.agent.contains("SM-S921B") && seen.agent.contains("Android") && seen.agent.contains("emulated-device; device 4") && seen.language.hasPrefix(app.config(id)!.location.language),
                  "website received User-Agent: \(seen.agent); Accept-Language: \(seen.language)")
        QA.expect(area, "The page reads the profile's screen, viewport, pixel ratio and platform",
                  (screen["w"] as? NSNumber)?.intValue == 360 && (screen["h"] as? NSNumber)?.intValue == 780 && (inner["w"] as? NSNumber)?.intValue == 360
                    && (seen.page["dpr"] as? NSNumber)?.doubleValue == 3 && seen.page["platform"] as? String == "Linux armv81" && flag["identitySimulation"] as? Bool == true,
                  "screen \(screen["w"] ?? "?")×\(screen["h"] ?? "?"), inner width \(inner["w"] ?? "?"), pixel ratio \(seen.page["dpr"] ?? "?"), platform \(seen.page["platform"] ?? "?"), page flag: \(flag)")
        QA.expect(area, "Chrome's own objects are not imitated in WebKit", seen.page["hasChromeObject"] as? Bool == false && seen.page["userAgentData"] is NSNull
                    && (flag["engine"] as? String ?? "").contains("WebKit"),
                  "window.chrome present: \(seen.page["hasChromeObject"] ?? "?"); navigator.userAgentData: \(seen.page["userAgentData"] ?? "?"); page flag engine: \(flag["engine"] ?? "?")")
        QA.expect(area, "Touch is this iPhone's real touch support", seen.page["touch"] as? Bool == true && ((seen.page["maxTouchPoints"] as? NSNumber)?.intValue ?? 0) >= 1,
                  "ontouchstart: \(seen.page["touch"] ?? "?"), maxTouchPoints: \(seen.page["maxTouchPoints"] ?? "?"), coarse pointer: \(seen.page["pointerCoarse"] ?? "?")")

        // The rule inside the page script must be the same rule as the app's.
        let hosts = inside + outside
        let hostsJSON = String(data: try JSONSerialization.data(withJSONObject: hosts), encoding: .utf8) ?? "[]"
        let fromScript = (try? await Env.js(id, "const rule = \(IdentityScope.scriptRule); return JSON.stringify(\(hostsJSON).map(function (h) { return rule(h, ['shop.example.com']); }));")) ?? ""
        let fromApp = String(data: try JSONSerialization.data(withJSONObject: hosts.map { IdentityScope.allows(host: $0, authorized: authorized) }), encoding: .utf8) ?? ""
        QA.expect(rules, "The page script and the app use the same rule", !fromScript.isEmpty && fromScript == fromApp, "script: \(fromScript) | app: \(fromApp)")

        // ---- A website that is not authorized: nothing is simulated.
        let outsideURL = URL(string: "http://shop.devicelab-outside.example:8765/probe?d=idout")!
        _ = try? await app.navigate(id, to: outsideURL, actor: .user, wait: true)
        seen = await identityWitness("idout")
        flag = seen.page["deviceLabFlag"] as? [String: Any] ?? [:]
        screen = seen.page["screen"] as? [String: Any] ?? [:]
        let ownAgent = seen.agent
        QA.expect(area, "A site that is not authorized receives this iPhone's own WebKit user agent with the test tag, not the profile",
                  ownAgent.contains("AppleWebKit") && ownAgent.contains("iPhone") && ownAgent.contains("own-engine; device 4") && !ownAgent.contains("Android") && !ownAgent.contains("SM-S921B") && !ownAgent.contains("emulated-device"),
                  "website (reached as shop.devicelab-outside.example) received User-Agent: \(ownAgent.isEmpty ? "nothing" : ownAgent)")
        QA.expect(area, "On that site the page reads the iPhone's real values, and is told that nothing is simulated",
                  seen.page["platform"] as? String != "Linux armv81" && !(seen.page["platform"] as? String ?? "").isEmpty && flag["identitySimulation"] as? Bool == false
                    && (seen.page["userAgent"] as? String ?? "").contains("own-engine") && !seen.language.hasPrefix(app.config(id)!.location.language),
                  "platform \(seen.page["platform"] ?? "?"), screen \(screen["w"] ?? "?")×\(screen["h"] ?? "?"), Accept-Language \(seen.language), page flag: \(flag)")
        let offReason = app.runtime(id)!.identityOffReason(for: outsideURL)
        r = await tools.execute(name: "identity_report", input: ["device_id": id])
        QA.expect(area, "The app and Claude say why nothing is simulated there", offReason.contains("not on your authorized-domains list") && r.success && r.json.contains("\"simulation_on\":false")
                    && r.json.contains("No device simulation"), "\(offReason) | Claude's tool: \(r.summary)")

        // ---- Authorizing the site switches simulation on for it, without restarting anything; removing it switches it off.
        XCTAssertTrue(app.addAuthorizedDomain("devicelab-outside.example"))
        _ = try? await app.navigate(id, to: URL(string: "http://shop.devicelab-outside.example:8765/probe?d=idauth")!, actor: .user, wait: true)
        seen = await identityWitness("idauth")
        flag = seen.page["deviceLabFlag"] as? [String: Any] ?? [:]
        let afterAdd = seen.agent
        let pageAfterAdd = seen.page["platform"] as? String ?? ""
        app.removeAuthorizedDomain("devicelab-outside.example")
        _ = try? await app.navigate(id, to: URL(string: "http://shop.devicelab-outside.example:8765/probe?d=idgone")!, actor: .user, wait: true)
        seen = await identityWitness("idgone")
        QA.expect(area, "Adding a site to the authorized list switches simulation on for it; removing it switches it off again",
                  afterAdd.contains("SM-S921B") && pageAfterAdd == "Linux armv81" && flag["identitySimulation"] as? Bool == true
                    && seen.agent.contains("own-engine") && !seen.agent.contains("SM-S921B") && (seen.page["deviceLabFlag"] as? [String: Any])?["identitySimulation"] as? Bool == false,
                  "after adding: \(afterAdd.prefix(90))…, platform \(pageAfterAdd); after removing: \(seen.agent.suffix(70))")

        // ---- Back on the authorized test address the profile is shown again.
        try await Env.load(id, "/probe?d=idback")
        seen = await identityWitness("idback")
        QA.expect(area, "Back on an authorized address the profile is simulated again", seen.agent.contains("SM-S921B") && seen.page["platform"] as? String == "Linux armv81",
                  "website received User-Agent: \(seen.agent)")

        // ---- The device's own switch.
        r = await tools.execute(name: "configure_devices", input: ["device_ids": [id], "identity_simulation": false])
        try await app.startSession(id, actor: .user)
        try await Env.load(id, "/probe?d=idoff")
        seen = await identityWitness("idoff")
        flag = seen.page["deviceLabFlag"] as? [String: Any] ?? [:]
        inner = seen.page["inner"] as? [String: Any] ?? [:]
        QA.expect(area, "With the device's switch off nothing is simulated anywhere, and the layout still has the profile's width",
                  r.success && seen.agent.contains("own-engine; device 4") && !seen.agent.contains("Android") && flag["identitySimulation"] as? Bool == false
                    && (flag["reason"] as? String ?? "").contains("switched off") && (inner["w"] as? NSNumber)?.intValue == 360,
                  "User-Agent: \(seen.agent.suffix(80)); inner width \(inner["w"] ?? "?"); page flag: \(flag)")

        // ---- Reports carry the labels.
        let report = ReportBuilder.markdown(runs: [], app: app)
        QA.expect(area, "The report lists what was simulated and what was not, device by device",
                  report.contains("## Device identity: what was simulated and what was not") && report.contains("Apple WebKit is never reported as Android Chrome")
                    && report.contains("Needs a real Android browser engine") && report.contains("Device \(id) · Samsung Galaxy S24") && report.contains("setup-emulators"),
                  String(report[(report.range(of: "## Device identity")?.lowerBound ?? report.startIndex)...].prefix(420)))
        if let window = Env.window {
            let sheet = UIHostingController(rootView: NavigationStack {
                DeviceIdentityView(config: s24, pageURL: Fixture.url("/probe"), authorized: app.data.authorizedDomains, connected: nil)
            })
            sheet.modalPresentationStyle = .fullScreen
            window.rootViewController?.present(sheet, animated: false)
            try await Task.sleep(nanoseconds: 1_200_000_000)
            let picture = await Env.screenshotWindow("identity-plan.png")
            QA.expect(area, "The identity screen is drawn in the app", sheet.viewIfLoaded?.window != nil && (picture.map { !ImageCheck.isBlank($0) } ?? false),
                      "on screen: \(sheet.viewIfLoaded?.window != nil); identity-plan.png, \(picture?.count ?? 0) bytes")
            await withCheckedContinuation { done in sheet.dismiss(animated: false) { done.resume() } }
        }

        // ---- Put device 4 back as it was.
        await app.updateConfig(original, actor: .user, summary: "QA: identity checks done")
        QA.expect(area, "The device is back on its own profile afterwards", app.config(id) == original, app.config(id)?.spec.name ?? "?")
    }
}
