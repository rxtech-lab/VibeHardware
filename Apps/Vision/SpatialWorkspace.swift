import ARKit
import RealityKit
import SwiftUI
import VibeHardwareConnection
import VibeHardwareCore
import VibeHardwareRenderer
import VibeHardwareSimulator

struct SpatialWorkspace: View {
    let hands: HandSession
    let scanner: PairingScanner
    private var scanning: Bool { scanner.owner == workspaceID }
    @State private var requestScan = false
    @State private var pairingCode: String?
    @State private var transitioning = false
    @Environment(\.openImmersiveSpace) private var openSpace
    @Environment(\.dismissImmersiveSpace) private var dismissSpace
    @State private var workspaceID = UUID()
    private var holding: Bool { hands.owner == workspaceID }
    @Environment(\.scenePhase) private var phase
    @StateObject private var call = LiveCall()
    @State private var showingHelp = false
    @State private var showingCall = false
    @StateObject private var client = HardwareClient()
    @State private var library = DesignLibrary()
    @State private var legacyID = UUID()
    @State private var local = SavedDesign.example
    @State private var simulator = PicoSimulator()
    @State private var assembly = SpatialAssembly()
    @State private var mode = SpatialAssembly.Mode.move
    @State private var separation: Float = 0
    @State private var lid = false
    @State private var isolated: String?
    @State private var selected: String?
    @State private var browsing = false
    @State private var testingAudio = false
    @State private var opening = false
    @State private var pendingURL: URL?
    @State private var message: String?
    @State private var held: String?
    @State private var sequence: UInt64 = 0
    @GestureState private var pressing = false

    private var project: HardwareProject { client.snapshot?.project ?? local.project }
    private var state: HardwareState { client.snapshot?.state ?? simulator.state }
    private var paired: Bool { client.snapshot != nil }
    private var connecting: Bool { !client.connected && client.status != "Disconnected" }
    private var preview: SavedDesign? {
        guard let snapshot = client.snapshot, snapshot.hasPreview else { return nil }
        return SavedDesign(id: snapshot.designID ?? legacyID, project: snapshot.project, isDraft: snapshot.isDesigning)
    }

    private var hideControls: Bool {
        browsing || testingAudio || showingHelp || selected != nil || showingCall || call.review != nil
    }

    var body: some View {
        spatialContent
            .ornament(visibility: hideControls || scanning ? .hidden : .visible,
                      attachmentAnchor: .scene(.top)) { header }
            .ornament(visibility: hideControls ? .hidden : .visible,
                      attachmentAnchor: .scene(.bottom)) {
                if scanning || holding { spaceControls }
                else { controls }
            }
            .modifier(LiveCallFeedback(call: call))
            .sheet(isPresented: $showingCall) {
                SpatialCallSheet(project: project.displayName, designing: client.snapshot?.isDesigning == true) {
                    showingCall = false
                    call.start(on: client)
                }
            }
            .sheet(isPresented: $showingHelp) {
                NavigationStack {
                    List {
                        Label("Pinch to move the model. Use both hands to resize it.", systemImage: "move.3d")
                        Label("In Try It, pinch and hold a button to press it.", systemImage: "hand.tap")
                        Label("In Parts, separate the layers with the slider and select a part to inspect it.", systemImage: "square.3.layers.3d")
                        Label("Choose Hold to pick up the hardware at actual size.", systemImage: "hand.raised")
                    }
                    .navigationTitle("Workspace Controls")
                    .toolbar { Button("Done") { showingHelp = false } }
                }
                .frame(width: 520, height: 440)
            }
            .sheet(isPresented: $browsing, onDismiss: {
                if requestScan {
                    requestScan = false
                    Task { await enterSpace(scan: true) }
                }
            }) {
                DesignPicker(library: library, choose: choose, open: open) { requestScan = true }
            }
            .sheet(isPresented: $testingAudio) {
                AudioTestSheet(features: project.product?.audioFeatures ?? [])
            }
            .sheet(isPresented: Binding(get: { selected != nil }, set: { if !$0 { selected = nil } })) {
                if let selected {
                    SpatialPartDetails(project: project, id: selected) {
                        isolated = selected
                        mode = .move
                        self.selected = nil
                    }
                }
            }
            .overlay { progress }
            .onOpenURL { url in
                if paired || connecting { pendingURL = url } else { open(url) }
            }
            .confirmationDialog("Disconnect from Mac and open this design?", isPresented: Binding(
                get: { pendingURL != nil }, set: { if !$0 { pendingURL = nil } }
            ), titleVisibility: .visible, presenting: pendingURL) { url in
                Button("Disconnect and Open") { disconnect(); open(url) }
            }
            .alert("VibeHardware", isPresented: Binding(
                get: { message != nil }, set: { if !$0 { message = nil } }
            )) { Button("OK") {} } message: { Text(message ?? "") }
            .onChange(of: preview) { _, design in
                guard let design else { return }
                Task {
                    do { try await library.save(design) }
                    catch { message = "Couldn’t save an offline copy. \(error.localizedDescription)" }
                }
            }
            .onChange(of: client.error) { _, error in if let error { message = error } }
            .onChange(of: client.snapshot?.revision) { _, _ in resetWorkspace() }
            .onChange(of: client.snapshot?.designID) { _, _ in resetWorkspace() }
            .onChange(of: client.connected) { _, connected in
                if !connected {
                    release()
                    showingCall = false
                    call.end("Your Mac disconnected.")
                }
            }
            .onChange(of: call.review?.id) { _, id in
                if id != nil { selected = nil; showingHelp = false; release() }
            }
            .onChange(of: mode) { _, new in
                release()
                if new == .operate { lid = false; separation = 0 }
            }
            .onChange(of: phase) { _, phase in
                if phase != .active { release() }
                if phase == .background { showingCall = false; call.end(); client.suspend() }
                if phase == .active { client.resume() }
            }
            .onDisappear {
                call.end()
                release()
                if holding || scanning { Task { await exitSpace() } }
            }
            .sensoryFeedback(.selection, trigger: mode)
            .sensoryFeedback(.impact(weight: .light), trigger: held)
            .sensoryFeedback(.selection, trigger: selected)
    }

