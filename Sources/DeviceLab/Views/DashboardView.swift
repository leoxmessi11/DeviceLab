import SwiftUI
import Charts

struct DashboardView: View {
    @EnvironmentObject var app: AppState
    @EnvironmentObject var claude: ClaudeController
    @EnvironmentObject var tests: TestRunner
    @State private var command = ""
    @State private var working = false
    @State private var showBridge = false

    private let columns = [GridItem(.flexible(), spacing: 12), GridItem(.flexible(), spacing: 12)]

    var body: some View {
        NavigationStack {
            ScrollView {
                VStack(spacing: 16) {
                    commandPanel
                    LazyVGrid(columns: columns, spacing: 12) {
                        StatCard(title: "Total devices", value: "\(app.runtimes.count)", symbol: "iphone.gen3")
                        StatCard(title: "Active devices", value: "\(app.activeCount)", symbol: "bolt.fill", tint: Theme.good)
                        StatCard(title: "Inactive devices", value: "\(app.runtimes.count - app.activeCount)", symbol: "moon.zzz", tint: .secondary)
                        StatCard(title: "Running sessions (open tabs)", value: "\(app.openTabCount)", symbol: "rectangle.stack", tint: Theme.accent)
                        StatCard(title: "Completed device tests", value: "\(app.completedTests)", symbol: "checkmark.seal", tint: Theme.good)
                        StatCard(title: "Failed device tests", value: "\(app.failedTests)", symbol: "xmark.octagon", tint: Theme.bad)
                    }
                    deviceStrip
                    environmentsCard
                    distributionChart
                    activityChart
                    recentCommands
                    quickActions
                }
                .padding()
            }
            .background(Theme.page)
            .navigationTitle("DeviceLab")
        }
    }

    // MARK: Sections

    private var commandPanel: some View {
        Card(title: "Ask Claude", systemImage: "sparkles") {
            HStack {
                TextField("e.g. Run the homepage test on all devices", text: $command, axis: .vertical)
                    .lineLimit(1...3)
                    .textFieldStyle(.roundedBorder)
                    .submitLabel(.send)
                    .onSubmit(send)
                Button(action: send) {
                    Image(systemName: "arrow.up.circle.fill").font(.title2)
                }
                .disabled(command.trimmingCharacters(in: .whitespaces).isEmpty || claude.isWorking)
                .accessibilityLabel("Send to Claude")
            }
            if claude.isWorking {
                HStack { ProgressView(); Text(claude.statusText).font(.caption).foregroundStyle(.secondary) }
            } else if let last = claude.items.last(where: { $0.kind == .assistant || $0.kind == .error }) {
                Text(last.text).font(.footnote).foregroundStyle(last.kind == .error ? Theme.bad : .secondary).lineLimit(3)
            }
        }
    }

    private func send() {
        let text = command
        command = ""
        claude.send(text)
        app.selectedTab = .claude
    }

    private var deviceStrip: some View {
        Card(title: "Devices", systemImage: "iphone.gen3") {
            ForEach(app.runtimes) { runtime in
                DeviceRowCompact(runtime: runtime)
                    .contentShape(Rectangle())
                    .onTapGesture { app.openDevice(runtime.id) }
                if runtime.id != app.runtimes.last?.id { Divider() }
            }
        }
    }

    /// Where each device's pages can really run, and what kind of machine each place is.
    private var environmentsCard: some View {
        Card(title: "Execution environments", systemImage: "cpu") {
            ForEach(app.runtimes) { runtime in
                EnvironmentRow(runtime: runtime, real: runtime.real, phone: runtime.phone)
                if runtime.id != app.runtimes.last?.id { Divider() }
            }
            HStack {
                Button("Connect all genuine") { Task { await app.connectAllGenuine(actor: .user) } }
                Spacer()
                Button("Disconnect all") { Task { await app.disconnectAllGenuine(actor: .user) } }
            }
            .font(.callout).padding(.top, 4)
            Button("Phones on my computer…") { showBridge = true }
                .font(.callout)
                .sheet(isPresented: $showBridge) { BridgeView().environmentObject(app) }
            Text("Emulated = Apple WebKit on this iPhone with the device's profile. Genuine environments run on other machines you link in each device's settings.")
                .font(.caption2).foregroundStyle(.secondary)
        }
    }

    private struct Slice: Identifiable { var id: String { name }; var name: String; var count: Int }

    private var distributionChart: some View {
        let byPlatform = DevicePlatform.allCases.map { p in Slice(name: p.rawValue, count: app.data.configs.filter { $0.spec.platform == p }.count) }
        let byStatus = [Slice(name: "Active", count: app.activeCount), Slice(name: "Inactive", count: app.runtimes.count - app.activeCount)]
        return Card(title: "Device distribution", systemImage: "chart.pie") {
            HStack(alignment: .top, spacing: 16) {
                VStack {
                    Chart(byPlatform) { s in
                        SectorMark(angle: .value("Devices", s.count), innerRadius: .ratio(0.6), angularInset: 2)
                            .foregroundStyle(by: .value("Platform", s.name))
                    }
                    .chartForegroundStyleScale(["iOS": Theme.accent, "Android": Theme.good])
                    .frame(height: 140)
                    Text("By platform").font(.caption).foregroundStyle(.secondary)
                }
                VStack {
                    Chart(byStatus) { s in
                        SectorMark(angle: .value("Devices", max(s.count, 0)), innerRadius: .ratio(0.6), angularInset: 2)
                            .foregroundStyle(by: .value("Status", s.name))
                    }
                    .chartForegroundStyleScale(["Active": Theme.good, "Inactive": Color.gray.opacity(0.5)])
                    .frame(height: 140)
                    Text("By session status").font(.caption).foregroundStyle(.secondary)
                }
            }
            Text(app.data.configs.map { "\($0.id): \($0.spec.manufacturer)" }.joined(separator: " · "))
                .font(.caption2).foregroundStyle(.secondary)
        }
    }

