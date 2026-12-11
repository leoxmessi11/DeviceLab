import SwiftUI

/// "What websites see": configured values next to values measured in the page.
struct SignalReportView: View {
    @ObservedObject var runtime: DeviceRuntime
    @ObservedObject var real: RealBrowser
    @Environment(\.dismiss) private var dismiss
    @State private var useReal = false
    @State private var report: SignalReport?
    @State private var errorText: String?
    @State private var loading = false

    /// `startWithReal`: show the real browser's report first (when opened from the real-browser screen).
    init(runtime: DeviceRuntime, startWithReal: Bool = false) {
        self.runtime = runtime
        self.real = runtime.real
        _useReal = State(initialValue: startWithReal && runtime.real.isConnected)
    }

    var body: some View {
        NavigationStack {
            List {
                if real.isConnected {
                    Picker("Browser", selection: $useReal) {
                        Text("Built-in").tag(false)
                        Text("Real browser").tag(true)
                    }
                    .pickerStyle(.segmented)
                    .listRowBackground(Color.clear)
                }
                if loading { ProgressView("Measuring in the page…") }
                if let errorText { Text(errorText).font(.callout).foregroundStyle(Theme.bad) }
                if let report {
                    Section {
                        LabeledContent("Browser", value: report.engine)
                        LabeledContent("Page", value: report.pageURL.isEmpty ? "–" : report.pageURL)
                        LabeledContent("Platform limitations", value: "\(report.limitations)")
                        LabeledContent("Differences", value: "\(report.differences)")
                    } footer: {
                        Text("\"Measured\" values are read inside the page, exactly as a website reads them. \"Known\" values are ones a page cannot read at all; they come from this iPhone or from the browser service. \"Platform limitation\" means iOS does not let any app change that value.")
                    }
                    ForEach(SignalRow.Channel.allShown, id: \.self) { channel in
                        let rows = report.rows.filter { $0.channel == channel }
                        if !rows.isEmpty {
                            Section(channel.rawValue) {
                                ForEach(rows) { row in SignalRowView(row: row) }
                            }
                        }
                    }
                }
            }
            .navigationTitle("What websites see")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) { Button("Done") { dismiss() } }
                ToolbarItem(placement: .confirmationAction) {
                    Button { Task { await measure() } } label: { Image(systemName: "arrow.clockwise") }
                        .accessibilityLabel("Measure again").disabled(loading)
                }
            }
            .task { await measure() }
            .onChange(of: useReal) { _, _ in Task { await measure() } }
        }
    }

    private func measure() async {
        loading = true
        errorText = nil
        defer { loading = false }
        do {
            if useReal && real.isConnected { report = try await SignalAudit.real(runtime) } else { report = try await SignalAudit.builtIn(runtime) }
        } catch {
            report = nil
            errorText = error.localizedDescription
        }
    }
}

extension SignalRow.Channel {
    static let allShown: [SignalRow.Channel] = [.request, .script, .style, .network, .local]
}

private struct SignalRowView: View {
    let row: SignalRow

    private var color: Color {
        switch row.status {
        case .matches: return Theme.good
        case .limitation: return Theme.warn
        case .differs: return Theme.bad
        case .info: return .secondary
        }
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 4) {
            HStack(alignment: .firstTextBaseline) {
                Text(row.signal).font(.subheadline.weight(.semibold))
                Spacer()
                Text(row.status.rawValue).font(.caption2.weight(.semibold))
                    .padding(.horizontal, 7).padding(.vertical, 2)
                    .background(color.opacity(0.15), in: Capsule()).foregroundStyle(color)
            }
            Text("Configured: \(row.configured)").font(.caption).foregroundStyle(.secondary).lineLimit(3)
            Text("\(row.measured ? "Measured" : "Known"): \(row.actual)").font(.caption).lineLimit(3)
            Text(row.note).font(.caption2).foregroundStyle(.secondary)
        }
        .padding(.vertical, 2)
        .accessibilityElement(children: .combine)
    }
}

/// The device's genuine remote browser: a live picture you can tap, with address bar and controls.
struct RealEngineView: View {
    @EnvironmentObject var app: AppState
    @ObservedObject var runtime: DeviceRuntime
    @ObservedObject var real: RealBrowser
    @Environment(\.dismiss) private var dismiss
    @State private var address = ""
    @State private var typed = ""
    @State private var errorText: String?
    @State private var showSignals = false
    @State private var network: RealNetworkSheet.Content?

    init(runtime: DeviceRuntime) {
        self.runtime = runtime
        self.real = runtime.real
    }