    private var spatialContent: some View {
        volume
            .onChange(of: scanner.comparison) { _, code in
                guard scanning, let code, let payload = scanner.payload else { return }
                Task {
                    await exitSpace()
                    legacyID = UUID()
                    pairingCode = code
                    client.pair(payload)
                }
            }
            .onChange(of: scanner.error) { _, error in
                if scanning, let error { Task { await exitSpace(); message = error } }
            }
            .onChange(of: hands.error) { _, error in
                if holding, let error { Task { await exitSpace(); message = error } }
            }
            .onChange(of: hands.pressed) { _, id in
                guard holding else { return }
                release()
                if let id { press(id) }
            }
            .onChange(of: holding) { _, active in if !active { release() } }
            .onChange(of: state) { _, newState in
                if holding { hands.model.render(project: project, state: newState) }
            }
            .onChange(of: project) { _, project in
                if holding { hands.release(); hands.model.render(project: project, state: state) }
            }
            .onChange(of: client.status) { _, _ in if !connecting { pairingCode = nil } }
            .onChange(of: client.snapshot?.hasPreview) { _, available in
                if holding && available != true { Task { await exitSpace() } }
            }
            .sensoryFeedback(.impact(weight: .medium), trigger: hands.gripping)
    }

    @ViewBuilder private var volume: some View {
        if holding || scanning {
            Color.clear
        } else { modelView }
    }

    @ViewBuilder private var modelView: some View {
        if client.snapshot?.hasPreview == false {
            Text("Waiting for a preview from your Mac…").padding().glassBackgroundEffect()
        } else {
            GeometryReader3D { geometry in
                RealityView { [assembly] content in
                    content.add(assembly.root)
                    _ = content.subscribe(to: ManipulationEvents.DidUpdateTransform.self, on: assembly.root) {
                        [weak assembly] _ in assembly?.constrainPosition()
                    }
                    _ = content.subscribe(to: ManipulationEvents.WillEnd.self, on: assembly.root) {
                        [weak assembly] _ in assembly?.constrainPosition()
                    }
                } update: { content in
                    let volume = content.convert(geometry.frame(in: .local), from: .local, to: .scene)
                    assembly.update(project: project, state: state, mode: mode, separation: separation,
                                    showLid: lid, selection: selected, isolatedID: isolated, volume: volume)
                }
                .gesture(SpatialTapGesture().targetedToAnyEntity().onEnded { hit in
                    selected = hit.entity.name
                }, isEnabled: mode == .inspect)
                .gesture(DragGesture(minimumDistance: 0).targetedToAnyEntity()
                    .updating($pressing) { _, active, _ in active = true }
                    .onChanged { value in press(value.entity.name) }
                    .onEnded { _ in release() }, isEnabled: mode == .operate)
            }
            .onChange(of: pressing) { _, active in if !active { release() } }
        }
    }

    @ViewBuilder private var progress: some View {
        if opening || connecting {
            VStack(spacing: 16) {
                if let pairingCode, connecting {
                    Text("Confirm this code on your Mac").font(.headline)
                    Text(pairingCode).font(.system(.title, design: .monospaced))
                } else {
                    ProgressView(opening ? "Opening design…" : client.status)
                }
                if connecting { Button("Cancel", role: .cancel, action: disconnect) }
            }
            .padding(32).glassBackgroundEffect()
        }
    }

