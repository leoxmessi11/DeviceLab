import SwiftUI
import WebKit

struct DeviceDetailView: View {
    @EnvironmentObject var app: AppState
    @EnvironmentObject var recorder: ScreenRecorder
    @ObservedObject var runtime: DeviceRuntime
    @State private var showSettings = false
    @State private var showInspector = false
    @State private var showSignals = false
    @State private var showRealBrowser = false
    @State private var showPhone = false
    @State private var screenshotURL: IdentifiedURL?
    @State private var errorText: String?

    var body: some View {
        VStack(spacing: 0) {
            if runtime.isActive, let tab = runtime.activeTab {
                BrowserChrome(runtime: runtime, tab: tab)
                PhoneFrame(config: runtime.config) {
                    DeviceScreen(webView: tab.webView, viewport: runtime.config.viewportSize)
                        .id(tab.id)
                }
                .padding(.vertical, 6)
                EmulationBadge(config: runtime.config).padding(.bottom, 4)
                bottomBar(tab: tab)
            } else {
                inactiveView
            }
        }
        .background(Theme.page)
        .navigationTitle("Device \(runtime.id)")
        .navigationBarTitleDisplayMode(.inline)
        .toolbar {
            ToolbarItem(placement: .topBarTrailing) {
                Menu {
                    Button { showSignals = true } label: { Label("What websites see", systemImage: "eye") }
                    Button { showRealBrowser = true } label: { Label("Real browser engine", systemImage: "globe") }
                    Button { showPhone = true } label: { Label("Android phone with apps", systemImage: "candybarphone") }
                } label: { Image(systemName: "ellipsis.circle") }
                    .accessibilityLabel("More: what websites see, real browser, Android phone")
            }
            ToolbarItem(placement: .topBarTrailing) {
                Button { showSettings = true } label: { Image(systemName: "slider.horizontal.3") }
                    .accessibilityLabel("Device settings")
            }
            ToolbarItem(placement: .topBarTrailing) {
                if runtime.isActive {
                    Button(role: .destructive) { try? app.stopSession(runtime.id, actor: .user) } label: {
                        Image(systemName: "stop.circle")
                    }
                    .accessibilityLabel("Stop session")
                }
            }
        }
        .sheet(isPresented: $showSettings) { DeviceSettingsView(config: runtime.config) }
        .sheet(isPresented: $showInspector) { InspectorView(runtime: runtime) }
        .sheet(isPresented: $showSignals) { SignalReportView(runtime: runtime) }
        .sheet(isPresented: $showRealBrowser) { RealEngineView(runtime: runtime).environmentObject(app) }
        .sheet(isPresented: $showPhone) { PhoneView(runtime: runtime).environmentObject(app) }
        .sheet(item: $screenshotURL) { item in ScreenshotPreview(url: item.url) }
        .alert("Problem", isPresented: Binding(get: { errorText != nil }, set: { if !$0 { errorText = nil } })) {
            Button("OK", role: .cancel) {}
        } message: { Text(errorText ?? "") }
        .alert("Page says", isPresented: Binding(get: { runtime.pendingDialog != nil }, set: { _ in })) {
            if runtime.pendingDialog?.isConfirm == true {
                Button("Cancel", role: .cancel) { runtime.dismissDialog(accept: false) }
                Button("OK") { runtime.dismissDialog(accept: true) }
            } else {
                Button("OK") { runtime.dismissDialog(accept: true) }
            }
        } message: { Text(runtime.pendingDialog?.message ?? "") }
        .onAppear { runtime.screenVisible = true }
        .onDisappear { runtime.screenVisible = false }
    }

    private var inactiveView: some View {
        ScrollView {
            VStack(spacing: 16) {
                PhoneFrame(config: runtime.config) {
                    ZStack {
                        Color.black
                        VStack(spacing: 10) {
                            Image(systemName: "power").font(.largeTitle)
                            Text("Session not running").font(.headline)
                        }
                        .foregroundStyle(.white.opacity(0.8))
                    }
                }
                .frame(height: 360)
                Button {
                    Task {
                        do { try await app.startSession(runtime.id, actor: .user) } catch { errorText = error.localizedDescription }
                    }
                } label: {
                    Label(runtime.status == .starting ? "Starting…" : "Start session (launch browser)", systemImage: "play.fill")
                        .frame(maxWidth: .infinity)
                }
                .buttonStyle(.borderedProminent)
                .controlSize(.large)
                .disabled(runtime.status == .starting)
                SpecCard(config: runtime.config)
                ActivityCard(runtime: runtime)
            }
            .padding()
        }
    }

