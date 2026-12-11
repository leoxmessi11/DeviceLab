import SwiftUI

struct PrivacyView: View {
    @EnvironmentObject var app: AppState
    @EnvironmentObject var claude: ClaudeController
    @AppStorage("appearance") private var appearance = "system"
    @State private var apiKey = ""
    @State private var testingKey = false
    @State private var keyTestResult: String?
    @State private var keyTestOK = false
    @State private var newDomain = ""
    @State private var domainConfirmed = false
    @State private var showConsent = false
    @State private var confirmReset = false
    @State private var confirmResults = false
    @State private var confirmAudit = false
    @State private var websiteData: [Int: (records: Int, cookies: Int)] = [:]
    @State private var refresh = 0

    var body: some View {
        NavigationStack {
            Form {
                Section("Appearance") {
                    Picker("Theme", selection: $appearance) {
                        Text("System").tag("system"); Text("Light").tag("light"); Text("Dark").tag("dark")
                    }
                    .pickerStyle(.segmented)
                }
                claudeSection
                permissionsSection
                domainsSection
                phoneAppsSection
                storedSection
                transmittedSection
                retentionSection
                deleteSection
                Section("Records & policy") {
                    NavigationLink("Audit log (\(app.data.audit.count))") { AuditLogView() }
                    NavigationLink("Privacy policy") { PrivacyPolicyView() }
                    NavigationLink("About emulation") { AboutEmulationView() }
                }
            }
            .navigationTitle("Privacy & Settings")
            .sheet(isPresented: $showConsent) { ConsentSheet() }
            .task(id: refresh) { await loadWebsiteData() }
        }
    }

    // MARK: Claude

    private var claudeSection: some View {
        Section {
            HStack {
                Text("Data sharing with Anthropic")
                Spacer()
                Text(app.data.settings.claudeConsentGiven ? "Allowed" : "Not allowed")
                    .foregroundStyle(app.data.settings.claudeConsentGiven ? Theme.good : .secondary)
            }
            Button(app.data.settings.claudeConsentGiven ? "Review or withdraw permission" : "Review and allow…") { showConsent = true }
            if claude.hasAPIKey {
                LabeledContent("API key", value: "Saved in Keychain")
                Button(testingKey ? "Asking Anthropic…" : "Test the key") {
                    testingKey = true
                    Task {
                        let result = await claude.testConnection()
                        keyTestResult = result.message
                        keyTestOK = result.ok
                        testingKey = false
                    }
                }
                .disabled(testingKey)
                if let keyTestResult {
                    Label(keyTestResult, systemImage: keyTestOK ? "checkmark.circle.fill" : "exclamationmark.triangle.fill")
                        .font(.footnote).foregroundStyle(keyTestOK ? Theme.good : Theme.bad)
                }
                Button("Delete API key", role: .destructive) { claude.deleteAPIKey(); keyTestResult = nil }
            } else {
                SecureField("Anthropic API key (sk-ant-…)", text: $apiKey)
                    .textInputAutocapitalization(.never).autocorrectionDisabled()
                Button("Save key to Keychain") {
                    if claude.saveAPIKey(apiKey) { apiKey = "" } else { app.banner = "That does not look like a valid API key." }
                }
                .disabled(apiKey.isEmpty)
            }
            Picker("Model", selection: $app.data.settings.claudeModel) {
                ForEach(ClaudeController.models, id: \.self) { Text($0).tag($0) }
            }
            Picker("Effort", selection: $app.data.settings.claudeEffort) {
                ForEach(["low", "medium", "high"], id: \.self) { Text($0.capitalized).tag($0) }
            }
            LabeledContent("Requests sent", value: "\(app.data.claudeRequestCount) (\(app.data.claudeBytesSent.byteText))")
        } header: {
            Text("Claude")
        } footer: {
            Text("You use your own Anthropic API key; usage is billed to your Anthropic account. Get a key at console.anthropic.com. The key never leaves this iPhone except to authenticate with api.anthropic.com.")
        }
    }

    private var permissionsSection: some View {
        Section {
            Toggle("Start and stop sessions", isOn: $app.data.settings.permissions.allowSessionControl)
            Toggle("Navigate and use browser controls", isOn: $app.data.settings.permissions.allowNavigation)
            Toggle("Change device configuration", isOn: $app.data.settings.permissions.allowConfiguration)
            Toggle("Run tests", isOn: $app.data.settings.permissions.allowTests)
            Toggle("Take screenshots", isOn: $app.data.settings.permissions.allowScreenshots)
            Toggle("Use linked Android phones (tap, type, open apps)", isOn: $app.data.settings.permissions.phoneControlAllowed)
        } header: {
            Text("What Claude may do")
        } footer: {
            Text("Claude can never add authorized domains, delete data, read cookies or change these permissions.")
        }
    }

