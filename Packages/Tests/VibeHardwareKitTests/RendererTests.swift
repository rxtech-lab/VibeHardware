import Foundation
import RealityKit
import Testing
import VibeHardwareCore
import VibeHardwareExport
import VibeHardwareSimulator
@testable import VibeHardwareRenderer

@MainActor
struct RendererTests {
    private func makeModel() throws -> USDZModel {
        let shape = ModelShape(kind: "box", size: [20, 5, 10], center: [11, 4, -2], color: 0x009978)
        return USDZModel(name: "Switch.usdz", data: try USDZ.generate(name: "Switch", shapes: [shape]))
    }

    @Test func frameTracksMovedBuiltInPartsAndCoverVisibility() throws {
        var project = HardwareProject.example
        let scene = CircuitScene()
        func render(showLid: Bool = false) {
            scene.update(project: project, state: .init(), selection: nil, separation: 0, showLid: showLid)
        }
        render()
        #expect(scene.framingBounds == nil)
        let board = try #require(project.components.firstIndex { $0.id == "breadboard" })
        let lid = try #require(project.components.firstIndex { $0.id == "lid" })
        project.components[board].position = [160, 4, -100]
        project.components[board].rotation = .pi / 2
        project.components[lid].position.y = 200
        render()
        let frame = try #require(scene.framingBounds)
        #expect(abs(frame.max.x - 0.1875) < 0.0001)
        #expect(abs(frame.min.z + 0.1455) < 0.0001)
        #expect(frame.max.y < 0.1)
        render(showLid: true)
        let covered = try #require(scene.framingBounds)
        #expect(abs(covered.max.y - 0.214) < 0.0001)
        project = .example
        render()
        #expect(scene.framingBounds == nil)
    }

    @Test func frameIncludesReroutedWireOutsideTheEnclosure() throws {
        var project = HardwareProject.example
        project.wires[0].handles = [[0, -150, 0], [0, -150, 0]]
        let scene = CircuitScene()
        scene.update(project: project, state: .init(), selection: nil, separation: 0, showLid: false)
        let frame = try #require(scene.framingBounds)
        let lowest = try #require(project.wires[0].points(in: project).map(\.y).min())
        #expect(abs(frame.min.y * 1_000 - (lowest - Wire.radiusMM)) < 0.001)
    }

    @Test func importedGeometryIsCenteredAndFittedWithoutMovingPins() throws {
        var model = try makeModel()
        let dimensions = try CircuitScene.modelSize(model)
        #expect(simd_distance(dimensions, [20, 5, 10]) < 0.01)
        model.rotationDegrees = [0, 90, 0]
        model.scale = 2
        model.offset = [40, 5, 0]
        var project = HardwareProject.example
        let pin = project.location(of: Pin("button", "IN"))
        try project.assignModel(model, to: "button")
        let scene = CircuitScene()
        scene.update(project: project, state: HardwareState(), selection: nil, separation: 0, showLid: false)
        let button = try #require(scene.components["button"])
        let imported = try #require(button.findEntity(named: "USDZ"))
        let bounds = imported.visualBounds(relativeTo: scene.root)
        #expect(simd_distance(bounds.center * 1_000, [66, 17, 10]) < 0.01)
        #expect(simd_distance(bounds.extents * 1_000, [12, 6, 24]) < 0.01)
        let frame = try #require(scene.framingBounds)
        #expect(frame.max.x >= bounds.max.x - 0.0001)
        #expect(scene.pick(origin: [66, 90, 10], direction: [0, -1, 0]) == "button")
        #expect(project.location(of: Pin("button", "IN")) == pin)

        project.removeModel(from: "button")
        scene.update(project: project, state: HardwareState(), selection: nil, separation: 0, showLid: false)
        #expect(scene.components["button"]?.findEntity(named: "USDZ") == nil)
        #expect(scene.components["button"]?.findEntity(named: "buttonCap") != nil)
    }

