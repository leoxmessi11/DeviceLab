import Foundation

/// One network request as the real browser itself recorded it.
struct RealRequest {
    var url: String
    var method = "GET"
    /// HTTP status, or nil when the browser got no answer.
    var status: Int?
    /// document, script, image, xhr, fetch ... as the browser names it.
    var kind = ""
    /// Where a redirect sent the browser next.
    var redirectedTo: String?
    /// The browser's own error text when the request failed (for example net::ERR_CONNECTION_REFUSED).
    var failure: String?
    var bytes: Int?
    var milliseconds: Double?

    var json: [String: Any] {
        var out: [String: Any] = ["url": String(url.prefix(300)), "method": method, "kind": kind]
        if let status { out["status"] = status }
        if let redirectedTo { out["redirected_to"] = String(redirectedTo.prefix(300)) }
        if let failure { out["failed"] = failure }
        if let bytes { out["bytes"] = bytes }
        if let milliseconds { out["ms"] = (milliseconds * 10).rounded() / 10 }
        return out
    }
}

/// Where a list of requests came from, so nobody mistakes page timing for the full log.
enum RealNetworkSource: String {
    case devTools = "the browser's own DevTools network log (every request, redirect and failure)"
    case pageTiming = "the page's timing records (finished requests of this page; failed ones and redirect hops are not listed by this browser)"
}

/// Page-level control of a genuine browser: elements, forms, tabs, the network log, console messages and
/// load timing. Everything is asked from the browser over WebDriver; nothing is simulated in the app.
extension RealSession {

    // MARK: Network and console

    /// Empties the browser's logs before a page load, so the next reading belongs to that load.
    func startNetworkCapture() async {
        networkEvents.removeAll()
        consoleEvents.removeAll()
        guard devToolsLogAvailable else { return }
        do {
            _ = try await client.log("performance")
            _ = try? await client.log("browser")
        } catch {
            devToolsLogAvailable = false
        }
    }

    /// Every request since the last page load opened by the app.
    func network() async throws -> (requests: [RealRequest], source: RealNetworkSource) {
        if devToolsLogAvailable {
            do {
                networkEvents += try await client.log("performance")
                if networkEvents.count > 6000 { networkEvents.removeFirst(networkEvents.count - 6000) }
                return (Self.requests(fromDevTools: networkEvents), .devTools)
            } catch {
                devToolsLogAvailable = false
            }
        }
        let script = """
        const out = [], nav = performance.getEntriesByType('navigation')[0];
        if (nav) out.push({url: nav.name, kind: 'document', status: nav.responseStatus || null, ms: nav.duration, bytes: nav.transferSize || null, redirects: nav.redirectCount});
        for (const r of performance.getEntriesByType('resource')) out.push({url: r.name, kind: r.initiatorType, status: r.responseStatus || null, ms: r.duration, bytes: r.transferSize || null});
        return JSON.stringify(out.slice(0, 300));
        """
        guard let text = try await client.execute(script) as? String, let data = text.data(using: .utf8),
              let list = (try? JSONSerialization.jsonObject(with: data)) as? [[String: Any]] else {
            throw LabError("This browser gave no network information for the page.", recoverable: true)
        }
        let requests = list.map { item -> RealRequest in
            RealRequest(url: item["url"] as? String ?? "", status: JSONValue.double(item["status"]).map { Int($0) }, kind: item["kind"] as? String ?? "",
                        bytes: JSONValue.double(item["bytes"]).map { Int($0) }, milliseconds: JSONValue.double(item["ms"]))
        }
        return (requests, .pageTiming)
    }