    private func bottomBar(tab: BrowserTab) -> some View {
        HStack {
            Button { tab.clearNavigationGuard(); tab.goBack() } label: { Image(systemName: "chevron.backward") }
                .disabled(!tab.canGoBack).accessibilityLabel("Back")
            Spacer()
            Button { tab.clearNavigationGuard(); tab.goForward() } label: { Image(systemName: "chevron.forward") }
                .disabled(!tab.canGoForward).accessibilityLabel("Forward")
            Spacer()
            Button {
                Task {
                    do { let url = try await app.screenshot(runtime.id, actor: .user); screenshotURL = IdentifiedURL(url: url) } catch { errorText = error.localizedDescription }
                }
            } label: { Image(systemName: "camera") }
            .accessibilityLabel("Screenshot")
            Spacer()
            Button {
                recorder.isRecording ? recorder.stop(deviceID: runtime.id, app: app) : recorder.start(deviceID: runtime.id, app: app)
            } label: {
                Image(systemName: recorder.isRecording ? "stop.circle.fill" : "record.circle")
                    .foregroundStyle(recorder.isRecording ? Theme.bad : Theme.accent)
            }
            .accessibilityLabel(recorder.isRecording ? "Stop screen recording" : "Start screen recording")
            Spacer()
            Button { showInspector = true } label: {
                Image(systemName: "ladybug").overlay(alignment: .topTrailing) {
                    if !tab.jsErrors.isEmpty { Circle().fill(Theme.bad).frame(width: 8, height: 8).offset(x: 4, y: -4) }
                }
            }
            .accessibilityLabel("Inspector: errors and network")
            Spacer()
            Button { runtime.newTab() } label: { Image(systemName: "plus.square.on.square") }
                .accessibilityLabel("New tab")
        }
        .font(.title3)
        .padding(.horizontal, 22).padding(.vertical, 10)
        .background(.bar)
        .overlay(alignment: .top) {
            if let error = recorder.errorText {
                Text(error).font(.caption).foregroundStyle(Theme.bad).padding(4).background(.thinMaterial)
                    .offset(y: -28)
            } else if let file = recorder.lastRecording, !recorder.isRecording {
                ShareLink(item: file) { Label("Share recording", systemImage: "square.and.arrow.up").font(.caption) }
                    .padding(4).background(.thinMaterial, in: Capsule()).offset(y: -30)
            }
        }
    }
}

struct IdentifiedURL: Identifiable {
    let url: URL
    var id: String { url.absoluteString }
}

/// Address bar, tabs and loading progress.
struct BrowserChrome: View {
    @ObservedObject var runtime: DeviceRuntime
    @ObservedObject var tab: BrowserTab
    @EnvironmentObject var app: AppState
    @State private var address = ""
    @FocusState private var editing: Bool

    /// Set when a website is open for which this device simulates nothing.
    private var identityOffReason: String? {
        guard let url = URL(string: tab.urlText), let scheme = url.scheme?.lowercased(), scheme == "http" || scheme == "https" else { return nil }
        let reason = runtime.identityOffReason(for: url)
        return reason.isEmpty ? nil : reason
    }