    // MARK: Domains

    private var domainsSection: some View {
        Section {
            ForEach(app.data.authorizedDomains, id: \.self) { d in
                NavigationLink { DomainOwnerView(domain: d) } label: {
                    let p = app.domainPolicy(d)
                    VStack(alignment: .leading, spacing: 2) {
                        Label(d, systemImage: p?.isVerified == true ? "checkmark.seal.fill" : "checkmark.shield")
                        Text(p?.isVerified == true ? (p?.ownerModeActive == true ? "Verified · owner-approved test mode on" : "Verified by the site")
                                                   : "Declared by you (not verified)")
                            .font(.caption).foregroundStyle(p?.isVerified == true ? Theme.good : .secondary)
                    }
                }
            }
            .onDelete { offsets in offsets.map { app.data.authorizedDomains[$0] }.forEach(app.removeAuthorizedDomain) }
            TextField("example.com", text: $newDomain)
                .keyboardType(.URL).textInputAutocapitalization(.never).autocorrectionDisabled()
            Toggle("I own this domain or have permission to test it", isOn: $domainConfirmed)
                .font(.footnote)
            Button("Add domain") {
                if app.addAuthorizedDomain(newDomain) { newDomain = ""; domainConfirmed = false }
                else { app.banner = "Enter a domain such as example.com" }
            }
            .disabled(newDomain.isEmpty || !domainConfirmed)
        } header: {
            Text("Authorized domains")
        } footer: {
            Text("Automated tests and Claude navigation only run on these domains and their subdomains, at most 120 page loads a minute per domain (or the owner's own limit). You can still browse any site by hand. Tap a domain to verify it and set up owner-approved test mode.")
        }
    }

    @State private var newPhoneApp = ""

    private var phoneAppsSection: some View {
        Section {
            ForEach(app.data.phoneAppsForClaude ?? [], id: \.self) { package in
                Label(package, systemImage: "app.badge.checkmark")
            }
            .onDelete { offsets in offsets.map { (app.data.phoneAppsForClaude ?? [])[$0] }.forEach(app.removePhoneAppForClaude) }
            TextField("App name, e.g. com.example.shop", text: $newPhoneApp)
                .textInputAutocapitalization(.never).autocorrectionDisabled()
            Button("Allow this app") {
                if app.addPhoneAppForClaude(newPhoneApp) { newPhoneApp = "" } else { app.banner = "App names look like com.example.app" }
            }
            .disabled(newPhoneApp.isEmpty)
        } header: {
            Text("Phone apps Claude may use")
        } footer: {
            Text("On a linked Android phone, Claude taps and types only in Android's own screens (home, settings), in Chrome while it shows an authorized domain, and in the apps listed here: your own apps, or apps whose owner lets you test. You can use every app yourself.")
        }
    }

    // MARK: Stored data

    private var storedSection: some View {
        Section {
            LabeledContent("Encrypted app data", value: fileSize(SecureStore.stateFile))
            LabeledContent("iOS file protection", value: SecureStore.stateFileProtectionText)
            LabeledContent("Device configurations", value: "\(app.data.configs.count)")
            LabeledContent("Test runs", value: "\(app.data.testRuns.count)")
            LabeledContent("Screenshots", value: folderText(SecureStore.screenshotDirectory))
            LabeledContent("Reports", value: folderText(SecureStore.reportDirectory))
            LabeledContent("Screen recordings", value: folderText(SecureStore.recordingDirectory))
            LabeledContent("Audit log entries", value: "\(app.data.audit.count)")
            LabeledContent("Command history", value: "\(app.data.commands.count)")
            LabeledContent("API key", value: claude.hasAPIKey ? "In Keychain" : "None")
            ForEach(app.runtimes) { r in
                let info = websiteData[r.id]
                LabeledContent("Device \(r.id) website data",
                               value: info.map { "\($0.records) site(s), \($0.cookies) cookie(s)" } ?? "…")
            }
            Button("Refresh") { refresh += 1 }
        } header: {
            Text("What DeviceLab stores on this iPhone")
        } footer: {
            Text("Settings, test results, the audit log and command history are in one file that is encrypted with AES-256-GCM, using a key kept in the Keychain (this device only). Screenshots, reports, screen recordings and downloaded files are ordinary files, locked by iOS Data Protection while the iPhone is locked. All of it is left out of iCloud and computer backups. Website data stays inside each device's own WebKit data store. Nothing is stored on any DeviceLab server; there is none.")
        }
    }

