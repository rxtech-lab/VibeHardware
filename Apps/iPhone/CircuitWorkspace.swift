import ARKit
import AVFoundation
import SwiftUI
import TipKit
import VibeHardwareCore
import VibeHardwareConnection
import VibeHardwareRenderer
import VibeHardwareSimulator

private struct TryCircuitTip: Tip {
    var title: Text { Text("Try the button on the board") }
    var message: Text? { Text("Hold the round button to light the red LED. Drag to rotate the board or pinch to zoom.") }
    var image: Image? { Image(systemName: "hand.tap") }
}

struct CircuitWorkspace: View {
    @ObservedObject var client: HardwareClient
    let local: SavedDesign?
    @Binding var startVoice: Bool
    let close: () -> Void
    let create: () -> Void

    @Environment(\.scenePhase) private var phase
    @Environment(\.verticalSizeClass) private var verticalSizeClass
    @Environment(\.dynamicTypeSize) private var typeSize
    private let tryCircuit = TryCircuitTip()
    @State private var simulator = PicoSimulator()
    @State private var selection: String?
    @State private var mode = Mode.operate
    @State private var separation: Float = 0.55
    @State private var lid = false
    @State private var details = false
    @State private var testingAudio = false
    @State private var reset = 0
    @State private var endSession = false
    @State private var newDesign = false
    @State private var accepting: HardwareClient.Snapshot?
    @State private var waitingForEditor = false
    @State private var openedEditor = false
    @State private var error: String?
    @State private var inAR = false
    @State private var tracking = TrackingStatus.scanning
    @State private var cameraDenied = false
    @State private var heldControl: String?
    @State private var inputSequence: UInt64 = 0
    @StateObject private var call = LiveCall()
    @State private var showingCall = false
    @State private var startAfterDismissal = false
    @GestureState private var touchingControl = false

    enum Mode: String, CaseIterable {
        case operate = "Try it", inspect = "Parts", assembly = "Assembly"
    }

    private var offline: Bool { local != nil }
    private var sample: Bool { local?.id == SavedDesign.example.id }
    private var hasPreview: Bool { offline || client.snapshot?.hasPreview == true }
    private var designing: Bool { !offline && client.snapshot?.isDesigning == true }
    private var project: HardwareProject { local?.project ?? client.snapshot?.project ?? .example }
    private var isProduct: Bool { project.product != nil }
    private var hasKeys: Bool { project.product?.features.contains { $0.kind == .key } == true }
    private var holding: Bool { heldControl != nil }
    private var state: HardwareState { offline ? simulator.state : client.snapshot?.state ?? HardwareState() }
    private var calling: Bool { call.phase != .idle }
    private var canCall: Bool { !offline && client.connected && client.supportsLive }
    private var canInspect: Bool { !calling && (mode != .operate || (isProduct && !hasKeys)) }
    private var canPress: Bool {
        (!isProduct || hasKeys) && hasPreview && (offline || client.connected) && state.isRunning &&
            (!inAR || tracking == .placed) && mode == .operate
    }

    var body: some View {
        session
            .sensoryFeedback(.selection, trigger: testingAudio) { _, shown in shown }
            .sensoryFeedback(.selection, trigger: showingCall)
            .sensoryFeedback(.selection, trigger: newDesign)
            .sensoryFeedback(.selection, trigger: accepting) { _, preview in preview != nil }
            .sensoryFeedback(.success, trigger: openedEditor) { _, opened in opened }
            .sensoryFeedback(.error, trigger: error) { _, message in message != nil }
            .sensoryFeedback(.selection, trigger: mode)
            .sensoryFeedback(.selection, trigger: selection) { _, new in new != nil && canInspect }
            .sensoryFeedback(.impact(weight: .light), trigger: holding)
            .sensoryFeedback(.selection, trigger: inAR)
            .sensoryFeedback(.error, trigger: cameraDenied) { _, denied in denied }
            .sensoryFeedback(.selection, trigger: reset)
            .sensoryFeedback(.selection, trigger: lid)
    }