    var body: some View {
        VStack(spacing: 6) {
            if runtime.tabs.count > 1 {
                ScrollView(.horizontal, showsIndicators: false) {
                    HStack(spacing: 6) {
                        ForEach(runtime.tabs) { t in TabChip(tab: t, runtime: runtime) }
                    }
                    .padding(.horizontal)
                }
            }
            HStack(spacing: 8) {
                Image(systemName: tab.urlText.hasPrefix("https") ? "lock.fill" : "globe")
                    .font(.caption).foregroundStyle(.secondary)
                TextField("Search or enter website", text: $address)
                    .keyboardType(.URL)
                    .textInputAutocapitalization(.never)
                    .autocorrectionDisabled()
                    .submitLabel(.go)
                    .focused($editing)
                    .onSubmit(go)
                if tab.isLoading {
                    Button { tab.stop() } label: { Image(systemName: "xmark") }.accessibilityLabel("Stop loading")
                } else {
                    Button { tab.clearNavigationGuard(); tab.reload() } label: { Image(systemName: "arrow.clockwise") }.accessibilityLabel("Reload")
                }
            }
            .padding(.horizontal, 12).padding(.vertical, 9)
            .background(Theme.card, in: RoundedRectangle(cornerRadius: 11))
            .padding(.horizontal)
            if let reason = identityOffReason {
                IdentityOffBanner(reason: reason)
            }
            if tab.isLoading {
                ProgressView(value: tab.progress).padding(.horizontal)
            }
            if runtime.routeBlocked {
                Label("Proxy can't be reached. This device's traffic is blocked so your real IP address stays hidden.", systemImage: "network.slash")
                    .font(.caption).foregroundStyle(Theme.bad).padding(.horizontal).lineLimit(3)
            }
            if let error = tab.lastError {
                Text(error).font(.caption).foregroundStyle(Theme.bad).padding(.horizontal).lineLimit(2)
            }
        }
        .padding(.top, 6)
        .onAppear { address = tab.urlText }
        .onChange(of: tab.urlText) { _, new in if !editing { address = new } }
    }

    private func go() {
        let text = address.trimmingCharacters(in: .whitespaces)
        let url = BrowserTab.normalize(text)
            ?? URL(string: "https://duckduckgo.com/?q=" + (text.addingPercentEncoding(withAllowedCharacters: .urlQueryAllowed) ?? ""))
        guard let url else { return }
        // The user may browse anywhere by hand, also right after a test or a Claude action.
        tab.clearNavigationGuard()
        tab.open(url)
        app.log(.user, "Navigate", device: runtime.id, url.absoluteString.withoutLogin)
    }
}

struct TabChip: View {
    @ObservedObject var tab: BrowserTab
    @ObservedObject var runtime: DeviceRuntime
    var body: some View {
        let active = runtime.activeTabID == tab.id
        HStack(spacing: 6) {
            Text(tab.title).lineLimit(1).frame(maxWidth: 120)
            Button { runtime.closeTab(tab.id) } label: { Image(systemName: "xmark").font(.caption2) }
                .accessibilityLabel("Close tab")
        }
        .font(.caption)
        .padding(.horizontal, 10).padding(.vertical, 6)
        .background(active ? Theme.accent.opacity(0.18) : Theme.card, in: Capsule())
        .onTapGesture { runtime.activeTabID = tab.id }
    }
}

struct SpecCard: View {
    var config: EnvironmentConfig
    var body: some View {
        Card(title: "\(config.spec.manufacturer) \(config.spec.model)", systemImage: "cpu") {
            Grid(alignment: .leading, horizontalSpacing: 12, verticalSpacing: 6) {
                row("Model code", config.spec.modelCode)
                row("Display", config.spec.displayText)
                row("Resolution", config.spec.resolutionText)
                row("Viewport", config.spec.viewportText)
                row("Pixel ratio", String(format: "%.2g", config.spec.devicePixelRatio))
                row("Launch OS", config.spec.launchOS)
                row("Emulated OS", config.osText)
                row("Browser", config.browser.rawValue)
                row("Network", config.network.rawValue)
                row("Location", config.locationEnabled ? "\(config.location.summary) (simulated)" : "Off")
                row("Storage ID", String(config.storeID.uuidString.prefix(8)) + "…")
            }
            .font(.footnote)
            Text(DeviceCatalog.emulationNote + " " + (config.identitySimulationOn ? "The profile is simulated only on authorized sites and test addresses." : "Device identity simulation is off for this device."))
                .font(.caption2).foregroundStyle(.secondary)
        }
    }

    private func row(_ label: String, _ value: String) -> some View {
        GridRow {
            Text(label).foregroundStyle(.secondary)
            Text(value)
        }
    }
}