    private var transmittedSection: some View {
        Section {
            VStack(alignment: .leading, spacing: 4) {
                Text("Websites you open or test").font(.subheadline.weight(.semibold))
                Text("Normal web requests from the emulated browser, including the device's user agent with the DeviceLab test tag and any simulated location values a page reads.").font(.caption)
            }
            VStack(alignment: .leading, spacing: 4) {
                Text("Sites you verify").font(.subheadline.weight(.semibold))
                Text("When you tap Verify, the app reads two files on that site (\(DomainVerification.tokenPath) and \(DomainVerification.policyPath)) with no cookies. In owner-approved test mode, that site also gets the X-DeviceLab-Test header and, if its policy allows, the device's user agent without the tag. Devices with Global Privacy Control on send Sec-GPC: 1.").font(.caption)
            }
            VStack(alignment: .leading, spacing: 4) {
                Text("api.anthropic.com (only when you use Claude)").font(.subheadline.weight(.semibold))
                Text("Your commands, the device list and settings, page addresses and titles, test results and error messages, plus your API key for authentication. Screenshots, cookies and page contents are not sent.").font(.caption)
            }
            VStack(alignment: .leading, spacing: 4) {
                Text("Nothing else").font(.subheadline.weight(.semibold))
                Text("No analytics, advertising or tracking SDKs. No account. No crash reporters.").font(.caption)
            }
        } header: {
            Text("What DeviceLab sends")
        }
    }

    private var retentionSection: some View {
        Section {
            Picker("Keep test data and logs", selection: $app.data.settings.retentionDays) {
                Text("7 days").tag(7); Text("30 days").tag(30); Text("90 days").tag(90); Text("1 year").tag(365); Text("Until I delete").tag(0)
            }
            .onChange(of: app.data.settings.retentionDays) { _, _ in app.purgeExpired() }
        } header: {
            Text("Data retention")
        } footer: {
            Text("Older test runs, screenshots, reports, recordings, downloads, audit entries and commands are deleted automatically.")
        }
    }

    private var deleteSection: some View {
        Section {
            ForEach(app.runtimes) { r in
                Button("Delete device \(r.id) website data", role: .destructive) {
                    Task { await app.clearWebsiteData(r.id, actor: .user); refresh += 1 }
                }
            }
            Button("Delete all test results & files", role: .destructive) { confirmResults = true }
            Button("Clear audit log & command history", role: .destructive) { confirmAudit = true }
            Button("Delete everything and reset", role: .destructive) { confirmReset = true }
        } header: {
            Text("Delete data")
        }
        .confirmationDialog("Delete all test results, screenshots, reports and recordings?", isPresented: $confirmResults, titleVisibility: .visible) {
            Button("Delete", role: .destructive) { app.deleteAllTestResults() }
        }
        .confirmationDialog("Clear the audit log and command history?", isPresented: $confirmAudit, titleVisibility: .visible) {
            Button("Clear", role: .destructive) { app.deleteAuditLog() }
        }
        .confirmationDialog("Delete all DeviceLab data, website data, settings and the API key?", isPresented: $confirmReset, titleVisibility: .visible) {
            Button("Delete everything", role: .destructive) { Task { await app.factoryReset(); refresh += 1 } }
        }
    }

    // MARK: Helpers

    private func fileSize(_ url: URL) -> String {
        let size = (try? FileManager.default.attributesOfItem(atPath: url.path)[.size] as? NSNumber)?.intValue ?? 0
        return size.byteText
    }

    private func folderText(_ url: URL) -> String {
        "\(SecureStore.fileCount(url)) · \(SecureStore.sizeOfDirectory(url).byteText)"
    }

    private func loadWebsiteData() async {
        var out: [Int: (records: Int, cookies: Int)] = [:]
        for r in app.runtimes {
            out[r.id] = (await r.dataRecordCount(), await r.cookieCount())
        }
        websiteData = out
    }
}

struct ConsentSheet: View {
    @EnvironmentObject var app: AppState
    @Environment(\.dismiss) private var dismiss

