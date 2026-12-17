import VibeHardwareCore

/// Each input is reduced to a single, complete snapshot on the host or offline device.
public struct PicoSimulator: Sendable {
    public private(set) var state: HardwareState
    public private(set) var projectRevision: UInt64 = 1
    public private(set) var source = Firmware.hold
    public private(set) var diagnostic: ProgramDiagnostic?

    private enum Wiring: Sendable {
        case circuit(CircuitWiring)
        case panel([String: [PanelConnection]])

        init(_ project: HardwareProject) {
            guard let panel = project.product else {
                self = .circuit(CircuitWiring(project))
                return
            }
            var keys: [String: [PanelConnection]] = [:]
            for feature in panel.features where feature.kind == .key {
                keys["cap_" + feature.id] = (panel.connections ?? []).filter { $0.key == feature.id }
            }
            self = .panel(keys)
        }

        func accepts(_ control: String) -> Bool {
            switch self {
            case .circuit: control == "button"
            case .panel(let keys): keys[control] != nil
            }
        }
    }

    private var wiring = Wiring(.example)
    private var program: Program
    private let instructionBudget: Int
    private var lastSequence: [String: UInt64] = [:]
    // Press order determines which label wins when two keys share a display.
    private var held: [(control: String, devices: Set<String>)] = []
    private var pinsAtPause: [Int: Bool]?
    private var faulted = false

    public init(instructionBudget: Int = 256) {
        self.instructionBudget = max(instructionBudget, 0)
        guard let example = try? Program.parse(Firmware.hold) else {
            preconditionFailure("Invalid bundled hold program")
        }
        program = example
        state = HardwareState(pins: example.initialPins)
        state.activeOutputs = [:]
    }

    public static func validate(_ source: String) throws {
        _ = try Program.parse(source)
    }

    /// Replace wiring and firmware together. A failed edit keeps the previous simulation.
    public mutating func apply(_ project: HardwareProject) throws {
        try project.validate()
        try install(project.program, wiring: Wiring(project))
    }

    public mutating func apply(_ source: String) throws {
        try install(source, wiring: wiring)
    }

    private mutating func install(_ source: String, wiring: Wiring) throws {
        do {
            program = try Program.parse(source)
        } catch let error as ProgramDiagnostic {
            diagnostic = error
            throw error
        }
        self.wiring = wiring
        self.source = source
        advanceRevision()
        reset()
    }

    public mutating func advanceRevision() {
        projectRevision += 1
        lastSequence.removeAll()
    }

    public mutating func reset() {
        held.removeAll()
        diagnostic = nil
        faulted = false
        pinsAtPause = nil
        state = HardwareState(pins: program.initialPins, simulationSequence: state.simulationSequence + 1)
        // Initialize input levels without synthesizing edges from static wiring.
        reconcile(previous: nil)
    }

    public mutating func pause() {
        guard state.isRunning else { return }
        pinsAtPause = state.pins
        state.isRunning = false
        state.simulationSequence += 1
    }

    public mutating func run() {
        guard !state.isRunning, !faulted else { return }
        state.isRunning = true
        // Reconcile the net level change without replaying presses during pause.
        reconcile(previous: pinsAtPause, allowPressHandlers: false)
        pinsAtPause = nil
        state.simulationSequence += 1
    }

    /// A second holder is valid, even though it doesn't create an electrical edge.
    @discardableResult
    public mutating func handle(_ event: ControlEvent) -> Bool {
        guard !event.deviceID.isEmpty, wiring.accepts(event.controlID),
              event.projectRevision == projectRevision else { return false }
        if let last = lastSequence[event.deviceID], event.inputSequence <= last { return false }
        lastSequence[event.deviceID] = event.inputSequence
        if let index = held.firstIndex(where: { $0.control == event.controlID }) {
            if event.pressed { return held[index].devices.insert(event.deviceID).inserted }
            guard held[index].devices.remove(event.deviceID) != nil else { return false }
            if !held[index].devices.isEmpty { return true }
            held.remove(at: index)
        } else {
            guard event.pressed else { return false }
            held.append((event.controlID, [event.deviceID]))
        }
        updateControls()
        return true
    }

    public mutating func release(deviceID: String) {
        for index in held.indices { held[index].devices.remove(deviceID) }
        held.removeAll { $0.devices.isEmpty }
        updateControls()
    }

    private mutating func updateControls() {
        let pressed = Set(held.map(\.control))
        guard pressed != state.pressed else { return }
        state.pressed = pressed
        state.simulationSequence += 1
        reconcile(previous: state.pins)
    }

    private mutating func reconcile(previous: [Int: Bool]?, allowPressHandlers: Bool = true) {
        switch wiring {
        case .panel(let keys):
            guard state.isRunning else { return }
            var outputs: [String: String] = [:]
            for key in held {
                for link in keys[key.control] ?? [] { outputs["module_" + link.output] = link.text }
            }
            state.activeOutputs = outputs
        case .circuit(let circuit):
            let down = state.pressed.contains("button")
            let nets = down ? circuit.pressed : circuit.released
            state.pins = nets.sample(state.pins, program: program)
            guard state.isRunning else { return }
            if let previous { executeChanges(from: previous, nets: nets, allowPressHandlers: allowPressHandlers) }
            state.activeOutputs = circuit.outputs(buttonDown: down, pins: state.pins, program: program)
        }
    }

    /// GPIO writes can drive more inputs. Settle all edges under one instruction
    /// budget and commit only if every handler (including feedback) finishes.
    private mutating func executeChanges(from initial: [Int: Bool], nets: CircuitWiring.Nets, allowPressHandlers: Bool) {
        var remaining = instructionBudget
        var previous = initial
        var pins = state.pins
        // Keep every input transition in order, including a pulse that returns
        // to idle before the handler finishes. Reads still use live pin levels.
        var pending: ArraySlice<[Int: Bool]> = [pins]
        while let sample = pending.popFirst() {
            let changed = program.inputs.filter { previous[$0] != sample[$0] }
            previous = sample
            for handler in program.handlers where changed.contains(handler.input) {
                // A downstream pin may activate on button release. Its own pull
                // level determines whether this edge is a press.
                if handler.pressOnly && (!allowPressHandlers || sample[handler.input] == program.initialPins[handler.input]) {
                    continue
                }
                for write in handler.writes {
                    guard remaining > 0 else {
                        diagnostic = .init(line: write.line, message: "Instruction limit exceeded. Check for feedback loops or simplify the handlers.")
                        state.isRunning = false
                        faulted = true
                        return
                    }
                    remaining -= 1
                    let value = write.value.read(pins)
                    if pins[write.output] != value {
                        pins[write.output] = value
                        let updated = nets.sample(pins, program: program)
                        if updated != pins {
                            pending.append(updated)
                            pins = updated
                        }
                    }
                }
            }
        }
        state.pins = pins
    }
}
