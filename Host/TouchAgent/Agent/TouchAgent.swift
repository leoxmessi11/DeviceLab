import XCTest
import Network

/// DeviceLab Touch Agent.
///
/// A UI test (Apple's XCUITest) that stays running and performs real touches on the screen of an
/// iPhone simulator, or of an iPhone connected to a Mac. Taps, swipes and typing done here go through
/// iOS's own input system, exactly like a finger and the on-screen keyboard: pages see trusted events.
///
/// It listens on this Mac only (127.0.0.1). The DeviceLab Bridge passes commands to it.
///
///   GET  /status       is the agent ready, how big is the screen, where is Safari's web area
///   POST /activate     bring Safari to the front
///   POST /tap          {"x":…, "y":…} a screen point, or {"label":"Sign in"} something on the page by its name
///   POST /press        {"x":…, "y":…, "seconds":1.0} a long press
///   POST /swipe        {"x1":…, "y1":…, "x2":…, "y2":…} a finger drag (this is how a page is scrolled)
///   POST /type         {"text":"…"} typing on the keyboard into the field that has the cursor
///   GET  /screenshot   the screen as a PNG
///   GET  /tree         what iOS's accessibility sees on screen (for finding names)
///   POST /stop         end the agent
final class DeviceLabTouchAgent: XCTestCase {
    private let safari = XCUIApplication(bundleIdentifier: "com.apple.mobilesafari")
    private let springboard = XCUIApplication(bundleIdentifier: "com.apple.springboard")

    func testServe() throws {
        continueAfterFailure = true
        let environment = ProcessInfo.processInfo.environment
        let port = UInt16(environment["DEVICELAB_AGENT_PORT"] ?? "") ?? 8799
        let minutes = Double(environment["DEVICELAB_AGENT_MINUTES"] ?? "") ?? 30
        let server = try AgentServer(port: port, token: environment["DEVICELAB_AGENT_TOKEN"] ?? "")
        server.start()
        let end = Date().addingTimeInterval(minutes * 60)
        // XCUITest calls must be made on the main thread, so requests are handled here one at a time.
        while !server.stopRequested && Date() < end {
            if let job = server.nextJob() {
                let answer = handle(job.request)
                job.finish(answer)
                if job.request.path == "/stop" { server.stopRequested = true }
            } else {
                RunLoop.current.run(until: Date().addingTimeInterval(0.02))
            }
        }
        RunLoop.current.run(until: Date().addingTimeInterval(0.3))
        server.stop()
    }

    // MARK: Commands

    private func handle(_ request: AgentRequest) -> AgentAnswer {
        let body = (try? JSONSerialization.jsonObject(with: request.body)) as? [String: Any] ?? [:]
        switch (request.method, request.path) {
        case ("GET", "/status"):
            return .json(status())
        case ("POST", "/activate"):
            safari.activate()
            return .json(["ok": true, "safari_state": stateName(safari.state)])
        case ("POST", "/tap"):
            if let label = body["label"] as? String { return tap(label: label) }
            guard let x = number(body["x"]), let y = number(body["y"]) else { return .problem("Give x and y, or a label.") }
            point(x, y).tap()
            return .json(["ok": true, "tapped": ["x": x, "y": y], "input": "XCUITest touch on the screen"])
        case ("POST", "/press"):
            guard let x = number(body["x"]), let y = number(body["y"]) else { return .problem("Give x and y.") }
            point(x, y).press(forDuration: number(body["seconds"]) ?? 1.0)
            return .json(["ok": true, "input": "XCUITest touch on the screen"])
        case ("POST", "/swipe"):
            guard let x1 = number(body["x1"]), let y1 = number(body["y1"]), let x2 = number(body["x2"]), let y2 = number(body["y2"]) else {
                return .problem("Give x1, y1, x2 and y2.")
            }
            point(x1, y1).press(forDuration: 0.05, thenDragTo: point(x2, y2), withVelocity: .default, thenHoldForDuration: 0.1)
            return .json(["ok": true, "input": "XCUITest finger drag on the screen"])
        case ("POST", "/type"):
            guard let text = body["text"] as? String, !text.isEmpty else { return .problem("Give the text.") }
            return type(text)
        case ("GET", "/screenshot"):
            return .png(XCUIScreen.main.screenshot().pngRepresentation)
        case ("GET", "/tree"):
            return .json(["tree": String(safari.debugDescription.prefix(40_000))])
        case ("POST", "/stop"):
            return .json(["ok": true, "stopping": true])
        default:
            return .problem("The touch agent has no such command.", status: 404)
        }
    }

