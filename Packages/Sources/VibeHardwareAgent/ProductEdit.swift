import Foundation
import VibeHardwareCore

extension LiveDesignEdit {
    private static let dimensions: [(String, WritableKeyPath<ProductDesign, Float>, ClosedRange<Float>)] = [
        ("width", \.width, 40...200), ("depth", \.depth, 40...200), ("height", \.height, 16...60),
        ("radius", \.radius, 2...10), ("wall", \.wall, 1.6...3.2), ("clearance", \.clearance, 0.15...0.5)
    ]
    private static let colorSchema: Object = ["type": "string", "pattern": "^#[0-9a-fA-F]{6}$"]
    private static var featureFields: Object {
        [
            "id": ["type": "string", "pattern": "^[A-Za-z0-9_]{1,24}$"],
            "kind": ["type": "string", "enum": ProductFeature.Kind.allCases.map(\.rawValue)] as Object,
            "x": ["type": "number"], "z": ["type": "number"],
            "color": colorSchema, "label": ["type": "string", "maxLength": 16] as Object,
            "remove": ["type": "boolean", "description": "Use true with id only to remove a feature."]
        ]
    }
    private static var productFields: Object {
        let feature: Object = [
            "type": "object", "additionalProperties": false, "required": ["id"], "properties": featureFields
        ]
        var fields: Object = [
            "preset": ["type": "string", "enum": ["keyboard", "intercom", "empty", "circuit"]] as Object,
            "title": ["type": "string", "minLength": 1, "maxLength": 64] as Object,
            "connections": ["type": "array", "maxItems": 64, "items": [
                "type": "object", "additionalProperties": false, "required": ["key", "output"],
                "properties": ["key": ["type": "string"], "output": ["type": "string"], "text": ["type": "string"]]
            ] as Object] as Object,
            "caseColor": colorSchema, "panelColor": colorSchema,
            "features": ["type": "array", "minItems": 1, "maxItems": 64, "items": feature] as Object
        ]
        for (name, _, range) in dimensions {
            fields[name] = ["type": "number", "minimum": range.lowerBound, "maximum": range.upperBound] as Object
        }
        return fields
    }

    static var productSchema: Object {
        [
            "type": "object", "additionalProperties": false, "properties": productFields,
            "description": "For physical design. Choose a preset to start, then patch only changed fields by feature ID."
        ]
    }

    static func productContext(_ current: ProductDesign?) -> String {
        let model = current ?? ProductDesign()
        let features: [Object] = model.features.map { feature in
            var values: Object = ["id": feature.id, "kind": feature.kind.rawValue, "x": feature.x, "z": feature.z]
            if !feature.kind.isAudio {
                values["label"] = feature.label
                values["color"] = hex(feature.color)
            }
            return values
        }
        var snapshot: Object = [
            "title": model.title, "caseColor": hex(model.caseColor), "panelColor": hex(model.panelColor),
            "connections": (model.connections ?? []).map { ["key": $0.key, "output": $0.output, "text": $0.text] },
            "features": features
        ]
        for (name, path, _) in dimensions { snapshot[name] = model[keyPath: path] }
        let data = try? JSONSerialization.data(withJSONObject: snapshot, options: [.sortedKeys])
        let limits = dimensions.map { "\($0.0) \($0.2.lowerBound)–\($0.2.upperBound)" }
        let footprints = ProductFeature.Kind.allCases.map {
            "\($0.rawValue) \(Int($0.footprint.x))×\(Int($0.footprint.y))"
        }
        return """
        For a physical device, case, keyboard or other appearance request, propose a parametric 3D product.
        The app generates a printable case, cut panel and keycaps, purchased modules and assembly steps.
        Verify fit with real parts. To simulate a key driving a display or LED while held, set the full product
        connections array, e.g. [{"key":"confirm","output":"screen","text":"OK"},{"key":"confirm","output":"led1"}].
        Use raw feature IDs. The idle display shows its label. Omit connections to preserve them, [] to clear.
        Use "product" with revision and optionally models. Preset "keyboard" starts a three-key pad with mic, display and
        three LEDs. Preset "intercom" starts a speaker, microphone, talk key and status LED. Preset "empty"
        clears all features. Omit preset for refinements to preserve the existing design.
        Use kinds "speaker" and "microphone" for audio modules. Each creates a grille automatically.
        Identify them by kind, since a key labeled MIC is still a key. The user can check audio locally
        on their device, separately from calls. To add a speaker to the original keyboard layout use
        {"product":{"width":128,"features":[{"id":"speaker","kind":"speaker","x":-46,"z":0}]}}.
        Use {"product":{"preset":"circuit"}} alone only if asked to discard the product and return to the Pico.
        Title 1–64 characters. Dimensions in mm, \(limits.joined(separator: ", ")). Height is to the top panel.
        Colors use #RRGGBB. Each features entry patches one id, e.g. {"id":"confirm","color":"#60D4AD"}.
        To remove use {"id":"screen","remove":true}. To add supply id (1–24 ASCII letters, digits or _),
        kind, x and z. Labels up to 16 characters. Display messages use up to 16 characters. Use color for keys,
        displays and LEDs. Keep 0–32 features. cap_ID, switch_ID and module_ID map to ID.
        Use centers from the panel center (+x right, +z front). Rectangle sizes in x × z are
        \(footprints.joined(separator: ", ")). Leave 8 mm at every edge and 1 mm between rectangles.
        \(current == nil ? "Keyboard preset (not active)" : "Current product") data
        \(data.map { String(decoding: $0, as: UTF8.self) } ?? "")
        \(current.map(assemblyContext) ?? "")
        """
    }