    var body: some View {
        NavigationStack {
            ScrollView {
                VStack(alignment: .leading, spacing: 14) {
                    Text("Using Claude in DeviceLab").font(.title2.bold())
                    Text("Claude is an AI model made by Anthropic, a third party. When you send Claude a command, DeviceLab sends this data to Anthropic's servers (api.anthropic.com) so Claude can answer and decide which app actions to run:")
                    VStack(alignment: .leading, spacing: 6) {
                        Label("The command you type and the conversation so far", systemImage: "text.bubble")
                        Label("Names, settings and status of your five test devices (including simulated locations)", systemImage: "iphone")
                        Label("Addresses and titles of pages you test, test results, and error messages", systemImage: "list.bullet.rectangle")
                        Label("Your Anthropic API key, to authenticate", systemImage: "key")
                    }
                    .font(.subheadline)
                    Text("Not sent: screenshots, screen recordings, cookies, page contents, or anything outside DeviceLab.").font(.subheadline)
                    Text("Anthropic processes this data under its own terms and privacy policy, which apply to your API account. You can withdraw permission at any time; Claude then stops working until you allow it again. The app works fully without Claude.")
                        .font(.footnote).foregroundStyle(.secondary)
                    if app.data.settings.claudeConsentGiven {
                        Button(role: .destructive) {
                            app.data.settings.claudeConsentGiven = false
                            app.data.settings.claudeConsentDate = nil
                            app.claude.clearConversation()
                            app.log(.user, "Claude consent", "Withdrawn")
                            dismiss()
                        } label: { Text("Withdraw permission").frame(maxWidth: .infinity) }
                        .buttonStyle(.bordered)
                    } else {
                        Button {
                            app.data.settings.claudeConsentGiven = true
                            app.data.settings.claudeConsentDate = Date()
                            app.log(.user, "Claude consent", "Allowed sending the listed data to Anthropic")
                            dismiss()
                        } label: { Text("Allow and continue").frame(maxWidth: .infinity) }
                        .buttonStyle(.borderedProminent)
                        Button { dismiss() } label: { Text("Not now").frame(maxWidth: .infinity) }
                    }
                }
                .padding()
            }
            .toolbar { ToolbarItem(placement: .cancellationAction) { Button("Close") { dismiss() } } }
        }
    }
}

struct AuditLogView: View {
    @EnvironmentObject var app: AppState
    @State private var filter = "All"
    @State private var exportURL: URL?

    private var entries: [AuditEntry] {
        filter == "All" ? app.data.audit : app.data.audit.filter { $0.actor.rawValue == filter }
    }

    var body: some View {
        List {
            Picker("Who", selection: $filter) {
                ForEach(["All", Actor.user.rawValue, Actor.claude.rawValue, Actor.system.rawValue], id: \.self) { Text($0) }
            }
            .pickerStyle(.segmented)
            ForEach(entries) { e in
                VStack(alignment: .leading, spacing: 3) {
                    HStack {
                        Image(systemName: e.success ? "checkmark.circle" : "xmark.circle").foregroundStyle(e.success ? Theme.good : Theme.bad)
                        Text(e.action).font(.subheadline.weight(.semibold))
                        if let d = e.deviceID { Text("· Device \(d)").font(.caption).foregroundStyle(.secondary) }
                        Spacer()
                        Text(e.actor.rawValue).font(.caption2.weight(.bold)).foregroundStyle(e.actor == .claude ? Theme.accent : .secondary)
                    }
                    Text(e.detail).font(.caption).lineLimit(3)
                    Text(e.date.formatted(date: .abbreviated, time: .standard)).font(.caption2).foregroundStyle(.secondary)
                }
            }
        }
        .navigationTitle("Audit log")
        .toolbar {
            ToolbarItem(placement: .topBarTrailing) {
                // Each tap writes a fresh file, so the shared file is always the current log.
                HStack {
                    if let exportURL { ShareLink(item: exportURL) }
                    Button(exportURL == nil ? "Export CSV" : "Export again") { exportURL = exportCSV() }
                }
            }
        }
    }

    private func exportCSV() -> URL? {
        func esc(_ s: String) -> String { "\"" + s.replacingOccurrences(of: "\"", with: "\"\"") + "\"" }
        var csv = "date,actor,action,device,detail,success\n"
        for e in app.data.audit {
            csv += [ISO8601DateFormatter().string(from: e.date), e.actor.rawValue, e.action, e.deviceID.map(String.init) ?? "", e.detail, e.success ? "yes" : "no"]
                .map(esc).joined(separator: ",") + "\n"
        }
        // Only the newest export is kept on the iPhone.
        let earlier = (try? FileManager.default.contentsOfDirectory(at: SecureStore.reportDirectory, includingPropertiesForKeys: nil)) ?? []
        for file in earlier where file.lastPathComponent.hasPrefix("DeviceLab-Audit-") { try? FileManager.default.removeItem(at: file) }
        let url = SecureStore.reportDirectory.appendingPathComponent("DeviceLab-Audit-\(AppState.fileStamp()).csv")
        return (try? SecureStore.writeProtected(Data(csv.utf8), to: url)) != nil ? url : nil
    }
}