    private var content: some View {
        NavigationStack {
            Group {
                if !hasPreview {
                    waitingView
                } else if verticalSizeClass == .compact {
                    HStack(spacing: 0) {
                        viewport.ignoresSafeArea()
                        ScrollView {
                            VStack(spacing: 16) { status; controls }.padding()
                        }
                        .scrollBounceBehavior(.basedOnSize)
                        .frame(maxWidth: 330)
                    }
                } else {
                    ZStack {
                        viewport.ignoresSafeArea()
                        VStack(spacing: 12) {
                            status
                            if sample && !inAR && mode == .operate && !typeSize.isAccessibilitySize {
                                TipView(tryCircuit).frame(maxWidth: 380)
                            }
                            Spacer().allowsHitTesting(false)
                            controls
                        }
                        .padding(.horizontal, 16)
                        .padding(.vertical, 12)
                    }
                }
            }
            .navigationTitle(hasPreview ? project.displayName : "New Design")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar { toolbar }
            .overlay { actionStatus }
        }
    }

    private var voice: some View {
        content
        .sheet(isPresented: $showingCall, onDismiss: startCallIfRequested) {
            LiveCallSheet(designing: designing) {
                startAfterDismissal = true
                showingCall = false
            }
            .presentationDetents([.medium, .large])
        }
        .modifier(LiveCallFeedback(call: call))
        .onChange(of: startVoice, initial: true) { _, requested in
            guard requested else { return }
            startVoice = false
            guard designing, canCall, phase == .active else { return }
            call.start(on: client)
        }
        .onChange(of: local?.project, initial: true) { _, project in
            guard let project else { return }
            do { try simulator.apply(project) }
            catch { self.error = error.localizedDescription }
        }
        .onChange(of: client.connected) { _, connected in
            if !connected {
                testingAudio = false
                startAfterDismissal = false
                showingCall = false
                accepting = nil
                newDesign = false
                call.end("Your Mac disconnected.")
            }
        }
        .onChange(of: designing) { wasDesigning, designing in
            if wasDesigning && !designing && client.connected {
                accepting = nil
                openedEditor = true
            }
        }
        .onChange(of: project.product) { previous, current in
            if previous?.audioFeatures != current?.audioFeatures { testingAudio = false }
            // A Mac edit can replace a circuit or remove the part being inspected.
            if (previous == nil) != (current == nil) || (mode == .inspect && isProduct && !hasKeys) {
                mode = .operate
            } else if selection == nil || current?.parts.contains(where: { $0.id == selection }) == true {
                return
            }
            selection = nil
            details = false
        }
        .onChange(of: hasPreview) { _, visible in
            // Undo on the Mac can return a draft to the initial chat.
            guard !visible else { return }
            testingAudio = false
            call.stopSharing("Preview closed. AR sharing stopped.")
            inAR = false
            accepting = nil
            details = false
            selection = nil
            mode = .operate
        }
        .onChange(of: tracking) { _, status in
            if status != .placed { call.stopSharing("AR tracking paused. Sharing stopped.") }
        }
    }

    private var session: some View {
        voice
        .sheet(isPresented: $testingAudio) {
            AudioTestSheet(features: project.product?.audioFeatures ?? [])
                .presentationDetents([.medium, .large])
        }
        .sheet(isPresented: $details, onDismiss: { selection = nil }) {
            if let product = project.product {
                if let part = product.parts.first(where: { $0.id == selection }) {
                    ProductPartDetails(project: project, part: part)
                }
            } else {
                PartDetails(project: project, selection: selection, state: state)
                    .presentationDetents([.medium, .large])
            }
        }
        .confirmationDialog("Disconnect from this Mac?", isPresented: $endSession, titleVisibility: .visible) {
            Button("Disconnect", role: .destructive, action: close)
        }
        .confirmationDialog("Start a new design on your Mac?", isPresented: $newDesign, titleVisibility: .visible) {
            Button("Create with Voice", action: create)
        } message: {
            Text("A new document will open on your Mac and a voice call will start on this iPhone. AR sharing starts off.")
        }
        .confirmationDialog("Open this design in the Mac editor?", isPresented: Binding(
            get: { accepting != nil }, set: { if !$0 { accepting = nil } }
        ), titleVisibility: .visible, presenting: accepting) { preview in
            Button("Accept Design") { accept(preview) }
        } message: { _ in
            Text("You’ll review further voice edits before they change the design.")
        }
        .alert("VibeHardware", isPresented: Binding(
            get: { error != nil }, set: { if !$0 { error = nil } }
        )) {
            if offline, !simulator.state.isRunning, simulator.diagnostic != nil {
                Button("Reset Simulation") { simulator.reset() }
            }
            Button("OK", role: .cancel) {}
        } message: { Text(error ?? "") }
        .task(id: openedEditor) {
            guard openedEditor else { return }
            try? await Task.sleep(for: .seconds(3))
            if !Task.isCancelled { openedEditor = false }
        }
        .alert("Camera unavailable", isPresented: $cameraDenied) {
            Button("Open Settings") {
                if let url = URL(string: UIApplication.openSettingsURLString) { UIApplication.shared.open(url) }
            }
            Button("Cancel", role: .cancel) {}
        } message: { Text("Allow camera access in Settings to place this design on a desk. You can keep using the 3D viewer.") }
        .onChange(of: selection) { _, value in
            if value != nil && canInspect { details = true }
        }
        .onChange(of: mode) { _, _ in selection = nil }
        .onChange(of: touchingControl) { _, down in press(down) }
        .onChange(of: canPress) { _, allowed in if !allowed { press(false) } }
        .onChange(of: phase) { _, phase in
            if phase != .active {
                startAfterDismissal = false
                press(false)
                call.setSharing(false)
            }
            if phase == .background { call.end() }
        }
        .onDisappear { startAfterDismissal = false; press(false); call.end() }
    }

