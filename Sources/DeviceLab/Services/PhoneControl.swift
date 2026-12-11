import Foundation
#if canImport(FoundationNetworking)
import FoundationNetworking
#endif

// This file has no screen code in it. The app uses it through `PhoneScreen`, and the Android lab
// check (Tests/AndroidLab) compiles this same file on Linux to run it against Google's Android emulator.

/// One thing on the phone's screen, read from Android's own accessibility tree.
struct PhoneElement {
    var text: String
    var label: String          // content-desc: what a screen reader says
    var resourceID: String
    var className: String
    var clickable: Bool
    /// Centre of the element as a fraction (0...1) of the screen.
    var x: Double
    var y: Double

    /// What a person would read on it.
    var shownText: String { text.isEmpty ? label : text }
}

/// A genuine Android phone or emulator remote-controlled through Appium (UiAutomator2).
/// Real apps run on it; every tap, swipe and key press is a real input event of that phone.
/// Everything it reports comes from the phone itself.
final class PhoneSession {
    let link: PhoneLink
    private let client: WebDriverClient
    /// What the phone reports about itself (model, Android version, language, time zone, network…).
    private(set) var info: [String: Any] = [:]
    /// Settings of the device profile that were applied on the phone.
    private(set) var applied: [String] = []
    /// Settings that were not applied (with the reason).
    private(set) var notApplied: [String] = []
    private var screenSize: (width: Double, height: Double) = (0, 0)

    var sessionID: String? { client.sessionID }

    private init(link: PhoneLink, client: WebDriverClient) {
        self.link = link
        self.client = client
    }

    // MARK: Starting

    static func capabilities(for config: EnvironmentConfig, link: PhoneLink) -> [String: Any] {
        var caps: [String: Any] = [
            "platformName": "Android",
            "appium:automationName": "UiAutomator2",
            // Keep the phone's apps, accounts and data between sessions, like a phone that is simply used again.
            "appium:noReset": true,
            "appium:newCommandTimeout": 900,
            // Apps ask for their own permissions, as on any phone: nothing is granted behind the user's back.
            "appium:autoGrantPermissions": false,
        ]
        if !link.deviceSerial.isEmpty { caps["appium:udid"] = link.deviceSerial }
        if link.applyProfile, config.locationEnabled {
            let parts = config.location.locale.replacingOccurrences(of: "-", with: "_").split(separator: "_")
            if parts.count >= 2 {
                caps["appium:language"] = String(parts[0])
                caps["appium:locale"] = String(parts[1])
            }
        }
        return caps
    }

    /// Connects to the phone and applies the device profile where Android allows it.
    static func start(config: EnvironmentConfig) async throws -> PhoneSession {
        guard let link = config.phone, link.isValid, let hub = link.url else {
            throw LabError("Device \(config.id) has no Android phone set up. Add one in the device settings (Android phone with apps).")
        }
        func fresh() -> PhoneSession {
            PhoneSession(link: link, client: WebDriverClient(base: hub, username: link.username, accessKey: link.accessKey, certificatePin: link.certificatePin ?? ""))
        }
        var session = fresh()
        try await session.client.checkReachable()
        for attempt in 1...2 {
            do {
                try await session.begin(config)
                return session
            } catch {
                await session.client.deleteSession()
                guard attempt < 2, isConnectionProblem(error) else { throw explain(error) }
                session = fresh()
            }
        }
        throw LabError("The phone could not be started.")
    }

    private static func isConnectionProblem(_ error: Error) -> Bool {
        let text = error.localizedDescription.lowercased()
        return ["socket hang up", "econnreset", "econnrefused", "instrumentation process is not running", "not reachable", "disconnected"].contains { text.contains($0) }
    }

    /// Plain-language help for the usual set-up problems.
    private static func explain(_ error: Error) -> Error {
        let text = error.localizedDescription
        let lower = text.lowercased()
        if lower.contains("could not find a connected android device") || lower.contains("device") && lower.contains("not found") || lower.contains("no device") {
            return LabError("Appium answered, but no Android phone or emulator is connected to that computer\(text.isEmpty ? "" : " (\(text.prefix(200)))"). Start the emulator or plug in the phone with USB debugging on, check `adb devices`, then connect again.")
        }
        if lower.contains("could not find a driver") || lower.contains("automationname") {
            return LabError("Appium answered, but its Android driver is missing. On the computer run: appium driver install uiautomator2")
        }
        return error
    }

