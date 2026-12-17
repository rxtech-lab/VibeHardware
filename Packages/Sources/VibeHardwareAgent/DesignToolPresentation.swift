import Foundation

/// A display-only interpretation of the chat protocol. Incomplete input can
/// be shown while streaming, but only DesignProposal can validate an edit.
public struct DesignToolPresentation {
    public let before: String
    public let after: String
    public let name: String
    public let title: String?
    public let details: String?
    public let complete: Bool

    public init?(_ text: String, streaming: Bool) {
        guard let start = text.range(of: "```") else { return nil }
        let prefix = text[..<start.lowerBound]
        let lineStart = prefix.lastIndex(where: \.isNewline) ?? prefix.startIndex
        guard prefix[lineStart...].allSatisfy(\.isWhitespace), !prefix.contains("~~~") else { return nil }
        let rest = text[start.upperBound...]
        let labelEnd = rest.firstIndex(where: \.isNewline) ?? rest.endIndex
        let label = rest[..<labelEnd].trimmingCharacters(in: .whitespaces).lowercased()
        guard ["json", "preview", "vh"].contains(label) else { return nil }
        let body = rest[labelEnd...]
        let end = body.range(of: "```", options: .literal)
        before = prefix.trimmingCharacters(in: .whitespacesAndNewlines)
        after = end.map { text[$0.upperBound...].trimmingCharacters(in: .whitespacesAndNewlines) } ?? ""
        guard !after.contains("```"), !after.contains("~~~") else { return nil }
        let payload = body[..<(end?.lowerBound ?? text.endIndex)]
        complete = end != nil && !payload.allSatisfy(\.isWhitespace)

        switch label {
        case "vh":
            name = "Firmware proposal"
            title = "main.vh"
            details = complete ? payload.trimmingCharacters(in: .whitespacesAndNewlines) : nil
        case "preview":
            guard !complete || payload.trimmingCharacters(in: .whitespacesAndNewlines) == "current" else { return nil }
            name = "Show preview"
            title = "Current design"
            details = nil
        default:
            // Avoid decoding a growing geometry array on every token.
            let fields = ["product", "models", "parts", "wires", "display", "program"]
            let edit: [String: Any]?
            if complete, let object = try? JSONSerialization.jsonObject(with: Data(payload.utf8)) {
                guard let values = object as? [String: Any], values["revision"] != nil,
                      fields.contains(where: { values[$0] != nil }) else { return nil }
                edit = values
            } else {
                let sample = payload.prefix(256)
                if streaming && !complete {
                    // Leave unrelated examples alone as soon as the first key is known.
                    if let colon = sample.firstIndex(of: ":") {
                        let key = sample[..<colon].trimmingCharacters(in: .whitespacesAndNewlines.union(
                            CharacterSet(charactersIn: "{\"")))
                        guard key == "revision" || fields.contains(key) else { return nil }
                    }
                } else if !payload.contains("\"revision\"") { return nil }
                edit = nil
            }
            name = "Design proposal"
            if let models = edit?["models"] as? [[String: Any]] {
                let kind = models.contains { $0["blender"] != nil } ? "Blender" : "USDZ"
                title = models.count == 1 ? "1 \(kind) model" : "\(models.count) \(kind) models"
                details = models.compactMap { ($0["name"] ?? $0["id"]) as? String }.joined(separator: "\n")
            } else {
                title = payload.prefix(256).contains("\"models\"") ? "USDZ models" : nil
                details = nil
            }
        }
    }
}
