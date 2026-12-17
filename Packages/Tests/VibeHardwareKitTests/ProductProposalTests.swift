import Foundation
import Testing
import VibeHardwareAgent
import VibeHardwareCore

struct ProductProposalTests {
    private var keyboard: HardwareProject {
        var project = HardwareProject.example
        project.product = ProductDesign()
        return project
    }

    private func reply(_ fields: String) -> String {
        "Inspect the assembled model.\n```json\n{\"revision\":7,\"product\":{\(fields)}}\n```"
    }

    @Test func voiceAndChatCreateTheSameKeyboard() throws {
        let text = reply(#""preset":"keyboard""#)
        let preview = try #require(try DesignProposal.preview(from: text, in: .example, revision: 7))
        let review = try DesignProposal.review(from: text, in: .example, revision: 7)
        let voice = try LiveDesignEdit.apply(Data(#"{"revision":7,"product":{"preset":"keyboard"}}"#.utf8),
                                             to: .example, revision: 7)
        #expect(preview == review)
        #expect(preview.project == voice)
        #expect(voice == keyboard)
        let features = try #require(voice.product?.features)
        #expect(features.filter { $0.kind == .led }.count == 3)
        #expect(features.filter { $0.kind == .key }.count == 3)
        #expect(features.contains { $0.kind == .microphone })
        #expect(!features.contains { $0.kind == .speaker })
        #expect(features.contains { $0.kind == .display })
        #expect(throws: ProjectIssue.self) { try DesignProposal.review(from: text, in: .example, revision: 8) }
    }

    @Test func voiceAndChatCreateTheSameIntercom() throws {
        let text = reply(#""preset":"intercom""#)
        let review = try #require(try DesignProposal.review(from: text, in: .example, revision: 7))
        let voice = try LiveDesignEdit.apply(Data(#"{"revision":7,"product":{"preset":"intercom"}}"#.utf8),
                                             to: .example, revision: 7)
        #expect(voice == review.project)
        #expect(voice.product == ProductDesign.intercom)
        let context = LiveDesignEdit.context(for: voice)
        #expect(context.contains("speaker 20×20") && context.contains("microphone 10×10"))
        #expect(context.contains("Buy module_speaker") && context.contains("Buy module_microphone"))
        let changes = LiveDesignEdit.changes(from: .example, to: voice)
        for kind in ["speaker", "microphone"] {
            let summary = try #require(changes.first { $0.hasPrefix("Add \(kind)") })
            #expect(!summary.contains("#"))
        }
    }

    @Test func speakerAndMicrophoneCanBeEditedIndependently() throws {
        let add = reply(#""width":128,"features":[{"id":"speaker","kind":"speaker","x":-46,"z":0}]"#)
        let updated = try #require(try DesignProposal.preview(from: add, in: keyboard, revision: 7)).project
        let features = try #require(updated.product?.features)
        #expect(features.last?.kind == .speaker)
        #expect(Array(features.dropLast()) == keyboard.product?.features)
        #expect(updated.program == keyboard.program)

        let patch = reply(#""features":[{"id":"audio","remove":true},{"id":"speaker","z":5}]"#)
        let edited = try #require(try DesignProposal.review(from: patch, in: updated, revision: 7)).project
        #expect(edited.product?.features.last?.z == 5)
        #expect(LiveDesignEdit.changes(from: updated, to: edited).contains("Remove microphone audio"))
        let restore = reply("""
        "width":92,"features":[{"id":"speaker","remove":true},
            {"id":"audio","kind":"microphone","x":33,"z":-13}]
        """)
        let restored = try DesignProposal.review(from: restore, in: edited, revision: 7)
        #expect(restored?.project == keyboard)
    }

    @Test func refineWithoutResettingOtherPartsOrProgram() throws {
        var existing = keyboard
        existing.program = Firmware.toggle
        existing.product?.width = 100
        let update = reply("""
        "title":"Pocket Pad","caseColor":"#2C3344","clearance":0.4,"features":[
            {"id":"reject","label":"STOP","color":"#EF4421"},
            {"id":"mic","x":22},
            {"id":"screen","remove":true},
            {"id":"extra","kind":"key","x":-22,"z":-13}
        ]
        """)
        let candidate = try #require(try DesignProposal.review(from: update, in: existing, revision: 7)).project
        let product = try #require(candidate.product)
        #expect(product.width == 100)
        #expect(product.caseColor == 0x2C3344)
        #expect(product.clearance == 0.4)
        #expect(product.features.first { $0.id == "reject" }?.color == 0xEF4421)
        #expect(product.features.first { $0.id == "mic" }?.x == 22)
        #expect(product.features.first { $0.id == "confirm" } == existing.product?.features.first { $0.id == "confirm" })
        #expect(!product.features.contains { $0.id == "screen" })
        #expect(product.features.last?.id == "extra")
        let changes = LiveDesignEdit.changes(from: existing, to: candidate).joined()
        #expect(changes.contains("extra") && changes.contains("screen") && changes.contains("STOP"))
        let context = LiveDesignEdit.context(for: candidate)
        #expect(context.contains("Pocket Pad") && context.contains("extra") && context.contains("#2C3344"))
        #expect(context.contains("Print tray") && context.contains("Buy module_audio"))
        #expect(!context.contains("GP14"))

        let circuit = try DesignProposal.review(from: reply(#""preset":"circuit""#), in: candidate, revision: 7)
        existing.product = nil
        #expect(circuit?.project == existing)
    }

    @Test func customLayoutIsValidatedAfterAllEdits() throws {
        let custom = reply("""
        "preset":"empty","width":66,"depth":40,"features":[
            {"id":"up","kind":"key","x":-10,"z":0},
            {"id":"down","kind":"key","x":10,"z":0}
        ]
        """)
        let preview = try #require(try DesignProposal.preview(from: custom, in: .example, revision: 7))
        let swap = reply(#""features":[{"id":"up","x":10},{"id":"down","x":-10}]"#)
        let updated = try DesignProposal.preview(from: swap, in: preview.project, revision: 7)
        #expect(updated?.project.product?.features.map(\.x) == [10,-10])
    }

    @Test(arguments: [
        #""features":[{"id":"confirm","x":0}]"#,
        #""features":[{"id":"unknown","label":"A"}]"#,
        #""features":[{"id":"confirm","z":false}]"#,
        #""features":[{"id":"confirm","x":-21},{"id":"confirm","z":12}]"#,
        #""features":[{"id":"screen","remove":1}]"#,
        #""features":[{"id":"screen","remove":true,"x":0}]"#,
        #""features":[{"id":"../file","kind":"led","x":0,"z":0}]"#,
        #""features":[{"id":"confirm","width":20}]"#,
        #""features":[{"id":"confirm","kind":"unknown"}]"#,
        #""preset":"empty","features":[{"id":"a","kind":"speaker","x":0,"z":0},{"id":"b","kind":"microphone","x":15,"z":0}]"#,
        #""caseColor":"000000""#, #""panelColor":false"#, #""wall":true"#, #""radius":100"#,
        #""preset":"circuit","features":[]"#, #""preset":"keyboard""#, #""preset":"unrecognized""#,
        #""clearance":0"#, #""extra":1"#, #""title":null"#
    ])
    func rejectInvalidOrUnchangedDesigns(_ fields: String) {
        #expect(throws: ProjectIssue.self) { try DesignProposal.preview(from: reply(fields), in: keyboard, revision: 7) }
    }

    @Test func productAndSimulatorEditsStaySeparate() throws {
        let firmware = "```vh\n\(Firmware.toggle)\n```"
        #expect(throws: ProjectIssue.self) { try DesignProposal.review(from: firmware, in: keyboard, revision: 7) }
        let mixed = Data(#"{"revision":7,"product":{"preset":"keyboard"},"program":"abc"}"#.utf8)
        #expect(throws: ProjectIssue.self) { try LiveDesignEdit.apply(mixed, to: .example, revision: 7) }
        let move = Data(#"{"revision":7,"parts":[{"id":"led","position":[9,9,9]}]}"#.utf8)
        #expect(throws: ProjectIssue.self) { try LiveDesignEdit.apply(move, to: keyboard, revision: 7) }
        let schema = LiveDesignEdit.schema
        #expect(JSONSerialization.isValidJSONObject(schema))
        typealias Object = [String: Any]
        let properties = try #require(schema["properties"] as? [String: Object])
        let product = try #require(properties["product"]?["properties"] as? [String: Object])
        let presets = try #require(product["preset"]?["enum"] as? [String])
        #expect(presets.contains("intercom"))
        let items = try #require(product["features"]?["items"] as? Object)
        let fields = try #require(items["properties"] as? [String: Object])
        let kinds = try #require(fields["kind"]?["enum"] as? [String])
        #expect(kinds.contains("microphone") && kinds.contains("speaker"))
    }
}
