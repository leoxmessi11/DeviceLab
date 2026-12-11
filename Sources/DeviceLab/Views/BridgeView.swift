import SwiftUI

/// Phones plugged into the user's own computer, found through the DeviceLab Bridge that runs there.
/// Every phone is shown as what it reports itself to be; a virtual phone is always called virtual.
struct BridgeView: View {
    @EnvironmentObject private var app: AppState
    @Environment(\.dismiss) private var dismiss
    @State private var link = BridgeLink()
    @State private var picture: UIImage?
    @State private var pictureTitle = ""

    var body: some View {
        NavigationStack {
            Form {
                Section {
                    TextField("Address, e.g. http://192.168.1.20:7070", text: $link.address)
                        .textInputAutocapitalization(.never).autocorrectionDisabled().keyboardType(.URL)
                    SecureField("Key (the bridge shows it with --print-key)", text: $link.key)
                    if link.isEncrypted {
                        TextField("Certificate check (the bridge prints it)", text: $link.certificatePin, axis: .vertical)
                            .textInputAutocapitalization(.never).autocorrectionDisabled().font(.footnote.monospaced())
                    }
                    if let problem = link.transportProblem ?? link.pinProblem {
                        Label(problem, systemImage: "exclamationmark.triangle.fill").font(.footnote).foregroundStyle(Theme.warn)
                    }
                    Button(app.bridgeBusy ? "Asking the bridge…" : "Find phones") {
                        app.data.settings.bridge = link
                        Task { await app.refreshBridge(actor: .user) }
                    }
                    .disabled(app.bridgeBusy || link.address.isEmpty || link.key.isEmpty)
                    if !app.bridgeStatus.isEmpty {
                        Text(app.bridgeStatus).font(.footnote).foregroundStyle(.secondary)
                    }
                } header: {
                    Text("Bridge on your computer")
                } footer: {
                    Text("Start devicelab_bridge.py on the computer the phones are plugged into (see Docs/DEVICE_HOST.md). The key is stored encrypted on this iPhone and is sent only to that computer. Without https, others on the same network could read what passes.")
                }

                if !app.bridgeDevices.isEmpty {
                    Section("Found on that computer") {
                        ForEach(app.bridgeDevices) { device in
                            BridgeDeviceRow(device: device) { target in
                                Task {
                                    do {
                                        try await app.linkBridgeDevice(device, to: target, actor: .user)
                                        app.banner = "Linked to device \(target). Connect it from the device's Real browser tab."
                                    } catch { app.banner = error.localizedDescription }
                                }
                            } showScreen: {
                                Task {
                                    do {
                                        picture = UIImage(data: try await app.bridgeScreenshot(device))
                                        pictureTitle = device.title
                                    } catch { app.banner = error.localizedDescription }
                                }
                            }
                        }
                    }
                }
                if !app.bridgeGone.isEmpty {
                    Section("No longer connected") {
                        ForEach(app.bridgeGone, id: \.self) { serial in
                            Label("\(serial): plug it in again, then tap Find phones.", systemImage: "cable.connector.slash").font(.footnote)
                        }
                    }
                }
                if let picture {
                    Section("Screen of \(pictureTitle)") {
                        Image(uiImage: picture).resizable().scaledToFit().frame(maxHeight: 420).frame(maxWidth: .infinity)
                    }
                }
            }
            .navigationTitle("Phones on my computer")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar { ToolbarItem(placement: .confirmationAction) { Button("Done") { dismiss() } } }
            .onAppear { link = app.data.settings.bridge ?? BridgeLink() }
        }
    }
}

private struct BridgeDeviceRow: View {
    var device: BridgeDevice
    var link: (Int) -> Void
    var showScreen: () -> Void

    var body: some View {
        VStack(alignment: .leading, spacing: 6) {
            HStack {
                Image(systemName: device.isPhysical ? "iphone" : "square.dashed")
                Text(device.title).font(.subheadline.weight(.semibold))
                Spacer()
                Text(device.state).font(.caption.weight(.semibold)).foregroundStyle(device.isOnline ? Theme.good : Theme.warn)
            }
            Text("\(device.kindText) · \(device.id)").font(.caption).foregroundStyle(.secondary)
            if !device.note.isEmpty { Text(device.note).font(.caption2).foregroundStyle(.secondary) }
            if !device.advice.isEmpty { Label(device.advice, systemImage: "hand.point.right").font(.caption).foregroundStyle(Theme.warn) }
            if !device.driverNote.isEmpty { Text(device.driverNote).font(.caption2).foregroundStyle(Theme.warn) }
            if device.isOnline {
                HStack {
                    Menu(device.matchesDevice.map { "Use as device \($0)…" } ?? "Use as device…") {
                        ForEach(1...5, id: \.self) { number in
                            Button(number == device.matchesDevice ? "Device \(number) (same model code)" : "Device \(number)") { link(number) }
                        }
                    }
                    Spacer()
                    if device.platform == "android" || device.kind == "simulator" {
                        Button("Show its screen", action: showScreen)
                    }
                }
                .font(.callout).buttonStyle(.borderless)
            }
        }
        .padding(.vertical, 2)
    }
}