    /// Turns Chrome's DevTools events into one line per request (a redirect makes one line per hop).
    static func requests(fromDevTools events: [[String: Any]]) -> [RealRequest] {
        var order: [String] = []
        var open: [String: RealRequest] = [:]
        var started: [String: Double] = [:]
        var done: [RealRequest] = []
        var hop = 0
        func finish(_ id: String) {
            guard let request = open.removeValue(forKey: id) else { return }
            order.removeAll { $0 == id }
            done.append(request)
        }
        for event in events {
            guard let text = event["message"] as? String, let data = text.data(using: .utf8),
                  let outer = (try? JSONSerialization.jsonObject(with: data)) as? [String: Any],
                  let message = outer["message"] as? [String: Any], let method = message["method"] as? String,
                  method.hasPrefix("Network."), let params = message["params"] as? [String: Any],
                  let id = params["requestId"] as? String else { continue }
            let time = JSONValue.double(params["timestamp"])
            switch method {
            case "Network.requestWillBeSent":
                let request = params["request"] as? [String: Any] ?? [:]
                let url = request["url"] as? String ?? ""
                if url.hasPrefix("data:") { continue }
                if var earlier = open[id], let redirect = params["redirectResponse"] as? [String: Any] {
                    // The same request goes on to another address: close the earlier hop as a redirect.
                    earlier.status = JSONValue.double(redirect["status"]).map { Int($0) }
                    earlier.redirectedTo = url
                    if let time, let begin = started[id] { earlier.milliseconds = (time - begin) * 1000 }
                    hop += 1
                    open["\(id)#\(hop)"] = earlier
                    finish("\(id)#\(hop)")
                }
                open[id] = RealRequest(url: url, method: request["method"] as? String ?? "GET", kind: (params["type"] as? String ?? "").lowercased())
                if !order.contains(id) { order.append(id) }
                started[id] = time
            case "Network.responseReceived":
                guard var request = open[id] else { continue }
                let response = params["response"] as? [String: Any] ?? [:]
                request.status = JSONValue.double(response["status"]).map { Int($0) }
                if request.kind.isEmpty { request.kind = (params["type"] as? String ?? "").lowercased() }
                open[id] = request
            case "Network.loadingFinished":
                guard var request = open[id] else { continue }
                request.bytes = JSONValue.double(params["encodedDataLength"]).map { Int($0) }
                if let time, let begin = started[id] { request.milliseconds = (time - begin) * 1000 }
                open[id] = request
                finish(id)
            case "Network.loadingFailed":
                guard var request = open[id] else { continue }
                request.failure = JSONValue.bool(params["canceled"]) ? "canceled" : (params["errorText"] as? String ?? "failed")
                if let time, let begin = started[id] { request.milliseconds = (time - begin) * 1000 }
                open[id] = request
                finish(id)
            default:
                continue
            }
        }
        // Requests still under way are listed last, without a result.
        return Array((done + order.compactMap { open[$0] }).suffix(300))
    }

    /// Console messages and page errors since the last page load (Chrome's own log).
    func console() async throws -> [(level: String, text: String)] {
        guard devToolsLogAvailable else {
            throw LabError("This browser does not hand out its console log over WebDriver (only Chrome does).")
        }
        do { consoleEvents += try await client.log("browser") } catch {
            throw LabError("This browser does not hand out its console log over WebDriver (only Chrome does).")
        }
        return consoleEvents.suffix(100).map { (($0["level"] as? String ?? "").lowercased(), String(($0["message"] as? String ?? "").prefix(400))) }
    }

    /// Load timing of the current page, measured by the browser.
    func pageMetrics() async throws -> [String: Any] {
        let script = """
        const n = performance.getEntriesByType('navigation')[0] || {}, r = performance.getEntriesByType('resource');
        const paint = performance.getEntriesByType('paint').find(function (p) { return p.name === 'first-contentful-paint'; });
        const round = function (v) { return typeof v === 'number' && v > 0 ? Math.round(v) : null; };
        return JSON.stringify({url: location.href, title: document.title, status: n.responseStatus || null, redirects: n.redirectCount || 0,
          first_byte_ms: round(n.responseStart), dom_ready_ms: round(n.domContentLoadedEventEnd), load_ms: round(n.loadEventEnd),
          first_contentful_paint_ms: paint ? Math.round(paint.startTime) : null, document_bytes: n.transferSize || null,
          resources: r.length, resource_bytes: r.reduce(function (a, e) { return a + (e.transferSize || 0); }, 0),
          viewport: [window.innerWidth, window.innerHeight], document_size: [document.documentElement.scrollWidth, document.documentElement.scrollHeight]});
        """
        guard let text = try await client.execute(script) as? String, let data = text.data(using: .utf8),
              let object = (try? JSONSerialization.jsonObject(with: data)) as? [String: Any] else {
            throw LabError("The real browser returned no timing for this page.", recoverable: true)
        }
        return object
    }

    // MARK: Elements and forms

    static let driverInput = "the browser driver's own click and keys (real input events)"
    static let scriptInput = "a script in the page (the driver's own input did not reach the page in this browser, so the event is not marked as trusted)"

    private static func xpathText(_ text: String) -> String {
        if !text.contains("\"") { return "\"\(text)\"" }
        if !text.contains("'") { return "'\(text)'" }
        return "concat(" + text.components(separatedBy: "\"").map { "\"\($0)\"" }.joined(separator: ", '\"', ") + ")"
    }

