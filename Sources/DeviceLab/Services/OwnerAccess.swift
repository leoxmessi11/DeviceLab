import Foundation
import WebKit

/// What a device sends to one verified site in owner-approved test mode.
struct OwnerAccess: Equatable {
    var domain: String
    /// The device's own user agent, without the DeviceLab tag (only when the owner's policy allows it).
    var realisticUserAgent: Bool
    /// Headers for page loads on this site: the test header, and the owner's own firewall header if set.
    var headers: [String: String]
}

/// Site-owner verification, owner-approved test mode, the automated-load rate limit and the apps Claude
/// may use on a linked phone. See Docs/AUTOMATED_TRAFFIC.md for why each rule exists.
extension AppState {
    static let testHeaderName = "X-DeviceLab-Test"
    static let ownerTestHeaderValue = "owner-authorized"
    /// Automated page loads per minute per domain when the owner has published no limit.
    static let defaultAutomatedLoadsPerMinute = 120

    // MARK: Verification (the user only; Claude has no tool for any of this)

    func authorizedDomain(for url: URL) -> String? {
        guard let host = url.host?.lowercased() else { return nil }
        return data.authorizedDomains.filter { host == $0 || host.hasSuffix("." + $0) }.max { $0.count < $1.count }
    }

    func domainPolicy(_ domain: String) -> DomainPolicy? { data.domainPolicies?[domain] }

    /// The token the owner must publish. Made once per domain and kept until the domain is removed.
    @discardableResult
    func verificationPolicy(for domain: String) -> DomainPolicy {
        if let existing = data.domainPolicies?[domain] { return existing }
        let fresh = DomainPolicy()
        var all = data.domainPolicies ?? [:]
        all[domain] = fresh
        data.domainPolicies = all
        return fresh
    }

    private func updatePolicy(_ domain: String, _ change: (inout DomainPolicy) -> Void) {
        var all = data.domainPolicies ?? [:]
        var policy = all[domain] ?? DomainPolicy()
        change(&policy)
        all[domain] = policy
        data.domainPolicies = all
    }

    /// Reads the token file on the site. A port is only accepted for a computer on the user's own network.
    func verifyDomain(_ domain: String, port: Int? = nil) async throws -> DomainVerification.Outcome {
        guard data.authorizedDomains.contains(domain) else { throw LabError("\(domain) is not on your authorized-domains list.") }
        let token = verificationPolicy(for: domain).token
        let outcome: DomainVerification.Outcome
        do {
            outcome = try await DomainVerification.check(domain: domain, token: token, port: port)
        } catch {
            log(.user, "Verify domain", "\(domain): \(error.localizedDescription)", success: false)
            throw error
        }
        updatePolicy(domain) { p in
            if outcome.verified {
                p.verifiedAt = Date()
                p.verifiedVia = outcome.via
                p.policy = outcome.policy
            } else {
                p.verifiedAt = nil
                p.ownerModeOn = false
            }
        }
        log(.user, "Verify domain", "\(domain): \(outcome.detail) \(outcome.policyDetail)", success: outcome.verified)
        await refreshOwnerMode()
        return outcome
    }

    func setOwnerMode(_ domain: String, on: Bool) async throws {
        if on {
            guard let p = domainPolicy(domain), p.isVerified else {
                throw LabError("Verify \(domain) first: owner-approved test mode is only for sites that prove they are yours.")
            }
        }
        updatePolicy(domain) { $0.ownerModeOn = on }
        log(.user, "Owner-approved test mode", "\(domain): \(on ? "on" : "off")")
        await refreshOwnerMode()
    }

    /// The owner's own header for their firewall (for example a Cloudflare WAF skip rule). Name and value
    /// are the owner's; they go only to this domain's page loads and are never shown to Claude.
    func setOwnerHeader(_ domain: String, name: String, value: String) throws {
        let n = name.trimmingCharacters(in: .whitespaces)
        let v = value.trimmingCharacters(in: .whitespacesAndNewlines)
        if n.isEmpty && v.isEmpty {
            updatePolicy(domain) { $0.ownerHeaderName = nil; $0.ownerHeaderValue = nil }
            log(.user, "Owner header", "\(domain): removed")
            return
        }
        let allowed = CharacterSet(charactersIn: "abcdefghijklmnopqrstuvwxyzABCDEFGHIJKLMNOPQRSTUVWXYZ0123456789-_")
        let reserved = ["host", "cookie", "user-agent", "content-length", "connection", "accept-language", "referer", "origin", "x-devicelab-test"]
        guard !n.isEmpty, n.count <= 64, n.unicodeScalars.allSatisfy(allowed.contains), !reserved.contains(n.lowercased()),
              !n.lowercased().hasPrefix("sec-"), !n.lowercased().hasPrefix("proxy-") else {
            throw LabError("Use a simple header name of letters, digits and dashes, such as X-Owner-Test (not a browser header).")
        }
        guard !v.isEmpty, v.count <= 512, !v.contains("\n"), !v.contains("\r") else { throw LabError("The header value must be one line of up to 512 characters.") }
        guard domainPolicy(domain)?.isVerified == true else { throw LabError("Verify \(domain) first.") }
        updatePolicy(domain) { $0.ownerHeaderName = n; $0.ownerHeaderValue = v }
        log(.user, "Owner header", "\(domain): header \(n) set (value hidden)")
    }

