import RxAgentSDK
import SwiftUI

struct AgentSettings: View {
    let chat: HardwareChat
    var body: some View {
        AgentClientSettingsView(manager: chat.manager, refreshOnAppear: false, embedded: true)
            .frame(width: 740, height: 580)
            .disabled(chat.busy)
            .overlay {
                if chat.busy {
                    Text("Finish or stop the response to manage agents.")
                        .padding().background(.regularMaterial, in: RoundedRectangle(cornerRadius: 12))
                }
            }
            .task { await chat.refresh(checkUpdates: true) }
    }
}

private extension Color {
    static func thinkingAccent(index: Int?, count: Int) -> Color {
        guard let index else { return .blue }
        let fraction = Double(index) / Double(max(1, count - 1))
        return Color.blue.mix(with: .indigo, by: min(1, fraction * 2))
            .mix(with: .purple, by: max(0, fraction * 2 - 1))
    }

    func thinkingLabel(in scheme: ColorScheme) -> Color {
        mix(with: scheme == .dark ? .white : .black, by: scheme == .dark ? 0.36 : 0.20)
    }
}

struct ChatModelControls: View {
    let chat: HardwareChat
    let agent: Agent
    @State private var isPresented = false
    @State private var browsing = false
    @State private var pending: Selection?
    @Environment(\.openSettings) private var openSettings
    @Environment(\.colorScheme) private var colorScheme

    private struct RowID: Hashable {
        let client: AgentClientID
        let model: String
    }

    private struct Selection {
        let choice: HardwareChat.Choice
        let model: HardwareChat.ModelSelection
    }

    private var levels: [AgentReasoningOption] {
        if chat.selectedModel?.reasoningLevels == [] { return [] }
        if !agent.availableReasoningLevels.isEmpty { return agent.availableReasoningLevels }
        return chat.selectedModel?.reasoningLevels ?? []
    }

    private var speed: Binding<Bool>? {
        guard let initial = chat.selectedModel?.fastModeDefault else { return nil }
        return Binding(get: { agent.fastMode ?? initial }, set: { agent.fastMode = $0 })
    }

    private var modelName: String {
        chat.selectedModel?.displayName ?? agent.activeClient.displayName
    }

    var body: some View {
        let selectedIndex = levels.firstIndex { $0.id == agent.effort }
        Button {
            browsing = levels.isEmpty && speed == nil
            isPresented = true
        } label: {
            HStack(spacing: 5) {
                if speed?.wrappedValue == true {
                    Image(systemName: "bolt.fill").foregroundStyle(.orange)
                }
                Text(modelName).fontWeight(.semibold).truncationMode(.middle)
                if !levels.isEmpty {
                    Text(selectedIndex.map { levels[$0].displayName } ?? "Default")
                        .foregroundStyle(Color.thinkingAccent(index: selectedIndex, count: levels.count)
                            .thinkingLabel(in: colorScheme))
                        .fontWeight(.semibold)
                        .layoutPriority(1)
                } else if chat.selectedModel == nil {
                    Image(systemName: "chevron.down").font(.caption2.weight(.semibold))
                }
            }
            .lineLimit(1)
            .padding(.horizontal, 10).frame(height: 28)
            .background(Color.primary.opacity(0.06), in: Capsule())
        }
        .buttonStyle(.plain)
        .help("Choose agent, model and thinking level")
        .accessibilityIdentifier("provider-model-menu")
        .popover(isPresented: $isPresented, arrowEdge: .top) {
            VStack(spacing: 0) {
                HStack {
                    agentMenu
                    Spacer()
                    Button("Manage Agents…", systemImage: "gearshape") {
                        isPresented = false
                        openSettings()
                    }
                    .labelStyle(.iconOnly)
                    .help("Manage Agents…")
                }
                .padding(.horizontal, 12).padding(.top, 10)
                if browsing || (levels.isEmpty && speed == nil) {
                    modelList.padding(12)
                } else {
                    ThinkingLevelPicker(
                        modelTitle: chat.selectedModel?.displayName ?? "Select model",
                        levels: levels, selection: Binding(get: { agent.effort }, set: chat.setEffort),
                        speed: speed, defaultTitle: "Default",
                        chooseModel: { browsing = true }
                    )
                }
            }
            .buttonStyle(.plain)
            .frame(width: 278)
            .disabled(chat.busy)
        }
        .confirmationDialog("Switch agents?", isPresented: Binding(
            get: { pending != nil }, set: { if !$0 { pending = nil } }
        ), presenting: pending) { selection in
            Button("Switch to \(selection.choice.name)") {
                chat.select(selection.choice, model: selection.model)
            }
        } message: { _ in
            Text("Switching starts a new conversation. Your draft will be kept.")
        }
    }