    /// Finds an element by CSS selector, or by the text a person sees on a link, button or field label.
    private func element(selector: String?, text: String?) async throws -> String {
        if let selector, !selector.isEmpty {
            do { return try await client.findElement(using: "css selector", value: selector) } catch {
                throw LabError("Nothing on the page matches \"\(selector.prefix(120))\".")
            }
        }
        guard let text, !text.isEmpty else { throw LabError("Say which element: a CSS selector or the text on it.") }
        let literal = Self.xpathText(text)
        let clickable = "self::a or self::button or self::summary or self::label or @role='button' or @role='link' or @onclick"
        let paths = [
            "//*[\(clickable)][normalize-space(.)=\(literal)]",
            "//input[(@type='submit' or @type='button') and @value=\(literal)]",
            "//*[\(clickable)][contains(normalize-space(.), \(literal))]",
            "//*[@aria-label=\(literal) or @placeholder=\(literal) or @title=\(literal)]",
        ]
        for path in paths {
            if let id = try? await client.findElement(using: "xpath", value: path) { return id }
        }
        throw LabError("No link, button or field with the text \"\(text.prefix(120))\" is on the page.")
    }

    /// Clicks an element the way WebDriver does it: scrolled into view, at its centre, as a real input event.
    func click(selector: String? = nil, text: String? = nil) async throws {
        let id = try await element(selector: selector, text: text)
        let reference: [String: Any] = [WebDriverClient.elementKey: id]
        // A marker tells afterwards whether the driver's click really arrived at the element.
        let token = "c\(Int(Date().timeIntervalSince1970 * 1000))"
        _ = try? await client.execute("""
        window.__deviceLabClick = {doc: arguments[1], hit: false};
        arguments[0].addEventListener('click', function () { if (window.__deviceLabClick) window.__deviceLabClick.hit = true; }, {capture: true, once: true});
        return true;
        """, args: [reference, token])
        try await client.click(element: id)
        try? await Task.sleep(nanoseconds: 400_000_000)
        lastInput = Self.driverInput
        // "missed": same page, and no click event reached the element (seen with Safari on the iOS Simulator).
        let outcome = try? await client.execute("""
        const m = window.__deviceLabClick;
        if (!m || m.doc !== arguments[0]) return 'moved';
        return m.hit ? 'hit' : 'missed';
        """, args: [token]) as? String
        if outcome == "missed" {
            _ = try await client.execute("arguments[0].click(); return true;", args: [reference])
            lastInput = Self.scriptInput
            try? await Task.sleep(nanoseconds: 400_000_000)
        }
        await adoptNewWindow()
    }

    /// Types into a field (emptied first), optionally sending its form.
    func fill(selector: String? = nil, text label: String? = nil, value: String, submit: Bool = false) async throws {
        var id = try await element(selector: selector, text: label)
        // A label was named: type into the field it belongs to.
        if let field = try? await client.execute("""
        const e = arguments[0];
        if (e.matches('input, textarea, select, [contenteditable]')) return null;
        return e.control || e.querySelector('input, textarea, select') || null;
        """, args: [[WebDriverClient.elementKey: id]]) as? [String: Any], let inner = field[WebDriverClient.elementKey] as? String {
            id = inner
        }
        _ = try? await client.clear(element: id)
        try await client.sendKeys(element: id, text: value)
        lastInput = Self.driverInput
        // When the driver's keys did not arrive in a text field, the text is set by a script instead (and said so).
        let arrived = try? await client.execute("""
        const e = arguments[0], v = arguments[1];
        if (!e.matches('input, textarea') || ['file', 'checkbox', 'radio', 'date', 'time', 'color', 'range'].indexOf(e.type) >= 0) return true;
        if (e.value === v) return true;
        const proto = e.matches('textarea') ? HTMLTextAreaElement.prototype : HTMLInputElement.prototype;
        Object.getOwnPropertyDescriptor(proto, 'value').set.call(e, v);
        e.dispatchEvent(new Event('input', {bubbles: true}));
        e.dispatchEvent(new Event('change', {bubbles: true}));
        return false;
        """, args: [[WebDriverClient.elementKey: id], value])
        if let arrived, !JSONValue.bool(arrived) { lastInput = Self.scriptInput }
        if submit { try await submitForm(element: id) }
    }

    private func submitForm(element id: String) async throws {
        let sent = try await client.execute("""
        const f = arguments[0].form || arguments[0].closest('form');
        if (!f) return false;
        if (f.requestSubmit) f.requestSubmit(); else f.submit();
        return true;
        """, args: [[WebDriverClient.elementKey: id]])
        guard JSONValue.bool(sent) else { throw LabError("That field is not inside a form, so there is nothing to send.") }
        try? await Task.sleep(nanoseconds: 500_000_000)
    }