    var body: some View {
        NavigationStack {
            ScrollView {
                VStack(spacing: 12) {
                    if runtime.config.realEngine?.isValid != true {
                        notSetUp
                    } else {
                        statusCard
                        if real.isConnected { browser }
                    }
                    if let errorText { Text(errorText).font(.caption).foregroundStyle(Theme.bad) }
                }
                .padding()
            }
            .background(Theme.page)
            .navigationTitle("Real browser · Device \(runtime.id)")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) { Button("Done") { dismiss() } }
                ToolbarItem(placement: .confirmationAction) {
                    if real.isConnected {
                        Button { showSignals = true } label: { Image(systemName: "eye") }.accessibilityLabel("What websites see")
                    }
                }
            }
            .sheet(isPresented: $showSignals) { SignalReportView(runtime: runtime, startWithReal: true) }
            .sheet(item: $network) { RealNetworkSheet(content: $0) }
            .onChange(of: real.urlText) { _, new in address = new }
            .onAppear { address = real.urlText }
        }
    }

    private var notSetUp: some View {
        Card {
            VStack(alignment: .leading, spacing: 8) {
                Label("No real browser set up", systemImage: "globe.badge.chevron.backward").font(.headline)
                Text("The built-in browser of every device is Apple WebKit, because iOS allows no other engine. For genuine Chrome results, or a real Android phone or iPhone, connect a real browser: Chrome with ChromeDriver on your computer, or a real-device service.")
                    .font(.callout).foregroundStyle(.secondary)
                Text("Open the device settings (slider button) and fill in \"Real browser engine\".").font(.callout)
            }
        }
    }

    private var statusCard: some View {
        Card {
            VStack(alignment: .leading, spacing: 8) {
                HStack {
                    Circle().fill(real.isConnected ? Theme.good : (real.state == .failed ? Theme.bad : Color.secondary)).frame(width: 10, height: 10)
                    Text(real.state.rawValue).font(.headline)
                    Spacer()
                    if real.state == .connecting || real.busy { ProgressView() }
                    Button(real.isConnected ? "Disconnect" : "Connect") {
                        Task {
                            errorText = nil
                            if real.isConnected { await app.disconnectReal(runtime.id, actor: .user) }
                            else { do { try await app.connectReal(runtime.id, actor: .user) } catch { errorText = error.localizedDescription } }
                        }
                    }
                    .buttonStyle(.borderedProminent).disabled(real.state == .connecting)
                }
                Text(runtime.config.realEngine?.displayText ?? "").font(.caption).foregroundStyle(.secondary)
                if real.isConnected {
                    Text("Running: \(real.engineSummary)").font(.caption)
                    if let kind = real.executionKind { Label(kind.rawValue, systemImage: "cpu").font(.caption2) }
                    ForEach(real.applied, id: \.self) { Label($0, systemImage: "checkmark.circle").font(.caption2).foregroundStyle(Theme.good) }
                    ForEach(real.notApplied, id: \.self) { Label($0, systemImage: "info.circle").font(.caption2).foregroundStyle(.secondary) }
                } else if let error = real.lastError {
                    Text(error).font(.caption).foregroundStyle(Theme.bad)
                }
            }
        }
    }

    private var browser: some View {
        VStack(spacing: 10) {
            HStack(spacing: 8) {
                TextField("Web address", text: $address)
                    .keyboardType(.URL).textInputAutocapitalization(.never).autocorrectionDisabled().submitLabel(.go)
                    .onSubmit(go)
                Button(action: go) { Image(systemName: "arrow.right.circle.fill") }.accessibilityLabel("Open address")
            }
            .padding(.horizontal, 12).padding(.vertical, 9)
            .background(Theme.card, in: RoundedRectangle(cornerRadius: 11))

            if let image = real.screenshot {
                Image(uiImage: image)
                    .resizable().scaledToFit()
                    .overlay {
                        GeometryReader { geometry in
                            Color.clear.contentShape(Rectangle())
                                .gesture(SpatialTapGesture().onEnded { tap in
                                    let x = tap.location.x / max(geometry.size.width, 1), y = tap.location.y / max(geometry.size.height, 1)
                                    run { try await real.tap(xFraction: x, yFraction: y) }
                                })
                        }
                    }
                    .clipShape(RoundedRectangle(cornerRadius: 12))
                    .overlay(RoundedRectangle(cornerRadius: 12).stroke(Color.secondary.opacity(0.3)))
                    .accessibilityLabel("Picture of the real browser. Tap a spot to tap the page there.")
                Text(real.title.isEmpty ? "Tap the picture to tap the page." : "\(real.title) · tap the picture to tap the page").font(.caption).foregroundStyle(.secondary)
            } else {
                Text("Open a web address to see the real browser.").font(.callout).foregroundStyle(.secondary).padding(.vertical, 30)
            }

            HStack {
                Button { run { try await real.back() } } label: { Image(systemName: "chevron.backward") }.accessibilityLabel("Back")
                Spacer()
                Button { run { try await real.forward() } } label: { Image(systemName: "chevron.forward") }.accessibilityLabel("Forward")
                Spacer()
                Button { run { try await real.reload() } } label: { Image(systemName: "arrow.clockwise") }.accessibilityLabel("Reload")
                Spacer()
                Button { run { try await real.scroll(by: -500) } } label: { Image(systemName: "arrow.up") }.accessibilityLabel("Scroll up")
                Spacer()
                Button { run { try await real.scroll(by: 500) } } label: { Image(systemName: "arrow.down") }.accessibilityLabel("Scroll down")
                Spacer()
                Button { run { _ = try await app.screenshotReal(runtime.id, actor: .user) } } label: { Image(systemName: "camera") }.accessibilityLabel("Save screenshot")
            }
            .font(.title3).padding(.horizontal, 8)

            HStack {
                Button { run { try await real.newTab() } } label: { Label("New tab", systemImage: "plus.square.on.square") }
                Spacer()
                Button { run { try await real.switchTab(to: (real.currentTab + 1) % max(real.tabCount, 1)) } } label: { Text("Tab \(real.currentTab + 1) of \(real.tabCount)") }
                    .disabled(real.tabCount < 2).accessibilityLabel("Next tab")
                Spacer()
                Button { run { try await real.closeTab() } } label: { Image(systemName: "xmark.square") }.disabled(real.tabCount < 2).accessibilityLabel("Close tab")
                Spacer()
                Button {
                    run {
                        let log = try await real.network()
                        let timing = try? await real.pageMetrics()
                        let console = (try? await real.console()) ?? []
                        network = RealNetworkSheet.Content(requests: log.requests, source: log.source.rawValue, timing: timing ?? [:],
                                                           console: console.map { "\($0.level): \($0.text)" })
                    }
                } label: { Label("Network", systemImage: "network") }
            }
            .font(.callout).padding(.horizontal, 8)

            HStack(spacing: 8) {
                TextField("Type into the focused field", text: $typed)
                    .textInputAutocapitalization(.never).autocorrectionDisabled()
                Button("Send") {
                    let text = typed
                    typed = ""
                    run { try await real.type(text) }
                }
                .disabled(typed.isEmpty)
            }
            .padding(.horizontal, 12).padding(.vertical, 9)
            .background(Theme.card, in: RoundedRectangle(cornerRadius: 11))
        }
        .disabled(real.busy)
    }

    private func go() {
        guard let url = BrowserTab.normalize(address.trimmingCharacters(in: .whitespaces)) else { errorText = "That is not a web address."; return }
        run { _ = try await app.navigateReal(runtime.id, to: url, actor: .user) }
    }

    private func run(_ work: @escaping () async throws -> Void) {
        Task {
            errorText = nil
            do { try await work() } catch { errorText = error.localizedDescription }
        }
    }
}


