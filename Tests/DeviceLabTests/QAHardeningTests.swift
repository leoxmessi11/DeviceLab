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
}
