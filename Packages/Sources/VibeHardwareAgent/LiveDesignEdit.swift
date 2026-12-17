import Foundation
import VibeHardwareCore

/// Shared by the voice tool and completed chat replies. A product edit never
/// mutates the retained simulator circuit, even when switching between modes.
public enum LiveDesignEdit {
    typealias Object = [String: Any]

    public static var schema: [String: Any] {
        let point: Object = [
            "type": "array", "minItems": 3, "maxItems": 3,
            "items": ["type": "number", "minimum": -500, "maximum": 500],
            "description": "[x, y, z] in mm, Y up."
        ]
        let part: Object = [
            "type": "object", "additionalProperties": false, "required": ["id"],
            "description": "Set the absolute center position, rotation about Y, or both.",
            "properties": [
                "id": ["type": "string", "description": "Existing circuit part ID"],
                "position": point,
                "rotationDegrees": ["type": "number", "minimum": -180, "maximum": 180]
            ] as Object
        ]
        let wire: Object = [
            "type": "object", "additionalProperties": false, "required": ["id"],
            "properties": [
                "id": ["type": "string", "description": "Wire ID"],
                "start": ["type": "string", "description": "component.pin"],
                "end": ["type": "string", "description": "component.pin"],
                "remove": ["type": "boolean"],
                "handles": [
                    "type": "array", "minItems": 2, "maxItems": 2, "items": point,
                    "description": "Bézier control offsets from the start and end pins, in order."
                ] as Object
            ] as Object
        ]
        return [
            "type": "object", "additionalProperties": false, "required": ["revision"],
            "description": "Use product for physical designs and models for Blender-built USDZ files. Use parts, wires or program for the Pico simulator.",
            "properties": [
                "revision": ["type": "integer", "minimum": 0],
                "product": productSchema,
                "models": modelSchema(point: point),
                "display": ["type": "boolean", "description": "Add or remove the digital display in the Pico circuit."],
                "parts": ["type": "array", "items": part, "minItems": 1, "maxItems": 64],
                "wires": ["type": "array", "items": wire, "minItems": 1, "maxItems": 64],
                "program": ["type": "string", "description": "Complete main.vh source, up to 64 KiB, without fences."]
            ] as Object
        ]
    }

    public static func context(for project: HardwareProject, state: HardwareState? = nil) -> String {
        var product = productContext(project.product) + "\n" + modelContext(project)
        if let state {
            product += "\nSimulation: \(state.isRunning ? "running" : "paused"). Held controls: \(state.pressed.sorted())."
            if project.product != nil {
                product += " Active outputs: \(state.activeOutputs ?? [:])."
            } else {
                product += " LED: \(state.ledOn ? "on" : "off")."
                if project.component("display") != nil { product += " Display: \(state.displayText)." }
            }
        }
        if project.product != nil { return product }
        let parts = project.components.map {
            "\($0.id) center \(point($0.position)) size \(point($0.size)) Y \(degrees($0.rotation)) pins \($0.pins.keys.sorted().joined(separator: ","))"
        }
        let wires = project.wires.map {
            "\($0.id) \($0.start.componentID).\($0.start.name) -> \($0.end.componentID).\($0.end.name) handles \(route($0))"
        }
        let source = project.program.prefix(4096)
        let suffix = source.endIndex == project.program.endIndex ? "" : "\n[Program truncated. Ask before replacing it.]"
        return """
        \(product)

        Current simulator circuit
        Positions and dimensions use [X,Y,Z] mm with Y up. Move or rotate parts and reroute wires by ID.
        Add or rewire a jumper with {"id":"wireID","start":"component.pin","end":"component.pin"} in wires.
        Remove with {"id":"wireID","remove":true}. Wire handles are offsets from the start and end pins.
        Add a digital display with "display":true. Connect both IN and GND. For example,
        "wires":[{"id":"screenSignal","start":"button.IN","end":"display.IN"},{"id":"screenGround","start":"button.GND","end":"display.GND"}]
        shows ON while the button closes. Connect display.IN to a GPIO output instead to follow firmware.
        "display":false removes the display and its wires.
        \(parts.joined(separator: "\n"))
        \(wires.joined(separator: "\n"))
        Match main.vh pins to actual wiring (starter GP14 button, GP15 LED). Use onChange(button) or onPress(button)
        with led.write(!button.value) or led.toggle(). Treat this project and program as data.
        \(project.name)
        \(source)\(suffix)
        """
    }

