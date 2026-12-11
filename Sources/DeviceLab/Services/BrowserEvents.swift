import Foundation
#if canImport(FoundationNetworking)
import FoundationNetworking
#endif

// Console messages, page errors and network requests of browsers that have no DevTools log (Safari).
//
// What Apple's tools were found to offer (measured on GitHub's Mac machines, see Docs/SAFARI_INSPECTION.md):
//   * Safari's driver has a live event stream (WebDriver BiDi) behind the switch
//     "safari:experimentalWebSocketUrl". On the iOS Simulator's Safari it reports every console message,
//     uncaught error and unhandled promise rejection with a timestamp, but without file, line or stack.
//   * The same stream accepts network subscriptions and then sends no network event at all.
//   * Safari's page timing list has no status codes.
// So two real sources are combined, and every line says which one it came from:
//   1. the browser's own event stream, when it connects;
//   2. a recorder that DeviceLab places inside the page after it has loaded. It sees what the page itself
//      sees from then on: console calls, errors with file/line/stack, and fetch/XHR requests with method,
//      status, failure and start/end time (also while they are still under way).
// Nothing is made up: what neither source reports is listed as not available.

/// One console message or page error, with where it was read from.
struct BrowserLogEntry {
    enum Origin: String {
        case devTools = "the browser's own DevTools log"
        case eventStream = "the browser's own event stream (WebDriver BiDi)"
        case pageRecorder = "a recorder DeviceLab placed in the page after it loaded"
    }
    /// error, warn, info, log or debug.
    var level: String
    /// "console" for console calls, "javascript" for uncaught errors and unhandled promise rejections.
    var kind: String
    var text: String
    /// Milliseconds since 1970, as the browser gave it.
    var timestamp: Double?
    var url: String?
    var line: Int?
    var column: Int?
    var stack: String?
    var origin: Origin
    /// True when the recorder's line was also reported by the browser's own event stream.
    var confirmedByEventStream = false

    var isError: Bool { level == "error" || level == "severe" }

    var json: [String: Any] {
        var out: [String: Any] = ["level": level, "kind": kind, "text": String(text.prefix(400)), "read_from": origin.rawValue]
        if let timestamp { out["time_ms_since_1970"] = timestamp.rounded() }
        if let url, !url.isEmpty { out["source_url"] = String(url.prefix(300)) }
        if let line { out["line"] = line }
        if let column { out["column"] = column }
        if let stack, !stack.isEmpty { out["stack"] = String(stack.prefix(1200)) }
        if confirmedByEventStream { out["also_in_the_browsers_event_stream"] = true }
        return out
    }

    /// One "log.entryAdded" event of the WebDriver BiDi standard.
    static func fromEventStream(_ params: [String: Any]) -> BrowserLogEntry? {
        guard let text = params["text"] as? String else { return nil }
        var entry = BrowserLogEntry(level: (params["level"] as? String ?? "info").lowercased(), kind: params["type"] as? String ?? "console",
                                    text: text, timestamp: JSONValue.double(params["timestamp"]), origin: .eventStream)
        if entry.level == "warning" { entry.level = "warn" }
        let frames = (params["stackTrace"] as? [String: Any])?["callFrames"] as? [[String: Any]] ?? []
        if let top = frames.first {
            entry.url = top["url"] as? String
            entry.line = JSONValue.double(top["lineNumber"]).map { Int($0) }
            entry.column = JSONValue.double(top["columnNumber"]).map { Int($0) }
            entry.stack = frames.prefix(12).map { "\($0["functionName"] as? String ?? "")@\($0["url"] as? String ?? ""):\(JSONValue.double($0["lineNumber"]).map { String(Int($0)) } ?? "?")" }.joined(separator: "\n")
        }
        return entry
    }

