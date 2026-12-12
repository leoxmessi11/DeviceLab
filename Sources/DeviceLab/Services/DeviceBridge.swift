import Foundation
#if canImport(FoundationNetworking)
import FoundationNetworking
#endif

// The app's side of the DeviceLab Bridge (Host/devicelab_bridge.py): a small program on the user's own
// computer that finds the phones plugged into it. No screen code here; the lab check compiles this file too.

/// Where the bridge is, and the key it asks for.
struct BridgeLink: Codable, Hashable {
    /// For example http://192.168.1.20:7070 or https://192.168.1.20:7070
    var address = ""
    var key = ""
    /// SHA-256 fingerprint of the bridge's certificate (the bridge prints it when started with --tls).
    var certificatePin = ""

    private var asEngine: RealEngine { RealEngine(hubURL: address) }
    var url: URL? { asEngine.url }
    var transportProblem: String? { asEngine.transportProblem }
    var isEncrypted: Bool { url?.scheme?.lowercased() == "https" }
    /// An encrypted bridge has a certificate of its own, so its fingerprint is needed to recognise it.
    var pinProblem: String? {
        guard isEncrypted else { return nil }
        let pin = certificatePin.lowercased().filter { $0.isHexDigit }
        return pin.count == 64 ? nil : "For an https:// bridge, also enter the certificate check the bridge printed (64 letters and digits)."
    }
    var isValid: Bool { url != nil && transportProblem == nil && pinProblem == nil && key.count >= 16 }

    /// Shown in lists and logs: never contains the key.
    var displayText: String {
        guard let u = url else { return "not set up" }
        return "bridge at \(u.host ?? "")\(u.port.map { ":\($0)" } ?? "")\(isEncrypted ? " (encrypted)" : " (not encrypted)")"
    }

    /// The address without a slash at the end.
    var root: String {
        let text = address.trimmingCharacters(in: .whitespacesAndNewlines)
        return text.hasSuffix("/") ? String(text.dropLast()) : text
    }
}

/// One phone, emulator or simulator as the bridge found it. Everything here is what the device or the
/// computer's own tools reported; nothing is taken from the DeviceLab profile.
struct BridgeDevice: Identifiable, Hashable {
    var id: String
    var platform: String        // "android" or "ios"
    var kind: String            // "physical", "emulator", "simulator" or "unknown"
    var state: String           // "online", "unauthorized", "offline", …
    var manufacturer: String
    var model: String
    var name: String
    var osVersion: String
    var chromeVersion: String
    var connection: String
    var advice: String
    var note: String
    var driverNote: String
    var routes: [String]
    /// The DeviceLab device (1–5) whose model code this phone reports, if any. A hint, not a verification.
    var matchesDevice: Int?
    var disconnects: Int
    var openSessions: Int
    /// A short fingerprint of the system's own id (Android): two separate systems never share it.
    var systemFingerprint: String

    init?(json: [String: Any]) {
        guard let id = json["id"] as? String, !id.isEmpty else { return nil }
        self.id = id
        func text(_ key: String) -> String { json[key] as? String ?? "" }
        platform = text("platform"); kind = text("kind"); state = text("state")
        manufacturer = text("manufacturer"); model = text("model"); name = text("name")
        osVersion = text("os_version"); chromeVersion = text("chrome_version"); connection = text("connection")
        advice = text("advice"); note = text("note"); driverNote = text("driver_note")
        routes = json["routes"] as? [String] ?? []
        matchesDevice = (json["matches_devicelab_device"] as? NSNumber)?.intValue
        disconnects = (json["disconnects"] as? NSNumber)?.intValue ?? 0
        openSessions = (json["open_sessions"] as? NSNumber)?.intValue ?? 0
        systemFingerprint = text("system_fingerprint")
    }

    var isOnline: Bool { state == "online" }
    var isPhysical: Bool { kind == "physical" }