    @ToolbarContentBuilder private var toolbar: some ToolbarContent {
        ToolbarItem(placement: .topBarLeading) {
            Button(offline ? "Designs" : "Disconnect", systemImage: offline ? "chevron.left" : "xmark") {
                if offline { close() } else { endSession = true }
            }
            .accessibilityIdentifier("close-design")
        }
        ToolbarItemGroup(placement: .topBarTrailing) {
            if hasPreview {
                if canCall && !calling {
                    Button("Call Codex", systemImage: "waveform") { showingCall = true }
                        .accessibilityIdentifier("live-call")
                }
                if designing && client.supportsDesigns {
                    Button("Accept") { accepting = client.snapshot }
                        .fontWeight(.semibold)
                        .disabled(waitingForEditor)
                        .accessibilityLabel("Accept Design")
                        .accessibilityIdentifier("accept-design")
                } else if ARWorldTrackingConfiguration.isSupported {
                    cameraButton
                }
                workspaceMenu
            } else if canCall && client.supportsDesigns && !calling {
                createButton
            }
        }
    }

    private var createButton: some View {
        Button("Create with Voice", systemImage: "plus") { newDesign = true }
            .disabled(waitingForEditor)
            .accessibilityIdentifier("new-design")
    }

    private var cameraButton: some View {
        Button(inAR ? "View in 3D" : "View in AR", systemImage: inAR ? "cube" : "arkit") {
            Task { await changeCamera() }
        }
        .accessibilityIdentifier("toggle-ar")
    }

    private var waitingView: some View {
        ScrollView {
            VStack(spacing: 18) {
                Image(systemName: "cube.transparent")
                    .font(.system(size: 58, weight: .light))
                    .foregroundStyle(.tint)
                    .accessibilityHidden(true)
                Text("Your preview will appear here")
                    .font(.title2.bold())
                Text(canCall ? "Describe your design to Codex or use the chat on your Mac. You can explore the preview here as it changes."
                     : "Describe your design in the chat on your Mac.")
                    .foregroundStyle(.secondary)
            }
            .multilineTextAlignment(.center)
            .frame(maxWidth: 380)
            .padding(28)
            .containerRelativeFrame(.vertical)
        }
        .scrollBounceBehavior(.basedOnSize)
        .safeAreaInset(edge: .bottom) {
            Group {
                if calling {
                    controls
                } else if canCall {
                    Button("Call Codex", systemImage: "waveform") { showingCall = true }
                        .buttonStyle(.borderedProminent)
                        .controlSize(.large)
                        .accessibilityIdentifier("live-call")
                } else if !client.connected {
                    status
                }
            }
            .padding()
        }
    }

    @ViewBuilder private var actionStatus: some View {
        if waitingForEditor || openedEditor {
            Group {
                if waitingForEditor {
                    ProgressView("Opening on Mac…")
                } else {
                    Label("Opened in Mac editor", systemImage: "checkmark.circle.fill")
                }
            }
            .font(.headline)
            .padding(22)
            .background(.regularMaterial, in: RoundedRectangle(cornerRadius: 22))
            .allowsHitTesting(false)
        }
    }

