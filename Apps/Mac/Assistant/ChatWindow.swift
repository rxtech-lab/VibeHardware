import RxAgentSDK
import SwiftUI

struct ChatWindow: View {
    @ObservedObject var studio: Studio
    @Bindable var chat: HardwareChat
    @State private var composerHeight: CGFloat = 130

    var body: some View {
        VStack(spacing: 0) {
            if chat.agent != nil || studio.live.isLocal {
                ZStack(alignment: .bottom) {
                    if chat.messages.isEmpty {
                        GeometryReader { proxy in
                            ScrollView {
                                welcome.frame(minHeight: proxy.size.height)
                            }
                            .scrollBounceBehavior(.basedOnSize)
                        }
                        .padding(.top, 52)
                        .padding(.bottom, composerHeight)
                    } else {
                        Conversation(chat: chat, bottomInset: composerHeight).id(chat.agent.map(ObjectIdentifier.init))
                    }
                    Group {
                        if studio.live.isLocal {
                            VoiceControls(live: studio.live)
                        } else if let agent = chat.agent {
                            composer(agent)
                        }
                    }
                    .onGeometryChange(for: CGFloat.self) { $0.size.height } action: { composerHeight = $0 }
                    .task(id: chat.agent.map(ObjectIdentifier.init)) {
                        guard let agent = chat.agent else { return }
                        await agent.refreshAvailableReasoningLevels()
                        if !Task.isCancelled, let choice = chat.selected, agent.model != nil,
                           chat.selectedModel?.displayName == agent.model {
                            await chat.loadModels(for: choice)
                        }
                    }
                }
            } else {
                if !chat.messages.isEmpty { Conversation(chat: chat) }
                if !chat.manager.hasLoaded {
                    ProgressView("Checking local agents…")
                        .frame(maxHeight: chat.messages.isEmpty ? .infinity : nil).padding()
                } else {
                    setup
                }
            }
        }
        .frame(maxWidth: 780)
        .overlay(alignment: .topLeading) { threadControls }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .background(AgentTheme.standard.background.ignoresSafeArea())
        .task(id: ObjectIdentifier(chat)) {
            if !chat.manager.hasLoaded { await chat.refresh(checkUpdates: false) }
            guard !Task.isCancelled else { return }
            chat.synchronize()
        }
        .onChange(of: chat.manager.hasLoaded) { chat.synchronize() }
        .onChange(of: chat.manager.lastStorageError) { chat.synchronize() }
        .onChange(of: chat.choices) { chat.synchronize() }
        .onChange(of: chat.busy) { chat.synchronize() }
    }

    private var threadControls: some View {
        GlassEffectContainer(spacing: 8) {
            HStack(spacing: 8) {
                Button { studio.openThread() } label: {
                    Label("New Thread", systemImage: "square.and.pencil")
                        .frame(width: 32, height: 32)
                        .contentShape(Circle())
                }
                .buttonStyle(.plain)
                .glassEffect(.regular.interactive(), in: .circle)
                .disabled(studio.design.conversation.isEmpty)
                .help("New Thread")
                .accessibilityIdentifier("newThread")
                if !studio.design.previousThreads.isEmpty {
                    Menu {
                        ForEach(studio.design.previousThreads) { thread in
                            let title = thread.messages.first(where: \.isUser)?.text ?? "Conversation"
                            Button(String(title.prefix(70))) { studio.openThread(thread.id) }
                        }
                    } label: {
                        Label("Previous Threads", systemImage: "clock.arrow.circlepath")
                            .frame(width: 32, height: 32)
                            .contentShape(Circle())
                    }
                    .menuIndicator(.hidden)
                    .menuStyle(.button)
                    .buttonStyle(.plain)
                    .glassEffect(.regular.interactive(), in: .circle)
                    .help("Previous Threads")
                    .accessibilityIdentifier("previousThreads")
                }
            }
            .controlSize(.large)
            .labelStyle(.iconOnly)
            .disabled(chat.busy || chat.review != nil)
        }
        .padding(.leading, 16).padding(.top, 10)
    }

    private var setup: some View {
        VStack(spacing: 12) {
            Label("Set up a local agent", systemImage: "terminal").font(.title2.bold())
            Text(chat.setupError ?? "Sign in to Claude Code or Codex, or add an ACP client in Settings.")
                .foregroundStyle(.secondary)
                .multilineTextAlignment(.center)
                .frame(maxWidth: 320)
            HStack {
                SettingsLink { Text("Open Settings…") }.buttonStyle(.borderedProminent)
                if !chat.choices.isEmpty {
                    Menu("Choose Agent") {
                        ForEach(chat.choices) { choice in
                            Button(choice.name) { chat.select(choice) }
                        }
                    }.fixedSize()
                }
            }
        }
        .padding(24)
        .frame(maxHeight: chat.messages.isEmpty ? .infinity : nil)
    }

