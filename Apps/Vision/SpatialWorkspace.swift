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
    let room: RoomPlacement
    private var inRoom: Bool { room.assembly === assembly }
    private var spaceBusy: Bool {
        transitioning || hands.owner != nil || scanner.owner != nil || room.assembly != nil
    }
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
    @State private var startAfterDismissal = false
    @StateObject private var client = HardwareClient()
    @State private var library = DesignLibrary()
    @State private var legacyID = UUID()
    @State private var local = SavedDesign.example
    @State private var simulator = PicoSimulator()
    @State private var assembly = SpatialAssembly()
    @State private var mode = SpatialAssembly.Mode.move
    @State private var showingLayers = false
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

    private var canPlay: Bool {
        mode == .operate && !hideControls && !transitioning && !opening && !connecting &&
            state.isRunning && client.snapshot?.hasPreview != false
    }

    var body: some View {
        spatialContent
            .ornament(visibility: hideControls || scanning ? .hidden : .visible,
                      attachmentAnchor: .scene(.top)) { header }
            .ornament(visibility: hideControls ? .hidden : .visible,
                      attachmentAnchor: .scene(.bottom)) {
                if inRoom { roomControls }
                else if scanning || holding { spaceControls }
                else { controls }
            }
            // Keep feedback on the toolbar's plane so depth changes can't move it over the buttons.
            .ornament(visibility: hideControls || holding || held == nil ? .hidden : .visible,
                      attachmentAnchor: .scene(.bottom), contentAlignment: .bottom) {
                if let held, project.product != nil, let name = project.partName(held) {
                    Text(name)
                        .font(.headline)
                        .lineLimit(1)
                        .padding(.horizontal, 10)
                        .spatialBar()
                        .padding(.bottom, 54)
                        .allowsHitTesting(false)
                }
            }
            .modifier(LiveCallFeedback(call: call))
            .sheet(isPresented: $showingCall, onDismiss: startCallIfRequested) {
                SpatialCallSheet(project: project.displayName, designing: client.snapshot?.isDesigning == true) {
                    startAfterDismissal = true
                    showingCall = false
                }
            }
            .sheet(isPresented: $showingHelp) {
                NavigationStack {
                    List {
                        Label("Pinch to move the model. Use both hands to resize it.", systemImage: "move.3d")
                        Label("Choose Room to place the model outside the window.", systemImage: "cube")
                        Label("In the window or Room, choose Try It and pinch a button. Release to let go.", systemImage: "hand.tap")
                        Label("In Parts, open Layer Controls to separate layers. Select a part to inspect it.", systemImage: "square.3.layers.3d")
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
                    Task { await enterSpace(.scan) }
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
                    startAfterDismissal = false
                    showingCall = false
                    call.end("Your Mac disconnected.")
                }
            }
            .onChange(of: call.review?.id) { _, id in
                if id != nil { selected = nil; showingHelp = false; release() }
            }
            .onChange(of: mode) { _, new in
                release()
                if new != .inspect { showingLayers = false }
                if new == .operate { lid = false; separation = 0 }
            }
            .onChange(of: phase) { _, phase in
                if phase != .active { startAfterDismissal = false; release() }
                if phase == .background { showingCall = false; call.end(); client.suspend() }
                if phase == .active { client.resume() }
            }
            .onDisappear {
                startAfterDismissal = false
                call.end()
                release()
                if holding || scanning || inRoom { Task { await exitSpace() } }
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
            .onChange(of: inRoom) { _, active in if !active { release() } }
            .onChange(of: canPlay && inRoom) { _, enabled in
                guard inRoom else { return }
                room.playEnabled = enabled
                if !enabled { release() }
            }
            .onReceive(room.input) { id in
                guard inRoom, id == nil || canPlay else { return }
                handlePress(id)
            }
            .onChange(of: state) { _, newState in
                if holding { hands.model.render(project: project, state: newState) }
            }
            .onChange(of: project) { _, project in
                if holding { hands.release(); hands.model.render(project: project, state: state) }
            }
            .onChange(of: client.status) { _, _ in if !connecting { pairingCode = nil } }
            .onChange(of: client.snapshot?.hasPreview) { _, available in
                if (holding || inRoom) && available != true { Task { await exitSpace() } }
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
                    content.add(assembly.windowRoot)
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
                .modifier(HardwarePressGesture(enabled: canPlay && !inRoom, send: handlePress))
            }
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

    private var roomControls: some View {
        HStack(spacing: 10) {
            if isolated == nil {
                ViewThatFits(in: .horizontal) {
                    modeButtons.labelStyle(.titleAndIcon)
                    modeButtons.labelStyle(.titleOnly)
                    modeButtons.labelStyle(.iconOnly)
                }
                Divider().frame(height: 28)
            }
            if mode == .operate {
                playControls
            } else {
                Button("Actual Size", systemImage: "ruler") {
                    assembly.root.scale = .init(repeating: 1)
                }
                .labelStyle(.iconOnly)
                .help("Show at actual size")
            }
            Button("Recenter", systemImage: "scope") {
                guard let window = assembly.windowRoot.transformMatrix(relativeTo: .immersiveSpace) else {
                    message = "Couldn’t locate the window. Choose Done to bring the model back."
                    return
                }
                assembly.root.position = Transform(matrix: window).translation
            }
            .labelStyle(.iconOnly)
            .help("Recenter")
            Button("Done") { Task { await exitSpace() } }
        }
        .spatialBar()
        .disabled(transitioning)
    }

    private enum Space: String {
        case scan = "scan-mac"
        case hold = "hold-hardware"
        case room = "room-hardware"
    }

    private func enterSpace(_ space: Space) async {
        guard !spaceBusy else { return }
        if space == .scan && !(WorldTrackingProvider.isSupported && ImageTrackingProvider.isSupported) {
            message = "Live marker scanning requires Apple Vision Pro with world sensing."
            return
        }
        if space == .hold && !(WorldTrackingProvider.isSupported && HandTrackingProvider.isSupported) {
            message = "Hold requires Apple Vision Pro with hand tracking."
            return
        }
        transitioning = true
        defer { transitioning = false }
        release()
        switch space {
        case .scan:
            scanner.error = nil
            scanner.comparison = nil
            scanner.payload = nil
            scanner.owner = workspaceID
        case .hold:
            hands.error = nil
            hands.model.render(project: project, state: state)
            hands.owner = workspaceID
        case .room:
            room.assembly = assembly
        }
        let result = await openSpace(id: space.rawValue)
        switch result {
        case .opened:
            guard space == .room else { return }
            // Keep the original window visible until both coordinate spaces are ready.
            for _ in 0..<60 {
                guard inRoom else { return }
                if let pose = assembly.root.transformMatrix(relativeTo: .immersiveSpace) {
                    assembly.enterRoom(room.root, at: Transform(matrix: pose))
                    return
                }
                try? await Task.sleep(for: .milliseconds(33))
            }
            guard inRoom else { return }
            await dismissSpace()
            message = "Couldn’t locate the model in your room. Try Room again."
        case .userCancelled: break
        default: message = "Couldn’t open mixed reality. Close any other immersive space and try again."
        }
        switch space {
        case .scan: scanner.owner = nil
        case .hold: hands.owner = nil
        case .room: room.finish()
        }
    }

    private func exitSpace() async {
        guard holding || scanning || inRoom else { return }
        transitioning = true
        release()
        if holding { hands.release() }
        if inRoom { assembly.returnToWindow() }
        await dismissSpace()
        if inRoom { room.finish() }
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
                ViewThatFits(in: .horizontal) {
                    assemblyButtons.labelStyle(.titleAndIcon)
                    assemblyButtons.labelStyle(.iconOnly)
                }
            } else {
                // Switch the entire group together before any label has to wrap.
                ViewThatFits(in: .horizontal) {
                    modeButtons.labelStyle(.titleAndIcon)
                    modeButtons.labelStyle(.titleOnly)
                    modeButtons.labelStyle(.iconOnly)
                    Menu {
                        Picker("Mode", selection: $mode) {
                            ForEach(SpatialAssembly.Mode.allCases, id: \.self) { option in
                                Text(option.rawValue).tag(option)
                            }
                        }
                    } label: {
                        Label(mode.rawValue, systemImage: "chevron.up.chevron.down")
                            .lineLimit(1)
                    }
                    .help("Switch mode")
                }
                Divider().frame(height: 28)
                modeControls
                    .fixedSize(horizontal: mode != .move, vertical: false)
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

    private var modeButtons: some View {
        HStack(spacing: 8) {
            modeButton(.move, icon: "move.3d")
            modeButton(.operate, icon: "hand.tap")
            if !inRoom { modeButton(.inspect, icon: "square.3.layers.3d") }
        }
        .fixedSize(horizontal: true, vertical: false)
    }

    private func modeButton(_ option: SpatialAssembly.Mode, icon: String) -> some View {
        let active = option == mode
        return Button {
            mode = option
        } label: {
            Label(option.rawValue, systemImage: icon)
                .font(.headline)
                .lineLimit(1)
                .padding(.horizontal, 16)
                .frame(minWidth: 50, minHeight: 50)
                .foregroundStyle(active ? Color.spatialInk : .white)
                .background(active ? Color.white : .clear, in: Capsule())
                .contentShape(Capsule())
        }
        .buttonStyle(.plain)
        .help(option.rawValue)
        .accessibilityAddTraits(active ? .isSelected : [])
    }

    private var roomButton: some View {
        Button("Room", systemImage: "cube") { Task { await enterSpace(.room) } }
            .disabled(spaceBusy || client.snapshot?.hasPreview == false)
            .help("Move or try the model anywhere in your room")
            .accessibilityIdentifier("move-in-room")
    }

    private var assemblyButtons: some View {
        HStack(spacing: 10) {
            Button("Full Assembly", systemImage: "square.3.layers.3d") { isolated = nil; mode = .inspect }
                .help("Full assembly")
            roomButton
        }
        .fixedSize(horizontal: true, vertical: false)
    }

    private var placementButtons: some View {
        HStack(spacing: 10) {
            roomButton
            Button("Hold", systemImage: "hand.raised") { Task { await enterSpace(.hold) } }
                .disabled(spaceBusy || client.snapshot?.hasPreview == false)
                .help("Grab the hardware at actual size")
        }
        .fixedSize(horizontal: true, vertical: false)
    }

    @ViewBuilder private var modeControls: some View {
        switch mode {
        case .move:
            ViewThatFits(in: .horizontal) {
                placementButtons.labelStyle(.titleAndIcon)
                placementButtons.labelStyle(.iconOnly)
            }
        case .inspect:
            partMenu
            Button("Layer Controls", systemImage: "slider.horizontal.3") { showingLayers = true }
                .labelStyle(.iconOnly)
                .help("Layer controls")
                .popover(isPresented: $showingLayers) {
                    VStack(spacing: 16) {
                        LabeledContent("Separate layers", value: separation, format: .percent.precision(.fractionLength(0)))
                            .monospacedDigit()
                        Slider(value: $separation, in: 0...1) { Text("Separate layers") }
                            .tint(.spatialMint)
                        if project.product == nil && project.component("lid") != nil {
                            Toggle("Show cover", isOn: $lid)
                        }
                    }
                    .frame(width: 300)
                    .padding(24)
                }
        case .operate:
            roomButton
            playControls
        }
    }

    @ViewBuilder private var playControls: some View {
        if !state.isRunning {
            if paired { Text("Paused on Mac") }
            else { Button("Reset", systemImage: "arrow.counterclockwise") { simulator.reset() } }
        } else if let product = project.product {
            if !product.audioFeatures.isEmpty {
                if call.phase == .idle {
                    Button("Test Audio", systemImage: "speaker.wave.2") { testingAudio = true }
                        .labelStyle(.iconOnly)
                        .help("Test audio")
                }
            } else if !product.features.contains(where: { $0.kind == .key }) {
                Text("No controls").foregroundStyle(.secondary)
            }
        } else {
            Label(state.ledOn ? "LED on" : "LED off", systemImage: state.ledOn ? "lightbulb.fill" : "lightbulb")
                .foregroundStyle(state.ledOn ? .yellow : .white)
                .frame(width: 108).help("Pinch and hold the button on the board")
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

    private func handlePress(_ id: String?) {
        if let id { press(id) } else { release() }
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
        showingLayers = false
        separation = 0
        lid = false
        mode = .move
        assembly.reset()
    }

    private func startCallIfRequested() {
        // Give the permission prompt or an immediate error its own presentation.
        guard startAfterDismissal else { return }
        startAfterDismissal = false
        guard phase == .active, paired else { return }
        call.start(on: client)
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
