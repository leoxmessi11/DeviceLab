import SwiftUI

struct DevicesView: View {
    @EnvironmentObject var app: AppState
    @State private var search = ""
    @State private var statusFilter = "All"
    @State private var platformFilter = "All"
    @State private var selection = Set<Int>()
    @State private var editMode: EditMode = .inactive
    @State private var bulkLocation = false
    @State private var bulkBusy = false

    private var filtered: [DeviceRuntime] {
        app.runtimes.filter { r in
            let c = r.config
            let text = "\(c.id) \(c.spec.manufacturer) \(c.spec.model) \(c.osText) \(c.browser.rawValue) \(c.location.summary) \(c.nickname)".lowercased()
            let matchesSearch = search.isEmpty || text.contains(search.lowercased())
            let matchesStatus = statusFilter == "All" || (statusFilter == "Active" ? r.isActive : !r.isActive)
            let matchesPlatform = platformFilter == "All" || c.spec.platform.rawValue == platformFilter
            return matchesSearch && matchesStatus && matchesPlatform
        }
    }

    var body: some View {
        NavigationStack(path: $app.devicePath) {
            List(selection: $selection) {
                Section {
                    Picker("Status", selection: $statusFilter) {
                        ForEach(["All", "Active", "Inactive"], id: \.self) { Text($0) }
                    }
                    .pickerStyle(.segmented)
                    Picker("Platform", selection: $platformFilter) {
                        ForEach(["All", "iOS", "Android"], id: \.self) { Text($0) }
                    }
                    .pickerStyle(.segmented)
                }
                Section {
                    ForEach(filtered) { runtime in
                        NavigationLink(value: runtime.id) { DeviceRow(runtime: runtime) }
                            .tag(runtime.id)
                    }
                    if filtered.isEmpty {
                        Text("No devices match.").foregroundStyle(.secondary)
                    }
                } header: {
                    Text("\(filtered.count) of 5 devices")
                } footer: {
                    Text(DeviceCatalog.emulationNote)
                }
            }
            .searchable(text: $search, prompt: "Search model, OS, browser, city")
            .environment(\.editMode, $editMode)
            .navigationTitle("Devices")
            .navigationDestination(for: Int.self) { id in
                if let runtime = app.runtime(id) { DeviceDetailView(runtime: runtime) }
            }
            .toolbar {
                ToolbarItem(placement: .topBarTrailing) {
                    Button(editMode.isEditing ? "Done" : "Select") {
                        withAnimation { editMode = editMode.isEditing ? .inactive : .active }
                        if !editMode.isEditing { selection.removeAll() }
                    }
                }
                ToolbarItem(placement: .bottomBar) {
                    if editMode.isEditing { bulkMenu }
                }
            }
            .sheet(isPresented: $bulkLocation) {
                BulkLocationSheet(deviceIDs: Array(selection).sorted())
            }
        }
    }

    private var bulkMenu: some View {
        Menu {
            Button { bulk { id in _ = try? await app.startSession(id, actor: .user) } } label: { Label("Start sessions", systemImage: "play.fill") }
            Button { bulk { id in _ = try? app.stopSession(id, actor: .user) } } label: { Label("Stop sessions", systemImage: "stop.fill") }
            Button { bulkLocation = true } label: { Label("Set simulated location…", systemImage: "location") }
            Menu("Network profile") {
                ForEach(NetworkProfile.allCases) { profile in
                    Button(profile.rawValue) {
                        bulk { id in
                            guard var c = app.config(id) else { return }
                            c.network = profile
                            await app.updateConfig(c, actor: .user, summary: "Network \(profile.rawValue) (bulk)")
                        }
                    }
                }
            }
            Menu("Testing profile") {
                ForEach(TestingProfile.allCases) { profile in
                    Button(profile.rawValue) {
                        bulk { id in
                            guard var c = app.config(id) else { return }
                            c.testingProfile = profile
                            await app.updateConfig(c, actor: .user, summary: "Testing profile \(profile.rawValue) (bulk)")
                        }
                    }
                }
            }
            Button(role: .destructive) { bulk { id in await app.clearWebsiteData(id, actor: .user) } } label: {
                Label("Delete session data", systemImage: "trash")
            }
        } label: {
            Label(bulkBusy ? "Working…" : "Bulk actions (\(selection.count))", systemImage: "square.stack.3d.up")
        }
        .disabled(selection.isEmpty || bulkBusy)
    }

    private func bulk(_ action: @escaping (Int) async -> Void) {
        let ids = selection.sorted()
        Task {
            bulkBusy = true
            for id in ids { await action(id) }
            bulkBusy = false
            app.banner = "Applied to \(ids.count) device(s)."
        }
    }
}

struct DeviceRow: View {
    @ObservedObject var runtime: DeviceRuntime
    var body: some View {
        let c = runtime.config
        HStack(alignment: .top, spacing: 12) {
            DeviceGlyph(spec: c.spec)
            VStack(alignment: .leading, spacing: 3) {
                HStack {
                    Text("Device \(c.id)").font(.caption.weight(.bold)).foregroundStyle(.secondary)
                    Spacer()
                    StatusPill(status: runtime.status)
                }
                Text("\(c.spec.manufacturer) \(c.spec.model)").font(.headline)
                Group {
                    Text("\(c.spec.resolutionText) · \(c.spec.viewportText)")
                    Text("\(c.osText) · \(c.browser.rawValue) · \(c.network.rawValue)")
                    Text(c.locationEnabled ? "Simulated location: \(c.location.summary)" : "Simulated location off")
                    Text("Last activity: " + (runtime.lastActivity.map { "\(runtime.lastActivityText) (\($0.relative))" } ?? "none"))
                }
                .font(.caption).foregroundStyle(.secondary).lineLimit(1)
            }
        }
        .padding(.vertical, 4)
    }
}

struct BulkLocationSheet: View {
    @EnvironmentObject var app: AppState
    @Environment(\.dismiss) private var dismiss
    var deviceIDs: [Int]

    var body: some View {
        NavigationStack {
            List(LocationConfig.presets, id: \.city) { preset in
                Button {
                    Task {
                        for id in deviceIDs {
                            guard var c = app.config(id) else { continue }
                            c.location = preset
                            c.locationEnabled = true
                            await app.updateConfig(c, actor: .user, summary: "Simulated location \(preset.city) (bulk)")
                        }
                        dismiss()
                    }
                } label: {
                    VStack(alignment: .leading) {
                        Text(preset.summary)
                        Text("\(preset.timeZoneID) · \(preset.language)").font(.caption).foregroundStyle(.secondary)
                    }
                }
            }
            .navigationTitle("Simulated location")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar { ToolbarItem(placement: .cancellationAction) { Button("Cancel") { dismiss() } } }
        }
    }
}