    private var agentMenu: some View {
        Menu {
            ForEach(chat.choices) { choice in
                Button {
                    if choice != chat.selected { choose(choice, model: .remembered) }
                } label: {
                    if choice == chat.selected { Label(choice.name, systemImage: "checkmark") }
                    else { Text(choice.name) }
                }
            }
        } label: {
            HStack(spacing: 5) {
                Text(String(agent.activeClient.displayName.prefix(1)))
                    .font(.caption2.bold()).foregroundStyle(.white)
                    .frame(width: 17, height: 17).background(.indigo, in: Circle())
                Text(agent.activeClient.displayName).font(.callout.weight(.medium)).lineLimit(1)
                Image(systemName: "chevron.down").font(.caption2.bold())
            }
            .padding(.horizontal, 6).frame(height: 24)
            .background(.primary.opacity(0.07), in: Capsule())
        }
        .menuStyle(.button).buttonStyle(.plain).menuIndicator(.hidden)
    }

    private var modelList: some View {
        VStack(alignment: .leading, spacing: 6) {
            HStack(spacing: 6) {
                if !levels.isEmpty || speed != nil {
                    Button("Back", systemImage: "chevron.left") { browsing = false }
                        .labelStyle(.iconOnly)
                }
                Text("Select model").font(.headline)
            }
            let choices = chat.choices
            ScrollViewReader { proxy in
                ScrollView {
                    VStack(alignment: .leading, spacing: 2) {
                        ForEach(choices) { choice in
                            if choice.id != choices.first?.id { Divider().padding(.vertical, 5) }
                            HStack {
                                Text(choice.name).font(.callout.bold()).foregroundStyle(.secondary)
                                if chat.models(for: choice) == nil { ProgressView().controlSize(.mini) }
                            }
                            .padding(.horizontal, 6)
                            .task(id: choice) { await chat.loadModels(for: choice) }
                            modelRow(choice, nil)
                            ForEach(chat.models(for: choice) ?? []) { model in
                                modelRow(choice, model).id(RowID(client: choice.id, model: model.id))
                            }
                        }
                    }
                }
                // Earlier sections can grow while their CLI catalogs are loading.
                .task(id: choices.prefix { $0.id != agent.activeClientID }.map { chat.models(for: $0)?.count }) {
                    guard let model = chat.selectedModel else { return }
                    await Task.yield()
                    guard !Task.isCancelled else { return }
                    proxy.scrollTo(RowID(client: agent.activeClientID, model: model.id), anchor: .center)
                }
            }
            .frame(height: 280)
        }
    }

    private func modelRow(_ choice: HardwareChat.Choice, _ model: AgentModelOption?) -> some View {
        let selected = choice == chat.selected && model?.id == agent.model
        let title = model?.displayName ?? "Agent default"
        return Button {
            choose(choice, model: .explicit(model))
        } label: {
            HStack {
                Text(title).lineLimit(1)
                Spacer()
                if selected { Image(systemName: "checkmark").fontWeight(.medium) }
            }
            .padding(.horizontal, 6).frame(height: 27)
            .contentShape(Rectangle())
        }
        .buttonStyle(ModelRowStyle())
        .accessibilityLabel(title)
        .accessibilityAddTraits(selected ? .isSelected : [])
        .help(model?.modelDescription ?? "\(choice.name) · \(title)")
    }

