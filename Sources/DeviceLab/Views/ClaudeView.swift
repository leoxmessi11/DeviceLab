import SwiftUI

struct ClaudeView: View {
    @EnvironmentObject var app: AppState
    @EnvironmentObject var claude: ClaudeController
    @State private var input = ""
    @FocusState private var focused: Bool

    private let examples = [
        "Show me which devices are currently active.",
        "Start sessions on all devices.",
        "Open device 2.",
        "Set device 1's location to Tokyo and block images.",
        "Open my homepage on devices 3 and 4.",
        "Run the compatibility test on all 5 devices and compare them.",
        "Run the session isolation test.",
        "Generate a report of the last test.",
    ]

    var body: some View {
        NavigationStack {
            VStack(spacing: 0) {
                if !app.data.settings.claudeConsentGiven || !claude.hasAPIKey {
                    setupNotice
                }
                ScrollViewReader { proxy in
                    ScrollView {
                        LazyVStack(alignment: .leading, spacing: 10) {
                            if claude.items.isEmpty { examplesView }
                            ForEach(claude.items) { item in ChatBubble(item: item).id(item.id) }
                            if claude.isWorking {
                                HStack { ProgressView(); Text(claude.statusText).font(.caption).foregroundStyle(.secondary) }
                                    .id("working")
                            }
                        }
                        .padding()
                    }
                    .onChange(of: claude.items.count) { _, _ in
                        if let last = claude.items.last?.id { withAnimation { proxy.scrollTo(last, anchor: .bottom) } }
                    }
                }
                inputBar
            }
            .background(Theme.page)
            .navigationTitle("Claude control")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .topBarTrailing) {
                    Menu {
                        Button("New conversation", systemImage: "square.and.pencil") { claude.clearConversation() }
                        Button("Claude settings", systemImage: "gearshape") { app.selectedTab = .privacy }
                    } label: { Image(systemName: "ellipsis.circle") }
                }
            }
        }
    }

    private var setupNotice: some View {
        VStack(alignment: .leading, spacing: 6) {
            Label("Claude needs setup", systemImage: "exclamationmark.circle").font(.subheadline.weight(.semibold))
            Text(!app.data.settings.claudeConsentGiven
                 ? "Review what DeviceLab sends to Anthropic and give permission, then add your API key."
                 : "Add your Anthropic API key to use Claude.")
                .font(.caption)
            Button("Open Claude settings") { app.selectedTab = .privacy }.font(.caption.weight(.semibold))
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .padding(12)
        .background(Theme.warn.opacity(0.15))
    }

    private var examplesView: some View {
        VStack(alignment: .leading, spacing: 8) {
            Text("Tell Claude what to do with your five test devices. Every step runs for real in the app and is shown here and in the audit log.")
                .font(.footnote).foregroundStyle(.secondary)
            ForEach(examples, id: \.self) { example in
                Button { input = example; focused = true } label: {
                    Text(example).font(.subheadline).frame(maxWidth: .infinity, alignment: .leading)
                        .padding(10).background(Theme.card, in: RoundedRectangle(cornerRadius: 10))
                }
                .buttonStyle(.plain)
            }
        }
    }

    private var inputBar: some View {
        HStack(alignment: .bottom, spacing: 8) {
            TextField("Command for Claude", text: $input, axis: .vertical)
                .lineLimit(1...5)
                .focused($focused)
                .padding(10)
                .background(Theme.card, in: RoundedRectangle(cornerRadius: 12))
            if claude.isWorking {
                Button { claude.cancel() } label: { Image(systemName: "stop.circle.fill").font(.title) }
                    .tint(Theme.bad).accessibilityLabel("Stop Claude")
            } else {
                Button {
                    let text = input
                    input = ""
                    claude.send(text)
                } label: { Image(systemName: "arrow.up.circle.fill").font(.title) }
                .disabled(input.trimmingCharacters(in: .whitespaces).isEmpty)
                .accessibilityLabel("Send")
            }
        }
        .padding(.horizontal).padding(.vertical, 8)
        .background(.bar)
    }
}

struct ChatBubble: View {
    var item: ChatItem
    @State private var expanded = false

    var body: some View {
        switch item.kind {
        case .user:
            HStack {
                Spacer(minLength: 40)
                Text(item.text).padding(10).foregroundStyle(.white)
                    .background(Theme.accent, in: RoundedRectangle(cornerRadius: 14))
            }
        case .assistant:
            HStack {
                Text(LocalizedStringKey(item.text)).padding(10).textSelection(.enabled)
                    .background(Theme.card, in: RoundedRectangle(cornerRadius: 14))
                Spacer(minLength: 24)
            }
        case .tool:
            VStack(alignment: .leading, spacing: 4) {
                HStack(spacing: 6) {
                    Image(systemName: item.success ? "checkmark.circle.fill" : "xmark.circle.fill")
                        .foregroundStyle(item.success ? Theme.good : Theme.bad)
                    Text(item.toolName ?? "tool").font(.caption.monospaced().weight(.semibold))
                    Spacer()
                    Button(expanded ? "Hide input" : "Input") { expanded.toggle() }.font(.caption2)
                }
                Text(item.text).font(.caption)
                if expanded, let input = item.toolInput {
                    Text(input).font(.caption2.monospaced()).foregroundStyle(.secondary).textSelection(.enabled)
                }
            }
            .padding(10)
            .background((item.success ? Theme.good : Theme.bad).opacity(0.08), in: RoundedRectangle(cornerRadius: 10))
        case .error:
            Label(item.text, systemImage: "exclamationmark.triangle.fill")
                .font(.footnote).foregroundStyle(Theme.bad)
                .padding(10).background(Theme.bad.opacity(0.1), in: RoundedRectangle(cornerRadius: 10))
        case .notice:
            Text(item.text).font(.caption).foregroundStyle(.secondary).frame(maxWidth: .infinity)
        }
    }
}