    /// Keep shared instructions once, even for a large panel of identical switches.
    private static func assemblyContext(_ product: ProductDesign) -> String {
        var seen = Set<String>()
        var lines = ["Assembly order and fit assumptions (repeated instructions shown once)"]
        for part in product.parts where seen.insert(part.instruction).inserted {
            let size = String(format: "%g × %g × %g", part.size.x, part.size.y, part.size.z)
            lines.append("\(part.printable ? "Print" : "Buy") \(part.id), \(size) mm XYZ. \(part.instruction)")
        }
        return lines.joined(separator: "\n")
    }

    static func updateProduct(_ current: ProductDesign?, edit: Any) throws -> ProductDesign? {
        guard let fields = edit as? Object, !fields.isEmpty, Set(fields.keys).isSubset(of: productFields.keys) else {
            throw ProjectIssue("Include only supported product fields.")
        }
        var model = current ?? ProductDesign()
        if let preset = fields["preset"] {
            switch preset as? String {
            case "keyboard": model = ProductDesign()
            case "intercom": model = .intercom
            case "empty": model.features = []; model.connections = nil
            case "circuit" where fields.count == 1: return nil
            default: throw ProjectIssue("Choose keyboard, intercom or empty. Use circuit alone to return to the simulator.")
            }
        }
        if let value = fields["title"] { model.title = try string(value) }
        for (name, path, _) in dimensions {
            if let value = fields[name] { model[keyPath: path] = try number(value, limit: 200) }
        }
        if let value = fields["caseColor"] { model.caseColor = try color(value) }
        if let value = fields["panelColor"] { model.panelColor = try color(value) }

        // Allow replacement of all 32 features with 32 new ones in one atomic edit.
        let edits = try patches(fields["features"], keys: Set(featureFields.keys))
        guard edits.count <= 64 else { throw ProjectIssue("Too many feature edits.") }
        for (id, patch) in edits {
            let index = model.features.firstIndex { $0.id == id }
            if let remove = patch["remove"] {
                guard let index, patch.count == 2, let flag = remove as? NSNumber,
                      CFGetTypeID(flag) == CFBooleanGetTypeID(), flag.boolValue else {
                    throw ProjectIssue("To remove a feature, specify only its existing ID and remove set to true.")
                }
                model.disconnect(id)
                model.features.remove(at: index)
                continue
            }
            let old = index.map { model.features[$0] }
            guard let kind = try patch["kind"].map(string) ?? old?.kind.rawValue,
                  let type = ProductFeature.Kind(rawValue: kind),
                  let x = try patch["x"].map({ try number($0, limit: 100) }) ?? old?.x,
                  let z = try patch["z"].map({ try number($0, limit: 100) }) ?? old?.z else {
                throw ProjectIssue("Feature \(id) needs a supported kind and both x and z coordinates.")
            }
            if let old, old.kind != type { model.disconnect(id) }
            var feature = ProductFeature(id: id, kind: type, x: x, z: z)
            feature.label = try patch["label"].map(string) ?? old?.label ?? feature.label
            feature.color = try patch["color"].map(color) ?? old?.color ?? feature.color
            if let index { model.features[index] = feature } else { model.features.append(feature) }
        }
        if let raw = fields["connections"] {
            guard let links = raw as? [Object], links.count <= 64 else { throw ProjectIssue("Provide up to 64 key connections.") }
            let connections = try links.map { link -> PanelConnection in
                guard Set(link.keys).isSubset(of: ["key","output","text"]),
                      let key = link["key"] as? String, let output = link["output"] as? String else {
                    throw ProjectIssue("Supply a key ID and output ID for every connection.")
                }
                return try PanelConnection(key: key, output: output, text: link["text"].map(string) ?? "ON")
            }
            model.connections = connections.isEmpty ? nil : connections
        }
        return model // HardwareProject.validate checks the finished layout, including all clearances.
    }

