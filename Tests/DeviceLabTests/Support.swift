import XCTest
import SwiftUI
import UIKit
import WebKit
import Darwin
import CryptoKit
@testable import DeviceLab

/// Collects results with evidence. Every result is one of PASS / PARTLY / BLOCKED / FAIL / NOT TESTED and
/// uploads them to the fixture server, which writes them into the CI results.
@MainActor
enum QA {
    static var checks: [[String: Any]] = []

    /// Records a result. A FAIL also fails the test run, so a failed check can never end in a green result.
    static func record(_ area: String, _ check: String, _ status: String, _ evidence: String,
                       file: StaticString = #filePath, line: UInt = #line) {
        add(area, check, status, evidence)
        if status == "FAIL" { XCTFail("\(area) · \(check): \(evidence)", file: file, line: line) }
    }

    /// The only five results a check can have.
    ///   PASS        verified successfully using real evidence
    ///   PARTLY      some of it works, but limitations remain (named in the evidence)
    ///   BLOCKED     cannot be executed or verified at present (the evidence says what is missing)
    ///   FAIL        the test ran and the expected result was not achieved
    ///   NOT TESTED  no actual test was performed
    static let statuses = ["PASS", "PARTLY", "BLOCKED", "FAIL", "NOT TESTED"]

    /// Where and how the checks of an area run, for areas that differ from the default. Longest matching prefix wins.
    static var areaFacts: [(prefix: String, environment: String, method: String)] = [
        ("Genuine", "Genuine Chrome (ChromeDriver) on the test Mac, driven by the app running in Apple's iOS Simulator",
         "The app's real-browser code over W3C WebDriver against the local test website"),
        ("Real engine", "Genuine Chrome (ChromeDriver) on the test Mac, driven by the app running in Apple's iOS Simulator",
         "The app's real-browser code over W3C WebDriver against the local test website"),
        ("Claude", "The app in Apple's iOS Simulator with a stand-in for the Anthropic API on the test machine (no real key was available)",
         "XCTest drives the app's own Claude loop; the stand-in records every request it receives"),
        ("Phone", "The app in Apple's iOS Simulator with a stand-in Appium server on the test machine",
         "XCTest drives the app's phone-control code; the stand-in records every command"),
    ]
    static let defaultEnvironment = "DeviceLab's built-in device (WKWebView emulation, not a handset) inside the app, running in Apple's iOS Simulator on a GitHub Mac"
    static let defaultMethod = "XCTest inside the app, against a local test website that records every request it receives"
    static let evidenceLocation = "branch ci-results: qa-report.json (this entry), xcodebuild-summary.txt, qa-run-info.json and the saved screenshots"

    /// Whether something other than the tested app confirmed the result. Decided from the evidence text:
    /// only evidence that quotes the test website's (or a stand-in server's) own record counts as independent.
    static func verification(_ evidence: String) -> String {
        let text = evidence.lowercased()
        let witnesses = ["website received", "server received", "website saw", "server saw", "website's own record", "received by the", "the website got", "request record", "stand-in recorded", "mock received"]
        return witnesses.contains { text.contains($0) }
            ? "yes: the evidence quotes the test server's own record"
            : "no: read from the app or browser under test"
    }

    private static func add(_ area: String, _ check: String, _ status: String, _ evidence: String) {
        var status = status
        if !statuses.contains(status) {
            // A result outside the five is a mistake in the test itself and is reported as one.
            XCTFail("Unknown QA status '\(status)' for \(area) · \(check)")
            status = "FAIL"
        }
        let facts = areaFacts.filter { area.hasPrefix($0.prefix) }.max { $0.prefix.count < $1.prefix.count }
        checks.append(["area": area, "check": check, "status": status, "evidence": evidence,
                       "what_was_tested": "\(area): \(check)",
                       "environment": facts?.environment ?? defaultEnvironment,
                       "method": facts?.method ?? defaultMethod,
                       "evidence_location": evidenceLocation,
                       "limitations": status == "PASS" ? "" : evidence,
                       "independently_verified": status == "NOT TESTED" ? "no: nothing was tested" : verification(evidence)])
        print("QA [\(status)] \(area) · \(check) · \(evidence)")
    }

