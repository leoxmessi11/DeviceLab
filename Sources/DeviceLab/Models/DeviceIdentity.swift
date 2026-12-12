import Foundation

// Device Identity Simulation and Compatibility Testing Mode.
//
// No screen code and no WebKit in this file: it only decides WHERE a device profile may be simulated and
// SAYS, property by property, what is simulated, what stays this iPhone's real value, and what needs a
// real Android browser engine. The built-in browser, the reports and Claude all read the same plan.

/// Where device identity simulation is allowed: websites the user authorized (owns or may test) and
/// controlled test addresses on the user's own machines. Everywhere else a device shows the page with
/// this iPhone's own WebKit identity (plus the DeviceLab test tag) and simulates nothing.
enum IdentityScope {
    /// A test address on the user's own computer or own network: localhost, *.localhost, *.test, *.local,
    /// loopback, private IPv4 ranges (10.x, 172.16–31.x, 192.168.x), link-local, and private IPv6.
    static func isControlledTestHost(_ rawHost: String) -> Bool {
        let host = rawHost.lowercased().trimmingCharacters(in: CharacterSet(charactersIn: "[]"))
        if host.isEmpty { return false }
        if host == "localhost" || host.hasSuffix(".localhost") || host.hasSuffix(".test") || host.hasSuffix(".local") { return true }
        let parts = host.split(separator: ".", omittingEmptySubsequences: false)
        if parts.count == 4, let a = Int(parts[0]), let b = Int(parts[1]), Int(parts[2]) != nil, Int(parts[3]) != nil,
           parts.allSatisfy({ !$0.isEmpty && $0.count <= 3 && (Int($0) ?? 256) <= 255 }) {
            return a == 127 || a == 10 || (a == 172 && (16...31).contains(b)) || (a == 192 && b == 168) || (a == 169 && b == 254)
        }
        if host.contains(":") {
            return host == "::1" || host.hasPrefix("fc") || host.hasPrefix("fd") || host.hasPrefix("fe80:")
        }
        return false
    }

    /// True when a device may simulate its profile for this host.
    static func allows(host rawHost: String, authorized: [String]) -> Bool {
        let host = rawHost.lowercased()
        if host.isEmpty { return false }
        if authorized.contains(where: { host == $0 || host.hasSuffix("." + $0) }) { return true }
        return isControlledTestHost(host)
    }

    /// The same rule for a page script (the profile script checks the page's own host before it changes anything).
    /// Kept next to the Swift rule so the two cannot drift apart; the app's tests compare them.
    static let scriptRule = """
    function (host, authorized) {
      host = String(host || '').toLowerCase().replace(/^\\[|\\]$/g, '');
      if (!host) return false;
      for (var i = 0; i < authorized.length; i++) { var d = authorized[i]; if (host === d || host.slice(-(d.length + 1)) === '.' + d) return true; }
      if (host === 'localhost' || /\\.(localhost|test|local)$/.test(host)) return true;
      var m = /^(\\d{1,3})\\.(\\d{1,3})\\.(\\d{1,3})\\.(\\d{1,3})$/.exec(host);
      if (m && +m[1] <= 255 && +m[2] <= 255 && +m[3] <= 255 && +m[4] <= 255) {
        var a = +m[1], b = +m[2];
        return a === 127 || a === 10 || (a === 172 && b >= 16 && b <= 31) || (a === 192 && b === 168) || (a === 169 && b === 254);
      }
      if (host.indexOf(':') >= 0) return host === '::1' || host.indexOf('fc') === 0 || host.indexOf('fd') === 0 || host.indexOf('fe80:') === 0;
      return false;
    }
    """

    static let explanation = "Device identity simulation works only on websites on your authorized-domains list (sites you own or have permission to test) and on test addresses of your own computer or network (localhost, .test, .local, 192.168.x and the like). On every other website the device shows the page with this iPhone's own WebKit identity and the DeviceLab test tag, and simulates nothing."
}

/// How one property of a device profile reaches a website.
enum IdentityClass: String, CaseIterable {
    /// DeviceLab sets it, and a page reads the profile's value. Always labelled as simulated.
    case simulated = "Simulated"
    /// Nothing is changed: the page reads the real value of the machine it runs on.
    case real = "Real value (not simulated)"
    /// It cannot be set in WebKit on iOS without faking another browser. DeviceLab does not fake it;
    /// a real Android browser engine provides it.
    case needsAndroidEngine = "Needs a real Android browser engine"
    /// The value is genuine, because a genuine browser or phone provides it.
    case genuine = "Genuine (from the real browser or phone)"
}

