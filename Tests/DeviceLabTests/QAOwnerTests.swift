import XCTest
import SwiftUI
import UIKit
@testable import DeviceLab

/// Site-owner authorization: proving a site is yours, the owner's test policy, owner-approved test mode
/// (device's own user agent only there, test header, third parties blocked), the polite rate limit,
/// Global Privacy Control, and the phone apps Claude may use. The fixture website plays the owner's site.
extension DeviceLabQATests {

    private func header(_ request: [String: Any], _ name: String) -> String? {
        (request["headers"] as? [String: String])?.first { $0.key.lowercased() == name.lowercased() }?.value
    }

    private func requests(tag: String) async -> [[String: Any]] {
        ((try? await Fixture.get("/requests?last=3000")) as? [[String: Any]] ?? []).filter { ($0["query"] as? [String: String])?["d"] == tag }
    }

    private func setOwnerFiles(token: String?, policy: [String: Any]?) async {
        var request = URLRequest(url: Fixture.url("/qa/owner"))
        request.httpMethod = "POST"
        request.setValue("qa-harness", forHTTPHeaderField: "X-Harness")
        var body: [String: Any] = [:]
        if let token { body["token"] = token }
        if let policy { body["policy"] = policy }
        request.httpBody = try? JSONSerialization.data(withJSONObject: body)
        _ = try? await URLSession.shared.data(for: request)
    }