    @Test func exportedAccessoryMatchesTheViewport() throws {
        var model = try makeModel()
        model.rotationDegrees = [17, 82, -5]
        model.scale = 1.2
        model.offset = [2, 3, 4]
        var project = HardwareProject.example
        try project.assignModel(model, to: "custom_knob", size: [24, 8, 18], position: [80, 14, 12])
        let scene = CircuitScene()
        scene.update(project: project, state: .init(), selection: nil, separation: 0, showLid: false,
                     visiblePartIDs: ["custom_knob"])
        let frame = try #require(scene.framingBounds)
        let url = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString + ".usdz")
        defer { try? FileManager.default.removeItem(at: url) }
        try USDZ.write(project, to: url, layer: "Accessories")
        let root = Entity()
        root.addChild(try Entity.load(contentsOf: url))
        let bounds = root.visualBounds(relativeTo: root)
        #expect(simd_distance(bounds.min, frame.min) < 0.0001)
        #expect(simd_distance(bounds.max, frame.max) < 0.0001)
    }

    @Test func rotatedDisplayKeepsLiveTextAboveTheModelAndAlignedWithTheComponent() throws {
        var project = HardwareProject.example
        try project.addDisplay()
        let index = try #require(project.components.firstIndex { $0.id == "display" })
        project.components[index].rotation = .pi / 2
        var model = try makeModel()
        model.rotationDegrees = [90, 0, 0]
        model.offset = [3, 2, 1]
        try project.assignModel(model, to: "display")
        try project.connect(id: "held", from: Pin("button", "IN"), to: Pin("display", "IN"))
        try project.connect(id: "common", from: Pin("button", "GND"), to: Pin("display", "GND"))

        var simulator = PicoSimulator()
        try simulator.apply(project)
        let scene = CircuitScene()
        for (step, down) in [false, true, false].enumerated() {
            if step > 0 {
                simulator.handle(ControlEvent(deviceID: "test", controlID: "button", pressed: down,
                                              projectRevision: simulator.projectRevision, inputSequence: UInt64(step)))
            }
            scene.update(project: project, state: simulator.state, selection: nil, separation: 0, showLid: false)
            let display = try #require(scene.components["display"])
            let imported = try #require(display.findEntity(named: "USDZ"))
            let bounds = imported.visualBounds(relativeTo: scene.root)
            let legend = try #require(display.findEntity(named: down ? "ON" : "OFF"))
            #expect(display.findEntity(named: down ? "OFF" : "ON") == nil)
            let text = legend.visualBounds(relativeTo: scene.root)
            let top = Point3(bounds.center.x, bounds.max.y, bounds.center.z)
            #expect(text.min.y > bounds.max.y)
            #expect(simd_distance(text.center, top) < 0.0001)
            let orientation = legend.orientation(relativeTo: scene.root)
            #expect(simd_distance(orientation.act([0, 0, 1]), [0, 1, 0]) < 0.001)
            #expect(simd_distance(orientation.act([1, 0, 0]), [0, 0, -1]) < 0.001)
        }
    }

    @Test func outputChangesInPlaceInBothModes() throws {
        var project = HardwareProject.example
        try project.addDisplay()
        try project.connect(id: "held", from: Pin("button", "IN"), to: Pin("display", "IN"))
        try project.connect(id: "common", from: Pin("button", "GND"), to: Pin("display", "GND"))
        let scene = CircuitScene()
        var simulator = PicoSimulator()
        func render() {
            scene.update(project: project, state: simulator.state, selection: nil, separation: 0, showLid: false)
        }
        func press(_ id: String, down: Bool) {
            simulator.handle(ControlEvent(deviceID: "test", controlID: id, pressed: down,
                                           projectRevision: simulator.projectRevision,
                                           inputSequence: simulator.state.simulationSequence + 1))
            render()
        }
        try simulator.apply(project)
        render()
        let display = try #require(scene.components["display"])
        #expect(display.findEntity(named: "OFF") != nil)
        press("button", down: true)
        #expect(display.findEntity(named: "OFF") == nil)
        #expect(display.findEntity(named: "ON") != nil)
        press("button", down: false)
        #expect(display.findEntity(named: "OFF") != nil)

        project.product = ProductDesign()
        project.product?.connections = [.init(key: "confirm", output: "screen", text: "ACCEPTED")]
        try project.assignModel(makeModel(), to: "cap_confirm")
        try simulator.apply(project)
        render()
        let cap = try #require(scene.components["cap_confirm"])
        let screen = try #require(scene.components["module_screen"])
        #expect(scene.pick(origin: [-20, 90, 11], direction: [0,-1,0]) == "cap_confirm")
        let resting = cap.position.y
        #expect(screen.findEntity(named: "READY") != nil)
        press("cap_confirm", down: true)
        #expect(cap.position.y < resting)
        #expect(screen.findEntity(named: "ACCEPTED") != nil)
        #expect(screen.findEntity(named: "READY") == nil)
        press("cap_confirm", down: false)
        #expect(cap.position.y == resting)
        #expect(screen.findEntity(named: "READY") != nil)
    }
}
