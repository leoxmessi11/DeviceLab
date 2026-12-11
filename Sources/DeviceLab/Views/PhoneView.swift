import SwiftUI

/// The device's linked Android phone: a live picture of its whole screen that you tap and swipe,
/// its Back / Home / Recents keys, an app launcher, a keyboard field, and what the phone reports.
struct PhoneView: View {
    @EnvironmentObject var app: AppState
    @ObservedObject var runtime: DeviceRuntime
    @ObservedObject var phone: PhoneController
    @Environment(\.dismiss) private var dismiss
    @State private var typed = ""
    @State private var link = ""
    @State private var package = ""
    @State private var errorText: String?
    @State private var screenText: [PhoneElement] = []
    @State private var showScreenText = false
    @State private var autoRefresh = true

    static let commonApps: [(String, String)] = [
        ("Chrome", "com.android.chrome"), ("Play Store", "com.android.vending"), ("Settings", "com.android.settings"),
        ("Gmail", "com.google.android.gm"), ("Maps", "com.google.android.apps.maps"), ("YouTube", "com.google.android.youtube"),
        ("Camera", "com.android.camera2"), ("Contacts", "com.android.contacts"),
    ]

    init(runtime: DeviceRuntime) {
        self.runtime = runtime
        self.phone = runtime.phone
    }

