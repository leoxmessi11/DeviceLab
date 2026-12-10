import Foundation
import SwiftUI

struct ChatItem: Identifiable, Hashable {
    enum Kind: Hashable { case user, assistant, tool, error, notice }
    let id = UUID()
    var kind: Kind
    var text: String
    var toolName: String?
    var toolInput: String?
    var success: Bool = true
    var date = Date()
}

/// Claude as the control layer: sends the user's command to the Claude
/// Messages API with DeviceLab's tools, runs each requested tool for real in
/// the app, returns the actual results, and loops until Claude finishes.
@MainActor
final class ClaudeController: ObservableObject {
    unowned let app: AppState
    @Published var items: [ChatItem] = []
    @Published var isWorking = false
    @Published var statusText = ""
    @Published private(set) var hasAPIKey = false

    private(set) var messages: [[String: Any]] = []
    /// Injection points for automated tests (mock API server, test key).
    var urlSession: URLSession = .shared
    var apiKeyOverride: String?
    private var currentTask: Task<Void, Never>?
    lazy var tools = ClaudeTools(app: app)

    static let endpoint = URL(string: "https://api.anthropic.com/v1/messages")!
    static let apiVersion = "2026-10-21"
    static let maxToolRounds = 16
    static let models = ["claude-opus-5-5", "claude-sonnet-5-5", "claude-haiku-5-5"]

    init(app: AppState) {
        self.app = app
        hasAPIKey = Keychain.get(SecureStore.apiKeyAccount) != nil
    }

    /// Lets tests and UI wait until a command has fully finished.
    func waitUntilIdle() async { await currentTask?.value }

    // MARK: API key (stored only in the Keychain)

    func saveAPIKey(_ key: String) -> Bool {
        let trimmed = key.trimmingCharacters(in: .whitespacesAndNewlines)
        guard trimmed.count > 20, let data = trimmed.data(using: .utf8), (try? Keychain.set(data, for: SecureStore.apiKeyAccount)) != nil else { return false }
        hasAPIKey = true
        app.log(.user, "Claude API key", "Saved to Keychain")
        return true
    }

    func deleteAPIKey() {
        Keychain.delete(SecureStore.apiKeyAccount)
        hasAPIKey = false
        app.log(.user, "Claude API key", "Deleted from Keychain")
    }

    private var apiKey: String? {
        Keychain.get(SecureStore.apiKeyAccount).flatMap { String(data: $0, encoding: .utf8) }
    }

    // MARK: Conversation

    func clearConversation() {
        currentTask?.cancel()
        messages.removeAll()
        items.removeAll()
        isWorking = false
        statusText = ""
    }

    func cancel() {
        currentTask?.cancel()
        items.append(ChatItem(kind: .notice, text: "Stopped by you."))
        isWorking = false
        statusText = ""
        rollbackToStableState()
    }

    func send(_ text: String) {
        let command = text.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !command.isEmpty, !isWorking else { return }
        guard app.data.settings.claudeConsentGiven else {
            items.append(ChatItem(kind: .error, text: "Before Claude can be used, review and accept what is sent to Anthropic (Privacy tab → Claude data sharing).", success: false))
            return
        }
        guard let key = apiKeyOverride ?? apiKey else {
            items.append(ChatItem(kind: .error, text: "Add your Anthropic API key in Privacy → Claude settings first.", success: false))
            return
        }
        items.append(ChatItem(kind: .user, text: command))
        messages.append(["role": "user", "content": command])
        app.log(.user, "Claude command", command)
        isWorking = true
        currentTask = Task { [weak self] in
            await self?.runLoop(apiKey: key, command: command)
        }
    }

