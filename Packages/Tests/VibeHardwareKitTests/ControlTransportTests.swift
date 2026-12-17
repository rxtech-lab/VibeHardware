import Foundation
import Testing
@testable import VibeHardwareConnection
import VibeHardwareCore

struct ControlTransportTests {
    @Test func legacyAndNamedControls() throws {
        enum LegacyMessage: Codable {
            case input(pressed: Bool, revision: UInt64, sequence: UInt64, designID: UUID? = nil)
        }
        let decoder = JSONDecoder()
        let old = LegacyMessage.input(pressed: true, revision: 1, sequence: 2)
        guard case .input(true, 1, 2, _, nil) = try decoder.decode(Message.self, from: JSONEncoder().encode(old)) else {
            Issue.record("Legacy button input did not decode.")
            return
        }
        let input = Message.input(pressed: true, revision: 3, sequence: 4, controlID: "cap_confirm")
        guard case .input(true, 3, 4, _, "cap_confirm") = try decoder.decode(Message.self, from: input.encodedBody()) else {
            Issue.record("Panel input lost its control ID.")
            return
        }
        let button = Message.input(pressed: false, revision: 3, sequence: 5, controlID: "button")
        guard case .input(false, 3, 5, _) = try decoder.decode(LegacyMessage.self, from: button.encodedBody()) else {
            Issue.record("Legacy peer failed to receive the circuit button.")
            return
        }
    }

    @Test func largerFramesRequireAProject() throws {
        // Repeated 0xff encodes to slashes in Base64, the worst case for JSON escaping.
        let bytes = Data(repeating: 0xff, count: Message.standardLimit)
        var project = HardwareProject.example
        project.models = ["button": USDZModel(name: "button.usdz", data: bytes)]
        let body = try Message.update(project: project, state: .init(), revision: 1).encodedBody()
        #expect(body.count > Message.standardLimit)
        #expect(body.count < 2 * Message.standardLimit)
        guard case let .update(copy, _, _, _) = try JSONDecoder().decode(Message.self, from: body) else {
            Issue.record("Missing project snapshot.")
            return
        }
        #expect(copy?.models?["button"]?.data == bytes)
        let huge = String(repeating: "a", count: Message.standardLimit)
        let input = Message.input(pressed: false, revision: 1, sequence: 1, controlID: huge)
        #expect(throws: ProjectIssue.self) { try input.encodedBody() }
        var state = HardwareState()
        state.activeOutputs = ["display": huge]
        #expect(throws: ProjectIssue.self) { try Message.update(project: nil, state: state, revision: 1).encodedBody() }
    }
}