    var body: some View {
        NavigationStack {
            ScrollView {
                VStack(spacing: 12) {
                    if runtime.config.phone?.isValid != true {
                        notSetUp
                    } else {
                        statusCard
                        if phone.isConnected { screen; controls; launcher; reports }
                    }
                    if let errorText { Text(errorText).font(.caption).foregroundStyle(Theme.bad) }
                }
                .padding()
            }
            .background(Theme.page)
            .navigationTitle("Phone · Device \(runtime.id)")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) { Button("Done") { dismiss() } }
            }
            .sheet(isPresented: $showScreenText) { screenTextSheet }
            .task(id: phone.isConnected) {
                // Keeps the picture current while this screen is open (things change on a phone by themselves).
                while phone.isConnected && !Task.isCancelled {
                    try? await Task.sleep(nanoseconds: 3_000_000_000)
                    if autoRefresh && !phone.busy { await phone.refreshView() }
                }
            }
        }
    }

    private var notSetUp: some View {
        Card {
            VStack(alignment: .leading, spacing: 8) {
                Label("No Android phone linked", systemImage: "iphone.slash").font(.headline)
                Text("iOS can't run Android apps, and an app can't create real phones inside an iPhone. DeviceLab can instead remote-control a genuine Android phone or Android emulator on your computer through Appium. On it every app works as on a normal phone: install from the Play Store, make accounts, log in.")
                    .font(.callout).foregroundStyle(.secondary)
                Text("Set up your computer with the steps in Docs/DEVICE_HOST.md, then open the device settings (slider button) and fill in \"Android phone with apps\".").font(.callout)
            }
        }
    }

    private var statusCard: some View {
        Card {
            VStack(alignment: .leading, spacing: 8) {
                HStack {
                    Circle().fill(phone.isConnected ? Theme.good : (phone.state == .failed ? Theme.bad : Color.secondary)).frame(width: 10, height: 10)
                    Text(phone.state.rawValue).font(.headline)
                    Spacer()
                    if phone.state == .connecting || phone.busy { ProgressView() }
                    Button(phone.isConnected ? "Disconnect" : "Connect") {
                        Task {
                            errorText = nil
                            if phone.isConnected { await app.disconnectPhone(runtime.id, actor: .user) }
                            else { do { try await app.connectPhone(runtime.id, actor: .user) } catch { errorText = error.localizedDescription } }
                        }
                    }
                    .buttonStyle(.borderedProminent).disabled(phone.state == .connecting)
                }
                Text(runtime.config.phone?.displayText ?? "").font(.caption).foregroundStyle(.secondary)
                if phone.isConnected {
                    Text("\(phone.summary)\(phone.currentApp.isEmpty ? "" : " · in front: \(phone.currentApp)")").font(.caption)
                } else if let error = phone.lastError {
                    Text(error).font(.caption).foregroundStyle(Theme.bad)
                }
            }
        }
    }

    private var screen: some View {
        VStack(spacing: 6) {
            if let image = phone.screenshot {
                Image(uiImage: image)
                    .resizable().scaledToFit()
                    .frame(maxHeight: 560)
                    .overlay {
                        GeometryReader { geometry in
                            Color.clear.contentShape(Rectangle())
                                .gesture(SpatialTapGesture().onEnded { tap in
                                    let x = tap.location.x / max(geometry.size.width, 1), y = tap.location.y / max(geometry.size.height, 1)
                                    run("tap", "at \(Int(x * 100))%, \(Int(y * 100))%") { try await $0.tap(xFraction: x, yFraction: y) }
                                })
                                .simultaneousGesture(DragGesture(minimumDistance: 30).onEnded { drag in
                                    let dx = drag.translation.width, dy = drag.translation.height
                                    let direction: PhoneSession.Direction = abs(dx) > abs(dy) ? (dx < 0 ? .left : .right) : (dy < 0 ? .up : .down)
                                    run("swipe", direction.rawValue) { try await $0.swipe(direction) }
                                })
                        }
                    }
                    .clipShape(RoundedRectangle(cornerRadius: 18))
                    .overlay(RoundedRectangle(cornerRadius: 18).stroke(Color.secondary.opacity(0.3)))
                    .accessibilityLabel("Picture of the phone screen. Tap a spot to tap the phone there, drag to swipe.")
                Text("Tap the picture to tap the phone · drag to swipe").font(.caption).foregroundStyle(.secondary)
            } else {
                ProgressView("Getting the phone's screen…").padding(.vertical, 30)
            }
        }
    }

    private var controls: some View {
        VStack(spacing: 10) {
            HStack {
                Button { run("Back", "") { try await $0.press(.back) } } label: { Image(systemName: "arrowtriangle.backward.fill") }.accessibilityLabel("Back key")
                Spacer()
                Button { run("Home", "") { try await $0.press(.home) } } label: { Image(systemName: "circle") }.accessibilityLabel("Home key")
                Spacer()
                Button { run("Recent apps", "") { try await $0.press(.recents) } } label: { Image(systemName: "square") }.accessibilityLabel("Recent apps key")
                Spacer()
                Button { Task { await phone.refreshView() } } label: { Image(systemName: "arrow.clockwise") }.accessibilityLabel("Refresh the picture")
                Spacer()
                Button { readScreen() } label: { Image(systemName: "text.viewfinder") }.accessibilityLabel("Read the screen's text")
                Spacer()
                Button { Task { do { _ = try await app.screenshotPhone(runtime.id, actor: .user) } catch { errorText = error.localizedDescription } } } label: { Image(systemName: "camera") }
                    .accessibilityLabel("Save screenshot")
            }
            .font(.title3).padding(.horizontal, 8)

            HStack(spacing: 8) {
                TextField("Type with the phone's keyboard", text: $typed)
                    .textInputAutocapitalization(.never).autocorrectionDisabled()
                Button("Send") {
                    let text = typed
                    typed = ""
                    run("type", "\(text.count) characters") { try await $0.type(text) }
                }
                .disabled(typed.isEmpty)
                Button { run("Enter", "") { try await $0.press(.enter) } } label: { Image(systemName: "return") }.accessibilityLabel("Enter key")
            }
            .padding(.horizontal, 12).padding(.vertical, 9)
            .background(Theme.card, in: RoundedRectangle(cornerRadius: 11))

            HStack(spacing: 8) {
                TextField("Open a web address or app link", text: $link)
                    .keyboardType(.URL).textInputAutocapitalization(.never).autocorrectionDisabled().submitLabel(.go)
                    .onSubmit(openLink)
                Button(action: openLink) { Image(systemName: "arrow.right.circle.fill") }.accessibilityLabel("Open on the phone")
            }
            .padding(.horizontal, 12).padding(.vertical, 9)
            .background(Theme.card, in: RoundedRectangle(cornerRadius: 11))
            Toggle("Refresh the picture every 3 seconds", isOn: $autoRefresh).font(.caption)
        }
        .disabled(phone.busy)
    }

    private var launcher: some View {
        Card {
            VStack(alignment: .leading, spacing: 8) {
                Text("Apps").font(.headline)
                LazyVGrid(columns: [GridItem(.adaptive(minimum: 92))], spacing: 8) {
                    ForEach(Self.commonApps, id: \.1) { entry in
                        let id = entry.1
                        Button(entry.0) { run("open app", id) { try await $0.openApp(id) } }
                            .buttonStyle(.bordered).font(.caption)
                    }
                }
                HStack {
                    TextField("App name, e.g. com.whatsapp", text: $package)
                        .textInputAutocapitalization(.never).autocorrectionDisabled()
                    Button("Open") { let id = package.trimmingCharacters(in: .whitespaces); run("open app", id) { try await $0.openApp(id) } }
                        .disabled(package.isEmpty)
                    Button("Close") { let id = package.trimmingCharacters(in: .whitespaces); run("close app", id) { try await $0.closeApp(id) } }
                        .disabled(package.isEmpty)
                }
                .font(.callout)
                Text("Apps are installed on the phone itself, from its Play Store, as on any phone.").font(.caption2).foregroundStyle(.secondary)
            }
        }
    }

    private var reports: some View {
        Card {
            VStack(alignment: .leading, spacing: 6) {
                Text("What this phone reports").font(.headline)
                ForEach(Array(phone.infoLines.enumerated()), id: \.offset) { entry in
                    LabeledContent(entry.element.0, value: entry.element.1).font(.caption)
                }
                ForEach(phone.applied, id: \.self) { Label($0, systemImage: "checkmark.circle").font(.caption2).foregroundStyle(Theme.good) }
                ForEach(phone.notApplied, id: \.self) { Label($0, systemImage: "info.circle").font(.caption2).foregroundStyle(.secondary) }
                Text("Apps and websites on this phone see this genuine phone: its model, Android version, its own network and IP address, and its own sensors. Only the language and GPS position come from this device's profile, when that is switched on.")
                    .font(.caption2).foregroundStyle(.secondary)
            }
        }
    }

    private var screenTextSheet: some View {
        NavigationStack {
            List(Array(screenText.enumerated()), id: \.offset) { entry in
                let item = entry.element
                Button {
                    showScreenText = false
                    run("tap", "\"\(item.shownText)\"") { try await $0.tap(xFraction: item.x, yFraction: item.y) }
                } label: {
                    VStack(alignment: .leading) {
                        Text(item.shownText.isEmpty ? "(button without text)" : item.shownText)
                        Text("\(item.className.split(separator: ".").last.map(String.init) ?? "")\(item.clickable ? " · tappable" : "")").font(.caption2).foregroundStyle(.secondary)
                    }
                }
            }
            .navigationTitle("On the phone's screen")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar { ToolbarItem(placement: .cancellationAction) { Button("Done") { showScreenText = false } } }
        }
    }

    private func readScreen() {
        Task {
            errorText = nil
            do {
                screenText = try await app.phoneAction(runtime.id, actor: .user, "read screen", "") { try await $0.elements() }
                showScreenText = true
            } catch { errorText = error.localizedDescription }
        }
    }

    private func openLink() {
        let text = link.trimmingCharacters(in: .whitespaces)
        guard let url = BrowserTab.normalize(text) else { errorText = "That is not a web address."; return }
        Task {
            errorText = nil
            do { try await app.openLinkOnPhone(runtime.id, url: url, actor: .user) } catch { errorText = error.localizedDescription }
        }
    }

    private func run(_ name: String, _ detail: String, _ work: @escaping (PhoneController) async throws -> Void) {
        Task {
            errorText = nil
            do { try await app.phoneAction(runtime.id, actor: .user, name, detail, work) } catch { errorText = error.localizedDescription }
        }
    }
}
