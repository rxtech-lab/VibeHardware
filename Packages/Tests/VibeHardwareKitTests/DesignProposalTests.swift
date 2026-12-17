import Testing
import VibeHardwareAgent
import VibeHardwareCore

struct DesignProposalTests {
    private let project = HardwareProject.example

    @Test func showCurrentPreviewKeepsAllPreviousChanges() throws {
        var design = project
        design.components[0].position.x += 1
        design.program = Firmware.toggle
        let reply = "Try this circuit.\r\n```preview\r\ncurrent\r\n```\r\nPress the button."
        let preview = try DesignProposal.preview(from: reply, in: design, revision: 4)
        #expect(preview?.project == design)
        #expect(DesignProposal.fromReply(reply, in: design) == nil)
    }

    @Test func firmwarePreviewPreservesLayoutAndEditorReview() throws {
        let reply = "Try toggling.\n```vh\n\(Firmware.toggle)\n```"
        var expected = project
        expected.program = Firmware.toggle
        let preview = try DesignProposal.preview(from: reply, in: project, revision: 4)
        #expect(preview?.project == expected)
        #expect(DesignProposal.fromReply(reply, in: project) == preview)
        #expect(DesignProposal.fromReply(reply, in: expected) == nil)
    }

    @Test func layoutPreviewRequiresCurrentRevision() throws {
        let reply = """
        I moved the LED and rerouted the ground wire.
        ```json
        {"revision":4,"parts":[{"id":"led","position":[34,14,-10]}],
         "wires":[{"id":"ground","handles":[[6,16,-16],[0,14,-10]]}]}
        ```
        """
        let preview = try #require(try DesignProposal.preview(from: reply, in: project, revision: 4))
        #expect(preview.project.component("led")?.position == Point3(34, 14, -10))
        #expect(preview.project.wires.first { $0.id == "ground" }?.handles == [Point3(6, 16, -16), Point3(0, 14, -10)])
        #expect(preview.project.program == project.program)
        #expect(DesignProposal.fromReply(reply, in: project) == nil)
        #expect(throws: ProjectIssue.self) {
            try DesignProposal.preview(from: reply, in: project, revision: 5)
        }
    }

    @Test(arguments: [
        "The LED should now toggle.", "current", "```preview\ncurrent and more\n```",
        "```preview\ncurrent", "```vh\n   \n```", "```swift\nled.toggle()\n```",
        "```preview\ncurrent\n```\n```vh\nled.toggle()\n```",
        "~~~text\n```preview\ncurrent\n```\n~~~", "```vh\nled.toggle()\n``` more"
    ])
    func incompleteOrAmbiguousReplyIsIgnored(_ reply: String) throws {
        let preview = try DesignProposal.preview(from: reply, in: project, revision: 4)
        #expect(preview == nil)
        #expect(DesignProposal.fromReply(reply, in: project) == nil)
    }

    @Test func rejectsBadEditsAndOversizeFirmware() {
        let unknown = "```json\n{\"revision\":4,\"parts\":[{\"id\":\"other\",\"rotationDegrees\":45}]}\n```"
        let oversized = "```vh\n" + String(repeating: "a", count: 65_537) + "\n```"
        for reply in [unknown, oversized] {
            #expect(throws: ProjectIssue.self) {
                try DesignProposal.preview(from: reply, in: project, revision: 4)
            }
        }
    }
}
