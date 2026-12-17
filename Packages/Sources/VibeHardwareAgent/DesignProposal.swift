import Foundation
import VibeHardwareCore

/// Only an explicit, unambiguous block in a completed agent reply can change the circuit.
public struct DesignProposal: Equatable, Sendable {
    public let project: HardwareProject

    /// The firmware-only entry point never applies layout changes.
    public static func fromReply(_ reply: String, in current: HardwareProject) -> Self? {
        guard current.product == nil, let block = singleBlock(in: reply),
              block.label == "vh", block.body != current.program else { return nil }
        var result = current
        result.program = block.body
        return Self(project: result)
    }

    /// Editor changes go through the same validation as previews and require review.
    public static func review(from reply: String, in current: HardwareProject, revision: UInt64,
                              built: [BlenderJob: Data] = [:]) throws -> Self? {
        guard let candidate = try preview(from: reply, in: current, revision: revision, built: built),
              candidate.project != current else { return nil }
        return candidate
    }

    /// A draft may also show the current design or use the same revision-checked
    /// geometry and wiring edits as voice. The host compiles firmware before display.
    public static func preview(from reply: String, in current: HardwareProject, revision: UInt64,
                               built: [BlenderJob: Data] = [:]) throws -> Self? {
        guard let block = singleBlock(in: reply) else { return nil }
        switch block.label {
        case "preview" where block.body == "current":
            return Self(project: current)
        case "json":
            return Self(project: try LiveDesignEdit.apply(Data(block.body.utf8), to: current, revision: revision, built: built))
        case "vh":
            guard current.product == nil else {
                throw ProjectIssue("Return to the circuit before editing firmware.")
            }
            var result = current
            result.program = block.body
            try result.validate()
            return Self(project: result)
        default:
            return nil
        }
    }

    static func singleBlock(in reply: String) -> (label: String, body: String)? {
        let lines = reply.split(omittingEmptySubsequences: false, whereSeparator: \.isNewline)
        let fences = lines.indices.filter { lines[$0].contains("```") || lines[$0].contains("~~~") }
        guard fences.count == 2 else { return nil }
        let opening = lines[fences[0]].trimmingCharacters(in: .whitespaces)
        guard opening.hasPrefix("```"), lines[fences[1]].trimmingCharacters(in: .whitespaces) == "```" else {
            return nil
        }
        let body = lines[(fences[0] + 1)..<fences[1]].joined(separator: "\n")
            .trimmingCharacters(in: .whitespacesAndNewlines)
        guard !body.isEmpty else { return nil }
        return (opening.dropFirst(3).lowercased(), body)
    }
}
