import Foundation
import VibeHardwareCore

/// A model the agent described as a Blender script. The package only validates
/// the request; the host runs Blender and supplies the exported USDZ bytes.
public struct BlenderJob: Hashable, Sendable, Identifiable {
    public static let maxScriptBytes = 64 * 1_024

    public let id: String
    public let name: String
    public let script: String

    public init(id: String, name: String, script: String) throws {
        guard name.lowercased().hasSuffix(".usdz"), name.count <= 128,
              !name.contains("/"), !name.contains(":") else {
            throw ProjectIssue("Name each Blender model with a filename ending in .usdz.")
        }
        guard !script.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty,
              script.utf8.count <= Self.maxScriptBytes else {
            throw ProjectIssue("Provide a Blender script of up to 64 KiB for \(name).")
        }
        self.id = id
        self.name = name
        self.script = script
    }

    init(id: String, fields: [String: Any]) throws {
        guard fields["source"] == nil, let name = fields["name"] as? String,
              let script = fields["blender"] as? String else {
            throw ProjectIssue("Provide a USDZ filename and a Blender script.")
        }
        try self.init(id: id, name: name, script: script)
    }
}

extension LiveDesignEdit {
    /// Blender models requested by an edit, in order. Building them is the
    /// host's job; `apply` then requires the bytes for each one.
    public static func blenderJobs(in arguments: Data) throws -> [BlenderJob] {
        guard let edit = try? JSONSerialization.jsonObject(with: arguments) as? Object else { return [] }
        return try patches(edit["models"], keys: ["id", "name", "source", "blender", "size", "position",
                                                  "offset", "rotationDegrees", "scale", "remove"])
            .filter { $0.1["blender"] != nil || $0.1["name"] != nil }
            .map { try BlenderJob(id: $0.0, fields: $0.1) }
    }
}

extension DesignProposal {
    /// Blender models in a completed reply's json block. Empty for anything else.
    public static func blenderJobs(in reply: String) throws -> [BlenderJob] {
        guard let block = singleBlock(in: reply), block.label == "json" else { return [] }
        return try LiveDesignEdit.blenderJobs(in: Data(block.body.utf8))
    }
}