    private func runLoop(apiKey: String, command: String) async {
        defer { isWorking = false; statusText = "" }
        var toolFailures = 0
        var finalText = ""
        do {
            for round in 0..<Self.maxToolRounds {
                try Task.checkCancellation()
                statusText = round == 0 ? "Claude is reading your command…" : "Claude is checking the results…"
                let response = try await request(apiKey: apiKey)
                let content = response["content"] as? [[String: Any]] ?? []
                let stop = response["stop_reason"] as? String ?? ""
                // Keep the assistant turn exactly as returned (thinking blocks included).
                messages.append(["role": "assistant", "content": content])
                let text = content.filter { $0["type"] as? String == "text" }.compactMap { $0["text"] as? String }
                    .joined(separator: "\n").trimmingCharacters(in: .whitespacesAndNewlines)
                if !text.isEmpty { items.append(ChatItem(kind: .assistant, text: text)); finalText = text }

                if stop == "refusal" {
                    let detail = (response["stop_details"] as? [String: Any])?["explanation"] as? String
                    items.append(ChatItem(kind: .error, text: "Claude declined this request." + (detail.map { " \($0)" } ?? ""), success: false))
                    rollbackToStableState()
                    app.recordCommand(command, outcome: "Declined", success: false)
                    return
                }
                let toolUses = content.filter { $0["type"] as? String == "tool_use" }
                guard stop == "tool_use", !toolUses.isEmpty else {
                    if stop == "max_tokens" { items.append(ChatItem(kind: .notice, text: "Claude's answer hit the length limit and was cut short.")) }
                    app.recordCommand(command, outcome: finalText.isEmpty ? "Done" : String(finalText.prefix(160)), success: toolFailures == 0)
                    return
                }
                var results: [[String: Any]] = []
                for use in toolUses {
                    try Task.checkCancellation()
                    let name = use["name"] as? String ?? "?"
                    let id = use["id"] as? String ?? ""
                    let input = use["input"] as? [String: Any] ?? [:]
                    statusText = "Running \(name)…"
                    let outcome = await tools.execute(name: name, input: input)
                    if !outcome.success { toolFailures += 1 }
                    items.append(ChatItem(kind: .tool, text: outcome.summary, toolName: name,
                                          toolInput: Self.compactJSON(input), success: outcome.success))
                    var block: [String: Any] = ["type": "tool_result", "tool_use_id": id, "content": outcome.json]
                    if !outcome.success { block["is_error"] = true }
                    results.append(block)
                }
                // All tool results go back together in one user message.
                messages.append(["role": "user", "content": results])
            }
            items.append(ChatItem(kind: .notice, text: "Stopped after \(Self.maxToolRounds) tool rounds to stay in control. Ask Claude to continue if needed."))
            app.recordCommand(command, outcome: "Stopped at round limit", success: false)
        } catch is CancellationError {
            app.recordCommand(command, outcome: "Cancelled", success: false)
        } catch {
            items.append(ChatItem(kind: .error, text: error.localizedDescription, success: false))
            app.recordCommand(command, outcome: error.localizedDescription, success: false)
            rollbackToStableState()
        }
    }

    /// Removes the unanswered turn (and any tool chain) so the conversation
    /// always ends with a complete assistant answer and the next request is valid.
    private func rollbackToStableState() {
        while let last = messages.last {
            let hasContent = !((last["content"] as? [[String: Any]])?.isEmpty ?? true)
            let isFinalAnswer = (last["role"] as? String) == "assistant" && hasContent && !Self.hasToolUse(last)
            if isFinalAnswer { break }
            messages.removeLast()
        }
    }

    private static func hasToolUse(_ message: [String: Any]) -> Bool {
        (message["content"] as? [[String: Any]])?.contains { $0["type"] as? String == "tool_use" } ?? false
    }

    // MARK: HTTP