    private var spaceControls: some View {
        HStack(spacing: 20) {
            if scanning {
                if scanner.names.isEmpty {
                    ProgressView("On your Mac, choose Connect Device → Vision Pro.")
                } else if scanner.matching {
                    ProgressView("Connecting to Mac…")
                } else {
                    Label("Move the frame over the marker on your Mac.", systemImage: "viewfinder")
                }
            } else if hands.ready {
                Text(hands.gripping ? "Open your hand to release. Press keys with your other hand."
                                    : "Reach to an edge and close your fingers or pinch.")
                    .frame(maxWidth: 380)
                Button("Recenter") { Task { try? await hands.recenter() } }
            } else { ProgressView("Starting hand tracking…") }
            Button(scanning ? "Cancel" : "Done") { Task { await exitSpace() } }
        }
        .padding(20).glassBackgroundEffect().disabled(transitioning)
    }

    private func enterSpace(scan: Bool) async {
        guard !transitioning, scanner.owner == nil, hands.owner == nil else { return }
        guard WorldTrackingProvider.isSupported,
              scan ? ImageTrackingProvider.isSupported : HandTrackingProvider.isSupported else {
            message = scan ? "Live marker scanning requires Apple Vision Pro with world sensing."
                           : "Hold requires Apple Vision Pro with hand tracking."
            return
        }
        transitioning = true
        defer { transitioning = false }
        release()
        if scan {
            scanner.error = nil
            scanner.comparison = nil
            scanner.payload = nil
            scanner.owner = workspaceID
        } else {
            hands.error = nil
            hands.model.render(project: project, state: state)
            hands.owner = workspaceID
        }
        let result = await openSpace(id: scan ? "scan-mac" : "hold-hardware")
        switch result {
        case .opened: return
        case .userCancelled: break
        default: message = "Couldn’t open mixed reality. Close any other immersive space and try again."
        }
        if scan { scanner.owner = nil } else { hands.owner = nil }
    }

    private func exitSpace() async {
        guard holding || scanning else { return }
        transitioning = true
        release()
        if holding { hands.release() }
        await dismissSpace()
        transitioning = false
    }

    @ViewBuilder private var header: some View {
        if call.phase != .idle {
            SpatialCallBar(call: call)
        } else {
            HStack(spacing: 16) {
                if paired {
                    Menu {
                        Text(client.status)
                        Button("Disconnect from Mac", systemImage: "rectangle.portrait.and.arrow.right",
                               role: .destructive, action: disconnect)
                    } label: {
                        HStack(spacing: 10) {
                            Image(systemName: "desktopcomputer").foregroundStyle(Color.spatialMint)
                            designTitle
                            Image(systemName: "chevron.down").font(.caption.bold()).foregroundStyle(.secondary)
                        }
                        .padding(.horizontal, 12)
                        .frame(minHeight: 48)
                        .contentShape(Capsule())
                    }
                    .buttonStyle(.plain)
                    .help("Manage Mac connection")
                } else {
                    Button("Designs", systemImage: "square.grid.2x2") { browsing = true }
                    Divider().frame(height: 24)
                    designTitle.padding(.trailing, 14)
                }
                if paired && client.connected && client.supportsLive {
                    Button {
                        release()
                        showingCall = true
                    } label: {
                        Label("Call Codex", systemImage: "waveform").spatialAction()
                    }
                    .buttonStyle(.plain)
                    .accessibilityIdentifier("live-call")
                }
            }
            .spatialBar()
            .disabled(opening || connecting || transitioning)
        }
    }

    private var designTitle: some View {
        Text(isolated.flatMap { project.partName($0) } ?? project.displayName)
            .font(.headline).lineLimit(1).frame(maxWidth: 330)
            .fixedSize(horizontal: true, vertical: false)
    }

    private var controls: some View {
        HStack(spacing: 10) {
            if isolated != nil {
                Button("Full Assembly", systemImage: "square.3.layers.3d") { isolated = nil; mode = .inspect }
            } else {
                HStack(spacing: 4) {
                    modeButton(.move, icon: "move.3d")
                    modeButton(.operate, icon: "hand.tap")
                    modeButton(.inspect, icon: "square.3.layers.3d")
                }
                Divider().frame(height: 28)
                modeControls
            }
            Menu {
                Button("Actual Size", systemImage: "ruler") { assembly.reset(actualSize: true) }
                Button("Reset View", systemImage: "arrow.counterclockwise") { assembly.reset() }
                Button("How to Use", systemImage: "questionmark.circle") { showingHelp = true }
                if paired && call.phase != .idle {
                    Divider()
                    Button("Disconnect from Mac", systemImage: "rectangle.portrait.and.arrow.right",
                           role: .destructive, action: disconnect)
                }
            } label: {
                Label("View Options", systemImage: "ellipsis").labelStyle(.iconOnly)
            }
            .help("View options")
        }
        .spatialBar()
        .disabled(opening || connecting)
    }