    private func accept(_ preview: HardwareClient.Snapshot) {
        guard !waitingForEditor else { return }
        waitingForEditor = true
        Task {
            defer { waitingForEditor = false }
            // Pin acceptance to the design the user saw when opening the dialog.
            guard let current = client.snapshot, current.isDesigning, current.hasPreview,
                  current.designID == preview.designID, current.revision == preview.revision else {
                error = "The preview changed. Check the new design before accepting."
                return
            }
            do { try await client.acceptDesign() }
            catch { self.error = error.localizedDescription }
        }
    }

    private func startCallIfRequested() {
        // A previously denied microphone request can produce an alert immediately.
        guard startAfterDismissal else { return }
        startAfterDismissal = false
        guard phase == .active, canCall else { return }
        mode = .operate
        selection = nil
        call.start(on: client)
    }

    private func resetView() {
        press(false)
        if inAR {
            call.stopSharing("AR sharing stopped. Place the design again to share.")
            tracking = .scanning
        }
        reset += 1
    }

    private var workspaceMenu: some View {
        Menu("More", systemImage: "ellipsis") {
            if designing && ARWorldTrackingConfiguration.isSupported { cameraButton }
            Button(inAR ? "Reposition" : "Reset view", systemImage: "viewfinder", action: resetView)
            if let product = project.product {
                if !calling {
                    if !product.audioFeatures.isEmpty {
                        Button("Test Audio", systemImage: "speaker.wave.2") { testingAudio = true }
                            .accessibilityIdentifier("test-audio")
                    }
                    Menu("Parts", systemImage: "list.bullet") {
                        let parts = product.parts
                        ForEach([true, false], id: \.self) { printable in
                            Section(printable ? "Print" : "Purchase") {
                                ForEach(parts.filter { $0.printable == printable }) { part in
                                    Button(part.name) { inspect(part.id) }
                                }
                            }
                        }
                    }
                }
            } else {
                Toggle("Clear cover", systemImage: "square.3.layers.3d", isOn: $lid)
                Menu("Parts and wires", systemImage: "list.bullet") {
                    ForEach(project.components) { part in
                        Button(part.name) { inspect(part.id) }
                    }
                    Divider()
                    ForEach(project.wires) { wire in
                        Button(wire.name) { inspect(wire.id) }
                    }
                }
            }
            if canCall && client.supportsDesigns && !calling {
                Divider()
                createButton
            }
        }
        .accessibilityIdentifier("workspace-options")
    }

    @ViewBuilder private var viewport: some View {
        let offset = mode == .assembly ? separation : 0
        let showLid = lid || mode == .assembly
        let selected: Binding<String?> = canInspect ? $selection : .constant(nil)
        if inAR {
            DeskView(project: project, state: state, selection: selected, tracking: $tracking,
                     separation: offset, showLid: showLid, operate: canPress, reset: reset, press: press,
                     captureID: call.captureID, revision: client.snapshot?.revision, sendFrame: call.sendFrame)
        } else {
            HardwareViewport(project: project, state: state, selection: selected,
                             separation: offset, showLid: showLid, operate: canPress,
                             resetCamera: reset, onControl: press)
        }
    }

    private var status: some View {
        Group {
            if !offline && !client.connected {
                Label("Reconnecting to Mac…", systemImage: "wifi.exclamationmark")
            } else if inAR, tracking != .placed {
                Text(tracking.rawValue)
            } else if !state.isRunning {
                Label(offline ? "Simulation paused" : "Paused on Mac", systemImage: "pause.circle")
            } else if let product = project.product {
                if let screen = product.features.first(where: { $0.kind == .display && state.isLit("module_" + $0.id) }),
                   let text = state.text(for: "module_" + screen.id) {
                    Label(text, systemImage: "display")
                } else {
                    Label(dimensions(product.size), systemImage: offline ? "cube" : "desktopcomputer")
                        .monospacedDigit()
                }
            } else {
                HStack(spacing: 12) {
                    if project.component("display") != nil {
                        Label(state.displayText, systemImage: "display")
                    } else {
                        Label(offline ? (sample ? "Example" : "Offline") : (designing ? "Preview" : "Mac"),
                              systemImage: offline ? "cube" : "desktopcomputer")
                    }
                    Divider().frame(height: 14)
                    Label(state.ledOn ? "Light on" : "Light off",
                          systemImage: state.ledOn ? "lightbulb.fill" : "lightbulb")
                        .foregroundStyle(state.ledOn ? Color.red : .primary)
                }
            }
        }
        .font(.subheadline.weight(.semibold))
        .multilineTextAlignment(.center)
        .padding(.horizontal, 16)
        .padding(.vertical, 10)
        .background(.regularMaterial, in: Capsule())
    }