    private func choose(_ choice: HardwareChat.Choice, model: HardwareChat.ModelSelection) {
        if choice != chat.selected && !agent.thread.messages.isEmpty {
            isPresented = false
            pending = Selection(choice: choice, model: model)
        } else {
            chat.select(choice, model: model)
            browsing = false
            if chat.selectedModel?.reasoningLevels == [], speed == nil {
                isPresented = false
            }
        }
    }
}

private struct ModelRowStyle: ButtonStyle {
    @State private var hovering = false
    func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .background(.primary.opacity(hovering ? 0.08 : 0), in: .rect(cornerRadius: 7))
            .onHover { hovering = $0 }
    }
}

private struct ThinkingLevelPicker: View {
    let modelTitle: String
    let levels: [AgentReasoningOption]
    @Binding var selection: String?
    let speed: Binding<Bool>?
    let defaultTitle: String
    let chooseModel: () -> Void

    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @Environment(\.colorScheme) private var colorScheme
    @GestureState private var preview: Int?
    @FocusState private var sliderFocused: Bool

    private var currentIndex: Int? {
        levels.firstIndex { $0.id == selection }
    }

    private var tint: Color { .thinkingAccent(index: preview ?? currentIndex, count: levels.count) }

    private var displayedLevel: AgentReasoningOption? {
        if let preview, levels.indices.contains(preview) { return levels[preview] }
        return levels.first { $0.id == selection }
    }

    private var title: String { displayedLevel?.displayName ?? defaultTitle }

    var body: some View {
        VStack(spacing: 10) {
            VStack(spacing: 2) {
                Text(levels.isEmpty ? String(localized: "Fast mode") : title)
                    .font(.headline)
                    .foregroundStyle(tint.thinkingLabel(in: colorScheme))
                    .lineLimit(1)
                    .padding(.horizontal, 28)
                    .frame(maxWidth: .infinity)
                    .overlay(alignment: .leading) {
                        if let speed {
                            Button {
                                speed.wrappedValue.toggle()
                            } label: {
                                Image(systemName: speed.wrappedValue ? "bolt.fill" : "bolt")
                                    .foregroundStyle(speed.wrappedValue ? Color.orange : Color.secondary)
                                    .frame(width: 24, height: 24)
                                    .contentShape(Rectangle())
                            }
                            .help(speed.wrappedValue ? "Turn off Fast mode" : "Turn on Fast mode (may use more credits)")
                            .accessibilityLabel("Fast mode")
                            .accessibilityValue(speed.wrappedValue ? "On" : "Off")
                            .accessibilityIdentifier("composer-fast-mode")
                        }
                    }
                    .overlay(alignment: .trailing) {
                        if !levels.isEmpty {
                            Button("Reset thinking level", systemImage: "arrow.counterclockwise") { selection = nil }
                                .disabled(selection == nil)
                                .help("Reset to \(defaultTitle)")
                                .accessibilityIdentifier("composer-effort-reset")
                        }
                    }
                    .labelStyle(.iconOnly)
                Button(action: chooseModel) {
                    HStack(spacing: 4) {
                        Text(modelTitle).lineLimit(1).truncationMode(.middle)
                        Image(systemName: "chevron.right").font(.caption2.weight(.semibold))
                    }
                    .contentShape(Rectangle())
                }
                .help("Select model")
                .accessibilityIdentifier("composer-choose-model")
            }
            .foregroundStyle(.secondary)
            .buttonStyle(.plain)

            if levels.count > 1 {
                slider
            } else if let only = levels.first {
                Button("Use \(only.displayName)") { selection = only.id }
                    .disabled(selection == only.id)
            }
        }
        .padding(14)
        .frame(width: 278)
    }