    private var welcome: some View {
        VStack(spacing: 12) {
            Image(systemName: "cube")
                .font(.system(size: 26, weight: .medium))
                .foregroundStyle(AgentTheme.standard.accent)
                .frame(width: 58, height: 58)
                .background(AgentTheme.standard.accent.opacity(0.12), in: .rect(cornerRadius: 17))
            Text(studio.project.product != nil ? "Refine your design" :
                 (studio.isDesigning ? "What would you like to build?" : "Ask about this circuit"))
                .font(.system(size: 24, weight: .semibold))
                .foregroundStyle(AgentTheme.standard.assistantText)
                .multilineTextAlignment(.center)
            Text(studio.project.product != nil
                 ? "Select a part in 3D or describe a change to the layout, dimensions or finish."
                 : "Describe a device to model and print, or try the Pico button and LED in the simulator.")
                .font(.body)
                .foregroundStyle(AgentTheme.standard.secondaryText)
                .multilineTextAlignment(.center)
                .frame(maxWidth: 340)
            if !studio.live.isLocal {
                VStack(spacing: 6) {
                    ForEach(suggestions, id: \.self) { prompt in
                        Button { chat.draft = prompt } label: {
                            HStack {
                                Text(prompt)
                                Spacer()
                                Image(systemName: "arrow.down.left").foregroundStyle(.secondary)
                            }
                            .padding(.horizontal, 14).padding(.vertical, 10)
                            .background(AgentTheme.standard.toolChrome, in: .rect(cornerRadius: 10))
                        }
                        .buttonStyle(.plain)
                    }
                }
                .frame(maxWidth: 330).padding(.top, 8)
            }
        }
        .padding(.horizontal, 20)
        .frame(maxWidth: .infinity, maxHeight: .infinity)
    }

    private var suggestions: [String] {
        if studio.project.product != nil {
            return ["Give the case a navy finish and a warm white panel",
                    "Make the case 6 mm wider", "Which parts do I print and how do they fit?"]
        }
        return ["Design a 3-key keyboard with a microphone, three LEDs and a screen",
                "Make an intercom with a speaker and microphone",
                studio.isDesigning ? "Simulate a light that toggles with each press" : "Explain main.vh"]
    }

    private func composer(_ agent: Agent) -> some View {
        var theme = AgentTheme.standard
        theme.toolChrome = theme.toolChrome.opacity(0.4)
        theme.toolBorder = theme.toolBorder.opacity(0.55)
        return AgentComposer(
            text: $chat.draft, isStreaming: agent.phase.isBusy,
            placeholder: studio.project.product != nil ? "Describe a refinement…" : "Describe your design…",
            queuedTurns: agent.queuedTurns,
            history: chat.messages.filter { $0.role == .user }.map(\.plainText),
            onSend: { chat.send(in: studio) }, onStop: { agent.stop() },
            onRemoveQueuedTurn: { agent.removeQueuedTurn(id: $0) },
            onSendQueuedTurnNow: { agent.sendQueuedTurnNow(id: $0) },
            onMergeQueuedTurns: { agent.mergeQueuedTurns() }
        ) {
            HStack(spacing: 8) {
                DictationButton(text: $chat.draft).buttonStyle(.plain).frame(width: 28, height: 28)
                if studio.live.status == nil {
                    Button { studio.sheet = .voice } label: {
                        Label("Voice Chat", systemImage: "waveform")
                            .labelStyle(.iconOnly)
                            .frame(width: 28, height: 28)
                            .contentShape(Rectangle())
                    }
                    .buttonStyle(.plain)
                    .help("Voice Chat — Talk to Codex and optionally share your 3D view")
                    .accessibilityIdentifier("voiceChat")
                }
                Spacer(minLength: 0)
                ChatModelControls(chat: chat, agent: agent).disabled(chat.busy)
            }
            .layoutPriority(1)
        }
        .agentTheme(theme)
        .background {
            Color.clear
                .glassEffect(.regular, in: .rect(cornerRadius: theme.cornerRadius + 10))
                .padding(.horizontal, 8).padding(.top, 8).padding(.bottom, 12)
        }
        .padding(.horizontal, 8).padding(.bottom, 4)
    }
}

