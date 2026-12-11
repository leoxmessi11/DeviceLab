import Foundation
#if canImport(FoundationNetworking)
import FoundationNetworking
#endif

/// Checks that whoever uses DeviceLab controls a website, the same way search engines and certificate
/// authorities do: the site must serve a random token chosen by the app at a fixed address. Only someone
/// who can change the site can put it there. The owner may also publish a test policy next to it.
///
///   https://example.com/.well-known/devicelab-verification.txt   contains   devicelab-verification=<token>
///   https://example.com/.well-known/devicelab-policy.json        (optional, see Docs/AUTOMATED_TRAFFIC.md)
enum DomainVerification {
    static let tokenPath = "/.well-known/devicelab-verification.txt"
    static let policyPath = "/.well-known/devicelab-policy.json"
    static let userAgent = "DeviceLab-Verifier/1.0 (+owner-verification)"

    struct Outcome {
        var verified: Bool
        var detail: String
        var via: String
        var policy: OwnerTestPolicy?
        var policyDetail: String
    }

    /// Hosts on the user's own computer or local network. Only these may be checked over plain http
    /// and on another port (a test server on a laptop); every public domain is checked at https://domain.
    static func isLocalHost(_ host: String) -> Bool {
        let h = host.lowercased()
        if h == "localhost" || h.hasSuffix(".localhost") || h.hasSuffix(".local") || h == "::1" { return true }
        let parts = h.split(separator: ".").compactMap { Int($0) }
        guard parts.count == 4, h.split(separator: ".").count == 4 else { return false }
        switch (parts[0], parts[1]) {
        case (127, _), (10, _), (192, 168): return true
        case (172, 16...31): return true
        case (169, 254): return true
        default: return false
        }
    }

    /// Where the files are read. A port is only accepted for a local host.
    static func origin(for domain: String, port: Int?) throws -> URL {
        let host = domain.lowercased()
        if isLocalHost(host) {
            let portText = port.map { ":\($0)" } ?? ""
            guard let url = URL(string: "http://\(host)\(portText)") else { throw LabError("\(domain) is not a valid host.") }
            return url
        }
        if port != nil {
            throw LabError("A port can only be given for a computer on your own network. A public site is checked at https://\(host).")
        }
        guard let url = URL(string: "https://\(host)") else { throw LabError("\(domain) is not a valid domain.") }
        return url
    }

    /// Reads the token file (and the policy file, if any). Nothing about the user is sent: no cookies,
    /// no stored data, only the request itself with an honest user agent.
    static func check(domain: String, token: String, port: Int? = nil, timeout: TimeInterval = 15) async throws -> Outcome {
        let base = try origin(for: domain, port: port)
        let config = URLSessionConfiguration.ephemeral
        config.httpCookieAcceptPolicy = .never
        config.httpShouldSetCookies = false
        config.requestCachePolicy = .reloadIgnoringLocalCacheData
        config.timeoutIntervalForRequest = timeout
        let session = URLSession(configuration: config)
        defer { session.finishTasksAndInvalidate() }

        let tokenURL = base.appendingPathComponent(String(tokenPath.dropFirst()))
        let (tokenText, tokenStatus, tokenFinal) = try await fetch(tokenURL, session: session)
        guard sameSite(tokenFinal, domain: domain) else {
            return Outcome(verified: false, detail: "\(tokenURL.absoluteString) sent the app to \(tokenFinal?.host ?? "another site"). The file must be on \(domain) itself.",
                           via: base.absoluteString, policy: nil, policyDetail: "")
        }
        guard tokenStatus == 200 else {
            return Outcome(verified: false, detail: "\(tokenURL.absoluteString) answered HTTP \(tokenStatus). Put the file there, then try again.",
                           via: base.absoluteString, policy: nil, policyDetail: "")
        }
        let wanted = "devicelab-verification=\(token)"
        let lines = (tokenText ?? "").split(whereSeparator: \.isNewline).map { $0.trimmingCharacters(in: .whitespaces) }
        guard lines.contains(wanted) else {
            return Outcome(verified: false, detail: "\(tokenURL.absoluteString) does not contain this app's current token (\(wanted)).",
                           via: base.absoluteString, policy: nil, policyDetail: "")
        }

        let policyURL = base.appendingPathComponent(String(policyPath.dropFirst()))
        var policy: OwnerTestPolicy?
        var policyDetail: String
        do {
            let (text, status, final) = try await fetch(policyURL, session: session)
            if status == 404 {
                policyDetail = "No test policy published (\(policyPath)); defaults apply."
            } else if status != 200 || !sameSite(final, domain: domain) {
                policyDetail = "The test policy could not be read (HTTP \(status)); defaults apply."
            } else {
                policy = try parsePolicy(Data((text ?? "").utf8))
                policyDetail = "Test policy read: \(describe(policy!))."
            }
        } catch {
            policyDetail = "The test policy could not be read (\(error.localizedDescription)); defaults apply."
        }
        return Outcome(verified: true, detail: "\(tokenURL.absoluteString) contains this app's token: you control \(domain).",
                       via: base.absoluteString, policy: policy, policyDetail: policyDetail)
    }

    /// Reads the owner's policy file. Unknown fields are ignored; values are kept within safe limits.
    static func parsePolicy(_ data: Data) throws -> OwnerTestPolicy {
        guard let object = try? JSONSerialization.jsonObject(with: data), let json = object as? [String: Any] else {
            throw LabError("The test policy is not a JSON object.")
        }
        var policy = OwnerTestPolicy()
        policy.allowRealisticUserAgent = json["allow_realistic_user_agent"] as? Bool ?? false
        if let n = json["max_requests_per_minute"] as? Int { policy.maxRequestsPerMinute = min(max(n, 1), 600) }
        if let hosts = json["allowed_third_party_hosts"] as? [String] {
            policy.allowedThirdPartyHosts = Array(hosts.compactMap(cleanHost).prefix(50))
        }
        if let contact = json["contact"] as? String { policy.contact = String(contact.prefix(200)) }
        return policy
    }

    static func describe(_ policy: OwnerTestPolicy) -> String {
        var parts = [policy.allowRealisticUserAgent ? "device's own user agent allowed" : "test tag stays in the user agent"]
        if let n = policy.maxRequestsPerMinute { parts.append("at most \(n) automated page loads a minute") }
        if !policy.allowedThirdPartyHosts.isEmpty { parts.append("also allows \(policy.allowedThirdPartyHosts.joined(separator: ", "))") }
        return parts.joined(separator: ", ")
    }

    static func cleanHost(_ text: String) -> String? {
        let h = text.trimmingCharacters(in: .whitespaces).lowercased()
        guard !h.isEmpty, h.count <= 253, !h.contains("/"), !h.contains(":"), !h.contains(" "), !h.contains("*"), h.contains(".") else { return nil }
        return h
    }

    private static func sameSite(_ url: URL?, domain: String) -> Bool {
        guard let host = url?.host?.lowercased() else { return false }
        let d = domain.lowercased()
        return host == d || host.hasSuffix("." + d)
    }

    private static func fetch(_ url: URL, session: URLSession) async throws -> (String?, Int, URL?) {
        var request = URLRequest(url: url)
        request.setValue(userAgent, forHTTPHeaderField: "User-Agent")
        request.setValue("text/plain, application/json", forHTTPHeaderField: "Accept")
        let (data, response) = try await session.data(for: request)
        let http = response as? HTTPURLResponse
        let text = data.count <= 65_536 ? String(data: data, encoding: .utf8) : nil
        return (text, http?.statusCode ?? 0, http?.url ?? url)
    }
}