struct IdentityProperty: Identifiable, Hashable {
    var id: String { name }
    var name: String
    /// What the device profile says.
    var profileValue: String
    /// What a website receives in this backend.
    var websiteSees: String
    var kind: IdentityClass
    /// How it is done, or why it cannot be done here.
    var how: String

    var json: [String: Any] {
        ["property": name, "profile_value": profileValue, "website_sees": websiteSees, "class": kind.rawValue, "how": how]
    }
}

/// A place where a device's pages can run. The built-in browser is one; the others are genuine browsers
/// and phones the app already drives through WebDriver, Appium and the DeviceLab Bridge. A device profile
/// stays the same when the backend changes, so nothing has to be rewritten to move to real Android.
struct IdentityBackend: Identifiable, Hashable {
    var id: String { kind.rawValue }
    var kind: ExecutionKind
    var title: String
    var engine: String
    /// True when the Android browser engine (Blink) and Android system are genuine.
    var genuineAndroidEngine: Bool
    /// True when the phone itself is physical hardware. Only ever true for a phone that reports itself.
    var physicalHardware: Bool
    /// What the user has to set up to use it.
    var activation: String

    static let all: [IdentityBackend] = [
        IdentityBackend(kind: .emulated, title: "Built-in browser on this iPhone", engine: "Apple WebKit (the only engine Apple allows in iPhone apps)",
                        genuineAndroidEngine: false, physicalHardware: false,
                        activation: "Always available. Nothing to set up."),
        IdentityBackend(kind: .browserWithProfile, title: "Chrome on a computer, in device mode", engine: "Genuine Chrome (Blink) on a computer, with this profile's screen, user agent and client hints set by Chrome's own device mode",
                        genuineAndroidEngine: false, physicalHardware: false,
                        activation: "Device settings → Real browser engine → \"Chrome with this device's profile\", with the address of ChromeDriver on your computer (or of the DeviceLab Bridge)."),
        IdentityBackend(kind: .virtualPhone, title: "Android emulator", engine: "Genuine Chrome for Android (Blink) on a genuine Android system, on Google's emulator (a virtual phone)",
                        genuineAndroidEngine: true, physicalHardware: false,
                        activation: "On your computer: python3 Host/devicelab_bridge.py setup-emulators, then start the bridge. In the app: Bridge → pick the emulator for this device. The emulator reports itself as an emulator (sdk_gphone), not as the profile's phone model."),
        IdentityBackend(kind: .physicalPhone, title: "Physical Android phone", engine: "The phone's own Chrome (Blink) on its own Android system and hardware",
                        genuineAndroidEngine: true, physicalHardware: true,
                        activation: "Plug the phone into your computer by USB, switch on USB debugging, start the DeviceLab Bridge, then in the app: Bridge → pick the phone for this device. Everything a website sees is then the phone's own; DeviceLab adds only its test tag."),
        IdentityBackend(kind: .simulatorSafari, title: "Safari on Apple's iOS Simulator", engine: "Genuine Safari (WebKit) on a virtual iPhone on a Mac",
                        genuineAndroidEngine: false, physicalHardware: false,
                        activation: "On a Mac with Xcode: start the DeviceLab Bridge, then in the app: Bridge → pick the simulator."),
        IdentityBackend(kind: .physicalIPhone, title: "Physical iPhone or iPad", engine: "The device's own Safari (WebKit)",
                        genuineAndroidEngine: false, physicalHardware: true,
                        activation: "Connect the iPhone to a Mac, switch on Remote Automation in Safari's settings, start the DeviceLab Bridge on the Mac, then pick the phone under Bridge."),
    ]

    static func of(_ kind: ExecutionKind) -> IdentityBackend {
        all.first { $0.kind == kind } ?? IdentityBackend(kind: kind, title: "Genuine browser", engine: kind.rawValue, genuineAndroidEngine: kind == .androidUnknown,
                                                           physicalHardware: false, activation: "Device settings → Real browser engine.")
    }
}

/// Everything a device profile contains, sorted by what really happens to each property in one backend.
struct IdentityPlan {
    var deviceID: Int
    var profileName: String
    var backend: IdentityBackend
    /// False when simulation is switched off for the device or not allowed for the page's site.
    var simulationOn: Bool
    /// Why simulation is off (empty when on).
    var offReason: String
    var properties: [IdentityProperty]

