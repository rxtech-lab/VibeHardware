import SwiftUI
import UniformTypeIdentifiers
import VibeHardwareCore
import VibeHardwareConnection
import VibeHardwareSimulator
import VibeHardwareRenderer

extension UTType {
    static let hardware = UTType(exportedAs: "com.rxlab.vibehardware.project", conformingTo: .package)
}

enum StudioSheet: String, Identifiable {
    case pairing, assembly, export, move, welcome, voice, product, audio, importModel, editModel, wiring
    var id: String { rawValue }
}

@MainActor
final class Studio: ObservableObject {
    @Published private(set) var host = HardwareHost()
    let live = LiveDesignCall()
    @Published private(set) var design: DesignFile
    var project: HardwareProject { design.project }
    var isProduct: Bool { project.product != nil }
    var selectedProductPart: ProductPart? { project.product?.parts.first { $0.id == selection } }
    var hasPreview: Bool { design.hasPreview }
    var isDesigning: Bool { design.isDesigning }
    @Published var chatVisible = false
    @Published private(set) var simulator = PicoSimulator()
    var draft: String {
        get { design.draft }
        set {
            guard newValue != draft else { return }
            edit { $0.draft = newValue }
        }
    }
    @Published var selection: String? = "pico"
    @Published var sheet: StudioSheet?
    @Published var editorVisible = false
    @Published var inspectorVisible = false
    @Published var showLid = false
    @Published var frameID = 0
    @Published var errorMessage: String?
    @Published var diagnostic: String?
    @Published var notice: String?
    @Published var messages = ["Pico ready · main.vh", "Waiting for button input"]
    @Published private(set) var chat: HardwareChat
    // A nil key holds the unsent draft of a new, still empty thread.
    private var threadDrafts: [UUID?: String] = [:]
    @Published var previous: HardwareProject?
    var onEdit: ((HardwareDocument) -> Void)?
    var onCreate: ((HardwareDocument) -> Void)?
    var documentURL: URL? {
        didSet { if oldValue != documentURL { publish() } }
    }
    private var version: UUID
    private var phoneHolder: String?
    private var sequence: UInt64 = 0
    private var dismissTask: Task<Void, Never>?
    private let windowID = UUID().uuidString
    private let testButtonID = UUID().uuidString
    private var testPress: Task<Void, Never>?

    var state: HardwareState { simulator.state }
    var selectedPart: Component? { project.component(selection ?? "") }
    var selectedWire: Wire? { project.wires.first { $0.id == selection } }

    init(document: HardwareDocument) {
        design = document.file
        version = document.version
        chat = HardwareChat(conversation: document.file.conversation, selection: document.file.agentSelection)
        if project != .example {
            do { try simulator.apply(project) }
            catch { errorMessage = error.localizedDescription }
        }
        if isProduct { selection = nil }
        editorVisible = !isDesigning && draft != project.program && !isProduct
        observeChat()
        attachHost()
    }

    private func observeChat() {
        chat.onSelectionChange = { [weak self] selection, newConversation in
            guard let self, newConversation || design.agentSelection != selection else { return }
            edit {
                if newConversation { $0.openThread() }
                $0.agentSelection = selection
            }
        }
        chat.onConversationChange = { [weak self] messages in
            guard let self, design.conversation != messages else { return }
            edit {
                $0.conversation = messages
                if !messages.isEmpty, let selection = self.chat.currentSelection {
                    $0.agentSelection = selection
                }
            }
        }
    }

    func openThread(_ id: UUID? = nil) {
        guard !chat.busy, chat.review == nil else { return }
        if let id {
            guard design.previousThreads.contains(where: { $0.id == id }) else { return }
        } else if design.conversation.isEmpty { return }
        let previous = design
        edit {
            if $0.agentSelection == nil { $0.agentSelection = chat.currentSelection }
            $0.openThread(id)
        }
        replaceChat(from: previous, with: design)
        chat.synchronize()
    }

