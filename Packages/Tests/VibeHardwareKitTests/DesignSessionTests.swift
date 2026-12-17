import Foundation
import XCTest
@testable import VibeHardwareConnection
import VibeHardwareAgent
import VibeHardwareCore
import VibeHardwareSimulator

final class DesignSessionTests: XCTestCase {
    func testSharedViewUsesPairedFrameLimit() throws {
        let call = UUID()
        let jpeg = Data([0xff, 0xd8, 0xff]) + Data(repeating: 0, count: LiveRequest.maxFrameBytes - 5)
            + Data([0xff, 0xd9])
        let frame = LiveRequest.frame(jpeg: jpeg, revision: 7)
        XCTAssertTrue(frame.isValid)
        let body = try Message.liveRequest(call, frame).encodedBody()
        guard case let .liveRequest(receivedID, received) = try JSONDecoder().decode(Message.self, from: body) else {
            return XCTFail("Missing shared view")
        }
        XCTAssertEqual(receivedID, call)
        XCTAssertEqual(received, frame)
        XCTAssertFalse(LiveRequest.frame(jpeg: jpeg.dropLast(2) + Data([0, 0xff, 0xd9]), revision: 7).isValid)
    }

    private func modelEdit(_ id: String) -> [String: Any] {
        ["id": id, "name": "Cap.usdz",
         "shapes": [["kind": "box", "size": [12, 4, 12], "color": "#0033FF"]]]
    }

    func testReviewCanReplaceEveryControlAndRefineTheCase() throws {
        var original = HardwareProject.example
        var panel = ProductDesign()
        panel.features = (0..<32).map { index in
            ProductFeature(id: "old\(index)", kind: .led,
                           x: Float(index % 8) * 8 - 28, z: Float(index / 8) * 8 - 12)
        }
        original.product = panel
        try original.validate()
        let edits = panel.features.map { ["id": $0.id, "remove": true] as [String: Any] }
            + panel.features.enumerated().map { index, feature in
                ["id": "new\(index)", "kind": index == 0 ? "key" : "led",
                 "x": index == 0 ? -56 : feature.x, "z": feature.z] as [String: Any]
            }
        let product: [String: Any] = [
            "title": "Status Panel", "width": 160, "depth": 68, "height": 20,
            "radius": 8, "wall": 2, "clearance": 0.3, "caseColor": "#FFFFFF",
            "panelColor": "#333333", "features": edits,
            "connections": [["key": "new0", "output": "new1"]]
        ]
        let data = try JSONSerialization.data(withJSONObject: [
            "revision": 5, "product": product, "models": [modelEdit("cap_new0")]
        ])
        let next = try LiveDesignEdit.apply(data, to: original, revision: 5)
        let changes = LiveDesignEdit.changes(from: original, to: next)
        XCTAssertEqual(changes.count, 75)
        XCTAssertTrue(changes.contains { $0.contains("new0 → new1") })
        XCTAssertTrue(changes.contains { $0.contains("Cap.usdz") })
        let proposal = UUID()
        let review = LiveResponse.review(id: proposal, changes: changes)
        XCTAssertTrue(review.isValid)
        let message = Message.liveResponse(UUID(), review)
        let wire = try JSONEncoder().encode(message)
        guard case let .liveResponse(_, received) = try JSONDecoder().decode(Message.self, from: wire) else {
            return XCTFail("Missing product review")
        }
        XCTAssertEqual(received, review)
    }

    func testReviewIncludesRewiredEndpointsRoutesAndModels() throws {
        var original = HardwareProject.example
        var edits: [[String: Any]] = []
        for a in 0..<6 {
            for b in 6..<12 {
                let id = "wire_\(a)_\(b)"
                try original.connect(id: id, from: Pin("pico", "GP\(a)"), to: Pin("pico", "GP\(b)"))
                edits.append(["id": id, "start": "pico.GP\(a)", "end": "pico.GP\(b + 10)",
                              "handles": [[0, 16, 0], [0, 16, 0]]])
            }
        }
        try original.validate()
        let data = try JSONSerialization.data(withJSONObject: [
            "revision": 5, "wires": edits, "models": [modelEdit("button")],
            "display": true, "program": Firmware.toggle
        ])
        let next = try LiveDesignEdit.apply(data, to: original, revision: 5)
        let changes = LiveDesignEdit.changes(from: original, to: next)
        XCTAssertEqual(changes.count, 2 * edits.count + 3)
        XCTAssertTrue(LiveResponse.review(id: UUID(), changes: changes).isValid)
    }