struct ActivityCard: View {
    @ObservedObject var runtime: DeviceRuntime
    var body: some View {
        Card(title: "Activity history", systemImage: "clock") {
            if runtime.activity.isEmpty { Text("No activity yet.").font(.footnote).foregroundStyle(.secondary) }
            ForEach(runtime.activity.prefix(15)) { line in
                HStack(alignment: .top) {
                    Text(line.date.formatted(date: .omitted, time: .standard)).font(.caption.monospacedDigit()).foregroundStyle(.secondary)
                    Text(line.text).font(.caption).lineLimit(2)
                }
            }
        }
    }
}

/// JavaScript errors, network resources and activity for one device.
struct InspectorView: View {
    @ObservedObject var runtime: DeviceRuntime
    @Environment(\.dismiss) private var dismiss
    @State private var section = "Errors"
    @State private var resources: [ResourceEntry] = []
    @State private var loadingResources = false

    var body: some View {
        NavigationStack {
            VStack {
                Picker("Section", selection: $section) {
                    ForEach(["Errors", "Network", "Downloads", "Activity"], id: \.self) { Text($0) }
                }
                .pickerStyle(.segmented).padding(.horizontal)
                List {
                    switch section {
                    case "Errors":
                        if runtime.consoleLog.isEmpty { Text("No JavaScript errors reported.").foregroundStyle(.secondary) }
                        ForEach(runtime.consoleLog.reversed()) { line in
                            VStack(alignment: .leading) {
                                Text(line.text).font(.caption.monospaced())
                                Text(line.date.formatted(date: .omitted, time: .standard)).font(.caption2).foregroundStyle(.secondary)
                            }
                        }
                    case "Network":
                        Section {
                            if loadingResources { ProgressView() }
                            ForEach(resources, id: \.self) { r in
                                VStack(alignment: .leading, spacing: 2) {
                                    Text(r.url).font(.caption.monospaced()).lineLimit(2)
                                    Text("\(r.type) · \(Int(r.durationMs)) ms · \(Int(r.transferBytes).byteText)")
                                        .font(.caption2).foregroundStyle(.secondary)
                                }
                            }
                        } footer: {
                            Text("From the page's Resource Timing API. Cross-origin servers may hide sizes (shown as 0). Request and response headers are not available to apps on iOS.")
                        }
                    case "Downloads":
                        Section {
                            if runtime.downloads.isEmpty { Text("No downloads yet.").foregroundStyle(.secondary) }
                            ForEach(runtime.downloads, id: \.self) { file in
                                HStack {
                                    Image(systemName: "doc")
                                    Text(file.lastPathComponent).font(.caption).lineLimit(2)
                                    Spacer()
                                    ShareLink(item: file) { Image(systemName: "square.and.arrow.up") }
                                }
                            }
                        } footer: {
                            Text("Files a page offers as a download are saved inside DeviceLab. Uploads use the iOS file picker on the page's file field.")
                        }
                    default:
                        ForEach(runtime.activity) { line in
                            HStack(alignment: .top) {
                                Text(line.date.formatted(date: .omitted, time: .standard)).font(.caption.monospacedDigit()).foregroundStyle(.secondary)
                                Text(line.text).font(.caption)
                            }
                        }
                    }
                }
            }
            .navigationTitle("Inspector · Device \(runtime.id)")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .confirmationAction) { Button("Done") { dismiss() } }
                ToolbarItem(placement: .topBarLeading) {
                    if section == "Network" { Button("Refresh") { Task { await loadResources() } } }
                }
            }
            .task(id: section) { if section == "Network" { await loadResources() } }
        }
    }

    private func loadResources() async {
        guard let tab = runtime.activeTab else { return }
        loadingResources = true
        defer { loadingResources = false }
        if let json = try? await tab.runJS(WebScripts.networkEntries), let data = json.data(using: .utf8) {
            resources = (try? JSONDecoder().decode([ResourceEntry].self, from: data)) ?? []
        }
    }
}

struct ScreenshotPreview: View {
    var url: URL
    @Environment(\.dismiss) private var dismiss
    var body: some View {
        NavigationStack {
            ScrollView {
                if let image = UIImage(contentsOfFile: url.path) {
                    Image(uiImage: image).resizable().scaledToFit().padding()
                } else {
                    Text("Image could not be opened.")
                }
            }
            .navigationTitle(url.lastPathComponent)
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .confirmationAction) { Button("Done") { dismiss() } }
                ToolbarItem(placement: .topBarLeading) { ShareLink(item: url) }
            }
        }
    }
}