private struct Conversation: View {
    let chat: HardwareChat
    var bottomInset: CGFloat = 0
    @State private var atBottom = true
    @State private var scrollToBottom = false
    @State private var positioned = false
    @State private var turnStart: Date?

    /// True until the reply has visible text, thinking or a tool call.
    private func awaitingOutput(_ messages: [AgentMessage]) -> Bool {
        guard let last = messages.last else { return true }
        guard last.role == .assistant else { return last.role == .user }
        return !last.blocks.contains { block in
            switch block {
            case .text(_, let text), .thinking(_, let text):
                !text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
            case .toolCall: true
            }
        }
    }

    private struct ScrollTarget: Equatable {
        let message: UUID?
        let bottomInset: CGFloat
    }

    var body: some View {
        let messages = chat.messages
        let busy = chat.agent?.phase.isBusy == true
        AgentTranscriptList(
            items: AgentTranscriptItem.items(for: messages)
                + (busy ? [.accessory(.streamingIndicator)] : []),
            isStreaming: busy, shouldScrollToBottom: scrollToBottom, scrollToBottomAnimated: false,
            bottomInset: bottomInset, isAtBottom: $atBottom
        ) { _ in
            if let agent = chat.agent {
                HStack(spacing: 8) {
                    AgentStreamingIndicator(isStreaming: busy, usage: agent.thread.usage).fixedSize()
                    // Codex models hide their reasoning text, so a long turn would otherwise
                    // show only dots. Show how long the agent has been thinking.
                    if busy, let turnStart, awaitingOutput(messages) {
                        TimelineView(.periodic(from: turnStart, by: 1)) { context in
                            let elapsed = Duration.seconds(max(0, context.date.timeIntervalSince(turnStart)))
                            Text("Thinking · \(elapsed.formatted(.time(pattern: .minuteSecond)))")
                        }
                        .font(.caption.monospacedDigit())
                        .foregroundStyle(AgentTheme.standard.secondaryText)
                        .transition(.opacity)
                    }
                    Spacer(minLength: 0)
                }
                .animation(.default, value: busy && awaitingOutput(messages))
            }
        } rowContent: { item in
            AgentMessageRow(item: item)
        }
        .frame(maxHeight: .infinity)
        .padding(.top, 52)
        .onChange(of: busy, initial: true) { _, busy in turnStart = busy ? .now : nil }
        .task(id: ScrollTarget(message: messages.last?.id, bottomInset: bottomInset)) {
            guard !positioned || atBottom || messages.last?.role == .user else { return }
            // The native table needs its measured rows and composer inset before it can scroll.
            scrollToBottom = false
            do { try await Task.sleep(for: .milliseconds(60)) } catch { return }
            scrollToBottom = true
            positioned = true
        }
    }
}

// Keep pending requests attached to the document when its chat panel is closed.
struct ChatDialogs: ViewModifier {
    @ObservedObject var studio: Studio
    @Bindable var chat: HardwareChat

    func body(content: Content) -> some View {
        content
            .onChange(of: chat.readyTurnID, initial: true) { _, id in
                if id != nil { chat.resumeQueue(in: studio) }
            }
            .sheet(item: $chat.review) { ProposalSheet(studio: studio, review: $0) }
            .sheet(item: Binding(get: { chat.permissions.pending }, set: { _ in })) { request in
                AgentPermissionSheet(request: request) { chat.permissions.respond($0) }
                    .interactiveDismissDisabled()
            }
            .sheet(item: $chat.blenderRequest) { BlenderSetupSheet(request: $0) }
            .overlay(alignment: .top) {
                if let status = chat.buildStatus {
                    HStack(spacing: 10) {
                        ProgressView().controlSize(.small)
                        Text(status).font(.callout.weight(.medium))
                    }
                    .padding(.vertical, 9).padding(.horizontal, 16)
                    .background(.regularMaterial, in: Capsule())
                    .shadow(color: .black.opacity(0.15), radius: 8, y: 2)
                    .padding(.top, 14)
                    .transition(.move(edge: .top).combined(with: .opacity))
                    .allowsHitTesting(false)
                }
            }
            .animation(.snappy, value: chat.buildStatus)
            .alert("Unable to use this proposal", isPresented: Binding(
                get: { chat.proposalError != nil }, set: { if !$0 { chat.proposalError = nil } }
            )) { Button("OK") {} } message: { Text(chat.proposalError ?? "") }
    }
}