    private func status() -> [String: Any] {
        var answer: [String: Any] = ["ready": true, "agent": "DeviceLab Touch Agent (Apple XCUITest)", "safari_state": stateName(safari.state)]
        let screen = springboard.frame
        answer["screen"] = ["width": screen.width, "height": screen.height]
        if safari.state == .runningForeground {
            let web = safari.webViews.firstMatch
            if web.exists {
                let frame = web.frame
                answer["web_area"] = ["x": frame.minX, "y": frame.minY, "width": frame.width, "height": frame.height]
            }
            answer["keyboard_open"] = safari.keyboards.firstMatch.exists
        }
        return answer
    }

    private func tap(label: String) -> AgentAnswer {
        guard safari.state == .runningForeground else { return .problem("Safari is not on screen.", status: 409) }
        let exact = NSPredicate(format: "label ==[c] %@ OR title ==[c] %@ OR placeholderValue ==[c] %@ OR identifier == %@", label, label, label, label)
        let partly = NSPredicate(format: "label CONTAINS[c] %@", label)
        let inside = safari.webViews.firstMatch.descendants(matching: .any)
        var found = inside.matching(exact).firstMatch
        if !found.waitForExistence(timeout: 4) { found = inside.matching(partly).firstMatch }
        guard found.exists else { return .problem("Nothing on the page is called \"\(label)\".", status: 404) }
        // Everything about the element is read before the tap: the tap may load another page, and then it is gone.
        let frame = found.frame
        let label = found.label
        let kind = kindName(found.elementType)
        if found.isHittable {
            found.tap()
        } else {
            point(Double(frame.midX), Double(frame.midY)).tap()
        }
        return .json(["ok": true, "found": ["label": label, "kind": kind, "x": frame.minX, "y": frame.minY, "width": frame.width, "height": frame.height],
                      "input": "XCUITest touch on the element iOS's accessibility names \"\(label)\""])
    }

    private func type(_ text: String) -> AgentAnswer {
        guard safari.state == .runningForeground else { return .problem("Safari is not on screen.", status: 409) }
        let keyboardOpen = safari.keyboards.firstMatch.waitForExistence(timeout: 2)
        // Without a field that has the cursor, XCUITest reports a failure. It is turned into an answer, not a crash.
        let options = XCTExpectedFailure.Options()
        options.isStrict = false
        var typed = true
        XCTExpectFailure("Typing needs a text field that has the cursor.", options: options) {
            safari.typeText(text)
        }
        if !keyboardOpen && !safari.keyboards.firstMatch.exists { typed = false }
        return .json(["ok": true, "keyboard_open": keyboardOpen, "typed_with_keyboard_on_screen": typed,
                      "input": "XCUITest keyboard typing"])
    }

    // MARK: Helpers

    private func point(_ x: Double, _ y: Double) -> XCUICoordinate {
        springboard.coordinate(withNormalizedOffset: CGVector(dx: 0, dy: 0)).withOffset(CGVector(dx: x, dy: y))
    }

    private func number(_ value: Any?) -> Double? {
        if let n = value as? NSNumber { return n.doubleValue }
        if let s = value as? String { return Double(s) }
        return nil
    }

    private func stateName(_ state: XCUIApplication.State) -> String {
        switch state {
        case .runningForeground: return "on screen"
        case .runningBackground, .runningBackgroundSuspended: return "in the background"
        case .notRunning: return "not running"
        default: return "unknown"
        }
    }

    private func kindName(_ type: XCUIElement.ElementType) -> String {
        switch type {
        case .button: return "button"
        case .link: return "link"
        case .textField, .secureTextField, .searchField: return "text field"
        case .textView: return "text area"
        case .staticText: return "text"
        case .image: return "image"
        case .switch, .checkBox: return "switch"
        default: return "other (\(type.rawValue))"
        }
    }
}

// MARK: - A very small HTTP server (this Mac only)

struct AgentRequest {
    let method: String
    let path: String
    let headers: [String: String]
    let body: Data
}

enum AgentAnswer {
    case json([String: Any])
    case png(Data)
    case problem(String, status: Int = 400)
}

final class AgentJob {
    let request: AgentRequest
    private let connection: NWConnection

