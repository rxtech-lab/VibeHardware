import SwiftUI
import VibeHardwareCore
import VibeHardwareConnection
import VibeHardwareRenderer

struct Workspace: View {
    @ObservedObject var studio: Studio
    @State private var confirmClear = false

    var body: some View {
        Group {
            if studio.isDesigning {
                design
            } else {
                editor
            }
        }
        .safeAreaInset(edge: .bottom, spacing: 0) {
            if studio.live.isLocal { LocalCallStatus(live: studio.live) }
        }
        .overlay(alignment: .bottom) {
            if let notice = studio.notice {
                Text(notice).font(.callout.weight(.medium))
                    .padding(.vertical, 8).padding(.horizontal, 14)
                    .background(.regularMaterial, in: Capsule())
                    .padding(.bottom, 14)
                    .allowsHitTesting(false)
            }
        }
        .modifier(ChatDialogs(studio: studio, chat: studio.chat))
        .sheet(item: $studio.sheet) { sheet in
            switch sheet {
            case .voice: VoiceSheet(studio: studio)
            case .welcome:
                WelcomeView {
                    UserDefaults.standard.set(true, forKey: "VHWelcomeComplete")
                    studio.sheet = nil
                }
            case .pairing: PairingSheet(host: studio.host, live: studio.live)
            case .move:
                if let part = studio.selectedPart { PlacementSheet(studio: studio, part: part) }
            case .assembly: AssemblySheet(studio: studio)
            case .export: ExportSheet(studio: studio)
            case .product: ProductEditor(studio: studio)
            case .importModel: ModelEditor(studio: studio, importing: true)
            case .editModel: ModelEditor(studio: studio, importing: false)
            case .wiring: WiringSheet(studio: studio)
            case .audio: AudioTestSheet(features: studio.project.product?.audioFeatures ?? [])
            }
        }
        .alert("Unable to complete action", isPresented: Binding(
            get: { studio.errorMessage != nil }, set: { if !$0 { studio.errorMessage = nil } }
        )) { Button("OK") {} } message: { Text(studio.errorMessage ?? "") }
    }

    private var design: some View {
        HStack(spacing: 0) {
            ChatWindow(studio: studio, chat: studio.chat)
                .frame(minWidth: 420, maxWidth: studio.hasPreview ? 490 : .infinity)
            if studio.hasPreview {
                Divider()
                viewport
            }
        }
        .navigationSubtitle(studio.hasPreview ? "Design Preview" : "Design Chat")
        .toolbar {
            ToolbarItemGroup {
                VoiceControls(studio: studio)
                moreActions
            }
            ToolbarItemGroup(placement: .primaryAction) {
                if studio.hasPreview {
                    if studio.isProduct {
                        editProduct
                    } else {
                        runButton
                        createProduct
                    }
                    Button("Reset View", systemImage: "viewfinder") { studio.frameID += 1 }
                        .help("Reset the camera")
                    Button("Accept Design", systemImage: "checkmark") { studio.acceptDesign() }
                        .labelStyle(.titleAndIcon)
                        .buttonStyle(.borderedProminent)
                        .disabled(studio.chat.busy)
                        .help("Open this design in the editor")
                        .accessibilityIdentifier("acceptDesign")
                } else {
                    createProduct
                    Button("Preview Starter", systemImage: "cube") { studio.showPreview() }
                        .labelStyle(.titleAndIcon)
                        .help("Try the starter circuit in 3D")
                        .accessibilityIdentifier("showPreview")
                }
            }
        }
    }

    private var editor: some View {
        NavigationSplitView {
            Group {
                if let product = studio.project.product {
                    ProductOutline(product: product, studio: studio)
                } else {
                    CircuitOutline(studio: studio)
                }
            }
            .navigationSplitViewColumnWidth(min: 175, ideal: studio.isProduct ? 225 : 205, max: 295)
        } detail: {
            VStack(spacing: 0) {
                HStack(spacing: 0) {
                    viewport
                    if studio.chatVisible {
                        Divider()
                        ChatWindow(studio: studio, chat: studio.chat).frame(width: 420)
                    } else if studio.inspectorVisible && !studio.isProduct {
                        Divider()
                        PartInspector(studio: studio)
                            .frame(width: 251)
                            .background(.regularMaterial)
                    }
                }
                if studio.editorVisible && !studio.isProduct {
                    Divider()
                    ProgramPanel(studio: studio).frame(height: 230)
                }
            }
            .navigationSubtitle(studio.project.product?.title ?? "Circuit Editor")
            .toolbar { editorControls }
        }
    }

    private var createProduct: some View {
        Button("Design Hardware…", systemImage: "cube.box") { studio.sheet = .product }
            .labelStyle(.titleAndIcon)
            .help("Start with Voice Pad, Intercom or a blank panel")
            .disabled(studio.chat.busy || studio.draft != studio.project.program)
            .accessibilityIdentifier("createProduct")
    }

