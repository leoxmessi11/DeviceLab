import SwiftUI

struct DeviceSettingsView: View {
    @EnvironmentObject var app: AppState
    @Environment(\.dismiss) private var dismiss
    @State var config: EnvironmentConfig
    @State private var saving = false
    @State private var confirmClear = false

    private var timeZones: [String] { TimeZone.knownTimeZoneIdentifiers.sorted() }

    var body: some View {
        NavigationStack {
            Form {
                Section("Device") {
                    LabeledContent("Number", value: "\(config.id)")
                    LabeledContent("Model", value: "\(config.spec.manufacturer) \(config.spec.model)")
                    LabeledContent("Screen", value: config.spec.resolutionText)
                    LabeledContent("Viewport", value: config.spec.viewportText)
                    TextField("Nickname (optional)", text: $config.nickname)
                    Picker("Orientation", selection: $config.orientation) {
                        ForEach(Orientation.allCases) { Text($0.rawValue).tag($0) }
                    }
                }

                Section {
                    TextField("OS version", text: $config.osVersion)
                        .keyboardType(.numbersAndPunctuation)
                    Picker("Browser", selection: $config.browser) {
                        ForEach(DeviceCatalog.browsers(for: config.spec.platform)) { Text($0.rawValue).tag($0) }
                    }
                    if config.browser == .custom {
                        TextField("Custom user agent", text: $config.customUserAgent, axis: .vertical)
                            .font(.caption.monospaced())
                            .textInputAutocapitalization(.never)
                            .autocorrectionDisabled()
                    }
                    Toggle("JavaScript", isOn: $config.javaScriptEnabled)
                    TextField("Start page", text: $config.homeURL)
                        .keyboardType(.URL).textInputAutocapitalization(.never).autocorrectionDisabled()
                    VStack(alignment: .leading, spacing: 4) {
                        Text("User agent sent to websites").font(.caption).foregroundStyle(.secondary)
                        Text(config.effectiveUserAgent).font(.caption2.monospaced()).textSelection(.enabled)
                    }
                } header: {
                    Text("Operating system & browser")
                } footer: {
                    Text("The DeviceLab test tag is always added to the user agent so site owners can identify test traffic. Pages render with Apple WebKit on every profile.")
                }

                Section {
                    Toggle("Simulate a location", isOn: $config.locationEnabled)
                    if config.locationEnabled {
                        Menu("Use a preset city") {
                            ForEach(LocationConfig.presets, id: \.city) { preset in
                                Button(preset.summary) { config.location = preset }
                            }
                        }
                        TextField("Country", text: $config.location.country)
                        TextField("Region", text: $config.location.region)
                        TextField("City", text: $config.location.city)
                        Picker("Time zone", selection: $config.location.timeZoneID) {
                            ForEach(timeZones, id: \.self) { Text($0).tag($0) }
                        }
                        .pickerStyle(.navigationLink)
                        TextField("Language (e.g. en-GB)", text: $config.location.language)
                            .textInputAutocapitalization(.never).autocorrectionDisabled()
                        TextField("Locale (e.g. en_GB)", text: $config.location.locale)
                            .textInputAutocapitalization(.never).autocorrectionDisabled()
                        LabeledContent("Latitude") {
                            TextField("Latitude", value: $config.location.latitude, format: .number.precision(.fractionLength(0...6)))
                                .keyboardType(.numbersAndPunctuation).multilineTextAlignment(.trailing)
                        }
                        LabeledContent("Longitude") {
                            TextField("Longitude", value: $config.location.longitude, format: .number.precision(.fractionLength(0...6)))
                                .keyboardType(.numbersAndPunctuation).multilineTextAlignment(.trailing)
                        }
                    }
                } header: {
                    Text("Simulated location")
                } footer: {
                    Text("Changes only what web pages read through JavaScript (geolocation, language, time zone). Your real location, IP address and network are not changed, and results are always labelled as simulated.")
                }

                Section {
                    Picker("Network profile", selection: $config.network) {
                        ForEach(NetworkProfile.allCases) { Text($0.rawValue).tag($0) }
                    }
                    Text(config.network.explanation).font(.caption).foregroundStyle(.secondary)
                    Picker("Testing profile", selection: $config.testingProfile) {
                        ForEach(TestingProfile.allCases) { Text($0.rawValue).tag($0) }
                    }
                    Text("Load timeout \(Int(config.testingProfile.loadTimeout)) s · checks \(config.testingProfile.linksToCheck) links")
                        .font(.caption).foregroundStyle(.secondary)
                } header: { Text("Network & testing") }

                Section {
                    Button("Delete this device's website data", role: .destructive) { confirmClear = true }
                } footer: {
                    Text("Deletes this device's cookies, local storage, IndexedDB and cache. Other devices are not affected.")
                }
            }
            .navigationTitle("Device \(config.id) settings")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) { Button("Cancel") { dismiss() } }
                ToolbarItem(placement: .confirmationAction) {
                    Button(saving ? "Saving…" : "Save") { save() }.disabled(saving || !isValid)
                }
            }
            .confirmationDialog("Delete website data for device \(config.id)?", isPresented: $confirmClear, titleVisibility: .visible) {
                Button("Delete", role: .destructive) { Task { await app.clearWebsiteData(config.id, actor: .user) } }
            }
        }
    }

    private var isValid: Bool {
        (-90...90).contains(config.location.latitude) && (-180...180).contains(config.location.longitude)
            && !config.osVersion.trimmingCharacters(in: .whitespaces).isEmpty
    }

    private func save() {
        saving = true
        Task {
            await app.updateConfig(config, actor: .user, summary: "Settings saved (\(config.osText), \(config.browser.rawValue), \(config.network.rawValue), location \(config.locationEnabled ? config.location.city : "off"))")
            saving = false
            dismiss()
        }
    }
}
