import XCTest
import SwiftUI
import UIKit
@testable import DeviceLab

/// Checks added with the "finish what was blocked" work: the streamed Claude answer, the key test,
/// and that the API key never ends up in anything the app shows or saves.
extension DeviceLabQATests {

    private func event(_ json: String) -> [String: Any] {
        (try? JSONSerialization.jsonObject(with: Data(json.utf8))) as? [String: Any] ?? [:]
    }

    /// A Swift string as a JSON string, quotes included.
    private func quoted(_ text: String) -> String {
        String(data: (try? JSONSerialization.data(withJSONObject: [text])) ?? Data("[\"\"]".utf8), encoding: .utf8).map { String($0.dropFirst().dropLast()) } ?? "\"\""
    }

    /// The events the real API streams for: a thinking block, a sentence, and one tool call.
    private func toolCallEvents(tool: String, inputPieces: [String], text: String) -> [[String: Any]] {
        let half = text.index(text.startIndex, offsetBy: text.count / 2)
        var lines = [
            #"{"type":"message_start","message":{"id":"msg_stream","type":"message","role":"assistant","model":"test","content":[],"stop_reason":null,"usage":{"input_tokens":10,"output_tokens":1}}}"#,
            #"{"type":"ping"}"#,
            #"{"type":"content_block_start","index":0,"content_block":{"type":"thinking","thinking":"","signature":""}}"#,
            #"{"type":"content_block_delta","index":0,"delta":{"type":"thinking_delta","thinking":"The user wants a device started."}}"#,
            #"{"type":"content_block_delta","index":0,"delta":{"type":"signature_delta","signature":"sig-abc123"}}"#,
            #"{"type":"content_block_stop","index":0}"#,
            #"{"type":"content_block_start","index":1,"content_block":{"type":"text","text":""}}"#,
            #"{"type":"content_block_delta","index":1,"delta":{"type":"text_delta","text":"# + quoted(String(text[..<half])) + "}}",
            #"{"type":"content_block_delta","index":1,"delta":{"type":"text_delta","text":"# + quoted(String(text[half...])) + "}}",
            #"{"type":"content_block_stop","index":1}"#,
            #"{"type":"content_block_start","index":2,"content_block":{"type":"tool_use","id":"toolu_stream_1","name":"# + quoted(tool) + #","input":{}}}"#,
        ]
        for piece in inputPieces {
            lines.append(#"{"type":"content_block_delta","index":2,"delta":{"type":"input_json_delta","partial_json":"# + quoted(piece) + "}}")
        }
        lines += [
            #"{"type":"content_block_stop","index":2}"#,
            #"{"type":"message_delta","delta":{"stop_reason":"tool_use","stop_sequence":null},"usage":{"output_tokens":42}}"#,
            #"{"type":"message_stop"}"#,
        ]
        return lines.map(event)
    }

    private func textEvents(_ text: String, finished: Bool = true) -> [[String: Any]] {
        var lines = [
            #"{"type":"message_start","message":{"id":"msg_stream_2","type":"message","role":"assistant","content":[],"usage":{"input_tokens":5}}}"#,
            #"{"type":"content_block_start","index":0,"content_block":{"type":"text","text":""}}"#,
            #"{"type":"content_block_delta","index":0,"delta":{"type":"text_delta","text":"# + quoted(text) + "}}",
        ]
        if finished {
            lines += [#"{"type":"content_block_stop","index":0}"#, #"{"type":"message_delta","delta":{"stop_reason":"end_turn"},"usage":{"output_tokens":7}}"#, #"{"type":"message_stop"}"#]
        }
        return lines.map(event)
    }

    func test23_ClaudeStreamingAndKey() async throws {
        let app = Env.app!
        let claude = app.claude
        let area = "Claude API: streaming and key"
        let how = "Scripted stand-in for api.anthropic.com inside the test run (not the real service)"

        // 1. Putting a streamed answer back together.
        var stream = ClaudeStreamAssembler()
        for event in toolCallEvents(tool: "start_sessions", inputPieces: ["{\"device_", "ids\": [", "3]}"], text: "Starting device three.") {
            let json = String(data: try JSONSerialization.data(withJSONObject: event), encoding: .utf8)!
            stream.feed(line: "event: \(event["type"] as? String ?? "")")
            stream.feed(line: "data: \(json)")
            stream.feed(line: "")
        }
        let message = stream.finishedMessage()
        let content = message["content"] as? [[String: Any]] ?? []
        let input = content.last?["input"] as? [String: Any]
        QA.expect(area, "A streamed answer is rebuilt: thinking with its signature, the text, and the tool call's input",
                  stream.isComplete && stream.error == nil && content.count == 3
                    && content[0]["thinking"] as? String == "The user wants a device started." && content[0]["signature"] as? String == "sig-abc123"
                    && content[1]["text"] as? String == "Starting device three."
                    && content[2]["name"] as? String == "start_sessions" && (input?["device_ids"] as? [Int]) == [3]
                    && message["stop_reason"] as? String == "tool_use" && ((message["usage"] as? [String: Any])?["output_tokens"] as? Int) == 42,
                  "blocks: \(content.map { $0["type"] as? String ?? "?" }), input: \(input ?? [:]), stop: \(message["stop_reason"] ?? "?"); \(how)")

        var cut = ClaudeStreamAssembler()
        for event in textEvents("Half an ans", finished: false) { cut.apply(event) }
        var broken = ClaudeStreamAssembler()
        for event in toolCallEvents(tool: "navigate", inputPieces: ["{\"url\": \"http://exa"], text: "ok") { broken.apply(event) }
        var failed = ClaudeStreamAssembler()
        failed.feed(line: "data: {\"type\":\"error\",\"error\":{\"type\":\"overloaded_error\",\"message\":\"Overloaded\"}}")
        QA.expect(area, "A cut-off stream, a half-sent tool call and an error inside the stream are each recognised",
                  !cut.isComplete && broken.brokenToolInputs == ["navigate"] && failed.error?.type == "overloaded_error",
                  "cut-off complete: \(cut.isComplete); half-sent tool calls: \(broken.brokenToolInputs); stream error: \(failed.error?.type ?? "none")")

        // 2. The whole loop, with the answer arriving as a stream.
        let before = (session: claude.urlSession, key: claude.apiKeyOverride, consent: app.data.settings.claudeConsentGiven)
        let config = URLSessionConfiguration.ephemeral
        config.protocolClasses = [MockClaudeAPI.self]
        claude.urlSession = URLSession(configuration: config)
        let secret = "sk-ant-test-STREAMKEY-do-not-leak-0123456789"
        claude.apiKeyOverride = secret
        app.data.settings.claudeConsentGiven = true
        if app.runtime(3)!.isActive { try? app.stopSession(3, actor: .user) }
        MockClaudeAPI.requests = []; MockClaudeAPI.urls = []
        MockClaudeAPI.replies = [
            MockClaudeAPI.stream(toolCallEvents(tool: "start_sessions", inputPieces: ["{\"device_ids\"", ": [3]}"], text: "Starting device three.")),
            MockClaudeAPI.stream(textEvents("Device 3 is running.")),
        ]
        claude.clearConversation()
        claude.send("Start device 3")
        await claude.waitUntilIdle()
        let requests = MockClaudeAPI.requests
        QA.expect(area, "The app asks for a streamed answer", requests.first?.body["stream"] as? Bool == true && claude.lastAnswerWasStreamed,
                  "request says stream: \(requests.first?.body["stream"] ?? "missing"); last answer streamed: \(claude.lastAnswerWasStreamed)")
        QA.expect(area, "A tool call that arrived in pieces really runs (device 3 started), and the final streamed sentence is shown",
                  app.runtime(3)!.isActive && claude.items.last { $0.kind == .assistant }?.text == "Device 3 is running.",
                  "device 3: \(app.runtime(3)!.status.rawValue); last answer: \(claude.items.last { $0.kind == .assistant }?.text ?? "none")")
        let secondMessages = requests.count > 1 ? (requests[1].body["messages"] as? [[String: Any]] ?? []) : []
        let assistantTurn = secondMessages.first { $0["role"] as? String == "assistant" }?["content"] as? [[String: Any]] ?? []
        QA.expect(area, "The thinking block goes back to the API unchanged, signature included (the API requires this)",
                  assistantTurn.first?["type"] as? String == "thinking" && assistantTurn.first?["signature"] as? String == "sig-abc123",
                  "first block sent back: \(assistantTurn.first?["type"] ?? "none"), signature \(assistantTurn.first?["signature"] ?? "missing")")

        // 3. Trouble in the middle of a stream.
        MockClaudeAPI.requests = []
        MockClaudeAPI.replies = [
            MockClaudeAPI.Reply(status: 200, json: [:], sse: "event: error\ndata: {\"type\":\"error\",\"error\":{\"type\":\"overloaded_error\",\"message\":\"Overloaded\"}}\n\n"),
            MockClaudeAPI.stream(textEvents("Half an ans", finished: false)),
            MockClaudeAPI.stream(textEvents("Whole answer after two retries.")),
        ]
        claude.send("Ping")
        await claude.waitUntilIdle()
        QA.expect(area, "An overload inside the stream and a cut-off stream are both retried; half an answer is never shown as the answer",
                  MockClaudeAPI.requests.count == 3 && claude.items.last?.text == "Whole answer after two retries." && !claude.items.contains { $0.text.contains("Half an ans") },
                  "\(MockClaudeAPI.requests.count) requests; last: \(claude.items.last?.text ?? "none")")

        MockClaudeAPI.requests = []
        MockClaudeAPI.replies = [MockClaudeAPI.stream(toolCallEvents(tool: "start_sessions", inputPieces: ["{\"device_ids\": [4"], text: "Starting."))]
        let fourWasActive = app.runtime(4)!.isActive
        if fourWasActive { try? app.stopSession(4, actor: .user) }
        claude.send("Start device 4")
        await claude.waitUntilIdle()
        QA.expect(area, "A tool call cut off half-way is not run", !app.runtime(4)!.isActive && claude.items.last?.kind == .error,
                  "device 4: \(app.runtime(4)!.status.rawValue); shown: \(claude.items.last?.text ?? "none")")

        // 4. The key test.
        MockClaudeAPI.requests = []; MockClaudeAPI.urls = []
        MockClaudeAPI.replies = [MockClaudeAPI.Reply(status: 200, json: ["id": app.data.settings.claudeModel, "display_name": "Test Model", "type": "model"]),
                                 MockClaudeAPI.Reply(status: 401, json: ["type": "error", "error": ["type": "authentication_error", "message": "invalid x-api-key"]])]
        let good = await claude.testConnection()
        let bad = await claude.testConnection()
        QA.expect(area, "\"Test the key\" asks only for the model's entry and reports a working and a rejected key correctly",
                  good.ok && good.message.contains("Test Model") && !bad.ok && bad.message.contains("401")
                    && MockClaudeAPI.urls.allSatisfy { $0.hasSuffix("/v1/models/" + app.data.settings.claudeModel) } && MockClaudeAPI.requests.allSatisfy { $0.body.isEmpty },
                  "good: \(good.message) | bad: \(bad.message) | asked: \(MockClaudeAPI.urls.first ?? "nothing")")

        // 5. The key stays out of everything the app shows and saves.
        MockClaudeAPI.replies = [MockClaudeAPI.Reply(status: 401, json: ["type": "error", "error": ["type": "authentication_error", "message": "invalid x-api-key"]])]
        claude.send("Ping again")
        await claude.waitUntilIdle()
        let shown = claude.items.map { $0.text + ($0.toolInput ?? "") }.joined(separator: "\n") + claude.statusText + good.message + bad.message + (app.banner ?? "")
        let saved = String(data: (try? JSONEncoder().encode(app.data)) ?? Data(), encoding: .utf8) ?? ""
        let sentInBodies = MockClaudeAPI.requests.contains { ClaudeController.compactJSON($0.body).contains(secret) }
        QA.expect(area, "The API key is in no chat line, no status text, no saved app data and no request body (only in the x-api-key header)",
                  !shown.contains(secret) && !saved.contains(secret) && !saved.isEmpty && !sentInBodies,
                  "shown text: \(shown.count) characters, saved data: \(saved.count) characters, both searched for the key")

        claude.clearConversation()
        try? app.stopSession(3, actor: .user)
        claude.urlSession = before.session
        claude.apiKeyOverride = before.key
        app.data.settings.claudeConsentGiven = before.consent
    }

    // MARK: 24. Safari inspection: the browser's event stream and the page recorder

    func test24_SafariInspectionAndReportRules() async throws {
        let area = "Safari inspection (reading code)"
        // Messages exactly as Safari 26.2 sent them on the test Mac (probe run, WebDriver BiDi).
        let stream = BrowserEventStream()
        stream.receive(text: #"{"method":"log.entryAdded","params":{"level":"error","source":"","text":"net-test console error","timestamp":1797016765567.2148,"type":"console","method":"error"},"type":"event"}"#)
        stream.receive(text: #"{"method":"log.entryAdded","params":{"level":"error","source":"","text":"TypeError: probe uncaught error","timestamp":1797016773528.1948,"type":"javascript"},"type":"event"}"#)
        stream.receive(text: #"{"method":"log.entryAdded","params":{"level":"warn","source":"","text":"probe warning","timestamp":1797016773526.785,"type":"console","method":"warn"},"type":"event"}"#)
        stream.receive(text: #"{"method":"browsingContext.load","params":{"context":"","timestamp":1797016765702,"url":"http://127.0.0.1:8765/net-test"},"type":"event"}"#)
        stream.receive(text: "not json at all")
        let streamed = stream.log()
        QA.expect(area, "Safari's real event-stream messages are read: level, kind, text and time", streamed.count == 3 && streamed[0].isError && streamed[0].kind == "console"
                  && streamed[1].kind == "javascript" && streamed[2].level == "warn" && (streamed[0].timestamp ?? 0) > 1_797_000_000_000 && streamed.allSatisfy { $0.origin == .eventStream },
                  streamed.map { "[\($0.level)/\($0.kind)] \($0.text)" }.joined(separator: " · ") + "; other events counted: \(stream.eventCounts)")
        QA.expect(area, "Nothing is invented for what Safari leaves out (no file, line or stack from the stream)", streamed.allSatisfy { $0.url == nil && $0.line == nil && $0.stack == nil && $0.json["stack"] == nil },
                  "json of the first: \(streamed[0].json.keys.sorted())")
        stream.clear()
        QA.expect(area, "The stream's list is emptied before a new page load", stream.log().isEmpty, "0 lines after clear")

        // The recorder's answer, in the form the page gives it.
        let page = #"""
        {"recorder":true,"placedAt":1797016770000,"now":1797016780000,"page":"http://site.test/net-test","statusCodesInTimingList":false,
         "log":[{"level":"error","kind":"javascript","text":"TypeError: probe uncaught error","t":1797016773529,"url":"http://site.test/app.js","line":12,"column":7,"stack":"brokenStep@http://site.test/app.js:12:7"},
                {"level":"log","kind":"console","text":"only the recorder saw this","t":1797016774000,"url":null,"line":null,"column":null,"stack":null}],
         "requests":[{"id":1,"url":"http://site.test/api","method":"POST","kind":"fetch","start":1797016771000,"end":1797016771040,"status":201,"redirected":false,"finalURL":"http://site.test/api","seen":"fetch"},
                     {"id":2,"url":"http://site.test/slow","method":"GET","kind":"fetch","start":1797016772000,"seen":"fetch"},
                     {"id":3,"url":"http://127.0.0.1:9/x","method":"GET","kind":"fetch","start":1797016772100,"end":1797016772110,"failed":"Load failed","seen":"fetch"},
                     {"id":4,"url":"http://site.test/old","method":"GET","kind":"xhr","start":1797016772200,"end":1797016772260,"status":200,"redirected":true,"finalURL":"http://site.test/new","seen":"xhr"},
                     {"id":5,"url":"http://site.test/gone.png","method":"GET","kind":"img","start":null,"end":1797016772300,"failed":"the page element reported a load error (this browser gives no reason)","seen":"element"}],
         "timing":[{"url":"http://site.test/net-test","kind":"document","start":1797016765000,"ms":120.5,"bytes":900,"status":null,"redirects":1},
                   {"url":"http://site.test/img.png","kind":"img","start":1797016765100,"ms":8,"bytes":70,"status":null},
                   {"url":"http://site.test/api","kind":"fetch","start":1797016771000,"ms":40,"bytes":20,"status":null}]}
        """#
        let reading = PageRecorder.reading(from: page, opened: "http://site.test/redirect?to=/net-test")
        let list = reading?.requests ?? []
        func find(_ part: String) -> RealRequest? { list.last { $0.url.hasSuffix(part) && $0.redirectedTo == nil } }
        QA.expect(area, "Page load lines come from the timing list, with start time and duration and without an invented status",
                  find("/net-test")?.kind == "document" && find("/net-test")?.status == nil && find("/net-test")?.startedAt == 1797016765000 && find("/img.png")?.status == nil
                  && find("/img.png")?.seenBy == "the browser's timing list", "document: \(find("/net-test")?.json ?? [:])")
        let hop = list.first { $0.url.contains("/redirect") }
        QA.expect(area, "A redirected page load is shown from the opened address, with a note that its code is unknown", hop?.redirectedTo == "http://site.test/net-test" && hop?.status == nil && hop?.note != nil,
                  "\(hop?.json ?? [:])")
        QA.expect(area, "A script request gets method and status from the recorder, joined with its timing line", find("/api")?.method == "POST" && find("/api")?.status == 201
                  && list.filter { $0.url.hasSuffix("/api") }.count == 1, "\(find("/api")?.json ?? [:])")
        QA.expect(area, "A request still under way is listed as such, without a result", find("/slow")?.inProgress == true && find("/slow")?.status == nil && find("/slow")?.failure == nil,
                  "\(find("/slow")?.json ?? [:])")
        QA.expect(area, "A failed request keeps the browser's own reason", list.last { $0.url.hasSuffix(":9/x") }?.failure == "Load failed" && list.last { $0.url.hasSuffix(":9/x") }?.inProgress == false,
                  "\(list.last { $0.url.hasSuffix(":9/x") }?.json ?? [:])")
        let late = list.first { $0.url.hasSuffix("/old") }
        QA.expect(area, "A redirected script request shows the hop and the final answer", late?.redirectedTo == "http://site.test/new" && find("/new")?.status == 200, "hop \(late?.json ?? [:])")
        QA.expect(area, "An image that failed is listed as failed", find("/gone.png")?.failure != nil, "\(find("/gone.png")?.json ?? [:])")
        QA.expect(area, "Unreadable page answers give no list instead of a made-up one", PageRecorder.reading(from: "<html>", opened: nil) == nil, "nil")

        // Both sources together.
        let merged = BrowserLogEntry.merged(stream: streamed, recorder: reading?.log ?? [])
        let uncaught = merged.first { $0.text.contains("probe uncaught error") }
        QA.expect(area, "An error seen by both sources is listed once, with the recorder's file, line and stack, and marked as confirmed",
                  merged.filter { $0.text.contains("probe uncaught error") }.count == 1 && uncaught?.line == 12 && (uncaught?.stack ?? "").contains("brokenStep") && uncaught?.confirmedByEventStream == true,
                  "\(uncaught?.json ?? [:])")
        QA.expect(area, "Lines only one source saw are kept and say which source", merged.count == 4 && merged.first { $0.text == "net-test console error" }?.origin == .eventStream
                  && merged.first { $0.text == "only the recorder saw this" }?.origin == .pageRecorder && merged.map { $0.timestamp ?? 0 } == merged.map { $0.timestamp ?? 0 }.sorted(),
                  merged.map { "\($0.text.prefix(24)) ← \($0.origin == .eventStream ? "stream" : "recorder")" }.joined(separator: " · "))
        QA.expect(area, "The recorder only watches: it passes every call on and is placed once", PageRecorder.install.contains("realFetch.apply(this, arguments)") && PageRecorder.install.contains("original.apply(console, arguments)")
                  && PageRecorder.install.contains("realSend.apply(this, arguments)") && PageRecorder.install.contains("if (window.__devicelabRecorder) { return 'already there'; }"), "checked in the script text")
        QA.expect(area, "The limits of Safari's network records are listed with the result", RealNetworkSource.pageRecords.limits.count >= 5 && RealNetworkSource.devTools.limits.isEmpty,
                  RealNetworkSource.pageRecords.limits.first ?? "")

        // Native touch on the simulator: the app's own rules.
        let touchArea = "Simulator touch (app rules)"
        let tools = ClaudeTools.definitions.compactMap { $0["name"] as? String }
        QA.expect(touchArea, "Claude has a separate tool for native simulator input", tools.contains("simulator_touch") && tools.contains("real_browser"), tools.joined(separator: ", "))
        var problem = ""
        do { _ = try await Env.app.simulatorTouch(1, action: "tap", input: ["label": "x"], actor: .user) } catch { problem = error.localizedDescription }
        QA.expect(touchArea, "Without a bridge or a linked simulator nothing is sent", problem.contains("bridge") || problem.contains("Simulator"), problem)
        QA.expect(touchArea, "The input label names its origin", AppState.nativeTouchInput.contains("XCUITest") && AppState.nativeTouchInput != RealSession.driverInput && AppState.nativeTouchInput != RealSession.scriptInput,
                  "native: \(AppState.nativeTouchInput) · driver: \(RealSession.driverInput) · script: \(RealSession.scriptInput)")

        // The report's own rules.
        let reportArea = "QA report rules"
        QA.expect(reportArea, "Only the five results exist", QA.statuses == ["PASS", "PARTLY", "BLOCKED", "FAIL", "NOT TESTED"], QA.statuses.joined(separator: ", "))
        let last = QA.checks.last ?? [:]
        let needed = ["what_was_tested", "environment", "method", "evidence_location", "limitations", "independently_verified", "status", "evidence"]
        QA.expect(reportArea, "Every result carries what, where, how, evidence place, limits and whether it was independently verified",
                  needed.allSatisfy { last[$0] != nil } && QA.checks.allSatisfy { entry in needed.allSatisfy { entry[$0] != nil } }, "fields: \(last.keys.sorted().joined(separator: ", ")); \(QA.checks.count) results checked")
        QA.expect(reportArea, "Independent verification is only claimed when the evidence quotes the test server's record",
                  QA.verification("website received POST /form with name=Ada").hasPrefix("yes") && QA.verification("the page's state text is 'clicked'").hasPrefix("no"),
                  "'website received …' → yes; 'the page's state text …' → no")
        QA.expect(reportArea, "No result outside the five is in the report", QA.checks.allSatisfy { QA.statuses.contains($0["status"] as? String ?? "") },
                  Dictionary(grouping: QA.checks, by: { $0["status"] as? String ?? "?" }).map { "\($0.key) \($0.value.count)" }.sorted().joined(separator: ", "))
    }
}