    private static func string(_ value: Any) throws -> String {
        guard let text = value as? String else { throw ProjectIssue("Expected a text value.") }
        return text
    }

    static func color(_ value: Any) throws -> UInt32 {
        guard let text = value as? String, text.utf8.count == 7, text.first == "#",
              text.dropFirst().allSatisfy(\.isHexDigit), let rgb = UInt32(text.dropFirst(), radix: 16)
        else { throw ProjectIssue("Use #RRGGBB for colors.") }
        return rgb
    }

    private static func hex(_ color: UInt32) -> String { String(format: "#%06X", color) }

    private static func featureName(_ feature: ProductFeature) -> String {
        let kind = feature.kind.rawValue
        return feature.id == kind ? kind : "\(kind) \(feature.id)"
    }

    static func productChanges(from old: ProductDesign?, to new: ProductDesign?) -> [String] {
        guard old != new else { return [] }
        guard let new else { return ["Remove the product and return to the saved Pico circuit"] }
        var changes: [String] = []
        if old?.title != new.title { changes.append(old == nil ? "Create \(new.title)" : "Rename to \(new.title)") }
        for (name, path, _) in dimensions where old?[keyPath: path] != new[keyPath: path] {
            changes.append("\(name.capitalized) · \(new[keyPath: path].formatted()) mm")
        }
        if old?.caseColor != new.caseColor { changes.append("Case · \(hex(new.caseColor))") }
        if old?.panelColor != new.panelColor { changes.append("Panel · \(hex(new.panelColor))") }
        for feature in old?.features ?? [] where !new.features.contains(where: { $0.id == feature.id }) {
            changes.append("Remove \(featureName(feature))")
        }
        for feature in new.features {
            let original = old?.features.first { $0.id == feature.id }
            guard feature != original else { continue }
            let verb = original == nil ? "Add" : "Update"
            let label = feature.kind.isAudio || feature.label.isEmpty ? "" : " “\(feature.label)”"
            let color = feature.kind.isAudio ? "" : " · \(hex(feature.color))"
            changes.append("\(verb) \(featureName(feature))\(label) · X \(feature.x.formatted()), Z \(feature.z.formatted()) mm\(color)")
        }
        if old?.connections != new.connections {
            let descriptions = (new.connections ?? []).map { "\($0.key) → \($0.output) · \($0.text)" }
            changes.append(descriptions.isEmpty ? "Disconnect panel controls" : "Panel connections\n" + descriptions.joined(separator: "\n"))
        }
        return changes
    }
}
