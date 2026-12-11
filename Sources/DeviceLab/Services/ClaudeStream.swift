import Foundation

/// Puts a streamed Claude answer back together.
///
/// With `"stream": true` the Messages API sends the answer as server-sent events: one `data: {...}` line
/// per event. This reads those lines and rebuilds exactly the message a non-streamed call would return
/// (text, thinking with its signature, tool calls with their input), so the rest of the app is unchanged.
struct ClaudeStreamAssembler {
    struct StreamError: Equatable {
        var type: String
        var message: String
    }

    private(set) var message: [String: Any] = [:]
    private var blocks: [Int: [String: Any]] = [:]
    private var partialInput: [Int: String] = [:]
    /// True once `message_stop` arrived. A stream that ends without it was cut off.
    private(set) var isComplete = false
    /// An `error` event sent inside the stream (for example "overloaded_error").
    private(set) var error: StreamError?
    /// Tool calls whose input did not arrive as complete JSON (the answer was cut off in the middle of one).
    private(set) var brokenToolInputs: [String] = []
    private(set) var eventCount = 0
    /// All answer text received so far, for showing progress.
    private(set) var textSoFar = ""

    /// Feeds one line of the stream. Lines that are not `data:` lines (event names, comments, blanks) carry
    /// nothing the data line does not also say, and are skipped.
    mutating func feed(line: String) {
        guard line.hasPrefix("data:") else { return }
        let payload = line.dropFirst(5).trimmingCharacters(in: .whitespaces)
        guard let data = payload.data(using: .utf8), let event = (try? JSONSerialization.jsonObject(with: data)) as? [String: Any] else { return }
        apply(event)
    }

    mutating func apply(_ event: [String: Any]) {
        eventCount += 1
        let index = (event["index"] as? NSNumber)?.intValue ?? 0
        switch event["type"] as? String ?? "" {
        case "message_start":
            message = event["message"] as? [String: Any] ?? [:]
            message["content"] = [[String: Any]]()
        case "content_block_start":
            var block = event["content_block"] as? [String: Any] ?? [:]
            if block["type"] as? String == "tool_use" || block["type"] as? String == "server_tool_use" {
                partialInput[index] = ""
                if block["input"] == nil { block["input"] = [String: Any]() }
            }
            blocks[index] = block
        case "content_block_delta":
            guard var block = blocks[index], let delta = event["delta"] as? [String: Any] else { return }
            switch delta["type"] as? String ?? "" {
            case "text_delta":
                let piece = delta["text"] as? String ?? ""
                block["text"] = (block["text"] as? String ?? "") + piece
                textSoFar += piece
            case "thinking_delta":
                block["thinking"] = (block["thinking"] as? String ?? "") + (delta["thinking"] as? String ?? "")
            case "signature_delta":
                block["signature"] = (block["signature"] as? String ?? "") + (delta["signature"] as? String ?? "")
            case "input_json_delta":
                partialInput[index, default: ""] += delta["partial_json"] as? String ?? ""
            case "citations_delta":
                var citations = block["citations"] as? [Any] ?? []
                if let citation = delta["citation"] { citations.append(citation) }
                block["citations"] = citations
            default:
                break
            }
            blocks[index] = block
        case "content_block_stop":
            guard var block = blocks[index], let partial = partialInput[index] else { return }
            if partial.isEmpty {
                block["input"] = block["input"] as? [String: Any] ?? [:]
            } else if let data = partial.data(using: .utf8), let input = (try? JSONSerialization.jsonObject(with: data)) as? [String: Any] {
                block["input"] = input
            } else {
                block["input"] = [String: Any]()
                brokenToolInputs.append(block["name"] as? String ?? "?")
            }
            partialInput[index] = nil
            blocks[index] = block
        case "message_delta":
            if let delta = event["delta"] as? [String: Any] {
                for (key, value) in delta where !(value is NSNull) { message[key] = value }
            }
            if let usage = event["usage"] as? [String: Any] {
                var merged = message["usage"] as? [String: Any] ?? [:]
                for (key, value) in usage { merged[key] = value }
                message["usage"] = merged
            }
        case "message_stop":
            isComplete = true
        case "error":
            let detail = event["error"] as? [String: Any] ?? [:]
            error = StreamError(type: detail["type"] as? String ?? "error", message: detail["message"] as? String ?? "The stream reported an error.")
        default:
            break  // "ping" and event kinds added later
        }
    }

    /// The finished message, in the same shape as a non-streamed answer.
    func finishedMessage() -> [String: Any] {
        var out = message
        // A tool call still open when the stream ended never got its input.
        out["content"] = blocks.keys.sorted().compactMap { blocks[$0] }
        return out
    }
}