    @ViewBuilder private var controls: some View {
        if calling {
            LiveControls(call: call, hasPreview: hasPreview, inAR: inAR, placed: tracking == .placed) {
                Task { await changeCamera() }
            }
        } else {
            viewerControls
        }
    }

    private var viewerControls: some View {
        VStack(spacing: 14) {
            Picker("Interaction", selection: $mode) {
                if isProduct {
                    Text(hasKeys ? "Try it" : "Assembled").tag(Mode.operate)
                    if hasKeys { Text("Parts").tag(Mode.inspect) }
                    Text("Exploded").tag(Mode.assembly)
                } else {
                    ForEach(Mode.allCases, id: \.self) { Text($0.rawValue).tag($0) }
                }
            }
            .pickerStyle(.segmented)
            switch mode {
            case .assembly:
                HStack {
                    Image(systemName: "cube")
                    Slider(value: $separation, in: 0...1) {
                        Text("Separate the layers")
                    }
                    Image(systemName: "square.3.layers.3d")
                }
            case .operate where !isProduct: holdControl
            case .operate where hasKeys && project.product?.connections?.isEmpty == false:
                Text("Hold a key to test its connections.")
                    .font(.subheadline.weight(.medium))
            case .operate where project.product?.audioFeatures.isEmpty == false:
                Button("Test Audio", systemImage: "speaker.wave.2") { testingAudio = true }
                    .buttonStyle(.borderedProminent)
                    .controlSize(.large)
                    .accessibilityIdentifier("test-product-audio")
            case .operate where hasKeys:
                Text("Press a key on the panel. Connect outputs on your Mac.")
                    .font(.subheadline.weight(.medium))
                    .multilineTextAlignment(.center)
            default:
                Text(isProduct ? "Tap a part for size and assembly instructions." : "Tap a part or wire for details.")
                    .font(.subheadline.weight(.medium))
                    .multilineTextAlignment(.center)
            }
        }
        .padding()
        .frame(maxWidth: 440)
        .background(.regularMaterial, in: RoundedRectangle(cornerRadius: 26))
    }

    private var holdControl: some View {
        Label(holding ? "Release button" : (sample ? "Hold to light up" : "Hold button"),
              systemImage: "hand.tap.fill")
            .font(.headline)
            .frame(maxWidth: .infinity, minHeight: 50)
            .foregroundStyle(.white)
            .background(Color.accentColor.opacity(holding ? 0.72 : 1), in: Capsule())
            .opacity(canPress ? 1 : 0.5)
            .contentShape(Capsule())
            .gesture(DragGesture(minimumDistance: 0).updating($touchingControl) { _, down, _ in down = true })
            .accessibilityElement(children: .combine)
            .accessibilityIdentifier("test-light")
            .accessibilityLabel("Press circuit button")
            .accessibilityAddTraits(.isButton)
            .accessibilityAction {
                guard canPress, !holding else { return }
                press(true)
                Task {
                    try? await Task.sleep(for: .seconds(1))
                    press(false)
                }
            }
            .disabled(!canPress)
    }

    private func inspect(_ id: String) {
        press(false)
        if id == "lid" { lid = true }
        selection = id
        details = true
    }

    private func press(_ down: Bool) {
        press(heldControl ?? "button", down)
    }

    private func press(_ id: String, _ down: Bool) {
        guard down ? (canPress && !holding) : (heldControl == id) else { return }
        heldControl = down ? id : nil
        if offline {
            if sample && down { tryCircuit.invalidate(reason: .actionPerformed) }
            inputSequence += 1
            let event = ControlEvent(deviceID: "offline", controlID: id, pressed: down,
                                     projectRevision: simulator.projectRevision,
                                     inputSequence: inputSequence)
            // Either edge can trip a feedback loop. Ignore cleanup releases after a fault.
            let wasRunning = simulator.state.isRunning
            simulator.handle(event)
            if wasRunning, !simulator.state.isRunning, let diagnostic = simulator.diagnostic {
                error = diagnostic.description
            }
        } else { client.press(down, controlID: id) }
    }

