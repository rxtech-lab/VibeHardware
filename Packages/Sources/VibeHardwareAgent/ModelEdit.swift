import Foundation
import VibeHardwareCore
import VibeHardwareExport

extension LiveDesignEdit {
    static func modelSchema(point: Object) -> Object {
        var shapeSize = point
        shapeSize["items"] = ["type": "number", "minimum": 0.01, "maximum": 500] as Object
        var rotation = point
        rotation["description"] = "Rotation around [x, y, z] axes in degrees."
        rotation["items"] = ["type": "number", "minimum": -360, "maximum": 360] as Object
        let shape: Object = [
            "type": "object", "additionalProperties": false, "required": ["kind","size","color"],
            "properties": [
                "kind": ["type": "string", "enum": ["box", "cylinder", "sphere"]] as Object,
                "center": point, "size": shapeSize, "color": ["type": "string", "pattern": "^#[0-9A-Fa-f]{6}$"]
            ] as Object
        ]
        let idPattern = "^[A-Za-z_][A-Za-z0-9_]{0,47}$"
        let model: Object = [
            "type": "object", "additionalProperties": false, "required": ["id"],
            "properties": [
                "id": ["type": "string", "pattern": idPattern,
                       "description": "Part ID, asset_NAME for library, custom_NAME for new circuit part or extra_NAME for new product part."],
                "name": ["type": "string", "description": "Filename ending in .usdz for generated shapes."],
                "shapes": ["type": "array", "minItems": 1, "maxItems": 64, "items": shape] as Object,
                "source": ["type": "string", "pattern": idPattern, "description": "ID of an existing embedded USDZ model."],
                "size": point, "position": point, "offset": point, "rotationDegrees": rotation,
                "scale": ["type": "number", "minimum": 0.01, "maximum": 100] as Object,
                "remove": ["type": "boolean"]
            ] as Object
        ]
        return ["type": "array", "minItems": 1, "maxItems": 16, "items": model]
    }

    static func modelContext(_ project: HardwareProject) -> String {
        let targets = project.modelTargets
        let example = project.product == nil ? "button" : targets.first { $0.hasPrefix("cap_") } ?? "panel"
        let models = (project.models ?? [:]).sorted { $0.key < $1.key }.map { id, m in
            var description = "\(id) = \(m.name), scale \(m.scale), offset \(point(m.offset)), rotationDegrees \(point(m.rotationDegrees))"
            if let part = project.product?.accessories?.first(where: { $0.id == id }) {
                description += ", size \(point(part.size)), position \(point(part.position))"
            }
            return description
        }
        return """
        To create and import a real USDZ file use a top-level models array in the revisioned JSON edit.
        Target a part by exact ID. Example {"id":"\(example)","name":"Red.usdz","shapes":[{"kind":"cylinder","size":[11,7,11],"center":[0,0,0],"color":"#D42B25"}]}.
        Use 1–64 box, cylinder or sphere shapes with XYZ size 0.01–500 mm and optional center, Y up.
        Only a new standalone part takes size and position [x,y,z] in mm. Use custom_NAME for circuits and extra_NAME for products.
        Use the resulting design's IDs when also editing product or display. For a file only, use id asset_NAME.
        To import an embedded file use {"id":"\(example)","source":"asset_NAME"}. Source must be an embedded ID or one created earlier in this edit.
        You may copy an embedded file and remove its original in the same edit.
        For a local file, ask the user to choose File > Import USDZ and set Destination to Model library first.
        Replacements keep pins and fit uniformly. To adjust an existing model, send its id and only the changed fields:
        scale (0.01–100), rotationDegrees [x,y,z] (±360°) or offset [x,y,z] mm (±500).
        To revert a replacement or delete a standalone model use {"id":"\(example)","remove":true}. STL remains parametric.
        Active part IDs: \(targets.joined(separator: ", ")).
        Embedded USDZ files: \(models.isEmpty ? "none" : models.joined(separator: "\n"))
        """
    }

    static func updateModels(_ edits: Any?, in project: inout HardwareProject, originalModels: [String: USDZModel]) throws {
        let updates = try patches(edits, keys: ["id", "name", "source", "shapes", "size", "position", "offset", "rotationDegrees", "scale", "remove"])
        guard updates.count <= 16 else { throw ProjectIssue("Change up to 16 models at a time.") }
        for (id, fields) in updates {
            let existing = project.models?[id]
            guard project.modelTargets.contains(id) || id.hasPrefix("asset_") ||
                    id.hasPrefix(project.product == nil ? "custom_" : "extra_") else {
                throw ProjectIssue("Choose an active part or a new model ID.")
            }
            if fields["remove"] != nil {
                guard fields.count == 2, existing != nil, isTrue(fields["remove"]) else {
                    throw ProjectIssue("To remove a model supply its ID and remove set to true.")
                }
                project.removeModel(from: id)
                continue
            }
            var model: USDZModel
            if fields["shapes"] != nil || fields["name"] != nil {
                guard fields["source"] == nil, let name = fields["name"] as? String,
                      let shapes = fields["shapes"] as? [Object], (1...64).contains(shapes.count) else {
                    throw ProjectIssue("Provide a USDZ filename and 1–64 shapes.")
                }
                let geometry = try shapes.map { item -> ModelShape in
                    guard Set(item.keys).isSubset(of: ["kind","size","center","color"]),
                          let kind = item["kind"] as? String, let size = item["size"], let rgb = item["color"] else {
                        throw ProjectIssue("Each shape needs a kind, XYZ size and #RRGGBB color.")
                    }
                    return try ModelShape(kind: kind, size: vector(size), center: item["center"].map(vector) ?? .zero, color: color(rgb))
                }
                model = USDZModel(name: name, data: try USDZ.generate(name: name, shapes: geometry))
            } else if fields["source"] != nil {
                // A preset switch, display removal or earlier patch may have
                // removed the source from the working copy of this revision.
                guard let source = fields["source"] as? String,
                      let file = project.models?[source] ?? originalModels[source] else {
                    throw ProjectIssue("Import a USDZ into the model library before referencing it by ID.")
                }
                model = USDZModel(name: file.name, data: file.data)
            } else if let existing {
                model = existing
            } else {
                throw ProjectIssue("Provide shapes or an embedded model source.")
            }
            if let scale = fields["scale"] { model.scale = try number(scale, limit: 100) }
            if let offset = fields["offset"] { model.offset = try vector(offset) }
            if let angles = fields["rotationDegrees"] { model.rotationDegrees = try vector(angles) }
            try project.assignModel(model, to: id, size: fields["size"].map(vector), position: fields["position"].map(vector))
        }
    }

    static func isTrue(_ value: Any?) -> Bool {
        guard let flag = value as? NSNumber else { return false }
        return CFGetTypeID(flag) == CFBooleanGetTypeID() && flag.boolValue
    }
}
