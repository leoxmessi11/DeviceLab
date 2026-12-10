import SwiftUI

struct TestsView: View {
    @EnvironmentObject var app: AppState
    @EnvironmentObject var tests: TestRunner
    @State private var url = ""
    @State private var selected: Set<Int> = [1, 2, 3, 4, 5]
    @State private var errorText: String?
    @State private var reports: [URL] = []
    @State private var lastRunID: UUID?

    var body: some View {
        NavigationStack {
            List {
                runSection
                if tests.isRunning { progressSection }
                Section("Test runs") {
                    if app.data.testRuns.isEmpty { Text("No test runs yet.").foregroundStyle(.secondary) }
                    ForEach(app.data.testRuns) { run in
                        NavigationLink { TestRunDetailView(run: run) } label: { RunRow(run: run) }
                    }
                    .onDelete { offsets in
                        app.data.testRuns.remove(atOffsets: offsets)
                        app.log(.user, "Delete data", "Deleted test run(s)")
                    }
                }
                Section {
                    if reports.isEmpty { Text("No reports yet.").foregroundStyle(.secondary) }
                    ForEach(reports, id: \.self) { file in
                        HStack {
                            Image(systemName: "doc.text")
                            Text(file.lastPathComponent).font(.footnote).lineLimit(1)
                            Spacer()
                            ShareLink(item: file) { Image(systemName: "square.and.arrow.up") }
                        }
                    }
                    .onDelete { offsets in
                        for i in offsets { try? FileManager.default.removeItem(at: reports[i]) }
                        refreshReports()
                    }
                    Button("Create report from latest run", systemImage: "doc.badge.plus") {
                        do { _ = try ReportBuilder.write(runs: Array(app.data.testRuns.prefix(1)), app: app); refreshReports() }
                        catch { errorText = error.localizedDescription }
                    }
                    .disabled(app.data.testRuns.isEmpty)
                } header: { Text("Reports") }
            }
            .navigationTitle("Tests")
            .onAppear(perform: refreshReports)
            .onChange(of: app.data.testRuns.count) { _, _ in refreshReports() }
            .alert("Test could not run", isPresented: Binding(get: { errorText != nil }, set: { if !$0 { errorText = nil } })) {
                Button("OK", role: .cancel) {}
            } message: { Text(errorText ?? "") }
        }
    }

    private var runSection: some View {
        Section {
            HStack {
                TextField("https://your-site.com/", text: $url)
                    .keyboardType(.URL).textInputAutocapitalization(.never).autocorrectionDisabled()
                if !app.data.authorizedDomains.isEmpty {
                    Menu {
                        ForEach(app.data.authorizedDomains, id: \.self) { d in Button(d) { url = "https://\(d)/" } }
                    } label: { Image(systemName: "list.bullet") }
                    .accessibilityLabel("Pick an authorized domain")
                }
            }
            ScrollView(.horizontal, showsIndicators: false) {
                HStack {
                    ForEach(app.runtimes) { r in
                        let on = selected.contains(r.id)
                        Button {
                            if on { selected.remove(r.id) } else { selected.insert(r.id) }
                        } label: {
                            Text("\(r.id) · \(r.config.spec.model)").font(.caption.weight(.semibold))
                                .padding(.horizontal, 10).padding(.vertical, 6)
                                .background(on ? Theme.accent.opacity(0.2) : Theme.card, in: Capsule())
                        }
                        .buttonStyle(.plain)
                        .accessibilityAddTraits(on ? .isSelected : [])
                    }
                }
            }
            Button {
                Task {
                    do { let run = try await tests.runCompatibility(url: url, deviceIDs: selected.sorted(), actor: .user); lastRunID = run.id }
                    catch { errorText = error.localizedDescription }
                }
            } label: {
                Label("Run compatibility test", systemImage: "play.circle.fill").frame(maxWidth: .infinity)
            }
            .buttonStyle(.borderedProminent)
            .disabled(tests.isRunning || selected.isEmpty || url.isEmpty)
            Button {
                Task { _ = await tests.runIsolation(actor: .user) }
            } label: { Label("Run session isolation test", systemImage: "lock.rectangle.stack").frame(maxWidth: .infinity) }
            .buttonStyle(.bordered)
            .disabled(tests.isRunning)
        } header: {
            Text("New test")
        } footer: {
            Text("Only domains on your authorized list can be tested (Privacy tab). Each test loads the page, measures it in the page, checks links, captures a screenshot and compares it with the previous run. Requests are labelled with the DeviceLab test user agent.")
        }
    }

    private var progressSection: some View {
        Section("Running") {
            ForEach(tests.progress.keys.sorted(), id: \.self) { id in
                HStack {
                    Text("Device \(id)")
                    Spacer()
                    Text(tests.progress[id] ?? "").foregroundStyle(.secondary)
                    if tests.progress[id] != "Done" { ProgressView() }
                }
                .font(.footnote)
            }
        }
    }

    private func refreshReports() {
        let files = (try? FileManager.default.contentsOfDirectory(at: SecureStore.reportDirectory, includingPropertiesForKeys: nil)) ?? []
        reports = files.filter { $0.pathExtension == "md" }.sorted { $0.lastPathComponent > $1.lastPathComponent }
    }
}