    // MARK: What the devices send

    /// Owner-approved test mode for this address, or nil for normal (tagged) traffic.
    func ownerAccess(for url: URL) -> OwnerAccess? {
        guard let scheme = url.scheme?.lowercased(), scheme == "http" || scheme == "https",
              let domain = authorizedDomain(for: url), let p = domainPolicy(domain), p.ownerModeActive else { return nil }
        var headers = [Self.testHeaderName: Self.ownerTestHeaderValue]
        if p.hasOwnerHeader, let n = p.ownerHeaderName, let v = p.ownerHeaderValue { headers[n] = v }
        return OwnerAccess(domain: domain, realisticUserAgent: p.realisticUserAgentActive, headers: headers)
    }

    var ownerModeDomains: [String] {
        data.authorizedDomains.filter { domainPolicy($0)?.ownerModeActive == true }
    }

    /// Every header name the app may add for site owners, so none of them follows a redirect to another site.
    var ownerHeaderNames: [String] {
        [Self.testHeaderName] + (data.domainPolicies ?? [:]).values.compactMap(\.ownerHeaderName)
    }

    /// Builds the content rules and the page script for owner-approved test mode and hands them to the
    /// devices: on those sites, requests to other sites are blocked (so no third party, such as an ad
    /// network or someone else's bot detection, gets traffic that is not tagged), except hosts the owner
    /// listed in their policy.
    func refreshOwnerMode() async {
        let domains = ownerModeDomains
        var rules: WKContentRuleList?
        var script: String?
        if !domains.isEmpty {
            let extraHosts = Array(Set(domains.flatMap { domainPolicy($0)?.policy?.allowedThirdPartyHosts ?? [] })).sorted()
            if let json = Self.ownerRulesJSON(domains: domains, allowedHosts: extraHosts) {
                rules = try? await withCheckedThrowingContinuation { (continuation: CheckedContinuation<WKContentRuleList?, Error>) in
                    WKContentRuleListStore.default().compileContentRuleList(forIdentifier: "devicelab-owner-mode", encodedContentRuleList: json) { list, error in
                        if let error { continuation.resume(throwing: error) } else { continuation.resume(returning: list) }
                    }
                }
                if rules == nil { log(.system, "Owner-approved test mode", "Could not prepare the third-party block; owner mode stays off", success: false) }
            }
            script = rules == nil ? nil : WebScripts.ownerModeScript(domains: domains, header: Self.testHeaderName, value: Self.ownerTestHeaderValue)
        }
        let compiled = rules
        let finalScript = script
        for runtime in runtimes {
            runtime.ownerAccess = { [weak self] url in compiled == nil ? nil : self?.ownerAccess(for: url) }
            runtime.ownerHeaderNames = { [weak self] in self?.ownerHeaderNames ?? [] }
            runtime.setOwnerMode(rules: compiled, script: finalScript)
        }
    }

    static func ownerRulesJSON(domains: [String], allowedHosts: [String]) -> String? {
        let ifDomain = domains.map { d -> String in
            let isIP = d.split(separator: ".").allSatisfy { Int($0) != nil }
            return isIP ? d : "*" + d
        }
        var rules: [[String: Any]] = [[
            "trigger": ["url-filter": ".*", "load-type": ["third-party"], "if-domain": ifDomain],
            "action": ["type": "block"],
        ]]
        for host in allowedHosts {
            let escaped = NSRegularExpression.escapedPattern(for: host)
            rules.append([
                "trigger": ["url-filter": "^[a-z]+://([^/]*\\.)?\(escaped)[:/]", "if-domain": ifDomain],
                "action": ["type": "ignore-previous-rules"],
            ])
        }
        guard let data = try? JSONSerialization.data(withJSONObject: rules) else { return nil }
        return String(data: data, encoding: .utf8)
    }

