import SwiftUI

/// One authorized domain: prove the site is yours, read the owner's test policy, and switch on
/// owner-approved test mode. Only the user can do any of this (Claude has no tool for it).
struct DomainOwnerView: View {
    @EnvironmentObject var app: AppState
    let domain: String
    @State private var port = ""
    @State private var checking = false
    @State private var result: String?
    @State private var headerName = ""
    @State private var headerValue = ""

    private var policy: DomainPolicy? { app.domainPolicy(domain) }
    private var isLocal: Bool { DomainVerification.isLocalHost(domain) }

    var body: some View {
        Form {
            Section {
                LabeledContent("Level", value: policy?.isVerified == true ? "Verified by the site" : "Declared by you")
                if let p = policy, let at = p.verifiedAt {
                    LabeledContent("Verified", value: at.formatted(date: .abbreviated, time: .shortened))
                    LabeledContent("Valid until", value: at.addingTimeInterval(DomainPolicy.validity).formatted(date: .abbreviated, time: .omitted))
                }
            } footer: {
                Text("Declared: you confirmed you own the site or may test it. Verified: the site itself shows this app's random token, which only someone who can change the site can do. Verification lasts 30 days.")
            }

            Section {
                let line = policy?.verificationLine ?? ""
                Text("Put a file at").font(.caption).foregroundStyle(.secondary)
                Text((isLocal ? "http://\(domain)\(port.isEmpty ? "" : ":" + port)" : "https://\(domain)") + DomainVerification.tokenPath)
                    .font(.caption.monospaced()).textSelection(.enabled)
                Text("containing this line").font(.caption).foregroundStyle(.secondary)
                Text(line).font(.caption.monospaced()).textSelection(.enabled)
                Button("Copy the line") { UIPasteboard.general.string = line }
                if isLocal {
                    TextField("Port (for a test server on your computer)", text: $port).keyboardType(.numberPad)
                }
                Button(checking ? "Checking…" : "Verify now") {
                    Task {
                        checking = true
                        defer { checking = false }
                        do {
                            let outcome = try await app.verifyDomain(domain, port: Int(port))
                            result = outcome.detail + (outcome.verified ? " " + outcome.policyDetail : "")
                        } catch { result = error.localizedDescription }
                    }
                }
                .disabled(checking)
                if let result { Text(result).font(.caption) }
            } header: {
                Text("Prove the site is yours")
            } footer: {
                Text("The check reads only that file (and the policy file below) with the user agent \"\(DomainVerification.userAgent)\". No cookies or personal data are sent.")
            }

            Section {
                if let p = policy, p.isVerified {
                    Text(p.policy.map(DomainVerification.describe) ?? "No policy published: the test tag stays in the user agent.")
                        .font(.caption)
                    Toggle("Owner-approved test mode", isOn: Binding(
                        get: { app.domainPolicy(domain)?.ownerModeOn ?? false },
                        set: { on in Task { do { try await app.setOwnerMode(domain, on: on) } catch { result = error.localizedDescription } } }))
                    if p.ownerModeOn {
                        TextField("Your firewall's header name (optional)", text: $headerName)
                            .textInputAutocapitalization(.never).autocorrectionDisabled()
                        SecureField("Header value", text: $headerValue)
                        Button(p.hasOwnerHeader ? "Replace header" : "Save header") {
                            do { try app.setOwnerHeader(domain, name: headerName, value: headerValue); headerValue = ""; result = "Header saved." }
                            catch { result = error.localizedDescription }
                        }
                        if p.hasOwnerHeader {
                            LabeledContent("Header in use", value: p.ownerHeaderName ?? "")
                            Button("Remove header", role: .destructive) { try? app.setOwnerHeader(domain, name: "", value: "") }
                        }
                    }
                } else {
                    Text("Verify the site first.").foregroundStyle(.secondary)
                }
            } header: {
                Text("Owner-approved test mode")
            } footer: {
                Text("""
                For your own site only. While it is on, pages on \(domain) get: the X-DeviceLab-Test: owner-authorized header (page loads, and the page's own requests to its own site); the device's own user agent without the test tag, if your policy file allows it; and your firewall header, if you set one. Requests from those pages to other sites are blocked, so no third party (ad networks, analytics, someone else's bot detection) gets traffic that is not tagged. Other sites always get the tagged user agent.

                Policy file: \(DomainVerification.policyPath) on the same site, for example {"allow_realistic_user_agent": true, "max_requests_per_minute": 30, "allowed_third_party_hosts": ["cdn.example.net"]}.
                """)
            }
        }
        .navigationTitle(domain)
        .onAppear { app.verificationPolicy(for: domain) }
    }
}