    var simulated: [IdentityProperty] { properties.filter { $0.kind == .simulated } }
    var real: [IdentityProperty] { properties.filter { $0.kind == .real } }
    var needsAndroid: [IdentityProperty] { properties.filter { $0.kind == .needsAndroidEngine } }
    var genuine: [IdentityProperty] { properties.filter { $0.kind == .genuine } }

    /// One sentence that can stand under any result. It never calls a simulated device a physical one,
    /// and never calls WebKit Chrome.
    var statement: String {
        switch backend.kind {
        case .emulated:
            return simulationOn
                ? "Simulated device profile \(profileName): the page ran in Apple WebKit on this iPhone, not in Android Chrome and not on the physical phone."
                : "No device simulation: the page ran in Apple WebKit on this iPhone with the iPhone's own identity. \(offReason)"
        case .browserWithProfile:
            return "Genuine Chrome on a computer in device mode for \(profileName): the engine is real Chrome, the phone is simulated. Not the physical phone."
        case .virtualPhone:
            return "Genuine Chrome for Android on an Android emulator (a virtual phone). The engine and system are real Android; the hardware is not the physical \(profileName)."
        case .physicalPhone:
            return "A physical Android phone with its own Chrome, as the phone reports itself. It is the \(profileName) only if the phone's own model says so."
        case .simulatorSafari:
            return "Genuine Safari on Apple's iOS Simulator (a virtual iPhone), not a physical iPhone."
        case .physicalIPhone:
            return "Genuine Safari on a physical iPhone or iPad, as the device reports itself."
        case .browserOwn, .androidUnknown:
            return "A genuine browser with its own identity. DeviceLab adds only its test tag."
        }
    }

    var json: [String: Any] {
        ["device": deviceID, "profile": profileName, "runs_in": backend.title, "engine": backend.engine,
         "genuine_android_engine": backend.genuineAndroidEngine, "physical_hardware": backend.physicalHardware,
         "simulation_on": simulationOn, "simulation_off_because": offReason, "statement": statement,
         "simulated": simulated.map(\.json), "real_values_not_simulated": real.map(\.json),
         "needs_a_real_android_engine": needsAndroid.map(\.json), "genuine": genuine.map(\.json),
         "where_simulation_is_allowed": IdentityScope.explanation,
         "how_to_use_real_android": IdentityBackend.all.filter(\.genuineAndroidEngine).map { ["backend": $0.title, "steps": $0.activation] }]
    }

    /// Plain text for reports.
    var text: String {
        var lines = ["Device \(deviceID) · \(profileName) · runs in: \(backend.title)", statement]
        func block(_ title: String, _ list: [IdentityProperty]) {
            guard !list.isEmpty else { return }
            lines.append("\(title):")
            for p in list { lines.append("  - \(p.name): \(p.websiteSees). \(p.how)") }
        }
        block("Simulated", simulated)
        block("Real values of the machine (not simulated)", real)
        block("Needs a real Android browser engine (not simulated, not faked)", needsAndroid)
        block("Genuine", genuine)
        return lines.joined(separator: "\n")
    }

    // MARK: Building the plan