/// What the real browser itself recorded for the current page: every request, load timing and console messages.
struct RealNetworkSheet: View {
    struct Content: Identifiable {
        let id = UUID()
        var requests: [RealRequest]
        var source: String
        var timing: [String: Any]
        var console: [String]
    }
    let content: Content
    @Environment(\.dismiss) private var dismiss

    private func timing(_ key: String) -> String? {
        JSONValue.double(content.timing[key]).map { "\(Int($0)) ms" }
    }

    private static func isBad(_ request: RealRequest) -> Bool {
        if request.failure != nil { return true }
        return (request.status ?? 0) >= 400
    }

    private static func detail(_ request: RealRequest) -> String {
        var parts: [String] = [request.method]
        if let status = request.status { parts.append("HTTP \(status)") } else { parts.append(request.failure ?? "no answer yet") }
        if !request.kind.isEmpty { parts.append(request.kind) }
        if let next = request.redirectedTo { parts.append("→ \(next)") }
        if let time = request.milliseconds { parts.append("\(Int(time)) ms") }
        if let bytes = request.bytes { parts.append("\(bytes) bytes") }
        return parts.joined(separator: " · ")
    }

    private var failedCount: Int { content.requests.filter { Self.isBad($0) }.count }

    @ViewBuilder private var timingSection: some View {
        Section {
            if let v = timing("first_byte_ms") { LabeledContent("First byte", value: v) }
            if let v = timing("dom_ready_ms") { LabeledContent("Page ready", value: v) }
            if let v = timing("load_ms") { LabeledContent("Fully loaded", value: v) }
            LabeledContent("Requests", value: "\(content.requests.count)")
            LabeledContent("Failed or error status", value: "\(failedCount)")
        } header: { Text("Load timing") } footer: { Text("From \(content.source).") }
    }

    private func row(_ request: RealRequest) -> some View {
        let bad = Self.isBad(request)
        return VStack(alignment: .leading, spacing: 2) {
            Text(request.url).font(.caption.monospaced()).lineLimit(2)
            Text(Self.detail(request)).font(.caption2).foregroundStyle(bad ? Theme.bad : Color.secondary)
        }
    }

    private var requestSection: some View {
        Section("Requests") {
            ForEach(content.requests.indices, id: \.self) { index in
                row(content.requests[index])
            }
        }
    }

    @ViewBuilder private var consoleSection: some View {
        if !content.console.isEmpty {
            Section("Console") {
                ForEach(content.console.indices, id: \.self) { index in
                    Text(content.console[index]).font(.caption2.monospaced())
                }
            }
        }
    }

    var body: some View {
        NavigationStack {
            List {
                timingSection
                requestSection
                consoleSection
            }
            .navigationTitle("Network")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar { ToolbarItem(placement: .cancellationAction) { Button("Done") { dismiss() } } }
        }
    }
}