    private func modeButton(_ option: SpatialAssembly.Mode, icon: String) -> some View {
        let active = option == mode
        return Button {
            mode = option
        } label: {
            Label(option.rawValue, systemImage: icon)
                .font(.headline)
                .padding(.horizontal, 16)
                .frame(minHeight: 50)
                .foregroundStyle(active ? Color.spatialInk : .white)
                .background(active ? Color.white : .clear, in: Capsule())
                .contentShape(Capsule())
        }
        .buttonStyle(.plain)
        .accessibilityAddTraits(active ? .isSelected : [])
    }

    @ViewBuilder private var modeControls: some View {
        switch mode {
        case .move:
            Button("Hold", systemImage: "hand.raised") { Task { await enterSpace(scan: false) } }
                .disabled(transitioning || hands.owner != nil || scanner.owner != nil || client.snapshot?.hasPreview == false)
                .help("Grab the hardware at actual size")
        case .inspect:
            partMenu
            Slider(value: $separation, in: 0...1) { Text("Separate layers") }
                .frame(width: 144)
                .tint(.spatialMint)
                .help("Separate layers")
            Text(separation, format: .percent.precision(.fractionLength(0)))
                .monospacedDigit().font(.subheadline).frame(width: 52)
            if project.product == nil && project.component("lid") != nil {
                Toggle("Cover", systemImage: "square.on.square", isOn: $lid)
                    .toggleStyle(.button).labelStyle(.iconOnly).help("Show cover")
            }
        case .operate:
            if !state.isRunning {
                if paired { Text("Paused on Mac") }
                else { Button("Reset", systemImage: "arrow.counterclockwise") { simulator.reset() } }
            } else if let product = project.product {
                if product.features.contains(where: { $0.kind == .key }) {
                    Text(held.flatMap { project.partName($0) } ?? "Hold a key")
                        .lineLimit(1).frame(maxWidth: 165)
                }
                if !product.audioFeatures.isEmpty {
                    Button("Test Audio", systemImage: "speaker.wave.2") { testingAudio = true }
                        .disabled(call.phase != .idle)
                } else if !product.features.contains(where: { $0.kind == .key }) {
                    Text("No controls").foregroundStyle(.secondary)
                }
            } else {
                Label(state.ledOn ? "LED on" : "LED off", systemImage: state.ledOn ? "lightbulb.fill" : "lightbulb")
                    .foregroundStyle(state.ledOn ? .yellow : .white)
                    .frame(width: 108).help("Pinch and hold the button on the board")
            }
        }
    }

    private var partMenu: some View {
        Menu("Browse Parts", systemImage: "list.bullet") {
            if let product = project.product {
                ForEach(product.parts) { part in
                    Button(part.name) { selected = part.id }
                }
            } else {
                ForEach(project.components) { part in
                    Button(part.name) {
                        if part.id == "lid" { lid = true }
                        selected = part.id
                    }
                }
                Section("Wires") {
                    ForEach(project.wires) { wire in
                        Button(wire.name) { selected = wire.id }
                    }
                }
            }
        }
        .labelStyle(.iconOnly)
        .help("Browse parts")
    }

    private func press(_ id: String) {
        guard holding || mode == .operate, held == nil, state.isRunning, !connecting,
              project.product == nil ? id == "button" : id.hasPrefix("cap_") else { return }
        held = id
        send(id, down: true)
    }

    private func release() {
        guard let id = held else { return }
        held = nil
        send(id, down: false)
    }

    private func send(_ id: String, down: Bool) {
        if paired { client.press(down, controlID: id); return }
        sequence += 1
        simulator.handle(ControlEvent(deviceID: "vision", controlID: id, pressed: down,
                                      projectRevision: simulator.projectRevision, inputSequence: sequence))
        if let diagnostic = simulator.diagnostic { message = diagnostic.description }
    }

    private func resetWorkspace() {
        release()
        isolated = nil
        selected = nil
        testingAudio = false
        separation = 0
        lid = false
        mode = .move
        assembly.reset()
    }

    private func disconnect() {
        call.end()
        release()
        client.disconnect()
    }

    private func choose(_ design: SavedDesign) {
        resetWorkspace()
        do {
            try simulator.apply(design.project)
            local = design
        } catch { message = error.localizedDescription }
    }

    private func open(_ url: URL) {
        guard !opening else { return }
        browsing = false
        opening = true
        Task {
            defer { opening = false }
            do { choose(try await library.open(url)) }
            catch { message = error.localizedDescription }
        }
    }
}