    private func replaceChat(from previous: DesignFile, with file: DesignFile) {
        let sameThread = previous.id == file.id && previous.threadID == file.threadID
        if previous.id == file.id && !sameThread {
            let key = previous.conversation.isEmpty ? nil : previous.threadID
            threadDrafts[key] = chat.draft.isEmpty ? nil : chat.draft
        }
        let key = file.conversation.isEmpty ? nil : file.threadID
        let draft = sameThread ? chat.draft : threadDrafts.removeValue(forKey: key) ?? ""
        chat.shutdown()
        chat = HardwareChat(conversation: file.conversation, selection: file.agentSelection)
        chat.draft = draft
        observeChat()
    }

    private func edit(_ change: (inout DesignFile) -> Void) {
        var file = design
        change(&file)
        design = file
        let snapshot = HardwareDocument(file: file)
        version = snapshot.version
        onEdit?(snapshot)
    }

    // Undo, redo and revert can replace the file independently of Studio.
    func restore(_ document: HardwareDocument) {
        guard document.version != version else { return }
        let file = document.file
        let changedDesign = file.id != design.id
        if changedDesign {
            threadDrafts.removeAll()
            live.end()
            host.stop()
            selection = "pico"
            frameID += 1
            editorVisible = false
            chatVisible = false
            inspectorVisible = false
        }
        if changedDesign || file.threadID != design.threadID || file.conversation != design.conversation ||
            file.agentSelection != design.agentSelection {
            replaceChat(from: design, with: file)
        }
        if changedDesign || file.project != project || file.isDesigning != isDesigning || file.hasPreview != hasPreview {
            cancelTestPress()
            do { try simulator.apply(file.project) }
            catch { errorMessage = error.localizedDescription; return }
            previous = nil
            diagnostic = nil
        }
        version = document.version
        updateSelection(for: file.project)
        design = file
        if !isDesigning && draft != project.program && !isProduct { editorVisible = true }
        publish()
    }

    func close() {
        onEdit = nil
        onCreate = nil
        cancelTestPress()
        dismissTask?.cancel()
        live.end()
        host.stop()
        chat.shutdown()
    }

    private func attachHost() {
        host.onControl = { [weak self] event in
            self?.phoneHolder = event.pressed ? event.deviceID : nil
            self?.receive(event)
        }
        host.onLive = { [weak self] id, request in
            guard let self else { return }
            live.receive(request, id: id, studio: self)
        }
        host.onDisconnect = { [weak self] id in
            self?.live.phoneDisconnected()
            self?.phoneHolder = nil
            self?.release(id)
        }
        host.onDesign = { [weak self] id, action in
            guard let self else { return }
            switch action {
            case .create:
                createFromPhone(id)
            case .accept:
                guard isDesigning && hasPreview && !chat.busy else {
                    return host.finishDesign(id, error: "Wait for a finished preview before accepting.")
                }
                acceptDesign()
                host.finishDesign(id)
            }
        }
        publish()
    }

    private func createFromPhone(_ request: UUID) {
        guard let onCreate, live.status == nil else {
            return host.finishDesign(request, error: "End the iPhone call before creating a new design.")
        }
        if sheet == .pairing { sheet = nil }
        // Move only this authenticated connection, and only after the new window
        // opens. The current design, its simulator, edits and local call stay put.
        onCreate(HardwareDocument { [weak self] next in
            guard let self, host.pendingDesign == request, host.isConnected else { return }
            guard live.status == nil else {
                return host.finishDesign(request, error: "End the iPhone call before creating a new design.")
            }
            if let phoneHolder { release(phoneHolder) }
            phoneHolder = nil
            next.host = host
            host = HardwareHost()
            attachHost()
            if next.simulator.projectRevision == simulator.projectRevision {
                next.simulator.advanceRevision()
            }
            next.attachHost()
            next.host.finishDesign(request)
        })
    }

    func showPreview() {
        guard isDesigning, !hasPreview else { return }
        edit { $0.hasPreview = true }
        publish()
    }

    func acceptDesign() {
        guard isDesigning, hasPreview, !chat.busy else { return }
        cancelTestPress()
        simulator.advanceRevision()
        edit { $0.isDesigning = false }
        chatVisible = live.isLocal
        publish()
        flash("Design accepted")
    }

    private func log(_ message: String) {
        messages = Array((messages + [message]).suffix(100))
    }

    private func publish() {
        live.revisionChanged(to: simulator.projectRevision)
        host.publish(project: project.namedForDisplay(at: documentURL), state: state, revision: simulator.projectRevision,
                     design: DesignStatus(id: design.id, isDesigning: isDesigning, hasPreview: hasPreview))
    }