    /// For example "samsung SM-S938B · Android 15".
    var title: String {
        let what = [manufacturer, model.isEmpty ? name : model].filter { !$0.isEmpty }.joined(separator: " ")
        let system = platform == "ios" ? "iOS" : "Android"
        return "\(what.isEmpty ? id : what) · \(system) \(osVersion)".trimmingCharacters(in: .whitespaces)
    }

    /// Plain words for what this is. A virtual device is always called virtual.
    var kindText: String {
        switch kind {
        case "physical": return platform == "ios" ? "Physical Apple device" : "Physical Android phone"
        case "emulator": return "Android emulator (virtual phone)"
        case "simulator": return "iOS Simulator (virtual iPhone)"
        default: return "Not identified yet"
        }
    }
}

struct BridgeListing {
    var devices: [BridgeDevice]
    /// Serials that were connected earlier and are not any more.
    var noLongerConnected: [String]
}

/// Talks to the bridge. Every request carries the key; with https the certificate is checked by fingerprint.
final class DeviceBridgeClient {
    let link: BridgeLink
    private let session: URLSession

    init(link: BridgeLink) {
        self.link = link
        session = WebDriverClient.transport(certificatePin: link.certificatePin, timeout: 60)
    }

    private func call(_ method: String, _ path: String, body: [String: Any] = [:], timeout: TimeInterval? = nil) async throws -> (status: Int, data: Data) {
        guard link.url != nil, let url = URL(string: link.root + path) else { throw LabError("The bridge address is not valid.") }
        if let problem = link.transportProblem ?? link.pinProblem { throw LabError(problem) }
        var request = URLRequest(url: url)
        request.httpMethod = method
        if let timeout { request.timeoutInterval = timeout }
        request.setValue("Basic " + Data("devicelab:\(link.key)".utf8).base64EncodedString(), forHTTPHeaderField: "Authorization")
        if method == "POST" {
            request.setValue("application/json", forHTTPHeaderField: "Content-Type")
            request.httpBody = (try? JSONSerialization.data(withJSONObject: body)) ?? Data("{}".utf8)
        }
        do {
            let (data, response) = try await WebDriverClient.exchange(session, request)
            return ((response as? HTTPURLResponse)?.statusCode ?? 0, data)
        } catch let error as URLError where error.code == .cancelled || error.code == .serverCertificateUntrusted || error.code == .secureConnectionFailed {
            throw LabError(link.isEncrypted
                ? "The bridge's certificate is not the one you entered, so nothing was sent. Copy the certificate check again from the bridge's window."
                : "The connection to the bridge was refused.")
        } catch {
            throw LabError("The bridge could not be reached: \(error.localizedDescription) Check that it is running and that this iPhone is on the same network.")
        }
    }

    /// Only the HTTP status of a request (used to check that the bridge refuses what it must refuse).
    func status(_ method: String, _ path: String) async throws -> Int { try await call(method, path).status }

    private func object(_ method: String, _ path: String, body: [String: Any] = [:]) async throws -> [String: Any] {
        let (status, data) = try await call(method, path, body: body)
        let json = (try? JSONSerialization.jsonObject(with: data)) as? [String: Any] ?? [:]
        switch status {
        case 200: return json
        case 401: throw LabError("The bridge refused the key. Copy it again from the bridge's window (start it with --print-key).")
        case 429: throw LabError("The bridge is refusing this iPhone for a minute, after several wrong keys.")
        default:
            let message = (json["value"] as? [String: Any])?["message"] as? String ?? "HTTP \(status)"
            throw LabError("The bridge answered: \(message)")
        }
    }

    /// What the bridge is and what it has (driver versions, how many phones).
    func info() async throws -> [String: Any] { try await object("GET", "/bridge/info") }

    func devices() async throws -> BridgeListing {
        let json = try await object("GET", "/bridge/devices")
        let devices = (json["devices"] as? [[String: Any]] ?? []).compactMap(BridgeDevice.init(json:))
        let gone = (json["no_longer_connected"] as? [[String: Any]] ?? []).compactMap { $0["id"] as? String }
        return BridgeListing(devices: devices, noLongerConnected: gone)
    }