    private func begin(_ config: EnvironmentConfig) async throws {
        let caps = Self.capabilities(for: config, link: link)
        _ = try await client.newSession(capabilities: caps)
        info = (try? await client.execute("mobile: deviceInfo", args: [[String: Any]()])) as? [String: Any] ?? [:]
        if let language = caps["appium:language"] as? String, let region = caps["appium:locale"] as? String {
            // Checked against what the phone itself reports afterwards, not assumed.
            let reported = (info["locale"] as? String ?? "").replacingOccurrences(of: "-", with: "_")
            if reported.lowercased().hasPrefix("\(language)_\(region)".lowercased()) {
                applied.append("Phone language and region \(language)_\(region) (the phone reports \(reported))")
            } else {
                notApplied.append("Phone language and region: asked for \(language)_\(region), the phone reports \(reported.isEmpty ? "nothing" : reported)")
            }
        }
        try await readScreenSize()
        if link.applyProfile, config.locationEnabled {
            let place = config.location
            do {
                if let on = try? await client.execute("mobile: isGpsEnabled"), !JSONValue.bool(on) {
                    // The position can only be given to apps while the phone's location setting is on.
                    _ = try await client.execute("mobile: toggleGps")
                    applied.append("Turned on the phone's location setting (it was off)")
                }
                try await setLocation(latitude: place.latitude, longitude: place.longitude)
                // Checked by reading the position back from the phone, not assumed.
                let reported = try? await location()
                if let reported, abs(reported.latitude - place.latitude) < 0.01, abs(reported.longitude - place.longitude) < 0.01 {
                    applied.append("GPS position \(place.city) (\(place.latitude), \(place.longitude)), as a test location of this phone (the phone reports \(reported.latitude), \(reported.longitude))")
                } else {
                    notApplied.append("GPS position: \(place.city) was sent, but the phone reports \(reported.map { "\($0.latitude), \($0.longitude)" } ?? "no position yet")")
                }
            } catch {
                notApplied.append("GPS position: the phone did not accept a test location (\(error.localizedDescription.prefix(160))). On a real phone, allow Appium Settings as the mock-location app in Developer options.")
            }
            notApplied.append("Time zone: Android keeps its own setting (\(info["timeZone"] as? String ?? "unknown")). Change it in the phone's Settings → System → Date & time if needed.")
        } else {
            notApplied.append("Location and language: left as the phone's own (profile not applied)")
        }
        notApplied.append("Screen, model and hardware: the phone's own. A real phone is exactly what it is")
        if config.proxy != nil {
            notApplied.append("Network route: the phone uses its own network, not this device's proxy. Set a proxy in the phone's Wi-Fi settings if needed")
        }
    }

    func end() async { await client.deleteSession() }

    // MARK: What the phone reports

    /// Physical phone or emulator, from its adb serial and the model it reports.
    var executionKind: ExecutionKind {
        ExecutionKind.phone(serial: link.deviceSerial, model: [info["model"] as? String, info["brand"] as? String].compactMap { $0 }.joined(separator: " "))
    }

    /// Readable lines of what the phone reports about itself.
    var infoLines: [(String, String)] {
        func text(_ key: String) -> String? {
            guard let value = info[key] else { return nil }
            if let s = value as? String { return s.isEmpty ? nil : s }
            if let n = value as? NSNumber { return n.stringValue }
            return "\(value)"
        }
        var lines: [(String, String)] = []
        let maker = [text("manufacturer"), text("model")].compactMap { $0 }.joined(separator: " ")
        if !maker.isEmpty { lines.append(("Phone", maker)) }
        lines.append(("Kind", executionKind.rawValue))
        if let version = text("platformVersion") { lines.append(("Android", version + (text("apiVersion").map { " (API \($0))" } ?? ""))) }
        if let brand = text("brand") { lines.append(("Brand", brand)) }
        if let size = text("realDisplaySize") { lines.append(("Screen", size + (text("displayDensity").map { " at \($0) dpi" } ?? ""))) }
        if let locale = text("locale") { lines.append(("Language and region", locale)) }
        if let zone = text("timeZone") { lines.append(("Time zone", zone)) }
        if let carrier = text("carrierName") { lines.append(("Mobile network", carrier)) }
        if let networks = info["networks"] as? [Any] {
            let names = networks.compactMap { ($0 as? [String: Any]).flatMap { ($0["typeName"] as? String) ?? ($0["extraInfo"] as? String) } }
            if !names.isEmpty { lines.append(("Connections", Array(Set(names)).sorted().joined(separator: ", "))) }
        }
        if let battery = info["batteryInfo"] as? [String: Any], let level = JSONValue.double(battery["level"]) {
            lines.append(("Battery", "\(Int((level <= 1 ? level * 100 : level).rounded())) %"))
        }
        return lines
    }

    // MARK: Screen

    private func readScreenSize() async throws {
        let rect = try await client.sessionCall("GET", "/window/rect") as? [String: Any] ?? [:]
        let width = JSONValue.double(rect["width"]) ?? 0, height = JSONValue.double(rect["height"]) ?? 0
        guard width > 0, height > 0 else { throw LabError("The phone did not report its screen size.", recoverable: true) }
        screenSize = (width, height)
    }