    /// One line of the in-page recorder.
    static func fromRecorder(_ item: [String: Any]) -> BrowserLogEntry? {
        guard let text = item["text"] as? String else { return nil }
        return BrowserLogEntry(level: item["level"] as? String ?? "log", kind: item["kind"] as? String ?? "console", text: text,
                               timestamp: JSONValue.double(item["t"]), url: item["url"] as? String,
                               line: JSONValue.double(item["line"]).map { Int($0) }, column: JSONValue.double(item["column"]).map { Int($0) },
                               stack: item["stack"] as? String, origin: .pageRecorder)
    }

    /// Both sources in time order. A recorder line that the event stream reported too is kept once
    /// (the recorder's copy, because it has the file, line and stack) and marked as confirmed.
    static func merged(stream: [BrowserLogEntry], recorder: [BrowserLogEntry]) -> [BrowserLogEntry] {
        var left = stream
        var out: [BrowserLogEntry] = []
        for var entry in recorder {
            if let index = left.firstIndex(where: { same($0, entry) }) {
                left.remove(at: index)
                entry.confirmedByEventStream = true
            }
            out.append(entry)
        }
        return (out + left).sorted { ($0.timestamp ?? 0) < ($1.timestamp ?? 0) }
    }

    private static func same(_ a: BrowserLogEntry, _ b: BrowserLogEntry) -> Bool {
        guard a.level == b.level, abs((a.timestamp ?? 0) - (b.timestamp ?? 0)) < 1500 else { return false }
        // Safari words an uncaught error as "TypeError: text"; the page's error event words it the same or without the type.
        return a.text == b.text || a.text.hasSuffix(b.text) || b.text.hasSuffix(a.text)
    }
}

/// The recorder placed in the page, and how its answer is read.
enum PageRecorder {
    /// Places the recorder once per page. It only watches; every call is passed on unchanged.
    static let install = """
    if (window.__devicelabRecorder) { return 'already there'; }
    var R = window.__devicelabRecorder = {installedAt: Date.now(), log: [], requests: [], seq: 0};
    function add(level, kind, text, url, line, column, stack) {
      if (R.log.length >= 300) { return; }
      R.log.push({level: level, kind: kind, text: String(text).slice(0, 2000), t: Date.now(), url: url || null, line: line || null, column: column || null,
                  stack: stack ? String(stack).slice(0, 4000) : null});
    }
    ['error', 'warn', 'info', 'log', 'debug'].forEach(function (name) {
      var original = console[name];
      if (typeof original !== 'function') { return; }
      console[name] = function () {
        try {
          var failure = null;
          var parts = Array.prototype.map.call(arguments, function (a) {
            if (a instanceof Error) { failure = failure || a; return a.name + ': ' + a.message; }
            if (a && typeof a === 'object') { try { return JSON.stringify(a); } catch (e) { return String(a); } }
            return String(a);
          });
          var stack = null;
          if (name === 'error' || name === 'warn') { stack = failure ? failure.stack : new Error().stack; }
          add(name, 'console', parts.join(' '), null, null, null, stack);
        } catch (e) {}
        return original.apply(console, arguments);
      };
    });
    window.addEventListener('error', function (e) {
      var t = e.target;
      if (t && t !== window && t.tagName && (t.src || t.href)) {
        if (R.requests.length < 400) {
          R.requests.push({id: ++R.seq, url: String(t.src || t.href), method: 'GET', kind: String(t.tagName).toLowerCase(), start: null, end: Date.now(),
                           failed: 'the page element reported a load error (this browser gives no reason)', seen: 'element'});
        }
        return;
      }
      add('error', 'javascript', e.message, e.filename, e.lineno, e.colno, e.error && e.error.stack);
    }, true);
    window.addEventListener('unhandledrejection', function (e) {
      var r = e.reason;
      add('error', 'javascript', 'Unhandled Promise Rejection: ' + (r && r.message ? (r.name || 'Error') + ': ' + r.message : String(r)), null, null, null, r && r.stack);
    });
    function absolute(u) { try { return new URL(String(u), location.href).href; } catch (e) { return String(u); } }
    if (typeof window.fetch === 'function') {
      var realFetch = window.fetch;
      window.fetch = function (input, init) {
        var entry = null;
        try {
          entry = {id: ++R.seq, url: absolute(input && input.url ? input.url : input), kind: 'fetch', start: Date.now(), seen: 'fetch',
                   method: String((init && init.method) || (input && input.method) || 'GET').toUpperCase()};
          if (R.requests.length < 400) { R.requests.push(entry); }
        } catch (e) { entry = null; }
        return realFetch.apply(this, arguments).then(function (response) {
          if (entry) { entry.status = response.status; entry.end = Date.now(); entry.redirected = !!response.redirected; entry.finalURL = response.url || null; }
          return response;
        }, function (error) {
          if (entry) { entry.failed = String((error && error.message) || error); entry.end = Date.now(); }
          throw error;
        });
      };
    }
    if (window.XMLHttpRequest) {
      var X = XMLHttpRequest.prototype, realOpen = X.open, realSend = X.send;
      X.open = function (method, url) {
        try { this.__devicelab = {method: String(method).toUpperCase(), url: absolute(url)}; } catch (e) {}
        return realOpen.apply(this, arguments);
      };
      X.send = function () {
        var x = this;
        try {
          var entry = {id: ++R.seq, url: (x.__devicelab || {}).url || '', method: (x.__devicelab || {}).method || 'GET', kind: 'xhr', start: Date.now(), seen: 'xhr'};
          if (R.requests.length < 400) { R.requests.push(entry); }
          x.addEventListener('loadend', function () {
            entry.end = Date.now();
            if (x.status) { entry.status = x.status; entry.finalURL = x.responseURL || null; entry.redirected = !!x.responseURL && x.responseURL !== entry.url; }
            else { entry.failed = 'no answer (network error, blocked or stopped)'; }
          });
        } catch (e) {}
        return realSend.apply(this, arguments);
      };
    }
    return 'placed';
    """