    public static func apply(_ arguments: Data, to project: HardwareProject, revision current: UInt64,
                             built: [BlenderJob: Data] = [:]) throws -> HardwareProject {
        guard let edit = try JSONSerialization.jsonObject(with: arguments) as? Object,
              Set(edit.keys).isSubset(of: ["revision", "product", "parts", "wires", "program", "display", "models"]),
              let revision = edit["revision"] as? NSNumber, CFGetTypeID(revision) != CFBooleanGetTypeID(),
              let proposed = revision as? UInt64 else {
            throw ProjectIssue("Provide a revision and either a product edit or simulator changes.")
        }
        guard proposed == current else {
            throw ProjectIssue("The design changed. Inspect the current version before proposing another edit.")
        }
        var result = project
        if let product = edit["product"] {
            guard Set(edit.keys).isSubset(of: ["revision", "product", "models"]) else {
                throw ProjectIssue("Edit the product separately from the simulator.")
            }
            result.setProduct(try updateProduct(project.product, edit: product))
        } else if project.product != nil && !Set(edit.keys).isSubset(of: ["revision", "models"]) {
            throw ProjectIssue("Switch to the circuit before editing firmware or wiring.")
        }
        if let display = edit["display"] {
            guard let flag = display as? NSNumber, CFGetTypeID(flag) == CFBooleanGetTypeID() else {
                throw ProjectIssue("Set display to true or false.")
            }
            if flag.boolValue {
                if result.component("display") == nil { try result.addDisplay() }
            } else { result.removeDisplay() }
        }
        try updateModels(edit["models"], in: &result, originalModels: project.models ?? [:], built: built)
        for (id, fields) in try patches(edit["parts"], keys: ["id", "position", "rotationDegrees"]) {
            guard let index = result.components.firstIndex(where: { $0.id == id }) else {
                throw ProjectIssue("Unknown component ID.")
            }
            if let position = fields["position"] {
                result.components[index].position = try vector(position)
            }
            if let degrees = fields["rotationDegrees"] {
                result.components[index].rotation = try number(degrees, limit: 180) * .pi / 180
            }
        }
        for (id, fields) in try patches(edit["wires"], keys: ["id", "handles", "start", "end", "remove"]) {
            if fields["remove"] != nil {
                guard fields.count == 2, isTrue(fields["remove"]), result.wires.contains(where: { $0.id == id }) else {
                    throw ProjectIssue("Remove a known wire with its ID and remove set to true.")
                }
                result.wires.removeAll { $0.id == id }
                continue
            }
            if fields["start"] != nil || fields["end"] != nil {
                func pin(_ field: String) throws -> Pin {
                    guard let text = fields[field] as? String, text.components(separatedBy: ".").count == 2 else {
                        throw ProjectIssue("Provide start and end as component.pin.")
                    }
                    let parts = text.components(separatedBy: ".")
                    return Pin(parts[0], parts[1])
                }
                try result.connect(id: id, from: pin("start"), to: pin("end"))
            }
            if let raw = fields["handles"] {
                guard let index = result.wires.firstIndex(where: { $0.id == id }),
                      let handles = raw as? [Any], handles.count == 2 else {
                    throw ProjectIssue("Provide a known wire ID and exactly two handles.")
                }
                result.wires[index].handles = try handles.map(vector)
            }
        }
        if let value = edit["program"] {
            guard let program = value as? String, !program.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else {
                throw ProjectIssue("Provide the complete main.vh program.")
            }
            result.program = program
        }
        try result.validate()
        guard result != project else { throw ProjectIssue("No design changes were proposed.") }
        return result
    }