    func testReviewRejectsInvalidCountsAndByteSizes() {
        func valid(_ changes: [String]) -> Bool {
            LiveResponse.review(id: UUID(), changes: changes).isValid
        }
        let limit = Array(repeating: "edit", count: LiveResponse.maxReviewChanges)
        XCTAssertTrue(valid(limit))
        XCTAssertFalse(valid(limit + ["extra"]))
        XCTAssertFalse(valid([]))
        let row = String(repeating: "é", count: 33 * 1024)
        XCTAssertTrue(valid([row, row]))
        XCTAssertFalse(valid([row + "a"]))
        XCTAssertFalse(valid([row, row, row]))
    }

    func testAccessoryChangesPreserveCircuitIdentity() throws {
        let original = HardwareProject.example
        var accessory = modelEdit("custom_cap")
        accessory["size"] = [12, 4, 12]
        accessory["position"] = [14, 16, 0]
        let data = try JSONSerialization.data(withJSONObject: ["revision": 1, "models": [accessory]])
        var next = try LiveDesignEdit.apply(data, to: original, revision: 1)
        XCTAssertTrue(next.hasSameCircuit(as: original))
        XCTAssertTrue(original.hasSameCircuit(as: next))
        try next.addDisplay()
        XCTAssertFalse(next.hasSameCircuit(as: original))
        next.removeDisplay()
        try next.connect(id: "signal", from: Pin("pico", "GP2"), to: Pin("button", "IN"))
        XCTAssertFalse(next.hasSameCircuit(as: original))
    }

    func testPanelConnectionLimit() throws {
        var panel = ProductDesign()
        panel.width = 200
        panel.features = (0..<9).flatMap { index in
            let x = Float(index - 4) * 20
            return [ProductFeature(id: "key\(index)", kind: .key, x: x, z: 10),
                    ProductFeature(id: "led\(index)", kind: .led, x: x, z: -10)]
        }
        panel.connections = (0..<64).map { PanelConnection(key: "key\($0 / 9)", output: "led\($0 % 9)") }
        try panel.validate()
        panel.connections?.append(PanelConnection(key: "key8", output: "led8"))
        XCTAssertThrowsError(try panel.validate())
    }

    func testSnapshotCompatibility() throws {
        let decoder = JSONDecoder(), encoder = JSONEncoder()
        enum LegacyMessage: Codable {
            case update(project: HardwareProject?, state: HardwareState, revision: UInt64)
            case session(Ticket, live: Bool? = nil)
        }
        let legacy = LegacyMessage.update(project: .example, state: .init(), revision: 2)
        guard case let .update(project, _, revision, design) = try decoder.decode(Message.self, from: encoder.encode(legacy)) else {
            return XCTFail("Missing legacy update")
        }
        XCTAssertEqual(project, .example)
        XCTAssertEqual(revision, 2)
        XCTAssertNil(design)
        let status = DesignStatus(id: UUID(), isDesigning: true, hasPreview: true)
        let current = Message.update(project: .example, state: .init(), revision: 7, design: status)
        let data = try encoder.encode(current)
        guard case let .update(_, _, currentRevision) = try decoder.decode(LegacyMessage.self, from: data),
              case let .update(_, _, _, decoded) = try decoder.decode(Message.self, from: data) else {
            return XCTFail("Missing design update")
        }
        XCTAssertEqual(currentRevision, 7)
        XCTAssertEqual(decoded, status)
        let ticket = Ticket(expires: nil)
        let session = Message.session(ticket, live: true, designs: true)
        guard case let .session(credential, live) = try decoder.decode(LegacyMessage.self, from: encoder.encode(session)) else {
            return XCTFail("Missing legacy session")
        }
        XCTAssertEqual(credential, ticket)
        XCTAssertEqual(live, true)
    }
}