    func flash(_ message: String) {
        dismissTask?.cancel()
        notice = message
        dismissTask = Task {
            try? await Task.sleep(for: .seconds(2))
            if !Task.isCancelled { notice = nil }
        }
    }

    func setControl(_ id: String, _ down: Bool) {
        sequence += 1
        receive(ControlEvent(deviceID: windowID, controlID: id, pressed: down,
                             projectRevision: simulator.projectRevision, inputSequence: sequence))
    }

    // A timed press has its own holder so it never releases a mouse or phone input.
    func testButton() {
        guard state.isRunning, testPress == nil else { return }
        sequence += 1
        let revision = simulator.projectRevision
        receive(ControlEvent(deviceID: testButtonID, controlID: "button", pressed: true,
                             projectRevision: revision, inputSequence: sequence))
        testPress = Task {
            try? await Task.sleep(for: .seconds(1))
            guard !Task.isCancelled else { return }
            sequence += 1
            receive(ControlEvent(deviceID: testButtonID, controlID: "button", pressed: false,
                                 projectRevision: revision, inputSequence: sequence))
            testPress = nil
        }
    }

    private func cancelTestPress() {
        guard let testPress else { return }
        testPress.cancel()
        self.testPress = nil
        release(testButtonID)
    }

    private func receive(_ event: ControlEvent) {
        let before = state
        simulator.handle(event)
        if state != before {
            let screen = project.component("display") == nil ? "" : " · Display \(state.displayText)"
            log("\(event.pressed ? "Pressed" : "Released") · LED \(state.ledOn ? "on" : "off")\(screen)")
            if !state.isRunning, let issue = simulator.diagnostic { diagnostic = issue.description }
        }
        publish()
    }

    func release(_ deviceID: String? = nil) {
        let before = state
        simulator.release(deviceID: deviceID ?? windowID)
        if before != state { log("Input released"); publish() }
    }

    func reset() {
        cancelTestPress()
        simulator.reset()
        diagnostic = nil
        log("Reset · outputs cleared")
        publish()
        flash("Simulation reset")
    }

    func setRunning(_ run: Bool) {
        if !run { cancelTestPress() }
        if run { simulator.run() } else { simulator.pause() }
        if run && !state.isRunning { flash("Reset to clear the program error"); return }
        log(run ? "Resumed" : "Paused")
        publish()
        flash(run ? "Simulation running" : "Simulation paused")
    }

    func apply() {
        do {
            cancelTestPress()
            try simulator.apply(draft)
            if project.program != draft {
                previous = project
                edit { $0.project.program = $0.draft }
            }
            diagnostic = nil
            log("Applied main.vh · reset")
            publish()
            flash("Program applied")
        } catch {
            diagnostic = error.localizedDescription
            log("Edit rejected · program retained")
            editorVisible = true
        }
    }

    private func updateSelection(for candidate: HardwareProject) {
        if let product = candidate.product {
            if !product.parts.contains(where: { $0.id == selection }) { selection = nil }
            editorVisible = false
            inspectorVisible = false
        } else if isProduct || (selection != nil && candidate.component(selection ?? "") == nil &&
                                    !candidate.wires.contains(where: { $0.id == selection })) {
            selection = "pico"
        }
    }

    func replace(with candidate: HardwareProject, undo: Bool = false) {
        do {
            try candidate.validate()
            for (id, model) in candidate.models ?? [:] where project.models?[id]?.data != model.data {
                try CircuitScene.validateModel(model)
            }
            cancelTestPress()
            if !candidate.hasSameCircuit(as: project) {
                try simulator.apply(candidate)
                diagnostic = nil
            } else {
                simulator.advanceRevision()

            }
            previous = undo ? nil : project
            updateSelection(for: candidate)
            edit {
                if candidate.program != $0.project.program { $0.draft = candidate.program }
                $0.project = candidate
                $0.hasPreview = true
            }
            publish()
            log(undo ? "Change undone" : "Updated design")
            if sheet == .move { sheet = nil }
            flash(undo ? "Change undone" : "Design updated")
        } catch { errorMessage = error.localizedDescription }
    }
}