struct RunRow: View {
    var run: TestRun
    var body: some View {
        VStack(alignment: .leading, spacing: 4) {
            HStack {
                Text(run.kind).font(.subheadline.weight(.semibold))
                Spacer()
                if run.failedCount > 0 { VerdictPill(verdict: .failed) }
                else if run.results.contains(where: { $0.verdict == .warning }) { VerdictPill(verdict: .warning) }
                else { VerdictPill(verdict: .passed) }
            }
            Text(run.url).font(.caption).lineLimit(1)
            Text("\(run.date.formatted(date: .abbreviated, time: .shortened)) · by \(run.requestedBy.rawValue) · \(run.summary)")
                .font(.caption2).foregroundStyle(.secondary).lineLimit(2)
        }
    }
}

struct TestRunDetailView: View {
    @EnvironmentObject var app: AppState
    var run: TestRun
    @State private var reportURL: URL?

    var body: some View {
        List {
            Section("Summary") {
                Text(run.summary)
                LabeledContent("URL", value: run.url)
                LabeledContent("Date", value: run.date.formatted(date: .abbreviated, time: .standard))
                LabeledContent("Requested by", value: run.requestedBy.rawValue)
            }
            Section("Differences between devices") {
                ForEach(run.crossDeviceNotes, id: \.self) { Text($0).font(.footnote) }
            }
            let shots = run.results.filter { $0.screenshotFile != nil }
            if !shots.isEmpty {
                Section("Screenshot comparison") {
                    ScrollView(.horizontal) {
                        HStack(alignment: .top, spacing: 12) {
                            ForEach(shots) { r in
                                VStack {
                                    if let file = r.screenshotFile,
                                       let image = UIImage(contentsOfFile: SecureStore.screenshotDirectory.appendingPathComponent(file).path) {
                                        Image(uiImage: image).resizable().scaledToFit().frame(height: 260)
                                            .clipShape(RoundedRectangle(cornerRadius: 8))
                                            .overlay(RoundedRectangle(cornerRadius: 8).stroke(.quaternary))
                                    }
                                    Text("Device \(r.deviceID)").font(.caption.weight(.semibold))
                                    if let d = r.baselineDiffPercent {
                                        Text(String(format: "%.1f%% vs previous", d)).font(.caption2).foregroundStyle(.secondary)
                                    }
                                }
                            }
                        }
                        .padding(.vertical, 4)
                    }
                }
            }
            ForEach(run.results) { r in
                Section {
                    ResultDetail(result: r)
                } header: {
                    HStack { Text(r.deviceName); Spacer(); VerdictPill(verdict: r.verdict) }
                }
            }
        }
        .navigationTitle(run.kind)
        .navigationBarTitleDisplayMode(.inline)
        .toolbar {
            ToolbarItem(placement: .topBarTrailing) {
                if let reportURL {
                    ShareLink(item: reportURL)
                } else {
                    Button("Report") { reportURL = try? ReportBuilder.write(runs: [run], app: app) }
                }
            }
        }
    }
}

struct ResultDetail: View {
    var result: DeviceTestResult
    var body: some View {
        let r = result
        Group {
            if let s = r.httpStatus { LabeledContent("HTTP status", value: "\(s)") }
            if let t = r.pageTitle, !t.isEmpty { LabeledContent("Title", value: t) }
            if let ms = r.ttfbMs { LabeledContent("Time to first byte", value: "\(Int(ms)) ms") }
            if let ms = r.domContentLoadedMs { LabeledContent("DOM ready", value: "\(Int(ms)) ms") }
            if let ms = r.loadMs { LabeledContent("Full load", value: "\(Int(ms)) ms") }
            if let kb = r.transferKB { LabeledContent("Transferred", value: String(format: "%.1f KB (%d resources)", kb, r.resourceCount ?? 0)) }
            if let w = r.documentWidth, let vw = r.viewportWidth { LabeledContent("Page width / viewport", value: "\(w) / \(vw) px") }
            if let f = r.formCount { LabeledContent("Forms", value: "\(f) (\(r.unlabeledInputs ?? 0) unlabeled fields)") }
            if let n = r.linksChecked { LabeledContent("Links checked", value: "\(n) (\(r.brokenLinks.count) broken)") }
            LabeledContent("Attempts / time", value: String(format: "%d / %.1f s", r.attempts, r.durationSeconds))
        }
        .font(.footnote)
        ForEach(Array(r.issues.enumerated()), id: \.offset) { _, issue in
            Label {
                Text("\(issue.category): \(issue.message)").font(.footnote)
            } icon: {
                Image(systemName: issue.severity == .error ? "xmark.octagon.fill" : issue.severity == .warning ? "exclamationmark.triangle.fill" : "info.circle")
                    .foregroundStyle(issue.severity == .error ? Theme.bad : issue.severity == .warning ? Theme.warn : .secondary)
            }
        }
        ForEach(r.jsErrors.prefix(8), id: \.self) { e in Text(e).font(.caption2.monospaced()).foregroundStyle(Theme.bad) }
        ForEach(r.brokenLinks, id: \.self) { b in Text(b).font(.caption2.monospaced()) }
        if !r.slowestResources.isEmpty {
            DisclosureGroup("Slowest resources") {
                ForEach(r.slowestResources, id: \.self) { res in
                    VStack(alignment: .leading) {
                        Text(res.url).font(.caption2.monospaced()).lineLimit(2)
                        Text("\(res.type) · \(Int(res.durationMs)) ms").font(.caption2).foregroundStyle(.secondary)
                    }
                }
            }
            .font(.footnote)
        }
    }
}