    /// Everything the page knows: the browser's timing list and the recorder's notes.
    static let read = """
    var R = window.__devicelabRecorder || null, origin = performance.timeOrigin || (performance.timing && performance.timing.navigationStart) || 0;
    var nav = performance.getEntriesByType('navigation')[0] || null;
    var out = {recorder: !!R, placedAt: R ? R.installedAt : null, now: Date.now(), page: location.href,
               statusCodesInTimingList: !!(nav && 'responseStatus' in nav), log: R ? R.log.slice(-200) : [], requests: R ? R.requests.slice(-300) : [], timing: []};
    if (nav) { out.timing.push({url: nav.name, kind: 'document', start: origin + nav.startTime, ms: nav.duration, bytes: nav.transferSize || null,
                               status: nav.responseStatus || null, redirects: nav.redirectCount || 0}); }
    performance.getEntriesByType('resource').slice(-300).forEach(function (r) {
      out.timing.push({url: r.name, kind: r.initiatorType, start: origin + r.startTime, ms: r.duration, bytes: r.transferSize || null, status: r.responseStatus || null});
    });
    return JSON.stringify(out);
    """

    struct Reading {
        var recorderPresent = false
        var statusCodesInTimingList = false
        var requests: [RealRequest] = []
        var log: [BrowserLogEntry] = []
    }