    func screenshotPNG() async throws -> Data { try await client.screenshot() }

    private func point(_ xFraction: Double, _ yFraction: Double) async throws -> (Int, Int) {
        if screenSize.width <= 0 { try await readScreenSize() }
        let x = Int(max(0, min(screenSize.width - 1, screenSize.width * xFraction)))
        let y = Int(max(0, min(screenSize.height - 1, screenSize.height * yFraction)))
        return (x, y)
    }

    /// A real tap of the phone's touch screen at a position given as a fraction (0...1) of the screen.
    func tap(xFraction: Double, yFraction: Double, hold milliseconds: Int = 80) async throws {
        let (x, y) = try await point(xFraction, yFraction)
        try await client.performActions([["type": "pointer", "id": "finger1", "parameters": ["pointerType": "touch"],
            "actions": [["type": "pointerMove", "duration": 0, "x": x, "y": y] as [String: Any],
                        ["type": "pointerDown", "button": 0], ["type": "pause", "duration": milliseconds],
                        ["type": "pointerUp", "button": 0]]] as [String: Any]])
    }

    enum Direction: String, CaseIterable { case up, down, left, right }

    /// A finger swipe. "up" moves the content up (scrolls down the page), as on a phone.
    func swipe(_ direction: Direction) async throws {
        let (from, to): ((Double, Double), (Double, Double)) = {
            switch direction {
            case .up: return ((0.5, 0.72), (0.5, 0.28))
            case .down: return ((0.5, 0.28), (0.5, 0.72))
            case .left: return ((0.82, 0.5), (0.18, 0.5))
            case .right: return ((0.18, 0.5), (0.82, 0.5))
            }
        }()
        let start = try await point(from.0, from.1), end = try await point(to.0, to.1)
        try await client.performActions([["type": "pointer", "id": "finger1", "parameters": ["pointerType": "touch"],
            "actions": [["type": "pointerMove", "duration": 0, "x": start.0, "y": start.1] as [String: Any],
                        ["type": "pointerDown", "button": 0], ["type": "pause", "duration": 60],
                        ["type": "pointerMove", "duration": 350, "x": end.0, "y": end.1],
                        ["type": "pointerUp", "button": 0]]] as [String: Any]])
    }

    /// Types text with the phone's keyboard into the field that has the focus.
    func type(_ text: String) async throws {
        var keys: [[String: Any]] = []
        for character in text {
            keys.append(["type": "keyDown", "value": String(character)])
            keys.append(["type": "keyUp", "value": String(character)])
        }
        try await client.performActions([["type": "key", "id": "keyboard1", "actions": keys]])
    }

    enum Key: String, CaseIterable {
        case back, home, recents, enter
        /// Android key codes.
        var code: Int {
            switch self {
            case .back: return 4
            case .home: return 3
            case .recents: return 187
            case .enter: return 66
            }
        }
    }

    /// The phone's own navigation keys.
    func press(_ key: Key) async throws {
        _ = try await client.execute("mobile: pressKey", args: [["keycode": key.code]])
    }

    // MARK: Apps

    /// Opens an installed app by its package name, e.g. com.android.chrome.
    func openApp(_ package: String) async throws {
        try Self.checkPackage(package)
        let installed = (try? await client.execute("mobile: isAppInstalled", args: [["appId": package]])).map { JSONValue.bool($0) } ?? true
        guard installed else { throw LabError("\(package) is not installed on this phone. Install it from the Play Store on the phone, or with: adb install app.apk") }
        _ = try await client.execute("mobile: activateApp", args: [["appId": package]])
    }

    /// Closes an app (like swiping it away).
    func closeApp(_ package: String) async throws {
        try Self.checkPackage(package)
        _ = try await client.execute("mobile: terminateApp", args: [["appId": package]])
    }

    func isInstalled(_ package: String) async throws -> Bool {
        try Self.checkPackage(package)
        return JSONValue.bool(try await client.execute("mobile: isAppInstalled", args: [["appId": package]]))
    }

    /// The app that is in front right now.
    func currentApp() async throws -> String {
        (try await client.execute("mobile: getCurrentPackage")) as? String ?? ""
    }

    /// Opens a web address the way Android does (in the phone's default browser, or the app that handles it).
    func openLink(_ url: URL) async throws {
        try await client.navigate(url, timeout: 60)
    }

    static func checkPackage(_ package: String) throws {
        let ok = !package.isEmpty && package.count < 200 && package.contains(".")
            && package.allSatisfy { $0.isLetter || $0.isNumber || $0 == "." || $0 == "_" }
        guard ok else { throw LabError("\"\(package.prefix(80))\" is not an Android app name. App names look like com.android.chrome.") }
    }

    // MARK: Reading the screen