    private func changeCamera() async {
        press(false)
        if inAR {
            call.setSharing(false)
            inAR = false
        } else if await AVCaptureDevice.requestAccess(for: .video) {
            tracking = .scanning
            inAR = true
        } else { cameraDenied = true }
    }
}

private func dimensions(_ point: Point3) -> String {
    [point.x, point.z, point.y].map { $0.formatted(.number.precision(.fractionLength(0...2))) }
        .joined(separator: " × ") + " mm"
}

private struct ProductPartDetails: View {
    let project: HardwareProject
    let part: ProductPart
    @Environment(\.dismiss) private var dismiss

    var body: some View {
        NavigationStack {
            List {
                Section {
                    HardwareViewport(project: project, state: HardwareState(), selection: .constant(nil),
                                     separation: 0, showLid: true, operate: false,
                                     visiblePartIDs: [part.id]) { _ in }
                        .frame(height: 250)
                        .listRowInsets(EdgeInsets())
                        .accessibilityLabel("3D view of \(part.name)")
                }
                Section(part.printable ? "Print" : "Purchase") {
                    LabeledContent("Size", value: dimensions(part.size))
                    if let legend = part.legend { LabeledContent("Legend", value: legend) }
                }
                Section("Assembly") { Text(part.instruction) }
            }
            .navigationTitle(part.name)
            .navigationBarTitleDisplayMode(.inline)
            .toolbar { Button("Done") { dismiss() } }
        }
    }
}

private struct PartDetails: View {
    let project: HardwareProject
    let selection: String?
    let state: HardwareState
    @Environment(\.dismiss) private var dismiss

    private var part: Component? { project.component(selection ?? "") }
    private var wire: Wire? { project.wires.first { $0.id == selection } }

    var body: some View {
        NavigationStack {
            List {
                if let part {
                    Section("Component") {
                        LabeledContent("Layer", value: part.assembly.layer)
                        LabeledContent("Size", value: String(format: "%.1f × %.1f × %.1f mm", part.size.x, part.size.y, part.size.z))
                        LabeledContent("Estimated price", value: part.priceCents.map {
                            (Double($0) / 100).formatted(.currency(code: "USD"))
                        } ?? "Unpriced")
                        if part.id == "led" { LabeledContent("LED", value: state.ledOn ? "On" : "Off") }
                        if part.id == "display" { LabeledContent("Display", value: state.displayText) }
                        if part.id == "button" { LabeledContent("Button", value: state.pressed.contains("button") ? "Pressed" : "Released") }
                        if part.id == "pico" {
                            ForEach(state.pins.keys.sorted(), id: \.self) { pin in
                                LabeledContent("GP\(pin)", value: state.pins[pin].map { $0 ? "High" : "Low" } ?? "—")
                            }
                        }
                    }
                    Section("Step \(part.assembly.step)") { Text(part.instruction) }
                    let wires = project.wires.filter { $0.start.componentID == part.id || $0.end.componentID == part.id }
                    if !wires.isEmpty {
                        Section("Connections") { ForEach(wires) { wire in endpoints(wire) } }
                    }
                } else if let wire {
                    Section("Jumper wire") {
                        endpoints(wire)
                        LabeledContent("Gauge", value: "\(wire.gauge) AWG")
                        LabeledContent("Length", value: String(format: "%.1f mm", wire.length(in: project)))
                    }
                    Section("Step \(wire.assembly.step)") { Text(wire.assembly.instruction) }
                }
            }
            .navigationTitle(part?.name ?? wire?.name ?? "Details")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar { Button("Done") { dismiss() } }
        }
    }

    private func endpoints(_ wire: Wire) -> some View {
        HStack {
            Circle().fill(Color(red: Double(wire.color >> 16) / 255, green: Double(wire.color >> 8 & 255) / 255,
                                blue: Double(wire.color & 255) / 255)).frame(width: 10)
            Text("\(wire.start.componentID) \(wire.start.name) → \(wire.end.componentID) \(wire.end.name)")
                .font(.system(.subheadline, design: .monospaced))
        }
    }
}
