import VibeHardwareCore

/// Digital continuity for each position of the momentary switch. The series
/// resistor conducts logic levels in this model. It does not predict current.
struct CircuitWiring: Sendable {
    let released: Nets
    let pressed: Nets
    private let hasDisplay: Bool
    private let contactInput: Bool

    init(_ project: HardwareProject) {
        var edges = project.wires.map { ($0.start, $0.end) }
        if project.component("resistor") != nil {
            edges.append((Pin("resistor", "1"), Pin("resistor", "2")))
        }
        let ground = Pin("pico", "GND3")
        if let pico = project.component("pico") {
            for name in pico.pins.keys where name.hasPrefix("GND") || name == "AGND" {
                edges.append((ground, Pin("pico", name)))
            }
        }
        let signal = Pin("button", "IN"), common = Pin("button", "GND")
        released = Nets(edges)
        pressed = Nets(edges + [(signal, common)])
        hasDisplay = project.component("display") != nil
        // A momentary switch has interchangeable contacts. Only a new path
        // between the display terminals counts as a closure.
        let input = Pin("display", "IN"), groundPin = Pin("display", "GND")
        contactInput = !released.connected(input, groundPin) && pressed.connected(input, groundPin)
    }

    func outputs(buttonDown: Bool, pins: [Int: Bool], program: Program) -> [String: String] {
        let nets = buttonDown ? pressed : released
        func drive(_ id: String, _ terminal: String) -> Drive {
            nets.drive(Pin(id, terminal), pins: pins, program: program)
        }
        var result = [String: String]()
        if drive("led", "A") == .high && drive("led", "K") == .low { result["led"] = "" }
        if hasDisplay {
            let input = drive("display", "IN")
            let common = drive("display", "GND")
            if contactInput && buttonDown && (input == .low || input == .floating)
                || input == .high && common == .low {
                result["display"] = "ON"
            }
        }
        return result
    }

    enum Drive { case floating, high, low, conflict }

    struct Nets: Sendable {
        private var members: [Pin: Set<Pin>] = [:]

        init(_ edges: [(Pin, Pin)]) {
            var neighbors: [Pin: [Pin]] = [:]
            for (a, b) in edges {
                neighbors[a, default: []].append(b)
                neighbors[b, default: []].append(a)
            }
            for pin in neighbors.keys where members[pin] == nil {
                var net = Set<Pin>()
                var pending = [pin]
                while let next = pending.popLast() {
                    if net.insert(next).inserted {
                        pending.append(contentsOf: neighbors[next] ?? [])
                    }
                }
                for member in net { members[member] = net }
            }
        }

        func connected(_ a: Pin, _ b: Pin) -> Bool { members[a]?.contains(b) == true }

        func drive(_ pin: Pin, pins: [Int: Bool], program: Program) -> Drive {
            var high = false, low = false
            for source in members[pin] ?? [] where source.componentID == "pico" {
                let name = source.name
                if name.hasPrefix("GND") || name == "AGND" {
                    low = true
                } else if name == "3V3" || name == "VBUS" || name == "VSYS" {
                    high = true
                } else if name.hasPrefix("GP"), let number = Int(name.dropFirst(2)),
                          !program.inputs.contains(number), let value = pins[number] {
                    if value { high = true } else { low = true }
                }
            }
            if high && low { return .conflict }
            if high { return .high }
            return low ? .low : .floating
        }

        func sample(_ pins: [Int: Bool], program: Program) -> [Int: Bool] {
            var result = pins
            for number in program.inputs {
                switch drive(Pin("pico", "GP\(number)"), pins: pins, program: program) {
                case .high: result[number] = true
                case .low: result[number] = false
                case .floating, .conflict: result[number] = program.initialPins[number]
                }
            }
            return result
        }
    }
}
