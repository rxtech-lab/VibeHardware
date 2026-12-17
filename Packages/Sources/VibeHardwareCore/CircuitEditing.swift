import Foundation

public struct PanelConnection: Codable, Equatable, Sendable {
    public let key: String
    public let output: String
    public let text: String

    public init(key: String, output: String, text: String = "ON") {
        self.key = key
        self.output = output
        self.text = text
    }
}

extension ProductDesign {
    public static let connectionLimit = 64

    func validateConnections() throws {
        guard (connections?.count ?? 0) <= Self.connectionLimit else {
            throw ProjectIssue("A panel supports up to \(Self.connectionLimit) key connections.")
        }
        var seen = Set<[String]>()
        for link in connections ?? [] {
            guard features.contains(where: { $0.id == link.key && $0.kind == .key }),
                  features.contains(where: { $0.id == link.output && [.led, .display].contains($0.kind) }),
                  seen.insert([link.key, link.output]).inserted,
                  (1...16).contains(link.text.count), link.text.utf8.count <= 128,
                  !link.text.unicodeScalars.contains(where: CharacterSet.controlCharacters.contains) else {
                throw ProjectIssue("Connect each key and output pair once. Use a display message of 1–16 characters.")
            }
        }
    }

    public mutating func disconnect(_ id: String) {
        connections?.removeAll { $0.key == id || $0.output == id }
        if connections?.isEmpty == true { connections = nil }
    }
}

extension HardwareProject {
    static let displayPart = PartDefinition(identifier: "vh.display.1", size: [30,5,14],
        pins: ["IN": [12,-2,7], "GND": [9,-2,7]], priceCents: nil)

    public mutating func addDisplay() throws {
        guard product == nil, component("display") == nil else { throw ProjectIssue("A display already exists or a product is active.") }
        components.append(Component(id: "display", name: "Digital display", part: Self.displayPart,
            position: [-21,11,-19], assembly: AssemblyStep(layer: "Electronics", step: 7,
                instruction: "Connect IN to a signal and GND to its return.", offset: [0,25,0])))
    }

    public mutating func removeDisplay() {
        wires.removeAll { $0.start.componentID == "display" || $0.end.componentID == "display" }
        components.removeAll { $0.id == "display" }
        models?["display"] = nil
        if models?.isEmpty == true { models = nil }
    }

    /// Connect terminals or replace the endpoints of a named jumper. Routes survive rewiring.
    public mutating func connect(id: String, from a: Pin, to b: Pin) throws {
        guard product == nil, location(of: a) != nil, location(of: b) != nil, a != b else {
            throw ProjectIssue("Choose two different terminals on the circuit.")
        }
        let index = wires.firstIndex { $0.id == id }
        let old = index.map { wires[$0] }
        let name = "\(a.componentID).\(a.name) → \(b.componentID).\(b.name)"
        let wire = Wire(id: id, name: name, color: old?.color ?? (b.name.hasPrefix("GND") ? 0x323644 : 0x8061DA),
                        start: a, end: b, handles: old?.handles ?? [[0,12,0],[0,12,0]], gauge: 22,
                        assembly: AssemblyStep(layer: "Wiring", step: old?.assembly.step ?? wires.count + 7,
                            instruction: "Connect \(name).", offset: [0,10,0]))
        if let index { wires[index] = wire } else { wires.append(wire) }
    }

    // Pinless accessories affect rendering and assembly only. Adding or
    // removing one must preserve held controls and latched GPIO outputs.
    private var electricalParts: [PartDefinition] {
        components.filter { !$0.pins.isEmpty }.map(\.part)
    }

    public func hasSameCircuit(as other: Self) -> Bool {
        program == other.program && (product == nil) == (other.product == nil) &&
        product?.connections == other.product?.connections &&
        product?.features.map { [$0.id, $0.kind.rawValue] } == other.product?.features.map { [$0.id, $0.kind.rawValue] } &&
        electricalParts == other.electricalParts &&
        wires.map { [$0.start, $0.end] } == other.wires.map { [$0.start, $0.end] }
    }
}