    /// The phone's whole screen as a PNG (Android: adb's screen capture; iOS Simulator: Apple's simctl).
    func screenshot(of id: String) async throws -> Data {
        let (status, data) = try await call("GET", "/bridge/devices/\(id)/screenshot")
        guard status == 200, data.starts(with: [0x89, 0x50, 0x4E, 0x47]) else {
            let json = (try? JSONSerialization.jsonObject(with: data)) as? [String: Any]
            throw LabError("No screen picture: \((json?["value"] as? [String: Any])?["message"] as? String ?? "HTTP \(status)")")
        }
        return data
    }

    /// Asks the computer to look for the phone again (after it was unplugged, or shows as offline).
    func reconnect(_ id: String) async throws -> BridgeDevice? {
        BridgeDevice(json: try await object("POST", "/bridge/devices/\(id)/reconnect"))
    }

    /// The newest lines of the phone's own system log (Android).
    func systemLog(of id: String) async throws -> String {
        let (status, data) = try await call("GET", "/bridge/devices/\(id)/log")
        guard status == 200 else { throw LabError("The phone's log could not be read (HTTP \(status)).") }
        return String(decoding: data, as: UTF8.self)
    }

    // MARK: Real finger and keyboard input on the iOS Simulator (Apple XCUITest, run by the bridge)

    /// One touch command. The first one starts the agent on the Mac (a few minutes when Xcode has to build it),
    /// so "starting" answers are waited out up to `wait` seconds.
    @discardableResult
    func touch(_ id: String, _ command: String, _ body: [String: Any] = [:], get: Bool = false, wait: TimeInterval = 420) async throws -> [String: Any] {
        let deadline = Date().addingTimeInterval(wait)
        while true {
            // Apple's XCUITest waits up to a minute for Safari to become idle before it types or taps, so one
            // touch command can take well over a minute on a busy machine. Allow it the time it needs.
            let (status, data) = try await call(get ? "GET" : "POST", "/d/\(id)/touch/\(command)", body: body, timeout: 240)
            let json = (try? JSONSerialization.jsonObject(with: data)) as? [String: Any] ?? [:]
            if status == 200 { return json }
            let message = (json["value"] as? [String: Any])?["message"] as? String ?? json["error"] as? String ?? "HTTP \(status)"
            if status == 503, message.contains("starting"), Date() < deadline {
                try? await Task.sleep(nanoseconds: 3_000_000_000)
                continue
            }
            if status == 401 { throw LabError("The bridge refused the key.") }
            throw LabError("Native touch: \(message)", recoverable: status == 503)
        }
    }

    /// Opens an address in the simulator's Safari without a driver session (Apple's simctl).
    func touchOpen(_ id: String, _ url: URL) async throws { try await touch(id, "open", ["url": url.absoluteString]) }
    /// A finger tap on the element that iOS's accessibility names `label`.
    func touchTap(_ id: String, label: String) async throws -> [String: Any] { try await touch(id, "tap", ["label": label]) }
    /// A finger tap at a point of the screen (in points, from the top left).
    func touchTap(_ id: String, x: Double, y: Double) async throws -> [String: Any] { try await touch(id, "tap", ["x": x, "y": y]) }
    /// A finger drag from one point to another.
    func touchSwipe(_ id: String, from: (x: Double, y: Double), to: (x: Double, y: Double)) async throws -> [String: Any] {
        try await touch(id, "swipe", ["x1": from.x, "y1": from.y, "x2": to.x, "y2": to.y])
    }
    /// Types with the keyboard on the screen into the field that has the focus.
    func touchType(_ id: String, _ text: String) async throws -> [String: Any] { try await touch(id, "type", ["text": text]) }
    /// What the agent sees: screen size, whether Safari is in front, whether the keyboard is open.
    func touchStatus(_ id: String) async throws -> [String: Any] { try await touch(id, "status", get: true) }
    /// The names iOS's accessibility gives the things on the screen (text).
    func touchTree(_ id: String) async throws -> String { (try await touch(id, "tree", get: true))["tree"] as? String ?? "" }
    func touchStop(_ id: String) async throws { try await touch(id, "stop") }