    private func request(apiKey: String) async throws -> [String: Any] {
        let settings = app.data.settings
        var body: [String: Any] = [
            "model": settings.claudeModel,
            "max_tokens": 16000,
            "thinking": ["type": "adaptive"],
            "output_config": ["effort": settings.claudeEffort],
            "system": systemPrompt(),
            "tools": ClaudeTools.definitions,
            "messages": messages,
        ]
        // Server-side refusal fallback (opt-in beta) for the 5.5 Opus/Sonnet models.
        if settings.claudeModel.hasPrefix("claude-opus") || settings.claudeModel.hasPrefix("claude-sonnet") {
            body["fallbacks"] = "default"
        }
        let payload = try JSONSerialization.data(withJSONObject: body)
        var req = URLRequest(url: Self.endpoint)
        req.httpMethod = "POST"
        req.timeoutInterval = 600
        req.setValue("application/json", forHTTPHeaderField: "content-type")
        req.setValue(apiKey, forHTTPHeaderField: "x-api-key")
        req.setValue(Self.apiVersion, forHTTPHeaderField: "anthropic-version")
        if body["fallbacks"] != nil { req.setValue("server-side-fallback-2026-07-01", forHTTPHeaderField: "anthropic-beta") }
        req.httpBody = payload

        var attempt = 0
        while true {
            attempt += 1
            app.data.claudeRequestCount += 1
            app.data.claudeBytesSent += payload.count
            do {
                let (data, response) = try await urlSession.data(for: req)
                let status = (response as? HTTPURLResponse)?.statusCode ?? 0
                let json = (try? JSONSerialization.jsonObject(with: data)) as? [String: Any] ?? [:]
                if status == 200 { return json }
                let apiMessage = ((json["error"] as? [String: Any])?["message"] as? String) ?? "HTTP \(status)"
                let retryable = [408, 429, 500, 502, 503, 504, 529].contains(status)
                if retryable && attempt < 4 {
                    let wait = Double((response as? HTTPURLResponse)?.value(forHTTPHeaderField: "retry-after") ?? "") ?? pow(2, Double(attempt))
                    statusText = "Claude API busy (HTTP \(status)); retrying in \(Int(wait)) s…"
                    try await Task.sleep(nanoseconds: UInt64(min(wait, 30) * 1_000_000_000))
                    continue
                }
                switch status {
                case 401: throw LabError("The API key was rejected (401). Check it in Privacy → Claude settings.")
                case 403: throw LabError("This API key is not allowed to use \(settings.claudeModel) (403): \(apiMessage)")
                case 404: throw LabError("Model \(settings.claudeModel) was not found (404). Pick another model in settings.")
                case 400: throw LabError("Claude API rejected the request (400): \(apiMessage)")
                default: throw LabError("Claude API error \(status): \(apiMessage)")
                }
            } catch let error as URLError where attempt < 4 && [URLError.Code.timedOut, URLError.Code.networkConnectionLost, URLError.Code.cannotConnectToHost].contains(error.code) {
                statusText = "Network problem; retrying…"
                try await Task.sleep(nanoseconds: UInt64(pow(2, Double(attempt)) * 1_000_000_000))
            }
        }
    }

    private func systemPrompt() -> String {
        """
        You are the control layer of DeviceLab, an iPhone app that manages exactly five emulated mobile test environments (devices 1-5). \
        You act only through the provided tools. Every tool really runs inside the app and returns real results.

        Rules:
        - Never claim an action happened unless a tool result confirms it. If a tool fails, say so plainly, explain why, and retry only when the error is marked recoverable.
        - Before acting on devices, check their state with list_devices or get_device_status when you are not sure of it.
        - The devices are emulations (screen size, user agent, simulated location in WebKit on this iPhone), not real phones. Locations are simulated and must never be presented as real.
        - A device's IP address changes only if the user gives it a proxy route (configure_devices proxy). Only set a proxy the user names; never invent one.
        - The built-in browser of every device is Apple WebKit, also for Android profiles. A genuine Chrome engine or a real phone exists only when the user has set up a real browser for the device (real_browser tool). Say which engine a result came from, and use signal_report to show what websites actually see. Never describe a built-in result as real Chrome or real Android.
        - Automated navigation and tests only work on domains the user has authorized. You cannot add authorized domains; ask the user to add them in the Privacy tab.
        - All test traffic is labelled with a DeviceLab user-agent tag. Never try to disguise automated traffic, evade bot protection, or manipulate analytics.
        - \"Close\" a device means stop its session; \"restart\" means restart_sessions; \"launch the browser\" means start_sessions; \"open device N\" means open_device.
        - Device numbers: 1 iPhone 8, 2 Samsung Galaxy S25 Ultra, 3 vivo X200 Pro, 4 Google Pixel 9 Pro, 5 Xiaomi 15 Ultra. "All devices" means 1-5.
        - Keep replies short and plain: what you did, what happened, and anything the user must do next.

        Today is \(Date().formatted(date: .complete, time: .omitted)).
        """
    }

    static func compactJSON(_ object: Any) -> String {
        guard JSONSerialization.isValidJSONObject(object),
              let data = try? JSONSerialization.data(withJSONObject: object, options: [.sortedKeys, .withoutEscapingSlashes]) else { return "{}" }
        return String(data: data, encoding: .utf8) ?? "{}"
    }
}