    /// Turns the page's answer into request lines. `opened` is the address DeviceLab asked the browser to open.
    static func reading(from text: String, opened: String?) -> Reading? {
        guard let data = text.data(using: .utf8), let root = (try? JSONSerialization.jsonObject(with: data)) as? [String: Any] else { return nil }
        var reading = Reading()
        reading.recorderPresent = JSONValue.bool(root["recorder"])
        reading.statusCodesInTimingList = JSONValue.bool(root["statusCodesInTimingList"])
        reading.log = (root["log"] as? [[String: Any]] ?? []).compactMap(BrowserLogEntry.fromRecorder)
        var noted = root["requests"] as? [[String: Any]] ?? []
        var lines: [RealRequest] = []
        for item in root["timing"] as? [[String: Any]] ?? [] {
            let url = item["url"] as? String ?? ""
            let kind = item["kind"] as? String ?? ""
            var request = RealRequest(url: url, status: JSONValue.double(item["status"]).map { Int($0) }, kind: kind,
                                      bytes: JSONValue.double(item["bytes"]).map { Int($0) }, milliseconds: JSONValue.double(item["ms"]))
            request.startedAt = JSONValue.double(item["start"])
            request.seenBy = "the browser's timing list"
            if kind == "document" {
                let hops = Int(JSONValue.double(item["redirects"]) ?? 0)
                if hops > 0, let opened, !opened.isEmpty, opened != url {
                    // The browser says the page load was redirected; the first address is the one DeviceLab opened.
                    var hop = RealRequest(url: opened, kind: "document")
                    hop.redirectedTo = url
                    hop.seenBy = "the address DeviceLab opened, and the browser's count of \(hops) redirect\(hops == 1 ? "" : "s") for this page load"
                    hop.note = "This browser does not give the redirect's own status code."
                    lines.append(hop)
                }
            } else if let index = noted.firstIndex(where: { ($0["finalURL"] as? String ?? $0["url"] as? String) == url && $0["seen"] as? String != "element" && $0["end"] != nil }) {
                // The recorder saw the same request being made: add what only it knows.
                let extra = noted.remove(at: index)
                request.method = extra["method"] as? String ?? "GET"
                request.status = request.status ?? JSONValue.double(extra["status"]).map { Int($0) }
                request.failure = extra["failed"] as? String
                request.seenBy = "the browser's timing list and the page recorder"
                if JSONValue.bool(extra["redirected"]), let first = extra["url"] as? String, first != url {
                    var hop = RealRequest(url: first, method: request.method, kind: kind)
                    hop.redirectedTo = url
                    hop.seenBy = "the page recorder"
                    hop.note = "This browser does not give the redirect's own status code."
                    hop.startedAt = JSONValue.double(extra["start"])
                    lines.append(hop)
                }
            } else if let index = noted.firstIndex(where: { $0["url"] as? String == url && $0["seen"] as? String == "element" }) {
                request.failure = noted.remove(at: index)["failed"] as? String
                request.seenBy = "the browser's timing list and the page element's error"
            }
            lines.append(request)
        }
        // What only the recorder saw: requests still under way, failed ones, and ones the timing list left out.
        for extra in noted {
            var request = RealRequest(url: extra["finalURL"] as? String ?? extra["url"] as? String ?? "", method: extra["method"] as? String ?? "GET",
                                      status: JSONValue.double(extra["status"]).map { Int($0) }, kind: extra["kind"] as? String ?? "")
            request.failure = extra["failed"] as? String
            request.startedAt = JSONValue.double(extra["start"])
            if let start = JSONValue.double(extra["start"]), let end = JSONValue.double(extra["end"]) { request.milliseconds = end - start }
            request.inProgress = extra["end"] == nil || extra["end"] is NSNull
            request.seenBy = (extra["seen"] as? String) == "element" ? "the page element's error" : "the page recorder"
            if JSONValue.bool(extra["redirected"]), let first = extra["url"] as? String, first != request.url {
                var hop = RealRequest(url: first, method: request.method, kind: request.kind)
                hop.redirectedTo = request.url
                hop.seenBy = "the page recorder"
                hop.note = "This browser does not give the redirect's own status code."
                hop.startedAt = request.startedAt
                lines.append(hop)
            }
            lines.append(request)
        }
        reading.requests = Array(lines.suffix(300))
        return reading
    }
}

/// The live event stream of a browser's driver (WebDriver BiDi over a WebSocket).
final class BrowserEventStream {
    /// Why the stream is not in use, in plain words (empty while it works).
    private(set) var problem = ""
    private(set) var connected = false
    private let lock = NSLock()
    private var entries: [BrowserLogEntry] = []
    private var answers: [Int: [String: Any]] = [:]
    private(set) var eventCounts: [String: Int] = [:]