    /// Records PASS/FAIL from a condition and also asserts it.
    @discardableResult
    static func expect(_ area: String, _ check: String, _ condition: Bool, _ evidence: String,
                       file: StaticString = #filePath, line: UInt = #line) -> Bool {
        add(area, check, condition ? "PASS" : "FAIL", evidence)
        XCTAssertTrue(condition, "\(area) · \(check): \(evidence)", file: file, line: line)
        return condition
    }

    static func flush() async {
        let payload: [String: Any] = ["generated": ISO8601DateFormatter().string(from: Date()), "checks": checks]
        guard let data = try? JSONSerialization.data(withJSONObject: payload, options: [.prettyPrinted, .sortedKeys]) else {
            XCTFail("The QA report could not be written as JSON")
            return
        }
        await Fixture.upload("qa-report.json", data)
    }
}

enum Fixture {
    static let base = "http://127.0.0.1:8765"

    static func url(_ path: String) -> URL { URL(string: base + path)! }

    static func get(_ path: String) async throws -> Any {
        var req = URLRequest(url: url(path))
        req.setValue("qa-harness", forHTTPHeaderField: "X-Harness")
        let (data, _) = try await URLSession.shared.data(for: req)
        return try JSONSerialization.jsonObject(with: data)
    }

    static func results(device tag: String) async throws -> [String: Any] {
        (try await get("/results?d=\(tag)")) as? [String: Any] ?? [:]
    }

    /// Hands a file to the fixture server, which writes it into the results. A failed hand-over fails the test run.
    @discardableResult
    static func upload(_ name: String, _ data: Data) async -> Bool {
        var req = URLRequest(url: url("/artifact?name=\(name)"))
        req.httpMethod = "POST"
        req.setValue("qa-harness", forHTTPHeaderField: "X-Harness")
        req.httpBody = data
        do {
            let (_, response) = try await URLSession.shared.data(for: req)
            let status = (response as? HTTPURLResponse)?.statusCode ?? 0
            if status != 200 { XCTFail("Saving \(name) to the results failed: HTTP \(status)") }
            return status == 200
        } catch {
            XCTFail("Saving \(name) to the results failed: \(error.localizedDescription)")
            return false
        }
    }

    static func isUp() async -> Bool {
        ((try? await get("/health")) as? [String: Any])?["ok"] as? Bool == true
    }
}

/// One shared app instance, hosted in a window like the real app.
@MainActor
enum Env {
    static var app: AppState!
    static var window: UIWindow?
    /// True when the tests run inside a real app window (then screenshots must work; otherwise they are BLOCKED).
    static var hasRealWindow: Bool { window?.windowScene != nil }

    static func setUp() async throws {
        if app != nil { return }
        SecureStore.wipeEverything()
        // Can this test host use the Keychain? (A signed app can; a bare test runner cannot.)
        do {
            try Keychain.set(Data("probe".utf8), for: "qa-keychain-probe")
            Keychain.delete("qa-keychain-probe")
            QA.record("Setup", "Keychain available to test host", "PASS", "write + delete succeeded")
        } catch {
            SecureStore.keyOverrideForTesting = SymmetricKey(size: .bits256)
            QA.record("Setup", "Keychain available to test host", "BLOCKED", "\(error.localizedDescription) Using an in-memory test key.")
        }
        app = AppState()
        XCTAssertTrue(app.addAuthorizedDomain("127.0.0.1"))
        let w: UIWindow
        let application = UIApplication.value(forKey: "sharedApplication") as? UIApplication
        QA.record("Setup", "UIApplication present in test host", application != nil ? "PASS" : "BLOCKED", application != nil ? "yes" : "app-less test host")
        if let scene = application?.connectedScenes.compactMap({ $0 as? UIWindowScene }).first {
            w = UIWindow(windowScene: scene)
            QA.record("Setup", "Window scene available", "PASS", "Hosted in a UIWindowScene")
        } else {
            w = UIWindow(frame: CGRect(x: 0, y: 0, width: 430, height: 932))
            QA.record("Setup", "Window scene available", "BLOCKED", "Test host has no UIWindowScene; using a scene-less window")
        }
        let root = RootView()
            .environmentObject(app)
            .environmentObject(app.claude)
            .environmentObject(app.tests)
            .environmentObject(ScreenRecorder.shared)
        w.rootViewController = UIHostingController(rootView: root)
        w.makeKeyAndVisible()
        window = w
        try await Task.sleep(nanoseconds: 800_000_000)
        let fixture = await Fixture.isUp()
        QA.expect("Setup", "Fixture website reachable from the simulator", fixture, Fixture.base)
        if !fixture { throw XCTSkip("fixture not reachable") }
    }

