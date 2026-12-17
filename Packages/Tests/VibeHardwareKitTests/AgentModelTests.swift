import Foundation
import Testing
import VibeHardwareAgent
import VibeHardwareCore
import VibeHardwareSimulator

struct AgentModelTests {
    private let asset = """
    {"id":"asset_knob","name":"Knob.usdz",
     "blender":"import bpy\\nbpy.ops.mesh.primitive_cylinder_add(radius=6, depth=6, vertices=96)"}
    """

    private func proposal(_ fields: String, in project: HardwareProject = .example) throws -> HardwareProject {
        let json = "{\"revision\":3,\(fields)}"
        let reply = "Review the design.\n```json\n\(json)\n```"
        let built = try FakeBlender.build(DesignProposal.blenderJobs(in: reply))
        #expect(built.keys.map(\.id).sorted() == (try LiveDesignEdit.blenderJobs(in: Data(json.utf8))).map(\.id).sorted())
        let review = try #require(try DesignProposal.review(from: reply, in: project, revision: 3, built: built))
        let preview = try DesignProposal.preview(from: reply, in: project, revision: 3, built: built)
        let live = try LiveDesignEdit.apply(Data(json.utf8), to: project, revision: 3, built: built)
        #expect(preview == review)
        #expect(review.project == live)
        #expect(throws: ProjectIssue.self) { try LiveDesignEdit.apply(Data(json.utf8), to: project, revision: 4, built: built) }
        return live
    }