    private struct DayCount: Identifiable { var id: String { "\(day)-\(kind)" }; var day: Date; var kind: String; var count: Int }

    private var activityChart: some View {
        let calendar = Calendar.current
        let today = calendar.startOfDay(for: Date())
        let days = (0..<7).compactMap { calendar.date(byAdding: .day, value: -$0, to: today) }.reversed()
        var rows: [DayCount] = []
        for day in days {
            let results = app.data.testRuns.filter { calendar.isDate($0.date, inSameDayAs: day) }.flatMap(\.results)
            rows.append(DayCount(day: day, kind: "Passed", count: results.filter { $0.verdict == .passed }.count))
            rows.append(DayCount(day: day, kind: "Warnings", count: results.filter { $0.verdict == .warning }.count))
            rows.append(DayCount(day: day, kind: "Failed", count: results.filter { $0.verdict == .failed }.count))
        }
        return Card(title: "Testing activity (7 days)", systemImage: "chart.bar.xaxis") {
            if rows.allSatisfy({ $0.count == 0 }) {
                Text("No tests yet. Run one from the Tests tab or ask Claude.").font(.footnote).foregroundStyle(.secondary)
            }
            Chart(rows) { row in
                BarMark(x: .value("Day", row.day, unit: .day), y: .value("Device tests", row.count))
                    .foregroundStyle(by: .value("Result", row.kind))
            }
            .chartForegroundStyleScale(["Passed": Theme.good, "Warnings": Theme.warn, "Failed": Theme.bad])
            .chartXAxis { AxisMarks(values: .stride(by: .day)) { _ in AxisValueLabel(format: .dateTime.weekday(.narrow)) } }
            .frame(height: 160)
        }
    }

    private var recentCommands: some View {
        Card(title: "Recent commands", systemImage: "text.bubble") {
            if app.data.commands.isEmpty {
                Text("Commands you give Claude appear here.").font(.footnote).foregroundStyle(.secondary)
            }
            ForEach(app.data.commands.prefix(5)) { c in
                HStack(alignment: .top) {
                    Image(systemName: c.success ? "checkmark.circle.fill" : "exclamationmark.triangle.fill")
                        .foregroundStyle(c.success ? Theme.good : Theme.warn)
                    VStack(alignment: .leading, spacing: 2) {
                        Text(c.text).font(.subheadline).lineLimit(2)
                        Text("\(c.date.relative) · \(c.outcome)").font(.caption).foregroundStyle(.secondary).lineLimit(2)
                    }
                }
            }
        }
    }

    private var quickActions: some View {
        Card(title: "Quick actions", systemImage: "bolt") {
            HStack {
                Button {
                    Task {
                        working = true
                        for r in app.runtimes { try? await app.startSession(r.id, actor: .user) }
                        working = false
                    }
                } label: { Label("Start all", systemImage: "play.fill").frame(maxWidth: .infinity) }
                .buttonStyle(.borderedProminent)
                Button {
                    for r in app.runtimes where r.isActive { try? app.stopSession(r.id, actor: .user) }
                } label: { Label("Stop all", systemImage: "stop.fill").frame(maxWidth: .infinity) }
                .buttonStyle(.bordered)
            }
            .disabled(working)
            Button {
                Task { _ = await tests.runIsolation(actor: .user); app.selectedTab = .tests }
            } label: { Label("Run session isolation test", systemImage: "lock.rectangle.stack").frame(maxWidth: .infinity) }
            .buttonStyle(.bordered)
        }
    }
}

struct DeviceRowCompact: View {
    @ObservedObject var runtime: DeviceRuntime
    var body: some View {
        HStack(spacing: 12) {
            DeviceGlyph(spec: runtime.config.spec)
            VStack(alignment: .leading, spacing: 2) {
                Text("\(runtime.id). \(runtime.config.spec.manufacturer) \(runtime.config.spec.model)").font(.subheadline.weight(.semibold))
                Text(runtime.lastActivity.map { "\(runtime.lastActivityText) · \($0.relative)" } ?? runtime.lastActivityText)
                    .font(.caption).foregroundStyle(.secondary).lineLimit(1)
            }
            Spacer()
            StatusPill(status: runtime.status)
            Image(systemName: "chevron.right").font(.caption).foregroundStyle(.tertiary)
        }
        .padding(.vertical, 2)
    }
}


/// One device's execution environments on the dashboard.
struct EnvironmentRow: View {
    @ObservedObject var runtime: DeviceRuntime
    @ObservedObject var real: RealBrowser
    @ObservedObject var phone: PhoneController

    private func line(_ symbol: String, _ text: String, on: Bool) -> some View {
        Label(text, systemImage: symbol).font(.caption2).foregroundStyle(on ? Theme.good : .secondary)
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 3) {
            Text(runtime.config.title).font(.caption.weight(.semibold))
            line("iphone", "Emulated (built-in): \(runtime.status.rawValue)", on: runtime.isActive)
            if runtime.config.realEngine != nil {
                line("globe", "Real browser, \(real.state.rawValue.lowercased())" + (real.executionKind.map { ": \($0.rawValue)" } ?? ""), on: real.isConnected)
            }
            if runtime.config.phone != nil {
                line("candybarphone", "Phone, \(phone.state.rawValue.lowercased())" + (phone.executionKind.map { ": \($0.rawValue)" } ?? ""), on: phone.isConnected)
            }
            if runtime.config.realEngine == nil && runtime.config.phone == nil {
                line("minus.circle", "No genuine environment linked", on: false)
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
    }
}