    // MARK: Android emulators on that computer

    /// Emulators that exist on the computer, and which of them the bridge started.
    func emulators() async throws -> (available: [String], limit: Int, running: [String: String], machine: String) {
        let json = try await object("GET", "/bridge/emulators")
        var running: [String: String] = [:]
        for entry in json["started_by_bridge"] as? [[String: Any]] ?? [] {
            if let name = entry["avd"] as? String, let serial = entry["serial"] as? String { running[name] = serial }
        }
        var machine = ""
        if let facts = json["machine"] as? [String: Any] {
            let cores = (facts["processor_cores"] as? NSNumber)?.intValue, memory = (facts["memory_mb"] as? NSNumber)?.intValue
            machine = [cores.map { "\($0) processor cores" }, memory.map { "\($0) MB of memory" }].compactMap { $0 }.joined(separator: ", ")
        }
        return (json["available"] as? [String] ?? [], (json["limit"] as? NSNumber)?.intValue ?? 0, running, machine)
    }

    /// Starts one emulator; returns its serial (it then needs a few minutes until it shows as online).
    func startEmulator(_ name: String, memoryMB: Int? = nil, cores: Int? = nil) async throws -> String {
        var body: [String: Any] = [:]
        if let memoryMB { body["memory_mb"] = memoryMB }
        if let cores { body["cores"] = cores }
        let json = try await object("POST", "/bridge/emulators/\(name)/start", body: body)
        return json["serial"] as? String ?? ""
    }

    func stopEmulator(_ name: String) async throws {
        _ = try await object("POST", "/bridge/emulators/\(name)/stop")
    }

    // MARK: The screen of an Android phone (set only on virtual phones)

    /// What Android itself reports about its screen (`wm size`, `wm density`), read through the bridge.
    struct ScreenReport {
        var width = 0, height = 0, density = 0
        var physicalWidth = 0, physicalHeight = 0, physicalDensity = 0
        var pixelRatio = 0.0
        var cssWidth = 0, cssHeight = 0
        var changed = false
        var kind = ""
        var note = ""
        init(_ json: [String: Any]) {
            func pair(_ key: String) -> (Int, Int) {
                let values = (json[key] as? [Any] ?? []).compactMap { ($0 as? NSNumber)?.intValue }
                return values.count == 2 ? (values[0], values[1]) : (0, 0)
            }
            (width, height) = pair("size")
            (physicalWidth, physicalHeight) = pair("physical_size")
            (cssWidth, cssHeight) = pair("css_screen")
            density = (json["density"] as? NSNumber)?.intValue ?? 0
            physicalDensity = (json["physical_density"] as? NSNumber)?.intValue ?? 0
            pixelRatio = (json["pixel_ratio"] as? NSNumber)?.doubleValue ?? 0
            changed = JSONValue.bool(json["changed"])
            kind = json["kind"] as? String ?? ""
            note = json["note"] as? String ?? ""
        }
        var text: String {
            "\(width)×\(height) px at density \(density) (pixel ratio \(pixelRatio), CSS screen \(cssWidth)×\(cssHeight))"
        }
    }

    func screen(of id: String) async throws -> ScreenReport { ScreenReport(try await object("GET", "/bridge/devices/\(id)/display")) }

    /// Gives a virtual phone (Android emulator) a profile's screen. The bridge refuses this for a physical phone.
    func setScreen(of id: String, width: Int, height: Int, density: Int) async throws -> ScreenReport {
        ScreenReport(try await object("POST", "/bridge/devices/\(id)/display", body: ["width": width, "height": height, "density": density]))
    }