    @Test func importedModelKeepsPinsAndDrivesWiredDisplayAfterReopening() throws {
        let library = try proposal("\"models\":[\(asset)]")
        let file = try #require(library.models?["asset_knob"])
        try file.validate()
        #expect(library.components == HardwareProject.example.components)
        let placed = try proposal("""
        "models":[{"id":"button","source":"asset_knob","scale":0.8,"rotationDegrees":[0,90,0]}],
        "display":true,"wires":[
            {"id":"screenSignal","start":"button.IN","end":"display.IN"},
            {"id":"screenGround","start":"button.GND","end":"display.GND"}
        ]
        """, in: library)
        let updated = try proposal("""
        "models":[{"id":"asset_knob","remove":true},{"id":"button","offset":[0,1,0]}]
        """, in: placed)
        var document = DesignFile()
        document.project = updated
        let reopened = try DesignFile(reading: document.fileWrapper()).project
        #expect(reopened == updated)
        #expect(reopened.models?["asset_knob"] == nil)
        #expect(reopened.component("button") == HardwareProject.example.component("button"))
        let knob = try #require(reopened.models?["button"])
        #expect(knob.data == file.data)
        #expect(knob.scale == 0.8)
        #expect(knob.rotationDegrees == [0, 90, 0])
        #expect(knob.offset == [0, 1, 0])
        var simulator = PicoSimulator()
        try simulator.apply(reopened)
        #expect(LiveDesignEdit.context(for: reopened, state: simulator.state).contains("Display: OFF"))
        simulator.handle(.init(deviceID: "mac", controlID: "button", pressed: true,
                               projectRevision: simulator.projectRevision, inputSequence: 1))
        #expect(simulator.state.displayOn && simulator.state.ledOn)
        #expect(LiveDesignEdit.context(for: reopened, state: simulator.state).contains("Display: ON"))
        let restored = try proposal(#""display":false,"models":[{"id":"button","remove":true}]"#, in: reopened)
        #expect(restored == HardwareProject.example)
    }

    @Test(arguments: [false, true])
    func standaloneAndReplacementUseTheActiveDesign(product: Bool) throws {
        let id = product ? "extra_dial" : "custom_dial"
        let target = product ? "cap_confirm" : "button"
        let start = product ? #""product":{"preset":"keyboard"},"# : ""
        let project = try proposal("""
        \(start)"models":[\(asset),
            {"id":"\(id)","source":"asset_knob","size":[12,7,12],"position":[5,30,-3]},
            {"id":"\(target)","source":"asset_knob"}
        ]
        """)
        #expect(project.models?[id] == project.models?["asset_knob"])
        #expect(project.models?[target] == project.models?["asset_knob"])
        let context = LiveDesignEdit.context(for: project)
        #expect(context.contains("\"id\":\"\(target)\",\"source\""))
        #expect(context.contains("asset_knob = Knob.usdz"))
        #expect(context.contains("[5, 30, -3]"))
        let changes = LiveDesignEdit.changes(from: .example, to: project)
        #expect(changes.contains { $0.contains(id) && $0.contains("[5, 30, -3]") })
        let removed = try proposal("""
        "models":[{"id":"\(id)","remove":true},{"id":"\(target)","remove":true},{"id":"asset_knob","remove":true}]
        """, in: project)
        var expected = HardwareProject.example
        if product { expected.product = ProductDesign() }
        #expect(removed == expected)
    }

    @Test func moveFromLibraryInEitherOrderUsesOnlyTheInspectedRevision() throws {
        let library = try proposal("\"models\":[\(asset)]")
        let copy = #"{"id":"button","source":"asset_knob"}"#
        let remove = #"{"id":"asset_knob","remove":true}"#
        let moved = try proposal("\"models\":[\(remove),\(copy)]", in: library)
        let reversed = try proposal("\"models\":[\(copy),\(remove)]", in: library)
        #expect(moved == reversed)
        #expect(moved.models?["asset_knob"] == nil)
        #expect(moved.models?["button"] == library.models?["asset_knob"])
        let stale = Data(#"{"revision":3,"models":[{"id":"led","source":"asset_knob"}]}"#.utf8)
        #expect(throws: ProjectIssue.self) { try LiveDesignEdit.apply(stale, to: moved, revision: 3) }
    }

    @Test func importFromAProductBeingReplacedInTheSameEdit() throws {
        let keyboard = try proposal("""
        "product":{"preset":"keyboard"},"models":[\(asset),{"id":"cap_confirm","source":"asset_knob"}]
        """)
        let circuit = try proposal("""
        "product":{"preset":"circuit"},"models":[{"id":"button","source":"cap_confirm"}]
        """, in: keyboard)
        #expect(circuit.product == nil)
        #expect(circuit.models?["cap_confirm"] == nil)
        #expect(circuit.models?["button"] == keyboard.models?["cap_confirm"])
    }

    @Test(arguments: [
        #"{"id":"button","source":"file:///private/Knob.usdz"}"#,
        #"{"id":"button","source":"asset_knob","name":"New.usdz"}"#,
        #"{"id":"custom_part","source":"asset_knob"}"#,
        #"{"id":"extra_part","source":"asset_knob","size":[1,2,3],"position":[1,2,3]}"#,
        #"{"id":"button","source":"asset_knob","scale":true}"#,
        #"{"id":"button","source":"asset_knob","rotationDegrees":[0,361,0]}"#,
        #"{"id":"button","source":"asset_knob","remove":true}"#,
        #"{"id":"asset_knob","remove":true}"#
    ])
    func rejectInvalidSourcePlacementOrDuplicateID(_ edit: String) {
        let json = "{\"revision\":3,\"models\":[\(asset),\(edit)]}"
        #expect(throws: ProjectIssue.self) { try FakeBlender.apply(Data(json.utf8), to: .example, revision: 3) }
    }

    @Test func blenderModelNeedsItsBuiltFile() throws {
        let json = Data("{\"revision\":3,\"models\":[\(asset)]}".utf8)
        let jobs = try LiveDesignEdit.blenderJobs(in: json)
        #expect(jobs.map(\.name) == ["Knob.usdz"])
        #expect(jobs.first?.script.contains("primitive_cylinder_add") == true)
        #expect(throws: ProjectIssue.self) { try LiveDesignEdit.apply(json, to: .example, revision: 3) }
        // Bytes built for a different script never satisfy this edit.
        let other = try BlenderJob(id: "asset_knob", name: "Knob.usdz", script: "import bpy")
        #expect(throws: ProjectIssue.self) {
            try LiveDesignEdit.apply(json, to: .example, revision: 3, built: FakeBlender.build([other]))
        }
        let project = try LiveDesignEdit.apply(json, to: .example, revision: 3, built: FakeBlender.build(jobs))
        #expect(project.models?["asset_knob"]?.name == "Knob.usdz")
    }

    @Test(arguments: [
        #"{"id":"asset_a","name":"A.usdz"}"#,
        #"{"id":"asset_a","name":"A.obj","blender":"import bpy"}"#,
        #"{"id":"asset_a","name":"A.usdz","blender":"  "}"#,
        ##"{"id":"asset_a","name":"A.usdz","shapes":[{"kind":"box","size":[1,1,1],"color":"#FFFFFF"}]}"##
    ])
    func rejectInvalidBlenderRequests(_ edit: String) {
        let json = Data("{\"revision\":3,\"models\":[\(edit)]}".utf8)
        #expect(throws: ProjectIssue.self) { try FakeBlender.apply(json, to: .example, revision: 3) }
    }
}
