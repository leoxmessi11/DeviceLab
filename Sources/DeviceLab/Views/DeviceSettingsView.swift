import SwiftUI

struct DeviceSettingsView: View {
    @EnvironmentObject var app: AppState
    @Environment(\.dismiss) private var dismiss
    @State var config: EnvironmentConfig
    @State private var saving = false
    @State private var confirmClear = false
    @State private var editingProfile = false

    private var timeZones: [String] { TimeZone.knownTimeZoneIdentifiers.sorted() }

    var body: some View {
        NavigationStack {
            Form {
                Section {
                    LabeledContent("Number", value: "\(config.id)")
                    Menu {
                        ForEach(DeviceCatalog.profileLibrary, id: \.self) { spec in
                            Button("\(spec.name) · \(spec.cssViewportWidth)×\(spec.cssViewportHeight)") { config.useProfile(spec) }
                        }
                    } label: {
                        LabeledContent("Phone profile", value: config.spec.name)
                    }
                    LabeledContent("Screen", value: config.spec.resolutionText)
                    LabeledContent("Viewport", value: config.spec.viewportText)
                    LabeledContent("Pixel ratio", value: SignalRows.densityText(config.spec.devicePixelRatio))
                    DisclosureGroup("Change the profile's values", isExpanded: $editingProfile) {
                        TextField("Maker", text: $config.spec.manufacturer).autocorrectionDisabled()
                        TextField("Model", text: $config.spec.model).autocorrectionDisabled()
                        TextField("Model code", text: $config.spec.modelCode).textInputAutocapitalization(.characters).autocorrectionDisabled()
                        Picker("System", selection: Binding(get: { config.spec.platform }, set: { platform in
                            guard platform != config.spec.platform else { return }
                            var spec = config.spec
                            spec.platform = platform
                            config.useProfile(spec)
                        })) {
                            ForEach(DevicePlatform.allCases) { Text($0.rawValue).tag($0) }
                        }
                        number("Viewport width (CSS px)", $config.spec.cssViewportWidth)
                        number("Viewport height (CSS px)", $config.spec.cssViewportHeight)
                        LabeledContent("Pixel ratio") {
                            TextField("3", value: $config.spec.devicePixelRatio, format: .number.precision(.fractionLength(0...4)))
                                .keyboardType(.decimalPad).multilineTextAlignment(.trailing)
                        }
                        number("Screen width (px)", $config.spec.resolutionWidthPx)
                        number("Screen height (px)", $config.spec.resolutionHeightPx)
                    }
                    if let problem = config.spec.problem {
                        Text(problem).font(.caption).foregroundStyle(.red)
                    }
                    TextField("Nickname (optional)", text: $config.nickname)
                    Picker("Orientation", selection: $config.orientation) {
                        ForEach(Orientation.allCases) { Text($0.rawValue).tag($0) }
                    }
                } header: {
                    Text("Device profile")
                } footer: {
                    Text("Pick a ready-made Samsung, vivo, Google Pixel, Xiaomi, OnePlus or iPhone profile, or change the values yourself. A profile describes a phone for simulation. It never turns this device into the physical phone. Android viewports are estimates (screen pixels ÷ pixel ratio).")
                }

                Section {
                    Toggle("Simulate this profile for websites", isOn: Binding(
                        get: { config.identitySimulationOn }, set: { config.identitySimulation = $0 }))
                    NavigationLink("What is simulated and what is not") {
                        DeviceIdentityView(config: config, pageURL: app.runtime(config.id)?.activeTab.flatMap { URL(string: $0.urlText) },
                                           authorized: app.data.authorizedDomains, connected: app.runtime(config.id)?.real.executionKind)
                    }
                } header: {
                    Text("Device identity simulation")
                } footer: {
                    Text(IdentityScope.explanation + " The page always runs in Apple WebKit: it is never reported as Android Chrome.")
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
                    Toggle("Send Global Privacy Control (do not sell or share)", isOn: Binding(
                        get: { config.sendsGPC }, set: { config.globalPrivacyControl = $0 }))
                    TextField("Start page", text: $config.homeURL)
                        .keyboardType(.URL).textInputAutocapitalization(.never).autocorrectionDisabled()
                    VStack(alignment: .leading, spacing: 4) {
                        Text("User agent sent to websites").font(.caption).foregroundStyle(.secondary)
                        Text(config.effectiveUserAgent).font(.caption2.monospaced()).textSelection(.enabled)
                    }
                } header: {
                    Text("Operating system & browser")
                } footer: {
                    Text("The DeviceLab test tag is added to the user agent so site owners can identify test traffic. The only exception is a site whose owner verified it and allows the device's own user agent (Privacy → Authorized domains → owner-approved test mode); test traffic there carries the X-DeviceLab-Test header instead. Global Privacy Control is a privacy request that sites in California, Colorado and other places must honour; it does not hide anything. The built-in browser renders with Apple WebKit on every profile; for a genuine Chrome engine see \"Real browser engine\" below.")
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
                    Text("Changes what web pages read (geolocation, language, time zone) and the language sent with page requests. Your real location is not changed, and results are always labelled as simulated. To change this device's IP address, set a network route below.")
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
                    Toggle("Use a proxy for this device", isOn: Binding(
                        get: { config.proxy != nil },
                        set: { config.proxy = $0 ? (config.proxy ?? DeviceProxy()) : nil }))
                    if config.proxy != nil {
                        Picker("Type", selection: Binding(get: { config.proxy?.kind ?? .http }, set: { config.proxy?.kind = $0 })) {
                            ForEach(DeviceProxy.Kind.allCases) { Text($0.rawValue).tag($0) }
                        }
                        TextField("Server (host name or IP)", text: Binding(get: { config.proxy?.host ?? "" }, set: { config.proxy?.host = $0 }))
                            .textInputAutocapitalization(.never).autocorrectionDisabled().keyboardType(.URL)
                        LabeledContent("Port") {
                            TextField("8080", value: Binding(get: { config.proxy?.port ?? 8080 }, set: { config.proxy?.port = $0 }), format: .number.grouping(.never))
                                .keyboardType(.numberPad).multilineTextAlignment(.trailing)
                        }
                        TextField("User name (optional)", text: Binding(get: { config.proxy?.username ?? "" }, set: { config.proxy?.username = $0 }))
                            .textInputAutocapitalization(.never).autocorrectionDisabled()
                        SecureField("Password (optional)", text: Binding(get: { config.proxy?.password ?? "" }, set: { config.proxy?.password = $0 }))
                        if config.proxy?.isValid == false {
                            Text("Enter a server and a port from 1 to 65535.").font(.caption).foregroundStyle(.red)
                        }
                    }
                } header: {
                    Text("Network route (IP address)")
                } footer: {
                    Text("Off: this device uses the iPhone's own internet connection and IP address. On: only this device's traffic goes through the proxy you enter, so websites see the proxy's IP address. Use only a proxy you own or are allowed to use. The password is stored encrypted on this iPhone and is never sent to Claude.")
                }

                Section {
                    Toggle("Use a real browser for this device", isOn: Binding(
                        get: { config.realEngine != nil },
                        set: { config.realEngine = $0 ? (config.realEngine ?? RealEngine()) : nil }))
                    if config.realEngine != nil {
                        Picker("Kind", selection: Binding(get: { config.realEngine?.kind ?? .chromeProfile }, set: { config.realEngine?.kind = $0 })) {
                            ForEach(RealEngine.Kind.allCases) { Text($0.rawValue).tag($0) }
                        }
                        TextField("WebDriver address (http://computer:9515)", text: Binding(get: { config.realEngine?.hubURL ?? "" }, set: { config.realEngine?.hubURL = $0 }))
                            .textInputAutocapitalization(.never).autocorrectionDisabled().keyboardType(.URL)
                        TextField("User name (optional)", text: Binding(get: { config.realEngine?.username ?? "" }, set: { config.realEngine?.username = $0 }))
                            .textInputAutocapitalization(.never).autocorrectionDisabled()
                        SecureField("Access key (optional)", text: Binding(get: { config.realEngine?.accessKey ?? "" }, set: { config.realEngine?.accessKey = $0 }))
                        if config.realEngine?.kind == .chromeProfile {
                            Toggle("Run Chrome without a window (headless)", isOn: Binding(get: { config.realEngine?.headless ?? true }, set: { config.realEngine?.headless = $0 }))
                            if config.spec.platform == .iOS {
                                Text("This profile is an iPhone with Safari. Chrome is a different engine, so results show Chrome's behaviour at this screen size. For genuine Safari on a real iPhone, choose the custom kind with a real-device service.")
                                    .font(.caption).foregroundStyle(.secondary)
                            }
                        } else {
                            TextField("Capabilities (JSON)", text: Binding(get: { config.realEngine?.customCapabilities ?? "" }, set: { config.realEngine?.customCapabilities = $0 }), axis: .vertical)
                                .font(.caption.monospaced()).textInputAutocapitalization(.never).autocorrectionDisabled().lineLimit(3...10)
                            Button("Fill in an Android phone example (Appium)") {
                                config.realEngine?.customCapabilities = "{\"platformName\": \"Android\", \"browserName\": \"Chrome\", \"appium:automationName\": \"UiAutomator2\", \"appium:deviceName\": \"\(config.spec.manufacturer) \(config.spec.model)\"}"
                            }
                            Button("Fill in an Android phone example (ChromeDriver and a USB cable)") {
                                config.realEngine?.customCapabilities = "{\"browserName\": \"chrome\", \"goog:chromeOptions\": {\"androidPackage\": \"com.android.chrome\"}}"
                            }
                            Button("Fill in an iPhone example (Safari, with safaridriver on a Mac)") {
                                config.realEngine?.customCapabilities = "{\"browserName\": \"safari\", \"platformName\": \"iOS\", \"safari:useSimulator\": false}"
                            }
                            Button("Fill in an iOS Simulator example (Safari, with safaridriver on a Mac)") {
                                config.realEngine?.customCapabilities = "{\"browserName\": \"safari\", \"platformName\": \"iOS\", \"safari:useSimulator\": true}"
                            }
                            Text("Several Android phones on one computer: add \"androidDeviceSerial\": \"<serial from adb devices>\" inside goog:chromeOptions, a different serial for each device. Genuine Safari needs a Mac (Apple's safaridriver only runs there).")
                                .font(.caption).foregroundStyle(.secondary)
                        }
                        if config.realEngine?.isValid == false {
                            Text(config.realEngine?.url == nil ? "Enter an address that starts with http:// or https://, without a user name in it."
                                 : (config.realEngine?.transportProblem ?? "The capabilities must be a JSON object, for example {\"browserName\": \"chrome\"}."))
                                .font(.caption).foregroundStyle(.red)
                        }
                    }
                } header: {
                    Text("Real browser engine")
                } footer: {
                    Text("iOS only allows Apple's WebKit inside apps, so the built-in browser can't be real Chrome or real Android. A real browser runs somewhere else and is remote-controlled with the standard WebDriver protocol: Chrome with ChromeDriver on your computer (free), an Android phone or emulator with ChromeDriver or Appium, or a real-device service. For a computer on your Wi-Fi, type its IP address (numbers like 192.168.1.20, not its name), start ChromeDriver with --allowed-ips, and allow DeviceLab to use the local network when iOS asks. Pages you open in it, and its screenshots, pass through that service. The access key is stored encrypted on this iPhone and is never sent to Claude.")
                }

                Section {
                    Toggle("Link an Android phone with apps", isOn: Binding(
                        get: { config.phone != nil },
                        set: { config.phone = $0 ? (config.phone ?? PhoneLink()) : nil }))
                    if config.phone != nil {
                        TextField("Appium address (http://192.168.1.20:4723)", text: Binding(get: { config.phone?.appiumURL ?? "" }, set: { config.phone?.appiumURL = $0 }))
                            .textInputAutocapitalization(.never).autocorrectionDisabled().keyboardType(.URL)
                        TextField("Phone serial (optional, e.g. emulator-5554)", text: Binding(get: { config.phone?.deviceSerial ?? "" }, set: { config.phone?.deviceSerial = $0 }))
                            .textInputAutocapitalization(.never).autocorrectionDisabled()
                        TextField("User name (optional)", text: Binding(get: { config.phone?.username ?? "" }, set: { config.phone?.username = $0 }))
                            .textInputAutocapitalization(.never).autocorrectionDisabled()
                        SecureField("Access key (optional)", text: Binding(get: { config.phone?.accessKey ?? "" }, set: { config.phone?.accessKey = $0 }))
                        Toggle("Give the phone this device's language and GPS position", isOn: Binding(get: { config.phone?.applyProfile ?? true }, set: { config.phone?.applyProfile = $0 }))
                        if config.phone?.isValid == false {
                            Text(config.phone?.url == nil ? "Enter an address that starts with http:// or https://, without a user name in it."
                                 : (config.phone?.transportProblem ?? "The serial may only contain letters, numbers and - _ . :"))
                                .font(.caption).foregroundStyle(.red)
                        }
                    }
                } header: {
                    Text("Android phone with apps")
                } footer: {
                    Text("A genuine Android phone or Android emulator on your computer, remote-controlled through Appium: any app on it works as on a normal phone (Play Store, sign-ups, logins). Give each device its own phone or emulator by its serial (see `adb devices` on the computer). The phone keeps its own hardware, model and network; this device's language and GPS position are applied on it when the switch is on. Use an emulator or a test phone: Appium installs two helper apps with wide permissions. Its screen pictures pass through your computer. The access key is stored encrypted on this iPhone and is never sent to Claude. Setup steps: Docs/DEVICE_HOST.md.")
                }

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
            && config.spec.problem == nil
            && (config.proxy?.isValid ?? true)
            && (config.realEngine?.isValid ?? true)
            && (config.phone?.isValid ?? true)
    }

    private func number(_ label: String, _ value: Binding<Int>) -> some View {
        LabeledContent(label) {
            TextField(label, value: value, format: .number.grouping(.never))
                .keyboardType(.numberPad).multilineTextAlignment(.trailing)
        }
    }

    private func save() {
        saving = true
        // A number field only hands over what was typed when it loses focus, so end editing first.
        UIApplication.shared.sendAction(#selector(UIResponder.resignFirstResponder), to: nil, from: nil, for: nil)
        Task {
            try? await Task.sleep(nanoseconds: 150_000_000)
            guard isValid else { saving = false; return }
            await app.updateConfig(config, actor: .user, summary: "Settings saved (profile \(config.spec.name), identity simulation \(config.identitySimulationOn ? "on" : "off"), \(config.osText), \(config.browser.rawValue), \(config.network.rawValue), location \(config.locationEnabled ? config.location.city : "off"), route \(config.proxy?.displayText ?? "direct"), real browser \(config.realEngine?.displayText ?? "none"), phone \(config.phone?.displayText ?? "none"))")
            saving = false
            dismiss()
        }
    }
}