    /// The plan for the built-in browser (Apple WebKit on this iPhone).
    /// `simulationOn` is false when the device's switch is off or the page's site is outside the allowed scope.
    static func builtIn(_ config: EnvironmentConfig, simulationOn: Bool, offReason: String = "") -> IdentityPlan {
        let spec = config.spec
        let android = spec.platform == .android
        let name = "\(spec.manufacturer) \(spec.model)"
        let vp = config.viewportSize
        var list: [IdentityProperty] = []
        func add(_ name: String, _ profile: String, _ sees: String, _ kind: IdentityClass, _ how: String) {
            list.append(IdentityProperty(name: name, profileValue: profile, websiteSees: sees, kind: kind, how: how))
        }
        let own = "this iPhone's own value"
        if simulationOn {
            add("User agent (header and navigator.userAgent)", config.profileUserAgent, config.effectiveUserAgent, .simulated,
                "Set as the web view's user agent. It always ends with the DeviceLab test tag, which names the device as emulated.")
            add("navigator.platform and navigator.vendor", android ? "Linux armv81 · Google Inc." : "iPhone · Apple Computer, Inc.", android ? "Linux armv81 · Google Inc." : "iPhone · Apple Computer, Inc.", .simulated,
                "Set by a script before the page's own scripts run, so they agree with the user agent.")
            add("Viewport (layout width and height)", spec.viewportText, "\(Int(vp.width)) × \(Int(vp.height)) CSS px", .simulated,
                "The web view is laid out at exactly this size, so the page's responsive layout is the profile's.\(spec.cssViewportEstimated ? " The size is an estimate (screen pixels ÷ pixel ratio)." : "")")
            add("screen.width, screen.height and orientation", "\(Int(vp.width)) × \(Int(vp.height)), \(config.orientation.rawValue.lowercased())", "\(Int(vp.width)) × \(Int(vp.height)), \(config.orientation.rawValue.lowercased())", .simulated,
                "Set by script (screen.width/height/availWidth/availHeight and screen.orientation.type).")
            add("Pixel ratio for scripts (devicePixelRatio, matchMedia)", SignalRows.densityText(spec.devicePixelRatio), SignalRows.densityText(spec.devicePixelRatio), .simulated,
                "Set by script: window.devicePixelRatio and matchMedia() resolution queries answer for the profile.")
            if config.locationEnabled {
                add("Language (navigator.language, Accept-Language of page loads and script requests)", config.location.language, config.location.language, .simulated,
                    "Set by script and added as a header to page loads, links and script requests.")
                add("Time zone (Date and Intl)", config.location.timeZoneID, config.location.timeZoneID, .simulated, "Set by script: dates behave as in that zone.")
                add("Position (navigator.geolocation)", "\(config.location.latitude), \(config.location.longitude)", "\(config.location.latitude), \(config.location.longitude)", .simulated,
                    "Answered by script with the configured test coordinates. Always labelled as a simulated location.")
            }
        } else {
            add("User agent (header and navigator.userAgent)", config.profileUserAgent, "this iPhone's own WebKit user agent, ending with the DeviceLab test tag", .real,
                "Nothing is simulated for this site. Only the test tag is added, so the site's owner can recognise test traffic.")
            add("Screen, pixel ratio, platform, language, time zone", "\(spec.viewportText) at \(SignalRows.densityText(spec.devicePixelRatio))", own, .real,
                "Nothing is simulated for this site. The page is still drawn at the profile's width and height, so you can look at the layout.")
        }
        add("Touch input", "touch screen", "touch screen (this iPhone's real touch events and touch points)", .real,
            "A phone profile is a touch device and so is this iPhone, so nothing is changed: touch and pointer events are WebKit's real ones.")
        add("Pixel density for style sheets (CSS @media resolution)", SignalRows.densityText(spec.devicePixelRatio), own, .real,
            "iOS gives apps no setting for it. Style sheets and image-set() pick images for this iPhone's real screen.")
        add("Language of images, style sheets and form posts", config.locationEnabled ? config.location.language : "-", "the iPhone's own language", .real,
            "WebKit sends these requests itself; an app cannot change their headers.")
        add("Operating system underneath", config.osText, "iOS (this iPhone)", .real,
            "Fonts, emoji, text rendering, form controls, the keyboard and scrolling physics are iOS's. Only the user agent and navigator.platform name the profile's system.")
        add("Graphics chip and drawing (WebGL renderer, canvas output)", android ? "the phone's chip (Adreno, Mali, Immortalis …)" : "Apple GPU", "Apple GPU of this iPhone", .real,
            "Drawing is done by this iPhone's chip. DeviceLab does not alter canvas or WebGL output.")
        add("Processor, memory, battery, sensors", "the phone's own", own, .real, "Not part of the simulation.")
        add("IP address and network", config.proxy.map { "proxy \($0.displayText)" } ?? "the iPhone's own connection", config.proxy.map { _ in "the proxy's address" } ?? "the iPhone's own IP address", .real,
            "A device profile does not change the network. An optional proxy route is a separate, visible setting.")
        if android {
            add("Browser engine (Blink and V8)", config.browser == .samsungInternet ? "Samsung Internet (Blink)" : "Chrome for Android (Blink)", "Apple WebKit (JavaScriptCore)", .needsAndroidEngine,
                "Apple requires every iPhone app to use WebKit. CSS and JavaScript features, bugs and performance are WebKit's. A page can measure this, and DeviceLab does not hide it.")
            add("Chrome-only objects and features (window.chrome, navigator.userAgentData, WebUSB, Web Bluetooth …)", "present in Chrome", "absent", .needsAndroidEngine,
                "DeviceLab does not create imitation Chrome objects in WebKit: that would be a fake engine fingerprint, and code that used them would still fail.")
            add("User-agent client hints (Sec-CH-UA, Sec-CH-UA-Platform, Sec-CH-UA-Model headers)", "\"Android\", mobile, model \(spec.modelCode)", "not sent (WebKit has no client hints)", .needsAndroidEngine,
                "Only a Chromium browser sends them. The Chrome device-mode backend sends the profile's values; a real phone sends its own.")
            add("Connection fingerprint (TLS and HTTP/2 or HTTP/3 handshake)", "Chrome's", "Apple's network stack", .needsAndroidEngine,
                "Made below the browser by the system's network code. No app setting changes it, and DeviceLab does not try to.")
            add("Android system features (intents, Play Services, WebView version, system fonts)", config.osText, "not present on iOS", .needsAndroidEngine,
                "They exist only on Android. Use an Android emulator or a physical phone through the DeviceLab Bridge.")
        } else {
            add("Browser engine", "Safari (WebKit)", "Apple WebKit of this iPhone's iOS version", .real,
                "The same engine family as the profile, but the version is this iPhone's, not the profile's iOS \(config.osVersion).")
        }
        return IdentityPlan(deviceID: config.id, profileName: name, backend: .of(.emulated), simulationOn: simulationOn, offReason: offReason, properties: list)
    }