    // MARK: Rate limit for tests and Claude

    /// Tests and Claude load pages at a polite pace: at most the owner's published limit per minute on
    /// a verified site, otherwise 120 a minute per domain. The user's own browsing is never limited.
    func checkAutomatedRate(_ url: URL, actor: Actor) throws {
        guard actor != .user, let domain = authorizedDomain(for: url) else { return }
        let limit = domainPolicy(domain).flatMap { $0.isVerified ? $0.policy?.maxRequestsPerMinute : nil } ?? Self.defaultAutomatedLoadsPerMinute
        let now = Date()
        var recent = (automatedLoads[domain] ?? []).filter { now.timeIntervalSince($0) < 60 }
        guard recent.count < limit else {
            let wait = Int(60 - now.timeIntervalSince(recent.first ?? now)) + 1
            automatedLoads[domain] = recent
            throw LabError("Rate limit: \(limit) automated page loads a minute on \(domain) (\(domainPolicy(domain)?.policy?.maxRequestsPerMinute != nil ? "the site owner's policy" : "DeviceLab's default")). Try again in about \(wait) seconds.", recoverable: true)
        }
        recent.append(now)
        automatedLoads[domain] = recent
    }

    // MARK: Phone apps Claude may use

    /// Android's own screens (home, settings, permission prompts). Chrome is handled separately: Claude may
    /// use it only while it shows an authorized domain.
    static let phoneSystemApps: Set<String> = [
        "com.android.settings", "com.android.systemui", "com.android.permissioncontroller",
        "com.google.android.permissioncontroller", "com.android.launcher3", "com.google.android.apps.nexuslauncher",
    ]
    static let phoneBrowser = "com.android.chrome"

    func phoneAppAllowedForClaude(_ package: String) -> Bool {
        let p = package.lowercased()
        return Self.phoneSystemApps.contains(p) || p == Self.phoneBrowser || p.hasSuffix(".launcher")
            || (data.phoneAppsForClaude ?? []).contains(p)
    }

    func addPhoneAppForClaude(_ package: String) -> Bool {
        let p = package.trimmingCharacters(in: .whitespaces).lowercased()
        guard (try? PhoneSession.checkPackage(p)) != nil else { return false }
        var list = data.phoneAppsForClaude ?? []
        if !list.contains(p) { list.append(p); list.sort() }
        data.phoneAppsForClaude = list
        log(.user, "Phone apps for Claude", "Allowed \(p)")
        return true
    }

    func removePhoneAppForClaude(_ package: String) {
        data.phoneAppsForClaude?.removeAll { $0 == package }
        log(.user, "Phone apps for Claude", "Removed \(package)")
    }

    /// Before Claude taps or types on a phone: the app in front must be one of Android's own screens, an app
    /// the user listed, or Chrome showing an authorized domain. The user's own control is never limited.
    func checkClaudeMayUsePhone(_ id: Int) async throws {
        let r = try requireRuntime(id)
        if !r.phone.isConnected { try await connectPhone(id, actor: .claude) }
        let front = try await r.phone.appInFront()
        if front.lowercased() == Self.phoneBrowser {
            let items = try await r.phone.elements()
            let bar = items.first { $0.resourceID.hasSuffix(":id/url_bar") || $0.resourceID.hasSuffix(":id/location_bar_status") }
            let shown = bar?.text.trimmingCharacters(in: .whitespaces) ?? ""
            let url = URL(string: shown.contains("://") ? shown : "https://" + shown)
            guard !shown.isEmpty, let url, url.host != nil, isAuthorized(url) else {
                let site = shown.isEmpty ? "a page whose address is not visible" : shown
                log(.claude, "Phone: blocked", device: id, "Chrome shows \(site), not an authorized domain", success: false)
                throw LabError("Chrome on the phone shows \(site), which is not on your authorized-domains list, so Claude does not tap or type there. Open an authorized site first (open_url).")
            }
            return
        }
        guard phoneAppAllowedForClaude(front) else {
            log(.claude, "Phone: blocked", device: id, "\(front) is not on the list of apps Claude may use", success: false)
            throw LabError("The app in front (\(front)) is not on the user's list of phone apps Claude may use (Privacy → Phone apps Claude may use). Claude can still read the screen, go Back or Home.")
        }
    }
}