    init(request: AgentRequest, connection: NWConnection) {
        self.request = request
        self.connection = connection
    }

    func finish(_ answer: AgentAnswer) {
        var status = 200
        var type = "application/json; charset=utf-8"
        var body = Data()
        switch answer {
        case .json(let object):
            body = (try? JSONSerialization.data(withJSONObject: object)) ?? Data("{}".utf8)
        case .png(let data):
            type = "image/png"
            body = data
        case .problem(let message, let code):
            status = code
            body = (try? JSONSerialization.data(withJSONObject: ["ok": false, "problem": message])) ?? Data("{}".utf8)
        }
        let head = "HTTP/1.1 \(status) \(status == 200 ? "OK" : "Error")\r\nContent-Type: \(type)\r\nContent-Length: \(body.count)\r\nConnection: close\r\n\r\n"
        let connection = self.connection
        connection.send(content: Data(head.utf8) + body, completion: .contentProcessed { _ in connection.cancel() })
    }
}

final class AgentServer {
    private let listener: NWListener
    private let token: String
    private let queue = DispatchQueue(label: "devicelab.touchagent")
    private let lock = NSLock()
    private var jobs: [AgentJob] = []
    var stopRequested = false

    init(port: UInt16, token: String) throws {
        let parameters = NWParameters.tcp
        parameters.allowLocalEndpointReuse = true
        // Loopback only: nothing outside this Mac can reach the agent.
        parameters.requiredLocalEndpoint = NWEndpoint.hostPort(host: NWEndpoint.Host("127.0.0.1"), port: NWEndpoint.Port(rawValue: port) ?? 8799)
        listener = try NWListener(using: parameters)
        self.token = token
    }

    func start() {
        listener.newConnectionHandler = { [weak self] connection in
            guard let self else { return }
            connection.start(queue: self.queue)
            self.read(connection, Data())
        }
        listener.start(queue: queue)
    }

    func stop() { listener.cancel() }

    func nextJob() -> AgentJob? {
        lock.lock()
        defer { lock.unlock() }
        return jobs.isEmpty ? nil : jobs.removeFirst()
    }

    private func read(_ connection: NWConnection, _ soFar: Data) {
        connection.receive(minimumIncompleteLength: 1, maximumLength: 65_536) { [weak self] data, _, isComplete, error in
            guard let self else { return }
            var buffer = soFar
            if let data { buffer.append(data) }
            if let request = AgentServer.parse(buffer) {
                let job = AgentJob(request: request, connection: connection)
                if !self.token.isEmpty && request.headers["x-agent-token"] != self.token {
                    job.finish(.problem("The agent token is missing or wrong.", status: 401))
                    return
                }
                self.lock.lock()
                self.jobs.append(job)
                self.lock.unlock()
                return
            }
            if isComplete || error != nil || buffer.count > 1_000_000 {
                connection.cancel()
                return
            }
            self.read(connection, buffer)
        }
    }

    static func parse(_ data: Data) -> AgentRequest? {
        let bytes = [UInt8](data)
        let marker: [UInt8] = [13, 10, 13, 10]
        guard bytes.count >= 4 else { return nil }
        var headEnd = -1
        var index = 0
        while index <= bytes.count - 4 {
            if bytes[index] == marker[0] && bytes[index + 1] == marker[1] && bytes[index + 2] == marker[2] && bytes[index + 3] == marker[3] {
                headEnd = index
                break
            }
            index += 1
        }
        guard headEnd >= 0 else { return nil }
        let head = String(decoding: bytes[0..<headEnd], as: UTF8.self)
        let lines = head.components(separatedBy: "\r\n")
        let first = lines[0].split(separator: " ")
        guard first.count >= 2 else { return nil }
        var headers: [String: String] = [:]
        for line in lines.dropFirst() {
            let parts = line.split(separator: ":", maxSplits: 1)
            if parts.count == 2 { headers[parts[0].lowercased()] = parts[1].trimmingCharacters(in: .whitespaces) }
        }
        let length = Int(headers["content-length"] ?? "0") ?? 0
        let bodyStart = headEnd + 4
        guard bytes.count - bodyStart >= length else { return nil }
        let path = String(first[1].split(separator: "?").first ?? "/")
        return AgentRequest(method: String(first[0]), path: path, headers: headers, body: Data(bytes[bodyStart..<(bodyStart + length)]))
    }
}