struct PrivacyPolicyView: View {
    var body: some View {
        ScrollView {
            Text(LocalizedStringKey(Self.text)).padding()
        }
        .navigationTitle("Privacy policy")
    }

    static let text = """
    **DeviceLab Privacy Policy**

    DeviceLab is a website-testing tool. It has no user accounts and no DeviceLab servers.

    **Data stored on your iPhone.** Device configurations, test results, screenshots, reports, screen recordings, the audit log and command history are stored only on your iPhone and are left out of iCloud and computer backups. Settings, results, the audit log and command history are in one encrypted file (AES-256-GCM). Screenshots, reports, screen recordings and files downloaded by a device are ordinary files, locked by iOS Data Protection while the iPhone is locked. Each emulated device keeps its own website data (cookies, storage, cache) in a separate WebKit data store. Your Anthropic API key is stored in the iOS Keychain on this device only.

    **Data sent to websites.** When you open or test a website, the emulated browser sends normal web requests to that website. Every request carries a user-agent tag identifying DeviceLab test traffic. If a simulated location is enabled, pages that ask for location, language or time zone receive the simulated values, which are not your real location, and page requests carry the simulated language. If you give a device a proxy route, that device's web traffic goes through the proxy server you entered (and the website sees the proxy's IP address); otherwise it uses this iPhone's own connection. If you set up a real browser for a device, the web addresses you open in it, its screenshots and the device profile (screen size, user agent, language, time zone, simulated coordinates) are sent to the WebDriver service you entered, which runs that browser. Nothing is sent to such a service unless you set one up.

    **Data sent to Anthropic.** Only if you allow it and add your own API key, DeviceLab sends your Claude commands, the conversation, device settings and status, tested page addresses and titles, test results and error messages to Anthropic (api.anthropic.com) to run Claude. Screenshots, recordings, cookies and page contents are not sent. Anthropic's privacy policy and terms apply to that processing. You can withdraw permission at any time in the app.

    **No tracking.** DeviceLab contains no analytics, advertising, tracking or crash-reporting SDKs and does not track you across apps or websites.

    **Retention and deletion.** You choose how long test data and logs are kept (7 days to until you delete). You can delete any device's website data, all test results, the audit log, the API key, or everything, at any time in Privacy & Settings. Deleting the app removes its files; iOS keeps Keychain items (your API key) until you delete the key in the app or the app is installed and started again, which clears them.

    **Contact.** Questions about this policy: see the support link on the App Store page.
    """
}

struct AboutEmulationView: View {
    var body: some View {
        List {
            Section("What is real") {
                Text("Each device has its own real WebKit browser session, its own isolated website data store, its own user agent, screen size, JavaScript screen and pixel-ratio values, network rules and simulated location. Pages really load and every measurement comes from the loaded page.")
            }
            Section("What is emulated or simulated") {
                Text("All five devices run on this iPhone. Android profiles use Apple WebKit, not Chrome's Blink engine, because iOS apps must use WebKit to browse the web. Stylesheets (CSS media queries) see the real pixel density of this iPhone; JavaScript, including matchMedia(), sees the emulated value. Locations are simulated inside web pages and in the language sent with page requests; images and style sheets are requested with this iPhone's own language. Devices share this iPhone's IP address unless you give a device its own proxy route. For genuine Chrome or a real phone, a device can also use a real browser that runs outside this iPhone; the screen \"What websites see\" shows the measured values for either browser.")
            }
            Section("For real-engine coverage") {
                Text("To test Blink or Gecko rendering, or real hardware, use physical devices or a desktop tool such as Playwright with Chromium. DeviceLab reports should be read as emulation results.")
            }
            Section("Device specifications") {
                ForEach(DeviceCatalog.specs, id: \.model) { s in
                    VStack(alignment: .leading, spacing: 2) {
                        Text("\(s.manufacturer) \(s.model) (\(s.modelCode), \(String(s.releaseYear)))").font(.subheadline.weight(.semibold))
                        Text("\(s.displayText) · \(s.resolutionText) · \(s.viewportText) · DPR \(String(format: "%.2g", s.devicePixelRatio)) · \(s.launchOS)")
                            .font(.caption).foregroundStyle(.secondary)
                    }
                }
            }
        }
        .navigationTitle("About emulation")
    }
}