    /// Waits until a condition holds or the timeout passes.
    @discardableResult
    static func wait(_ seconds: Double, _ condition: () async -> Bool) async -> Bool {
        let end = Date().addingTimeInterval(seconds)
        while Date() < end {
            if await condition() { return true }
            try? await Task.sleep(nanoseconds: 150_000_000)
        }
        return await condition()
    }

    static func tab(_ id: Int) async throws -> BrowserTab {
        try await app.requireRuntime(id).ensureTab()
    }

    /// Loads a fixture page in a device and waits for it.
    @discardableResult
    static func load(_ id: Int, _ path: String) async throws -> LoadOutcome? {
        try await app.navigate(id, to: Fixture.url(path), actor: .user, wait: true)
    }

    static func js(_ id: Int, _ body: String) async throws -> String {
        try await tab(id).runJS(body)
    }

    /// Waits for the active tab of a device to finish a navigation to `pathPart`.
    static func waitForPage(_ id: Int, containing pathPart: String, seconds: Double = 10) async -> Bool {
        await wait(seconds) {
            guard let t = app.runtime(id)?.activeTab else { return false }
            return t.urlText.contains(pathPart) && !t.isLoading
        }
    }

    @discardableResult
    static func screenshotWindow(_ name: String) async -> Data? {
        guard let w = window else { return nil }
        try? await Task.sleep(nanoseconds: 900_000_000)
        let renderer = UIGraphicsImageRenderer(bounds: w.bounds)
        let image = renderer.image { _ in w.drawHierarchy(in: w.bounds, afterScreenUpdates: true) }
        guard let png = image.pngData() else { return nil }
        await Fixture.upload(name, png)
        return png
    }
}

/// Detects screenshots that are a single flat colour (nothing was drawn).
enum ImageCheck {
    static func isBlank(_ data: Data) -> Bool {
        guard let image = UIImage(data: data)?.cgImage else { return true }
        let w = 48, h = 96
        var pixels = [UInt8](repeating: 0, count: w * h * 4)
        guard let ctx = CGContext(data: &pixels, width: w, height: h, bitsPerComponent: 8, bytesPerRow: w * 4,
                                  space: CGColorSpaceCreateDeviceRGB(), bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue) else { return true }
        ctx.draw(image, in: CGRect(x: 0, y: 0, width: w, height: h))
        var lo = [255, 255, 255], hi = [0, 0, 0]
        for i in stride(from: 0, to: pixels.count, by: 4) {
            for c in 0..<3 { let v = Int(pixels[i + c]); lo[c] = min(lo[c], v); hi[c] = max(hi[c], v) }
        }
        return (0..<3).allSatisfy { hi[$0] - lo[$0] < 12 }
    }
}

/// Memory and CPU of the test process (which hosts the app code).
enum ProcessStats {
    static func footprintMB() -> Double {
        var info = task_vm_info_data_t()
        var count = mach_msg_type_number_t(MemoryLayout<task_vm_info_data_t>.size / MemoryLayout<natural_t>.size)
        let kr = withUnsafeMutablePointer(to: &info) {
            $0.withMemoryRebound(to: integer_t.self, capacity: Int(count)) {
                task_info(mach_task_self_, task_flavor_t(TASK_VM_INFO), $0, &count)
            }
        }
        return kr == KERN_SUCCESS ? Double(info.phys_footprint) / 1_048_576 : -1
    }

    static func cpuSeconds() -> Double {
        var usage = rusage()
        getrusage(RUSAGE_SELF, &usage)
        return Double(usage.ru_utime.tv_sec + usage.ru_stime.tv_sec) + Double(usage.ru_utime.tv_usec + usage.ru_stime.tv_usec) / 1_000_000
    }
}

/// Fake Claude API for testing the control loop without a real key.
final class MockClaudeAPI: URLProtocol {
    /// `sse` set: the reply is sent as a stream of server-sent events (as the real API does for "stream": true).
    struct Reply { var status: Int; var json: [String: Any]; var sse: String? = nil }
    nonisolated(unsafe) static var replies: [Reply] = []
    nonisolated(unsafe) static var requests: [(headers: [String: String], body: [String: Any])] = []
    /// The address of every request, in the same order as `requests`.
    nonisolated(unsafe) static var urls: [String] = []
    static let lock = NSLock()