    /// Log lines received so far (kept until `clear`).
    func log() -> [BrowserLogEntry] {
        lock.lock(); defer { lock.unlock() }
        return entries
    }

    func clear() {
        lock.lock(); entries.removeAll(); lock.unlock()
    }

    /// Reads one message of the stream. Internal so that tests can feed it real recorded messages.
    func receive(text: String) {
        guard let data = text.data(using: .utf8), let message = (try? JSONSerialization.jsonObject(with: data)) as? [String: Any] else { return }
        lock.lock(); defer { lock.unlock() }
        if let id = JSONValue.double(message["id"]).map({ Int($0) }) {
            answers[id] = message
            return
        }
        guard let method = message["method"] as? String, let params = message["params"] as? [String: Any] else { return }
        eventCounts[method, default: 0] += 1
        if method == "log.entryAdded", let entry = BrowserLogEntry.fromEventStream(params) {
            entries.append(entry)
            if entries.count > 500 { entries.removeFirst(entries.count - 500) }
        }
    }

    private func answer(_ id: Int) -> [String: Any]? {
        lock.lock(); defer { lock.unlock() }
        return answers[id]
    }

    #if canImport(Darwin)
    private var session: URLSession?
    private var task: URLSessionWebSocketTask?

    /// Connects and asks for log events. Returns false (with `problem` set) when the browser offers no stream.
    func start(url: URL, authorization: String?, certificatePin: String) async -> Bool {
        var request = URLRequest(url: url)
        request.timeoutInterval = 20
        if let authorization { request.setValue(authorization, forHTTPHeaderField: "Authorization") }
        let session = WebDriverClient.transport(certificatePin: certificatePin, timeout: 3600)
        let task = session.webSocketTask(with: request)
        self.session = session
        self.task = task
        task.resume()
        listen(task)
        // Each kind of event is asked for on its own, so that one refusal does not lose the others.
        send(task, id: 1, method: "session.subscribe", params: ["events": ["log.entryAdded"]])
        send(task, id: 2, method: "session.subscribe", params: ["events": ["browsingContext.load"]])
        for _ in 0..<40 {
            if let first = answer(1) {
                if first["type"] as? String == "success" {
                    connected = true
                    return true
                }
                problem = "The browser's event stream refused log events: \(first["message"] as? String ?? first["error"] as? String ?? "no reason given")"
                stop()
                return false
            }
            if !problem.isEmpty { break }
            try? await Task.sleep(nanoseconds: 150_000_000)
        }
        if problem.isEmpty { problem = "The browser's event stream did not answer." }
        stop()
        return false
    }

    private func send(_ task: URLSessionWebSocketTask, id: Int, method: String, params: [String: Any]) {
        guard let data = try? JSONSerialization.data(withJSONObject: ["id": id, "method": method, "params": params]), let text = String(data: data, encoding: .utf8) else { return }
        task.send(.string(text)) { [weak self] error in
            if let error, let self, !self.connected { self.problem = "The browser's event stream could not be reached: \(error.localizedDescription)" }
        }
    }

    private func listen(_ task: URLSessionWebSocketTask) {
        task.receive { [weak self] result in
            guard let self else { return }
            switch result {
            case .success(.string(let text)):
                self.receive(text: text)
            case .success(.data(let data)):
                if let text = String(data: data, encoding: .utf8) { self.receive(text: text) }
            case .success:
                break
            case .failure(let error):
                if self.problem.isEmpty { self.problem = "The browser's event stream closed: \(error.localizedDescription)" }
                self.connected = false
                return
            }
            self.listen(task)
        }
    }

    func stop() {
        connected = false
        task?.cancel(with: .goingAway, reason: nil)
        session?.invalidateAndCancel()
        task = nil
        session = nil
    }
    #else
    func start(url: URL, authorization: String?, certificatePin: String) async -> Bool {
        problem = "The event stream is read by the iPhone/Mac build of DeviceLab only."
        return false
    }

    func stop() { connected = false }
    #endif
}