    func test20_SiteOwnerAuthorization() async throws {
        let app = Env.app!
        let tools = app.claude.tools
        let area = "Site-owner authorization"
        let domain = "127.0.0.1"
        let id = 3

        // Rules that need no website.
        let publicPort = (try? DomainVerification.origin(for: "example.com", port: 8080)) == nil
        let publicURL = (try? DomainVerification.origin(for: "example.com", port: nil))?.absoluteString
        let localURL = (try? DomainVerification.origin(for: domain, port: 8765))?.absoluteString
        QA.expect(area, "A public site is checked only at https://domain; a port is only for a test server on your own network",
                  publicPort && publicURL == "https://example.com" && localURL == "http://127.0.0.1:8765" && !DomainVerification.isLocalHost("8.8.8.8"),
                  "public: \(publicURL ?? "-"), with a port refused: \(publicPort), local: \(localURL ?? "-")")
        let parsed = try? DomainVerification.parsePolicy(Data(#"{"allow_realistic_user_agent": true, "max_requests_per_minute": 100000, "allowed_third_party_hosts": ["cdn.example.net", "*.evil.example", "http://x/y"]}"#.utf8))
        QA.expect(area, "The owner's policy file is read within safe limits", parsed?.allowRealisticUserAgent == true && parsed?.maxRequestsPerMinute == 600
                    && parsed?.allowedThirdPartyHosts == ["cdn.example.net"], "\(parsed.map(DomainVerification.describe) ?? "not read")")
        var oldData = try JSONSerialization.jsonObject(with: JSONEncoder().encode(app.data)) as! [String: Any]
        oldData.removeValue(forKey: "domainPolicies"); oldData.removeValue(forKey: "phoneAppsForClaude")
        var oldConfig = oldData["configs"] as? [[String: Any]] ?? []
        if !oldConfig.isEmpty { oldConfig[0].removeValue(forKey: "globalPrivacyControl") }
        oldData["configs"] = oldConfig
        let decoded = try? JSONDecoder().decode(AppData.self, from: JSONSerialization.data(withJSONObject: oldData))
        QA.expect(area, "Data saved by an earlier version still loads (nothing verified, privacy signal off)",
                  decoded != nil && decoded?.domainPolicies == nil && decoded?.configs.first?.sendsGPC == false, "decoded: \(decoded != nil)")

        // Owner mode needs proof first.
        var refused = ""
        do { try await app.setOwnerMode(domain, on: true) } catch { refused = error.localizedDescription }
        QA.expect(area, "Owner-approved test mode can't be switched on before the site is verified", refused.contains("Verify"), refused)

        // Verification: no file, a wrong token, then the right one.
        await setOwnerFiles(token: nil, policy: nil)
        var outcome = try await app.verifyDomain(domain, port: 8765)
        QA.expect(area, "No token file: not verified, and the reason is given", !outcome.verified && outcome.detail.contains("404"), outcome.detail)
        await setOwnerFiles(token: "0000wrong", policy: nil)
        outcome = try await app.verifyDomain(domain, port: 8765)
        QA.expect(area, "A different token: not verified", !outcome.verified && outcome.detail.contains("does not contain") && app.domainPolicy(domain)?.isVerified == false, outcome.detail)
        let token = app.domainPolicy(domain)?.token ?? ""
        await setOwnerFiles(token: token, policy: ["allow_realistic_user_agent": true, "max_requests_per_minute": 4, "allowed_third_party_hosts": [String](), "contact": "qa@example.invalid"])
        outcome = try await app.verifyDomain(domain, port: 8765)
        QA.expect(area, "The app's token on the site: verified, and the owner's policy is read",
                  outcome.verified && app.domainPolicy(domain)?.isVerified == true && outcome.policy?.allowRealisticUserAgent == true && outcome.policy?.maxRequestsPerMinute == 4,
                  "\(outcome.detail) \(outcome.policyDetail)")
        let check = ((try? await Fixture.get("/requests?last=200")) as? [[String: Any]] ?? []).last { ($0["path"] as? String) == DomainVerification.tokenPath }
        QA.expect(area, "The check sends an honest user agent and no cookies", (check.flatMap { header($0, "User-Agent") } ?? "").contains("DeviceLab-Verifier")
                    && check.flatMap { header($0, "Cookie") } == nil, check.flatMap { header($0, "User-Agent") } ?? "no request seen")

        // Control: verified, but owner mode still off. Tagged user agent, privacy signal, third parties load.
        var config = app.config(id)!
        config.network = .standard
        config.globalPrivacyControl = true
        await app.updateConfig(config, actor: .user, summary: "QA: owner authorization")
        try await Env.load(id, "/owner-page?d=own-off")
        try await Task.sleep(nanoseconds: 2_000_000_000)
        let off = await requests(tag: "own-off")
        let offPage = off.first { ($0["path"] as? String) == "/owner-page" }
        let offThirdParty = off.contains { ($0["query"] as? [String: String])?["tp"] == "1" }
        let offOut = (try? await Env.js(id, "return document.getElementById('out').textContent")) ?? ""
        QA.expect(area, "Owner mode off: the user agent keeps the DeviceLab test tag and no test header is sent",
                  (offPage.flatMap { header($0, "User-Agent") } ?? "").contains("DeviceLab-Test/1.0") && offPage.flatMap { header($0, "X-DeviceLab-Test") } == nil,
                  offPage.flatMap { header($0, "User-Agent") } ?? "page request not seen")
        QA.expect(area, "Global Privacy Control: Sec-GPC: 1 on page loads and navigator.globalPrivacyControl is true",
                  offPage.flatMap { header($0, "Sec-GPC") } == "1" && offOut.contains("\"gpc\":true"), "header: \(offPage.flatMap { header($0, "Sec-GPC") } ?? "none"), page: \(offOut.prefix(60))")

        // Owner mode on.
        try await app.setOwnerMode(domain, on: true)
        try app.setOwnerHeader(domain, name: "X-Owner-Test", value: "owner-secret-42")
        try await Env.load(id, "/owner-page?d=own-on")
        try await Task.sleep(nanoseconds: 2_000_000_000)
        let on = await requests(tag: "own-on")
        let onPage = on.first { ($0["path"] as? String) == "/owner-page" }
        let onUA = onPage.flatMap { header($0, "User-Agent") } ?? ""
        let onOut = (try? await Env.js(id, "return document.getElementById('out').textContent")) ?? ""
        QA.expect(area, "Owner mode on: the device's own user agent (no tag) is sent, only to the verified site",
                  !onUA.isEmpty && !onUA.contains("DeviceLab-Test") && onUA == app.config(id)!.profileUserAgent && !onOut.contains("DeviceLab-Test"),
                  onUA.isEmpty ? "page request not seen" : onUA)
        QA.expect(area, "Owner mode on: page loads carry X-DeviceLab-Test and the owner's own header",
                  onPage.flatMap { header($0, "X-DeviceLab-Test") } == "owner-authorized" && onPage.flatMap { header($0, "X-Owner-Test") } == "owner-secret-42",
                  "X-DeviceLab-Test: \(onPage.flatMap { header($0, "X-DeviceLab-Test") } ?? "none"), owner header: \(onPage.flatMap { header($0, "X-Owner-Test") } != nil ? "sent" : "none")")
        let fetched = on.first { ($0["query"] as? [String: String])?["via"] == "fetch" }
        let xhr = on.first { ($0["query"] as? [String: String])?["via"] == "xhr" }
        QA.expect(area, "Owner mode on: the page's own fetch and XMLHttpRequest calls carry X-DeviceLab-Test",
                  fetched.flatMap { header($0, "X-DeviceLab-Test") } == "owner-authorized" && xhr.flatMap { header($0, "X-DeviceLab-Test") } == "owner-authorized",
                  "fetch: \(fetched.flatMap { header($0, "X-DeviceLab-Test") } ?? "none"), xhr: \(xhr.flatMap { header($0, "X-DeviceLab-Test") } ?? "none")")
        if offThirdParty {
            QA.expect(area, "Owner mode on: requests to other sites are blocked", !on.contains { ($0["query"] as? [String: String])?["tp"] == "1" } && onPage != nil,
                      "\(on.map { ($0["path"] as? String ?? "") + (($0["query"] as? [String: String])?["tp"] == "1" ? "(other site)" : "") })")
        } else {
            QA.record(area, "Owner mode on: requests to other sites are blocked", "BLOCKED", "The control load could not reach the second host name (localhost) in this test setup.")
        }
        // Another site, right after, on the same device: tagged again (the switch is per site, not per device).
        var otherReached = true
        do { _ = try await app.navigate(id, to: URL(string: "http://localhost:8765/probe?d=own-other")!, actor: .user, wait: true) } catch { otherReached = false }
        try await Task.sleep(nanoseconds: 1_000_000_000)
        let other = await requests(tag: "own-other").first { ($0["path"] as? String) == "/probe" }
        if otherReached, let other {
            QA.expect(area, "Owner mode on: any other site still gets the tagged user agent and no owner headers",
                      (header(other, "User-Agent") ?? "").contains("DeviceLab-Test/1.0") && header(other, "X-DeviceLab-Test") == nil && header(other, "X-Owner-Test") == nil,
                      header(other, "User-Agent") ?? "")
        } else {
            QA.record(area, "Owner mode on: any other site still gets the tagged user agent and no owner headers", "BLOCKED",
                      "The second host name (localhost) could not be reached in this test setup.")
        }
        let ownerHeaderHidden = await tools.execute(name: "list_authorized_domains", input: [:])
        QA.expect(area, "Claude sees the level and policy, never the token or the owner's header",
                  ownerHeaderHidden.json.contains("verified by the site itself") && ownerHeaderHidden.json.contains("\"owner_approved_test_mode\":true")
                    && !ownerHeaderHidden.json.contains(token) && !ownerHeaderHidden.json.contains("owner-secret-42") && !ownerHeaderHidden.json.contains("X-Owner-Test"),
                  String(ownerHeaderHidden.json.prefix(300)))
        let audit = app.data.audit.first { $0.action == "Owner header" }
        QA.expect(area, "The audit log records the owner header without its value", audit != nil && !(audit?.detail.contains("owner-secret-42") ?? true), audit?.detail ?? "none")

        // Verification runs out after 30 days: owner mode stops by itself.
        var all = app.data.domainPolicies ?? [:]
        let fresh = all[domain]
        all[domain]?.verifiedAt = Date().addingTimeInterval(-31 * 24 * 3600)
        app.data.domainPolicies = all
        await app.refreshOwnerMode()
        try await Env.load(id, "/owner-page?d=own-old")
        try await Task.sleep(nanoseconds: 1_000_000_000)
        let old = await requests(tag: "own-old").first { ($0["path"] as? String) == "/owner-page" }
        QA.expect(area, "After 30 days without a new check, owner mode stops and the tag is back",
                  (old.flatMap { header($0, "User-Agent") } ?? "").contains("DeviceLab-Test/1.0") && old.flatMap { header($0, "X-DeviceLab-Test") } == nil
                    && old.flatMap { header($0, "X-Owner-Test") } == nil, old.flatMap { header($0, "User-Agent") } ?? "page request not seen")
        all[domain] = fresh
        app.data.domainPolicies = all
        await app.refreshOwnerMode()

        // The owner's rate limit (4 a minute) for tests and Claude; the user's own browsing is not limited.
        app.automatedLoads.removeAll()
        var claudeLoads: [String] = []
        for n in 1...5 {
            do {
                _ = try await app.navigate(id, to: Fixture.url("/probe?d=own-rate\(n)"), actor: .claude, wait: true)
                claudeLoads.append("ok")
            } catch { claudeLoads.append(error.localizedDescription) }
        }
        var userLoad = "ok"
        do { try await Env.load(id, "/probe?d=own-rate-user") } catch { userLoad = error.localizedDescription }
        QA.expect(area, "The owner's limit (4 automated page loads a minute) is kept; your own browsing is not limited",
                  claudeLoads.prefix(4).allSatisfy { $0 == "ok" } && (claudeLoads.last ?? "").contains("Rate limit") && userLoad == "ok",
                  claudeLoads.map { $0 == "ok" ? "ok" : String($0.prefix(70)) }.joined(separator: " | "))
        app.automatedLoads.removeAll()

        // Phone: Claude taps and types only in Android's screens, listed apps, or Chrome on an authorized site.
        config = app.config(4)!
        config.phone = PhoneLink(appiumURL: Fixture.base + "/fake-appium", deviceSerial: "emulator-5554")
        await app.updateConfig(config, actor: .user, summary: "QA: phone apps for Claude")
        var r = await tools.execute(name: "phone", input: ["device_id": 4, "action": "launch_app", "package": "com.example.shop"])
        QA.expect(area, "Claude can't open an app that is not on your list", !r.success && r.summary.contains("not on the user's list"), r.summary)
        try await app.phoneAction(4, actor: .user, "open app", "com.example.shop") { try await $0.openApp("com.example.shop") }
        r = await tools.execute(name: "phone", input: ["device_id": 4, "action": "tap_text", "text": "Buy now"])
        let readable = await tools.execute(name: "phone", input: ["device_id": 4, "action": "read_screen"])
        QA.expect(area, "Claude can't tap in an app you opened that is not on the list (but can still read the screen)",
                  !r.success && r.summary.contains("not on the user's list") && readable.success && readable.json.contains("Buy now"), r.summary)
        XCTAssertTrue(app.addPhoneAppForClaude("com.example.shop"))
        r = await tools.execute(name: "phone", input: ["device_id": 4, "action": "tap_text", "text": "Buy now"])
        QA.expect(area, "After you list the app, Claude can use it", r.success, r.summary)
        try await app.phoneAction(4, actor: .user, "open link", "example.org") { try await $0.openLink(URL(string: "https://example.org/")!) }
        r = await tools.execute(name: "phone", input: ["device_id": 4, "action": "tap_text", "text": "Send"])
        QA.expect(area, "Claude can't tap in Chrome on a site that is not authorized", !r.success && r.summary.contains("not on your authorized-domains list"), r.summary)
        r = await tools.execute(name: "phone", input: ["device_id": 4, "action": "open_url", "url": Fixture.base + "/probe?d=own-phone"])
        let tapInChrome = await tools.execute(name: "phone", input: ["device_id": 4, "action": "tap_text", "text": "Send"])
        QA.expect(area, "Claude can tap in Chrome on an authorized site", r.success && tapInChrome.success, "\(r.summary) | \(tapInChrome.summary)")
        let home = await tools.execute(name: "phone", input: ["device_id": 4, "action": "home"])
        QA.expect(area, "Home and Back always work for Claude", home.success, home.summary)

        // Leave everything as it was.
        app.removePhoneAppForClaude("com.example.shop")
        config = app.config(4)!
        config.phone = nil
        await app.updateConfig(config, actor: .user, summary: "QA: phone link removed")
        try await app.setOwnerMode(domain, on: false)
        try app.setOwnerHeader(domain, name: "", value: "")
        app.data.domainPolicies?.removeValue(forKey: domain)
        await app.refreshOwnerMode()
        config = app.config(id)!
        config.globalPrivacyControl = nil
        await app.updateConfig(config, actor: .user, summary: "QA: privacy signal back to default")
        await setOwnerFiles(token: nil, policy: nil)
        app.automatedLoads.removeAll()
    }
}