    /// Everything readable on the screen (texts, labels, buttons), from Android's accessibility tree.
    func elements() async throws -> [PhoneElement] {
        if screenSize.width <= 0 { try await readScreenSize() }
        let source = (try await client.sessionCall("GET", "/source")) as? String ?? ""
        return Self.parse(source: source, width: screenSize.width, height: screenSize.height)
    }

    static func parse(source: String, width: Double, height: Double) -> [PhoneElement] {
        guard width > 0, height > 0,
              let tag = try? NSRegularExpression(pattern: "<([A-Za-z][A-Za-z0-9_.$]*)\\s([^<>]*?)/?>"),
              let attribute = try? NSRegularExpression(pattern: "([A-Za-z][A-Za-z0-9_-]*)=\"([^\"]*)\""),
              let bounds = try? NSRegularExpression(pattern: "\\[(-?\\d+),(-?\\d+)\\]\\[(-?\\d+),(-?\\d+)\\]") else { return [] }
        func unescape(_ s: String) -> String {
            s.replacingOccurrences(of: "&lt;", with: "<").replacingOccurrences(of: "&gt;", with: ">")
                .replacingOccurrences(of: "&quot;", with: "\"").replacingOccurrences(of: "&apos;", with: "'")
                .replacingOccurrences(of: "&#10;", with: "\n").replacingOccurrences(of: "&amp;", with: "&")
        }
        let ns = NSString(string: source)
        var found: [PhoneElement] = []
        for match in tag.matches(in: source, range: NSRange(location: 0, length: ns.length)) {
            let className = ns.substring(with: match.range(at: 1))
            let bodyText = ns.substring(with: match.range(at: 2))
            let body = NSString(string: bodyText)
            var values: [String: String] = [:]
            for a in attribute.matches(in: bodyText, range: NSRange(location: 0, length: body.length)) {
                values[body.substring(with: a.range(at: 1))] = unescape(body.substring(with: a.range(at: 2)))
            }
            let text = values["text"] ?? "", label = values["content-desc"] ?? ""
            let clickable = values["clickable"] == "true"
            guard !text.isEmpty || !label.isEmpty || clickable, values["displayed"] != "false",
                  let b = values["bounds"], let m = bounds.firstMatch(in: b, range: NSRange(location: 0, length: NSString(string: b).length)) else { continue }
            let n = (1...4).map { Double(NSString(string: b).substring(with: m.range(at: $0))) ?? 0 }
            guard n[2] > n[0], n[3] > n[1] else { continue }
            found.append(PhoneElement(text: text, label: label, resourceID: values["resource-id"] ?? "", className: className,
                                      clickable: clickable, x: min(1, max(0, (n[0] + n[2]) / 2 / width)), y: min(1, max(0, (n[1] + n[3]) / 2 / height))))
        }
        return found
    }

    /// Taps the first thing on screen whose text or label matches (exactly, else contains), ignoring case.
    @discardableResult
    func tap(text wanted: String) async throws -> PhoneElement {
        let needle = wanted.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        guard !needle.isEmpty else { throw LabError("Say which text to tap.") }
        let all = try await elements()
        let hit = all.first { $0.shownText.lowercased() == needle } ?? all.first { $0.shownText.lowercased().contains(needle) }
        guard let hit else {
            let shown = all.map(\.shownText).filter { !$0.isEmpty }.prefix(25).joined(separator: " · ")
            throw LabError("Nothing on the phone's screen says \"\(wanted.prefix(80))\". On screen now: \(shown.isEmpty ? "no readable text" : shown)")
        }
        try await tap(xFraction: hit.x, yFraction: hit.y)
        return hit
    }

    // MARK: Location

    /// Gives the phone a test GPS position (an emulator's GPS, or Android's mock location on a real phone).
    func setLocation(latitude: Double, longitude: Double) async throws {
        _ = try await client.execute("mobile: setGeolocation", args: [["latitude": latitude, "longitude": longitude]])
    }

    /// The position the phone reports. Appium's helper app on the phone needs a few seconds after it starts
    /// before it has a position to report, so this asks again for up to `seconds`.
    func location(waitingUpTo seconds: Double = 30) async throws -> (latitude: Double, longitude: Double)? {
        let deadline = Date().addingTimeInterval(seconds)
        var lastError: Error?
        repeat {
            _ = try? await client.execute("mobile: refreshGpsCache", args: [["timeoutMs": 5000]])
            do {
                let value = try await client.execute("mobile: getGeolocation") as? [String: Any] ?? [:]
                if let lat = JSONValue.double(value["latitude"]), let lon = JSONValue.double(value["longitude"]),
                   abs(lat) > 0.0001 || abs(lon) > 0.0001 {
                    return (lat, lon)
                }
            } catch {
                lastError = error
            }
            try? await Task.sleep(nanoseconds: 2_000_000_000)
        } while Date() < deadline
        if let lastError { throw lastError }
        return nil
    }
}
