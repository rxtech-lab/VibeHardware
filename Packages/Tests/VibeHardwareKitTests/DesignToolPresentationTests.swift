import Testing
import VibeHardwareAgent
import VibeHardwareCore

struct DesignToolPresentationTests {
    @Test func modelProposalStreamsWithoutExposingGeometry() throws {
        let header = "I’ll update the keycaps.\r\n  ```JSON\r\n"
        let body = """
        {"revision":3,"models":[
          {"id":"tray","name":"Chassis.usdz","shapes":[{"kind":"box"}]},
          {"id":"cap_confirm","name":"Mint.usdz"}
        ]}
        """
        for length in 0...body.count {
            let text = header + body.prefix(length)
            let pending = try #require(DesignToolPresentation(text, streaming: true))
            #expect(!pending.complete)
            #expect(pending.before == "I’ll update the keycaps.")
            #expect(pending.after.isEmpty)
            #expect(pending.details == nil)
        }
        let text = header + body + "\r\n```\r\nCheck the fit."
        let row = try #require(DesignToolPresentation(text, streaming: false))
        #expect(row.complete)
        #expect(row.title == "2 USDZ models")
        #expect(row.details == "Chassis.usdz\nMint.usdz")
        #expect(row.after == "Check the fit.")
    }

    @Test func incompleteInputNeverBecomesAnEdit() throws {
        let text = "```json\n{\"revision\":3,\"models\":["
        let stopped = try #require(DesignToolPresentation(text, streaming: false))
        #expect(!stopped.complete)
        #expect(try DesignProposal.preview(from: text, in: .example, revision: 3) == nil)
    }

    @Test(arguments: [
        "An explanation", "Use ```json here", "```swift\nprint(1)\n```",
        "```json\n{\"name\":\"VoicePad\"}\n```", "```json\n{\"revision\":1,\"other\":3}\n```",
        "~~~text\n```preview\ncurrent\n```\n~~~"
    ])
    func ordinaryMarkdownIsPreserved(_ text: String) {
        #expect(DesignToolPresentation(text, streaming: false) == nil)
    }

    @Test func incompleteExampleWithUnrelatedKeysStaysVisible() {
        let text = "```json\n{\"example\":"
        #expect(DesignToolPresentation(text, streaming: true) == nil)
    }

    @Test func recognizesOtherDesignActions() {
        let preview = DesignToolPresentation("```preview\ncurrent\n```", streaming: false)
        #expect(preview?.name == "Show preview")
        let firmware = DesignToolPresentation("```vh\nled.toggle()\n```", streaming: false)
        #expect(firmware?.title == "main.vh")
        #expect(firmware?.details == "led.toggle()")
    }
}