    /// Puts the virtual phone's own screen back.
    func resetScreen(of id: String) async throws -> ScreenReport {
        ScreenReport(try await object("POST", "/bridge/devices/\(id)/display", body: ["reset": true]))
    }

    // MARK: What Safari sent, from the bridge's recording proxy

    /// The proxy's records after number `since`. `recording` is false when the bridge was started without --record-proxy.
    /// `systemProxy` says whether the Mac's web proxy setting points at the recorder: "on", "off" or "unknown".
    func traffic(since: Int) async throws -> (entries: [[String: Any]], next: Int, recording: Bool, systemProxy: String) {
        let json = try await object("GET", "/bridge/traffic?since=\(max(0, since))")
        return (json["entries"] as? [[String: Any]] ?? [], (json["next"] as? NSNumber)?.intValue ?? 0,
                (json["recording"] as? Bool) ?? false, json["system_proxy"] as? String ?? "unknown")
    }

    /// The bridge behind a real-browser link made by `browserLink` (address …/d/<phone>/<route> with the bridge key), if it is one.
    static func link(behind engine: RealEngine) -> BridgeLink? {
        let text = engine.hubURL.trimmingCharacters(in: .whitespacesAndNewlines)
        guard engine.username == "devicelab", engine.accessKey.count >= 16, let marker = text.range(of: "/d/", options: .backwards) else { return nil }
        let rest = text[marker.upperBound...].split(separator: "/")
        guard rest.count == 2, ["safari", "chrome", "desktop"].contains(String(rest[1])) else { return nil }
        let link = BridgeLink(address: String(text[..<marker.lowerBound]), key: engine.accessKey, certificatePin: engine.certificatePin ?? "")
        return link.isValid ? link : nil
    }

    func events() async throws -> [[String: Any]] {
        (try await object("GET", "/bridge/events"))["events"] as? [[String: Any]] ?? []
    }

    // MARK: Linking a found phone to a DeviceLab device

    /// The real-browser link for this phone: its own Chrome (Android) or Safari (iPhone), through the bridge.
    /// The bridge ties the session to this serial whatever is asked, so two devices can never share a phone.
    static func browserLink(_ link: BridgeLink, _ device: BridgeDevice) -> RealEngine? {
        let capabilities: [String: Any]
        let route: String
        if device.platform == "android", device.routes.contains("chrome") {
            route = "chrome"
            capabilities = ["browserName": "chrome", "goog:chromeOptions": ["androidPackage": "com.android.chrome", "androidDeviceSerial": device.id]]
        } else if device.platform == "ios", device.routes.contains("safari") {
            route = "safari"
            capabilities = ["browserName": "safari", "platformName": "iOS", "safari:deviceUDID": device.id, "safari:useSimulator": device.kind == "simulator"]
        } else {
            return nil
        }
        let text = String(data: (try? JSONSerialization.data(withJSONObject: capabilities, options: [.sortedKeys])) ?? Data("{}".utf8), encoding: .utf8) ?? "{}"
        return RealEngine(kind: .custom, hubURL: "\(link.root)/d/\(device.id)/\(route)", username: "devicelab", accessKey: link.key,
                          headless: false, customCapabilities: text, certificatePin: link.isEncrypted ? link.certificatePin : nil)
    }

    /// The whole-phone link (apps, home screen) for an Android phone, through the bridge's Appium route.
    static func phoneLink(_ link: BridgeLink, _ device: BridgeDevice) -> PhoneLink? {
        guard device.platform == "android", device.routes.contains("appium") else { return nil }
        return PhoneLink(appiumURL: "\(link.root)/d/\(device.id)/appium", deviceSerial: device.id, username: "devicelab", accessKey: link.key,
                         applyProfile: true, certificatePin: link.isEncrypted ? link.certificatePin : nil)
    }
}