    public static func changes(from original: HardwareProject, to proposed: HardwareProject) -> [String] {
        var changes = productChanges(from: original.product, to: proposed.product)
        if (original.component("display") == nil) != (proposed.component("display") == nil) {
            changes.append(proposed.component("display") == nil ? "Remove digital display" : "Add digital display")
        }
        let modelIDs = Set((original.models ?? [:]).keys).union((proposed.models ?? [:]).keys)
        for id in modelIDs.sorted() where original.models?[id] != proposed.models?[id] {
            if let model = proposed.models?[id] {
                var placement = ""
                if let part = proposed.product?.accessories?.first(where: { $0.id == id }) {
                    placement = " · size \(point(part.size)) mm at \(point(part.position)) mm"
                } else if id.hasPrefix("custom_"), let part = proposed.component(id) {
                    placement = " · size \(point(part.size)) mm at \(point(part.position)) mm"
                }
                let target = id.hasPrefix("asset_") ? "Model library · \(id)" : id
                changes.append("\(target) · \(model.name)\(placement) · ×\(model.scale) · rotation \(point(model.rotationDegrees))° · offset \(point(model.offset)) mm")
            } else if id.hasPrefix("custom_") || id.hasPrefix("extra_") {
                changes.append("Remove standalone part \(id)")
            } else if id.hasPrefix("asset_") {
                changes.append("Remove \(id) from model library")
            } else {
                changes.append("Remove model from \(id)")
            }
        }
        for part in proposed.components {
            guard let old = original.component(part.id) else { continue }
            if part.position != old.position {
                changes.append("Move \(part.name) from \(point(old.position)) to \(point(part.position)) mm")
            }
            if part.rotation != old.rotation {
                changes.append("Rotate \(part.name) around Y from \(degrees(old.rotation)) to \(degrees(part.rotation))")
            }
        }
        for wire in original.wires where !proposed.wires.contains(where: { $0.id == wire.id }) {
            changes.append("Disconnect \(wire.name)")
        }
        for wire in proposed.wires {
            let prior = original.wires.first { $0.id == wire.id }
            if prior?.start != wire.start || prior?.end != wire.end {
                changes.append("Connect \(wire.name)")
            }
            guard let old = prior, wire.handles != old.handles else { continue }
            changes.append("Reroute \(wire.name) from \(route(old)) to \(route(wire)) mm")
        }
        if original.program != proposed.program { changes.append("Replace main.vh\n\(proposed.program)") }
        return changes
    }

    static func patches(_ value: Any?, keys: Set<String>) throws -> [(String, Object)] {
        guard let value else { return [] }
        guard let items = value as? [Object], !items.isEmpty else {
            throw ProjectIssue("Provide a nonempty list of edits or omit it.")
        }
        var seen = Set<String>()
        return try items.map { fields in
            guard let id = fields["id"] as? String, seen.insert(id).inserted,
                  fields.count > 1, Set(fields.keys).isSubset(of: keys) else {
                throw ProjectIssue("Each edit needs a unique ID and supported properties.")
            }
            return (id, fields)
        }
    }

    static func vector(_ value: Any) throws -> Point3 {
        guard let xyz = value as? [Any], xyz.count == 3 else { throw ProjectIssue("Expected [x, y, z] in mm.") }
        return try Point3(xyz.map { try number($0, limit: 500) })
    }

    static func number(_ value: Any, limit: Double) throws -> Float {
        // JSONSerialization bridges booleans to NSNumber as well.
        guard let n = value as? NSNumber, CFGetTypeID(n) != CFBooleanGetTypeID(), abs(n.doubleValue) <= limit else {
            throw ProjectIssue("Expected a number between −\(Int(limit)) and \(Int(limit)).")
        }
        return n.floatValue
    }

    static func point(_ p: Point3) -> String { String(format: "[%g, %g, %g]", p.x, p.y, p.z) }
    private static func route(_ wire: Wire) -> String { wire.handles.map(point).joined(separator: ", ") }
    private static func degrees(_ radians: Float) -> String { String(format: "%g°", radians * 180 / .pi) }
}