    override class func canInit(with request: URLRequest) -> Bool { request.url?.host == "api.anthropic.com" }
    override class func canonicalRequest(for request: URLRequest) -> URLRequest { request }

    override func startLoading() {
        var bodyData = request.httpBody ?? Data()
        if bodyData.isEmpty, let stream = request.httpBodyStream {
            stream.open()
            var buffer = [UInt8](repeating: 0, count: 65_536)
            while stream.hasBytesAvailable {
                let n = stream.read(&buffer, maxLength: buffer.count)
                if n <= 0 { break }
                bodyData.append(buffer, count: n)
            }
            stream.close()
        }
        let body = (try? JSONSerialization.jsonObject(with: bodyData)) as? [String: Any] ?? [:]
        Self.lock.lock()
        Self.requests.append((request.allHTTPHeaderFields ?? [:], body))
        Self.urls.append(request.url?.absoluteString ?? "")
        let reply = Self.replies.isEmpty ? Reply(status: 500, json: ["error": ["message": "no scripted reply"]]) : Self.replies.removeFirst()
        Self.lock.unlock()
        let data = reply.sse.map { Data($0.utf8) } ?? (try? JSONSerialization.data(withJSONObject: reply.json)) ?? Data()
        let response = HTTPURLResponse(url: request.url!, statusCode: reply.status, httpVersion: "HTTP/1.1",
                                       headerFields: ["content-type": reply.sse == nil ? "application/json" : "text/event-stream", "retry-after": "1"])!
        client?.urlProtocol(self, didReceive: response, cacheStoragePolicy: .notAllowed)
        client?.urlProtocol(self, didLoad: data)
        client?.urlProtocolDidFinishLoading(self)
    }

    override func stopLoading() {}

    static func toolUse(_ calls: [(id: String, name: String, input: [String: Any])]) -> Reply {
        Reply(status: 200, json: ["id": "msg_test", "type": "message", "role": "assistant", "stop_reason": "tool_use",
                                  "content": calls.map { ["type": "tool_use", "id": $0.id, "name": $0.name, "input": $0.input] as [String: Any] }])
    }

    /// Turns events into the text the real API streams: "event: <type>" and "data: <json>" lines.
    static func stream(_ events: [[String: Any]]) -> Reply {
        let text = events.map { event -> String in
            let json = String(data: (try? JSONSerialization.data(withJSONObject: event, options: [.sortedKeys])) ?? Data(), encoding: .utf8) ?? "{}"
            return "event: \(event["type"] as? String ?? "message")\ndata: \(json)\n\n"
        }.joined()
        return Reply(status: 200, json: [:], sse: text)
    }

    static func text(_ text: String, stop: String = "end_turn") -> Reply {
        Reply(status: 200, json: ["id": "msg_test", "type": "message", "role": "assistant", "stop_reason": stop,
                                  "content": [["type": "text", "text": text]]])
    }
}

/// This machine's first non-loopback IPv4 address (the simulator shares the Mac's network).
enum LocalNetwork {
    static func lanIPv4() -> String? {
        var list: UnsafeMutablePointer<ifaddrs>?
        guard getifaddrs(&list) == 0, let first = list else { return nil }
        defer { freeifaddrs(list) }
        var found: String?
        for ptr in sequence(first: first, next: { $0.pointee.ifa_next }) {
            let ifa = ptr.pointee
            guard let addr = ifa.ifa_addr, addr.pointee.sa_family == UInt8(AF_INET),
                  (ifa.ifa_flags & UInt32(IFF_LOOPBACK)) == 0, (ifa.ifa_flags & UInt32(IFF_UP)) != 0 else { continue }
            var host = [CChar](repeating: 0, count: Int(NI_MAXHOST))
            if getnameinfo(addr, socklen_t(addr.pointee.sa_len), &host, socklen_t(host.count), nil, 0, NI_NUMERICHOST) == 0 {
                let ip = String(cString: host)
                if found == nil || String(cString: ifa.ifa_name).hasPrefix("en") { found = ip }
                if String(cString: ifa.ifa_name).hasPrefix("en0") { return ip }
            }
        }
        return found
    }
}
