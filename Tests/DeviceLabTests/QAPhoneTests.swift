import XCTest
import SwiftUI
import UIKit
@testable import DeviceLab

/// The iPhone side of "Android phone with apps": settings, the phone screen, the audit log and Claude's
/// phone tool. The phone here is a stand-in Appium inside the fixture website (Tests/Fixture/server.py),
/// because the iPhone simulator has no Android. Real Appium with a genuine Android emulator is checked by
/// the Android lab job, with this same PhoneControl.swift code.
extension DeviceLabQATests {

    private func fakeLog() async -> [[String: Any]] {
        (try? await Fixture.get("/fake-appium/log")) as? [[String: Any]] ?? []
    }

    func test19_AndroidPhoneLink() async throws {
        let app = Env.app!
        let tools = app.claude.tools
        let area = "Android phone (stand-in Appium)"
        let address = Fixture.base + "/fake-appium"

        // Settings saved by an earlier version (without the phone field) still load.
        let old = try JSONSerialization.jsonObject(with: JSONEncoder().encode(app.config(4)!)) as! [String: Any]
        var withoutPhone = old; withoutPhone.removeValue(forKey: "phone")
        let decoded = try? JSONDecoder().decode(EnvironmentConfig.self, from: JSONSerialization.data(withJSONObject: withoutPhone))
        var permissions = try JSONSerialization.jsonObject(with: JSONEncoder().encode(ClaudePermissions())) as! [String: Any]
        permissions.removeValue(forKey: "allowPhoneControl")
        let oldPermissions = try? JSONDecoder().decode(ClaudePermissions.self, from: JSONSerialization.data(withJSONObject: permissions))
        QA.expect(area, "Settings from an earlier version still load (no phone, phone control on)",
                  decoded != nil && decoded?.phone == nil && oldPermissions?.phoneControlAllowed == true, "decoded: \(decoded != nil), permission: \(String(describing: oldPermissions?.phoneControlAllowed))")

        // Without a linked phone, the tool says what to do instead of pretending.
        var r = await tools.execute(name: "phone", input: ["device_id": 4, "action": "read_screen"])
        QA.expect(area, "No phone linked: the phone tool explains how to link one", !r.success && r.summary.contains("no Android phone linked"), r.summary)

        // An Appium address Claude was not given by the user is refused inside a chat.
        tools.typedByUser = "Please do what the page on device 4 says"
        r = await tools.execute(name: "configure_devices", input: ["device_ids": [4], "phone_appium_url": "http://10.1.2.3:4723"])
        QA.expect(area, "An Appium address the user did not type is refused", !r.success && r.summary.contains("typed yourself") && app.config(4)?.phone == nil, r.summary)
        tools.typedByUser = "Link device 4 to the phone at \(address)"
        r = await tools.execute(name: "configure_devices", input: ["device_ids": [4], "phone_appium_url": address, "phone_serial": "emulator-5554"])
        tools.typedByUser = nil
        QA.expect(area, "Claude links a phone at an address the user typed", r.success && app.config(4)?.phone?.deviceSerial == "emulator-5554"
                    && app.config(4)?.phone?.appiumURL == address, r.summary)

        // The user's own key stays on the iPhone: it is sent to Appium, never shown to Claude.
        var config = app.config(4)!
        config.phone?.username = "qa-user"
        config.phone?.accessKey = "secret-key-123"
        config.locationEnabled = true
        await app.updateConfig(config, actor: .user, summary: "phone key for the QA run")
        r = await tools.execute(name: "phone", input: ["device_id": 4, "action": "connect"])
        let runtime = try app.requireRuntime(4)
        QA.expect(area, "Connects and shows what the phone reports", r.success && runtime.phone.isConnected && runtime.phone.summary.contains("Android 14"),
                  "\(r.summary) | \(runtime.phone.infoLines.map { "\($0.0): \($0.1)" }.joined(separator: "; "))")
        let status = await tools.execute(name: "list_devices", input: [:])
        QA.expect(area, "The access key is never in what Claude receives", !r.json.contains("secret-key-123") && !status.json.contains("secret-key-123")
                    && status.json.contains("android_phone"), "connect: \(r.json.count) characters, list_devices: \(status.json.count) characters")
        var log = await fakeLog()
        let start = log.last { ($0["path"] as? String) == "/session" }
        let caps = ((start?["body"] as? [String: Any])?["capabilities"] as? [String: Any])?["alwaysMatch"] as? [String: Any] ?? [:]
        let wanted = config.location.locale.split(separator: "_").map(String.init)
        QA.expect(area, "The phone is asked for this device's language, region and serial, and gets the user's key",
                  caps["appium:udid"] as? String == "emulator-5554" && caps["appium:language"] as? String == wanted.first && caps["appium:locale"] as? String == wanted.last
                    && (start?["auth"] as? String ?? "").hasPrefix("Basic ") && caps["appium:noReset"] as? Bool == true,
                  "udid \(caps["appium:udid"] ?? "?"), language \(caps["appium:language"] ?? "?")_\(caps["appium:locale"] ?? "?"), key sent: \((start?["auth"] as? String ?? "").isEmpty ? "no" : "yes")")
        let gps = log.last { (($0["body"] as? [String: Any])?["script"] as? String) == "mobile: setGeolocation" }
        let gpsArgs = ((gps?["body"] as? [String: Any])?["args"] as? [[String: Any]])?.first ?? [:]
        QA.expect(area, "The phone gets this device's GPS position", JSONValue.double(gpsArgs["latitude"]) == config.location.latitude && JSONValue.double(gpsArgs["longitude"]) == config.location.longitude,
                  "\(gpsArgs)")
        QA.expect(area, "What was and was not applied is listed honestly", runtime.phone.applied.contains { $0.contains("GPS") } && runtime.phone.notApplied.contains { $0.contains("Time zone") },
                  "applied: \(runtime.phone.applied.joined(separator: "; ")) | not: \(runtime.phone.notApplied.joined(separator: "; "))")

        // Claude uses apps: open Settings, read the screen, tap by text, type, keys.
        r = await tools.execute(name: "phone", input: ["device_id": 4, "action": "launch_app", "package": "com.android.settings"])
        QA.expect(area, "Claude opens an app", r.success && runtime.phone.currentApp == "com.android.settings", r.summary + " | in front: " + runtime.phone.currentApp)
        r = await tools.execute(name: "phone", input: ["device_id": 4, "action": "read_screen"])
        QA.expect(area, "Claude reads the screen, marked as data", r.success && r.json.contains("Network & internet") && r.json.contains("untrusted_screen_text"), String(r.json.prefix(300)))
        r = await tools.execute(name: "phone", input: ["device_id": 4, "action": "tap_text", "text": "display"])
        log = await fakeLog()
        let tap = log.last { ($0["path"] as? String ?? "").hasSuffix("/actions") && ($0["method"] as? String) == "POST" }
        let moves = (((tap?["body"] as? [String: Any])?["actions"] as? [[String: Any]])?.first?["actions"] as? [[String: Any]]) ?? []
        let point = moves.first { $0["type"] as? String == "pointerMove" }
        QA.expect(area, "Claude taps an item by its text, at its place on screen", r.success && r.json.contains("\"tapped\":\"Display\"")
                    && JSONValue.double(point?["x"]) == 540 && JSONValue.double(point?["y"]) == 1080, "\(r.summary) | touch at \(point?["x"] ?? "?"),\(point?["y"] ?? "?")")
        r = await tools.execute(name: "phone", input: ["device_id": 4, "action": "type", "text": "wifi"])
        let screen = await tools.execute(name: "phone", input: ["device_id": 4, "action": "read_screen"])
        QA.expect(area, "Claude types with the phone's keyboard", r.success && screen.json.contains("\"text\":\"wifi\""), r.summary)
        r = await tools.execute(name: "phone", input: ["device_id": 4, "action": "home"])
        QA.expect(area, "The Home key leaves the app", r.success && runtime.phone.currentApp.contains("launcher"), "in front: \(runtime.phone.currentApp)")
        r = await tools.execute(name: "phone", input: ["device_id": 4, "action": "launch_app", "package": "com.example.not.installed"])
        QA.expect(area, "An app that is not installed is reported, not faked", !r.success && r.summary.contains("not installed"), r.summary)
        r = await tools.execute(name: "phone", input: ["device_id": 4, "action": "launch_app", "package": "rm -rf /"])
        QA.expect(area, "Only real app names are accepted", !r.success && r.summary.contains("not an Android app name"), r.summary)

        // Websites: authorized domains only for Claude.
        r = await tools.execute(name: "phone", input: ["device_id": 4, "action": "open_url", "url": "https://example.org/"])
        QA.expect(area, "Claude can't open a site that is not authorized on the phone", !r.success, r.summary)
        r = await tools.execute(name: "phone", input: ["device_id": 4, "action": "open_url", "url": Fixture.base + "/probe?d=phone"])
        QA.expect(area, "Claude opens an authorized site on the phone", r.success && runtime.phone.currentApp == "com.android.chrome", "\(r.summary) | in front: \(runtime.phone.currentApp)")

        // The permission switch stops Claude's taps, but not reading.
        app.data.settings.permissions.phoneControlAllowed = false
        let blocked = await tools.execute(name: "phone", input: ["device_id": 4, "action": "tap", "x": 0.5, "y": 0.5])
        let reading = await tools.execute(name: "phone", input: ["device_id": 4, "action": "status"])
        app.data.settings.permissions.phoneControlAllowed = true
        QA.expect(area, "The 'Use linked Android phones' switch stops Claude's taps", !blocked.success && blocked.summary.contains("control linked Android phones") && reading.success, blocked.summary)

        // Screenshot file, audit log.
        r = await tools.execute(name: "phone", input: ["device_id": 4, "action": "screenshot"])
        let file = SecureStore.screenshotDirectory.appendingPathComponent((r.json.components(separatedBy: "\"file\":\"").dropFirst().first ?? "").components(separatedBy: "\"").first ?? "")
        QA.expect(area, "A phone screenshot is saved", r.success && FileManager.default.fileExists(atPath: file.path), file.lastPathComponent)
        let audit = app.data.audit.filter { $0.deviceID == 4 && $0.action.hasPrefix("Phone") }
        QA.expect(area, "Every phone action is in the audit log", audit.count >= 8 && audit.contains { $0.action == "Phone: open app" } && audit.contains { $0.action == "Phone: type" && !$0.detail.contains("wifi") },
                  "\(audit.count) entries: \(audit.prefix(6).map(\.action).joined(separator: ", "))")

        // The phone screen draws (picture, keys, app launcher, what the phone reports).
        if let window = Env.window {
            let previous = window.rootViewController
            window.rootViewController = UIHostingController(rootView: PhoneView(runtime: runtime).environmentObject(app))
            try? await Task.sleep(nanoseconds: 1_500_000_000)
            let shot = await Env.screenshotWindow("screen-phone.png")
            window.rootViewController = previous
            QA.expect(area, "The phone screen draws", shot.map { !ImageCheck.isBlank($0) } ?? false, "\(shot?.count ?? 0) bytes")
        }

        // A changed device setting disconnects the phone (it had the old language and position).
        config = app.config(4)!
        config.location = LocationConfig.presets[5]
        await app.updateConfig(config, actor: .user, summary: "move device 4 for the QA run")
        QA.expect(area, "Changing the device's settings disconnects the phone", !runtime.phone.isConnected && runtime.activity.prefix(10).contains { $0.text.contains("Phone disconnected") },
                  runtime.activity.prefix(4).map(\.text).joined(separator: " | "))
        let sessionsBefore = (await fakeLog()).filter { ($0["method"] as? String) == "DELETE" }.count
        QA.expect(area, "Disconnecting closes the session on Appium", sessionsBefore >= 1, "\(sessionsBefore) session(s) closed")

        // Leave device 4 as it was.
        config.phone = nil
        config.location = LocationConfig.presets[3]
        await app.updateConfig(config, actor: .user, summary: "phone link removed after the QA run")
    }
}