    private var editProduct: some View {
        Button("Edit Design…", systemImage: "slider.horizontal.3") { studio.sheet = .product }
            .help("Edit case, finish and controls").disabled(studio.chat.busy)
            .accessibilityIdentifier("editProduct")
    }

    private var moreActions: some View {
        Menu("More", systemImage: "ellipsis") {
            Button("Import USDZ…", systemImage: "square.and.arrow.down") { studio.sheet = .importModel }
                .accessibilityIdentifier("importUSDZ")
            if studio.hasPreview {
                Button("Customize 3D Model…", systemImage: "cube") { studio.sheet = .editModel }
                    .accessibilityIdentifier("customizeModel")
                Button("Edit Wiring…", systemImage: "cable.connector.horizontal") { studio.sheet = .wiring }
                    .accessibilityIdentifier("editWiring")
            }
            Divider()
            ConnectButton(host: studio.host) { studio.sheet = .pairing }
            if !studio.isDesigning && !studio.isProduct {
                createProduct
                Button("Reset Simulation", systemImage: "arrow.counterclockwise") { studio.reset() }
                    .accessibilityIdentifier("resetSimulation")
            }
            if !studio.isDesigning || (studio.hasPreview && studio.isProduct) {
                Divider()
                if studio.project.product?.audioFeatures.isEmpty == false {
                    Button("Test Audio…", systemImage: "speaker.wave.2") { studio.sheet = .audio }
                        .disabled(studio.live.isLocal)
                        .help("Test the audio controls on this Mac")
                        .accessibilityIdentifier("test-audio")
                }
                Button("Build Guide…", systemImage: "square.3.layers.3d") { studio.sheet = .assembly }
                    .accessibilityIdentifier("assembly")
                Button("Export…", systemImage: "square.and.arrow.up") { studio.sheet = .export }
                    .accessibilityIdentifier("exportProduct")
            }
            if studio.isDesigning || studio.chatVisible {
                Divider()
                Button("Undo Design Change", systemImage: "arrow.uturn.backward") {
                    if let previous = studio.previous { studio.replace(with: previous, undo: true) }
                }
                .disabled(studio.previous == nil || studio.draft != studio.project.program || studio.chat.busy)
                Button("Clear Chat…", systemImage: "trash") { confirmClear = true }
                    .disabled(studio.chat.messages.isEmpty && studio.chat.draft.isEmpty)
                    .accessibilityIdentifier("clearChat")
                Divider()
                SettingsLink { Label("Manage Agents…", systemImage: "gearshape") }
                    .accessibilityIdentifier("agentSettings")
            }
        }
        .help("More actions")
        .accessibilityIdentifier("WorkspaceMore")
        .confirmationDialog("Clear this thread?", isPresented: $confirmClear) {
            Button("Clear Chat", role: .destructive) { studio.chat.reset() }
        } message: { Text("This clears the conversation and draft and stops any running response.") }
    }

    private var runButton: some View {
        let running = studio.state.isRunning
        return Button(running ? "Pause" : "Run", systemImage: running ? "pause.fill" : "play.fill") {
            studio.setRunning(!studio.state.isRunning)
        }
        .labelStyle(.titleAndIcon)
        .help(running ? "Pause simulation (⌘R)" : "Run simulation (⌘R)")
        .accessibilityIdentifier(running ? "Pause" : "Run")
    }

    @ToolbarContentBuilder private var editorControls: some ToolbarContent {
        ToolbarItemGroup {
            if !studio.isProduct { runButton }
            VoiceControls(studio: studio)
            Toggle("Agent", systemImage: "bubble.left.and.bubble.right", isOn: $studio.chatVisible)
                .labelStyle(.titleAndIcon)
                .help("Show or hide Agent (⌘⇧C)").accessibilityIdentifier("openChat")

            if studio.isProduct {
                editProduct
                Button("Reset View", systemImage: "viewfinder") { studio.frameID += 1 }
            } else {
                Menu("View", systemImage: "rectangle.split.3x1") {
                    Toggle("Editor", systemImage: "rectangle.bottomthird.inset.filled", isOn: $studio.editorVisible)
                        .accessibilityIdentifier("editorVisibility")
                    Button("Inspector", systemImage: "sidebar.right") {
                        studio.inspectorVisible = studio.chatVisible || !studio.inspectorVisible
                        studio.chatVisible = false
                    }
                    Divider()
                    Toggle("Show Clear Cover", systemImage: "cube.transparent", isOn: $studio.showLid)
                    Button("Frame Circuit", systemImage: "viewfinder") { studio.frameID += 1 }
                }
                .help("View options").accessibilityIdentifier("WorkspaceView")
            }
            moreActions
        }
    }