    /// Sends the form that holds the element (or the page's only form).
    func submit(selector: String? = nil) async throws {
        let id = try await element(selector: selector?.isEmpty == false ? selector : "form", text: nil)
        try await submitForm(element: id)
    }

    // MARK: Tabs

    /// The open tabs in order, and which one is in front.
    func tabList() async throws -> (handles: [String], current: Int) {
        let all = try await client.windowHandles()
        knownTabs = knownTabs.filter { all.contains($0) }
        if knownTabs.isEmpty, let first = all.first { knownTabs = [first]; mainWindow = first }
        return (knownTabs, knownTabs.firstIndex(of: mainWindow) ?? 0)
    }

    /// Opens a new tab and moves to it. The device profile and the test tag are set in the new tab as well.
    func openTab() async throws {
        let handle = try await client.newTab()
        knownTabs.append(handle)
        try await focus(handle)
    }

    func switchTab(to index: Int) async throws {
        let tabs = try await tabList().handles
        guard tabs.indices.contains(index) else { throw LabError("There is no tab \(index + 1); \(tabs.count) tab(s) are open.") }
        try await focus(tabs[index])
    }

    /// Closes the tab in front. The last tab stays open (closing it would end the browser).
    func closeTab() async throws {
        let tabs = try await tabList().handles
        guard tabs.count > 1 else { throw LabError("This is the only tab. Disconnect to close the browser.") }
        let closing = mainWindow
        try await client.closeWindow()
        knownTabs.removeAll { $0 == closing }
        try await focus(knownTabs.last ?? tabs[0])
    }

    private func focus(_ handle: String) async throws {
        try await client.switchWindow(handle)
        mainWindow = handle
        // Overrides set through DevTools belong to one tab: repeat them here.
        if let tagParameters { _ = try? await client.chromeCommand("Emulation.setUserAgentOverride", tagParameters) }
        if let profile, profile.locationEnabled {
            let location = profile.location
            _ = try? await client.chromeCommand("Emulation.setTimezoneOverride", ["timezoneId": location.timeZoneID])
            _ = try? await client.chromeCommand("Emulation.setGeolocationOverride", ["latitude": location.latitude, "longitude": location.longitude, "accuracy": 30])
            _ = try? await client.chromeCommand("Emulation.setLocaleOverride", ["locale": location.locale.replacingOccurrences(of: "_", with: "-")])
        }
    }
}

/// What kind of machine a device's page really ran on. Never guessed upwards: a profile on a computer's
/// Chrome is not called a phone, and an emulator is not called hardware.
enum ExecutionKind: String {
    case emulated = "emulated: Apple WebKit on this iPhone with the device's profile"
    case browserWithProfile = "genuine Chrome on a computer, showing this device's profile (real browser, not this phone)"
    case browserOwn = "genuine browser with its own identity"
    case virtualPhone = "virtual phone: a genuine Android system on an emulator"
    case physicalPhone = "physical phone (as the phone reports itself)"
    case simulatorSafari = "genuine Safari on Apple's iOS Simulator (virtual iPhone)"
    case physicalIPhone = "genuine Safari on an iPhone or iPad (as the device reports itself)"
    case androidUnknown = "genuine Chrome on Android (the browser does not say whether the phone is physical or an emulator)"

    /// For a connected real browser. `model` is what the browser's own client hints say; `simulator` is
    /// true when the user's settings ask for Apple's simulator.
    static func realBrowser(kind: RealEngine.Kind, platformName: String, ownUserAgent: String, model: String, simulator: Bool) -> ExecutionKind {
        if kind == .chromeProfile { return .browserWithProfile }
        let platform = platformName.lowercased(), agent = ownUserAgent.lowercased()
        if platform.contains("android") || agent.contains("android") {
            if model.isEmpty { return .androidUnknown }
            return isEmulatorName(model) ? .virtualPhone : .physicalPhone
        }
        if platform.contains("ios") || agent.contains("iphone") || agent.contains("ipad") { return simulator ? .simulatorSafari : .physicalIPhone }
        return .browserOwn
    }

    /// For a phone linked through Appium: its adb serial and the model it reports.
    static func phone(serial: String, model: String) -> ExecutionKind {
        serial.lowercased().hasPrefix("emulator-") || isEmulatorName(model) ? .virtualPhone : .physicalPhone
    }

    static func isEmulatorName(_ text: String) -> Bool {
        let t = text.lowercased()
        return ["sdk_gphone", "android sdk built for", "emulator", "generic_x86", "google_sdk", "sdk_phone"].contains { t.contains($0) }
    }
}