    // Preview while dragging. Commit the SDK effort only when the drag finishes.
    private var slider: some View {
        let last = levels.count - 1
        let active = preview ?? currentIndex
        let index = active ?? last / 2
        let thumb: CGFloat = 26
        return GeometryReader { geometry in
            let travel = max(1, geometry.size.width - thumb)
            let offset = travel * CGFloat(index) / CGFloat(last)
            let stop = { (x: CGFloat) in
                min(last, max(0, Int(((x - thumb / 2) / travel * CGFloat(last)).rounded())))
            }
            ZStack(alignment: .leading) {
                Capsule().fill(tint.opacity(0.14))
                Group {
                    if active == last {
                        MaximumThinkingTrack()
                    } else {
                        tint
                    }
                }
                .frame(width: offset + thumb)
                .clipShape(Capsule())
                ForEach(levels.indices, id: \.self) { i in
                    Circle()
                        .fill(i < index ? Color.white.opacity(0.75) : tint.opacity(0.65))
                        .frame(width: 4)
                        .offset(x: (thumb - 4) / 2 + travel * CGFloat(i) / CGFloat(last))
                }
                Circle()
                    .fill(.white)
                    .overlay {
                        Circle().strokeBorder(tint, lineWidth: sliderFocused ? 2 : 1)
                    }
                    .shadow(color: .black.opacity(0.18), radius: 2, y: 1)
                    .frame(width: thumb, height: thumb)
                    .offset(x: offset)
            }
            .frame(height: thumb)
            .animation(reduceMotion ? nil : .snappy(duration: 0.16 + 0.1 * Double(index) / Double(last)), value: active)
            .contentShape(Rectangle())
            .gesture(DragGesture(minimumDistance: 0)
                .updating($preview) { value, state, _ in state = stop(value.location.x) }
                .onEnded { value in
                    sliderFocused = true
                    selection = levels[stop(value.location.x)].id
                })
        }
        .frame(height: thumb)
        .focusable()
        .focusEffectDisabled()
        .focused($sliderFocused)
        .onAppear { sliderFocused = true }
        .onKeyPress(keys: [.leftArrow, .rightArrow]) { key in
            let next = min(last, max(0, index + (key.key == .leftArrow ? -1 : 1)))
            selection = levels[next].id
            return .handled
        }
        .help(displayedLevel?.levelDescription ?? title)
        .accessibilityRepresentation {
            Slider(value: Binding(
                get: { Double(index) },
                set: { selection = levels[min(last, max(0, Int($0.rounded())))].id }
            ), in: 0...Double(last), step: 1) { Text("Thinking level") }
            .accessibilityValue(title)
            .accessibilityIdentifier("composer-effort-slider")
        }
    }
}

/// Only the highest stop runs a timeline. All other stops use a solid tint.
private struct MaximumThinkingTrack: View {
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    var body: some View {
        TimelineView(.animation(minimumInterval: 1.0 / 30, paused: reduceMotion)) { context in
            let time = reduceMotion ? 0 : context.date.timeIntervalSinceReferenceDate
            let crest = 0.52 + 0.22 * sin(time * 1.5)
            LinearGradient(stops: [
                .init(color: .blue, location: 0),
                .init(color: .indigo, location: crest - 0.20),
                .init(color: Color(red: 0.68, green: 0.47, blue: 1), location: crest),
                .init(color: Color(red: 0.50, green: 0.32, blue: 1), location: 1)
            ], startPoint: .leading, endPoint: .trailing)
            .overlay {
                Canvas { context, size in
                    for i in 0..<16 {
                        let phase = Double(i) * 2.4
                        let x = size.width * (Double(i) + 0.5 + 0.3 * sin(time + phase)) / 16
                        let y = size.height * (0.5 + 0.28 * cos(phase + time * 0.7))
                        let radius = 0.9 + 0.4 * sin(time * 2 + phase)
                        let dot = CGRect(x: x - radius, y: y - radius, width: radius * 2, height: radius * 2)
                        context.fill(Path(ellipseIn: dot), with: .color(.white.opacity(0.55)))
                    }
                }
            }
        }
    }
}