    /// The plan for a genuine browser or phone (through WebDriver, Appium or the bridge).
    static func remote(_ config: EnvironmentConfig, kind: ExecutionKind, ownUserAgent: String = "") -> IdentityPlan {
        let spec = config.spec
        let name = "\(spec.manufacturer) \(spec.model)"
        var list: [IdentityProperty] = []
        func add(_ name: String, _ profile: String, _ sees: String, _ kind: IdentityClass, _ how: String) {
            list.append(IdentityProperty(name: name, profileValue: profile, websiteSees: sees, kind: kind, how: how))
        }
        switch kind {
        case .emulated:
            return builtIn(config, simulationOn: config.identitySimulationOn)
        case .browserWithProfile:
            add("Browser engine", "Chrome (Blink)", "genuine Chrome (Blink) on a computer", .genuine, "A real Chrome runs the page.")
            add("User agent, client hints, viewport, pixel ratio, touch", "\(spec.viewportText) at \(SignalRows.densityText(spec.devicePixelRatio))", "the profile's values", .simulated,
                "Set by Chrome's own device mode (mobile emulation), with the DeviceLab test tag in the user agent.")
            add("Language, time zone, position", config.locationEnabled ? "\(config.location.language), \(config.location.timeZoneID)" : "-", config.locationEnabled ? "the profile's values" : "the computer's own", config.locationEnabled ? .simulated : .real,
                "Set through Chrome's DevTools commands where the driver allows it; the app lists what was applied when it connects.")
            add("Operating system, graphics chip, fonts", config.osText, "the computer's own", .real, "Chrome runs on the computer, not on Android.")
            add("Android system features", config.osText, "not present on a computer", .needsAndroidEngine, "Use an Android emulator or a physical phone.")
        case .virtualPhone, .androidUnknown:
            add("Browser engine and Android system", "Chrome for Android on \(config.osText)", "genuine Chrome for Android on a genuine Android system", .genuine, "Nothing is simulated in the browser; DeviceLab adds only its test tag to the user agent.")
            add("Phone model and hardware", name, kind == .virtualPhone ? "the emulator's own (sdk_gphone, virtual hardware)" : "what the phone reports", .real,
                "An emulator says it is an emulator. It is never presented as the physical \(name).")
            add("Screen size and pixel ratio", "\(spec.viewportText) at \(SignalRows.densityText(spec.devicePixelRatio))", "the emulator's own screen", .real, "Set the emulator's screen in Android Studio to match if you need the same layout width.")
        case .physicalPhone:
            add("Everything a website sees", name, "the phone's own values", .genuine, "The phone's own Chrome, system and hardware. DeviceLab adds only its test tag to the user agent, and the language, time zone and position of the profile when you ask for them.")
        case .simulatorSafari, .physicalIPhone, .browserOwn:
            add("Browser engine", "Safari (WebKit)", "genuine Safari", .genuine, "Safari's own identity. Safari does not let its driver change the user agent, so no tag can be added; Safari declares automation itself (navigator.webdriver).")
            add("Hardware", name, kind == .physicalIPhone ? "the device's own" : "virtual (a Mac)", kind == .physicalIPhone ? .genuine : .real,
                kind == .physicalIPhone ? "As the device reports itself." : "A simulator or desktop browser is not the physical phone.")
        }
        if !ownUserAgent.isEmpty {
            add("The browser's own user agent", "-", ownUserAgent, .genuine, "Read from the browser before anything was added.")
        }
        return IdentityPlan(deviceID: config.id, profileName: name, backend: .of(kind), simulationOn: kind == .browserWithProfile, offReason: "", properties: list)
    }
}