    @ViewBuilder private var viewport: some View {
        if let product = studio.project.product {
            ProductViewport(studio: studio, product: product)
        } else {
            circuitViewport
        }
    }

    private var circuitViewport: some View {
        HardwareViewport(project: studio.project, state: studio.state, selection: $studio.selection,
                         separation: 0, showLid: studio.showLid, resetCamera: studio.frameID,
                         feed: studio.live.viewportFeed, onControl: studio.setControl)
            .frame(maxWidth: .infinity, maxHeight: .infinity)
            .overlay(alignment: .topLeading) {
                HStack(spacing: 7) {
                    Circle().fill(studio.state.isRunning ? Color.green : .orange).frame(width: 8)
                    Text(studio.state.isRunning ? "Running" : "Paused")
                    Divider().frame(height: 12)
                    Circle().fill(studio.state.ledOn ? Color.red : .gray.opacity(0.45)).frame(width: 8)
                    Text(studio.state.ledOn ? "LED on" : "LED off").accessibilityIdentifier("ledState")
                    if studio.project.component("display") != nil {
                        Label(studio.state.displayText, systemImage: "display")
                            .monospaced().accessibilityIdentifier("displayState")
                    }
                    ConnectionStatus(host: studio.host, live: studio.live)
                }
                .font(.callout.weight(.medium))
                .padding(.horizontal, 12).padding(.vertical, 7).background(.regularMaterial, in: Capsule()).padding()
                .allowsHitTesting(false)
            }
            .overlay(alignment: .bottom) {
                if studio.notice == nil {
                    Text("Drag to orbit   ·   Scroll to zoom   ·   Press the button to test")
                        .font(.callout).foregroundStyle(.secondary)
                        .padding(.vertical, 7).padding(.horizontal, 12)
                        .background(.regularMaterial, in: Capsule()).padding(.bottom, 14)
                        .allowsHitTesting(false)
                }
            }
    }
}

private struct LocalCallStatus: View {
    let live: LiveDesignCall

    var body: some View {
        HStack(spacing: 12) {
            Label(live.isConnecting ? "Connecting to Codex…" : (live.muted ? "Muted" : "Codex Live"),
                  systemImage: live.muted ? "mic.slash.fill" : "waveform")
                .foregroundStyle(.tint)
                .fontWeight(.semibold)
            if live.connected && live.sharing {
                Label("Sharing 3D view", systemImage: "video.fill")
                    .foregroundStyle(.green)
            }
            if !live.caption.isEmpty {
                Divider().frame(height: 14)
                Text(live.caption).lineLimit(2).truncationMode(.head)
            }
            Spacer(minLength: 0)
        }
        .font(.callout)
        .padding(.horizontal, 18).padding(.vertical, 10)
        .background(.regularMaterial)
        .accessibilityIdentifier("macCallStatus")
    }
}

struct CircuitOutline: View {
    @ObservedObject var studio: Studio
    var body: some View {
        List(selection: $studio.selection) {
            Section("Components") {
                ForEach(studio.project.components.filter { $0.assembly.layer != "Enclosure" }) { part in
                    Label(part.name, systemImage: part.icon).tag(part.id)
                        .contextMenu { ModelAction(studio: studio, id: part.id) }
                }
            }
            Section("Wiring") {
                ForEach(studio.project.wires) { wire in
                    Label { Text(wire.name) } icon: {
                        Image(systemName: "point.topleft.down.to.point.bottomright.curvepath.fill")
                            .foregroundStyle(Color(rgb: wire.color))
                    }.tag(wire.id)
                        .contextMenu {
                            Button("Edit Wiring…") { studio.selection = wire.id; studio.sheet = .wiring }
                        }
                }
            }
            Section("Enclosure") {
                ForEach(studio.project.components.filter { $0.assembly.layer == "Enclosure" }) { part in
                    Label(part.name, systemImage: part.icon).tag(part.id)
                        .contextMenu { ModelAction(studio: studio, id: part.id) }
                }
            }
        }
        .listStyle(.sidebar)
        .onChange(of: studio.selection) { _, id in if id == "lid" { studio.showLid = true } }
    }
}

extension Component {
    var icon: String {
        switch id {
        case "pico": "cpu"
        case "breadboard": "rectangle.grid.3x2"
        case "button": "button.programmable"
        case "led": "lightbulb"
        case "display": "display"
        case "resistor": "waveform.path.ecg"
        case "base": "square.stack.3d.down.right"
        default: "cube.transparent"
        }
    }
}

extension Color {
    init(rgb: UInt32) {
        self.init(red: Double(rgb >> 16) / 255, green: Double((rgb >> 8) & 255) / 255, blue: Double(rgb & 255) / 255)
    }
}
