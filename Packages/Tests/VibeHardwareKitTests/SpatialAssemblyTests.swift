#if os(visionOS)
import RealityKit
import Testing
import VibeHardwareCore
import VibeHardwareRenderer
import VibeHardwareSimulator

@MainActor
struct SpatialAssemblyTests {
    @Test func dragStopsAtVolumeEdgesAndCanMoveAgainAfterRelease() {
        let model = SpatialAssembly()
        let volume = BoundingBox(min: [-0.4, -0.35, -0.3], max: [0.4, 0.35, 0.3])
        func render() {
            model.update(project: .example, state: .init(), mode: .move, separation: 0,
                         showLid: false, selection: nil, isolatedID: "base", volume: volume)
        }
        render()
        let root = model.root
        #expect(root.components[ManipulationComponent.self]?.dynamics.inertia == .zero)
        // Rotate the 102 × 3 × 64 mm base about Y so depth becomes width.
        root.orientation = simd_quatf(angle: .pi / 2, axis: [0, 1, 0])
        root.scale = .init(repeating: 4)
        let limit = volume.max - Point3(0.128, 0.006, 0.204)
        root.position = [2, -3, 4]
        model.constrainPosition()
        let drop = root.transform
        #expect(simd_distance(root.position, [limit.x, -limit.y, limit.z]) < 0.00001)
        model.constrainPosition()
        render()
        #expect(root.transform == drop)
        #expect(root.components.has(InputTargetComponent.self))
        root.position = [-2, 3, -4]
        model.constrainPosition()
        #expect(simd_distance(root.position, -drop.translation) < 0.00001)
        let interior: Point3 = [0.05, 0.01, -0.03]
        root.position = interior
        model.constrainPosition()
        #expect(root.position == interior)
    }

    @Test func resizingVolumeRechecksPlacementWithoutChangingZoom() {
        let model = SpatialAssembly()
        func render(_ volume: BoundingBox) {
            model.update(project: .example, state: .init(), mode: .move, separation: 0,
                         showLid: false, selection: nil, isolatedID: nil, volume: volume)
        }
        render(BoundingBox(min: [-1, -1, -1], max: [1, 1, 1]))
        render(BoundingBox(min: [-1, -1, 0], max: [1, 1, 2]))
        #expect(model.root.position == .zero)
        model.root.position = [0.5, 0.5, 0.5]
        model.constrainPosition()
        #expect(model.root.position == [0.5, 0.5, 0.5])
        let scale = model.root.scale
        let small = BoundingBox(min: [0, 0, 0], max: [0.1, 0.1, 0.1])
        render(small)
        #expect(model.root.position == .zero)
        #expect(model.root.scale == scale)
        model.reset(actualSize: true)
        #expect(model.root.position == .zero)
        #expect(model.root.scale == Point3(repeating: 1))
    }

    @Test func fitsBeforeActivationAndSwitchesTargetsWithoutLosingPose() throws {
        let model = SpatialAssembly()
        func update(_ mode: SpatialAssembly.Mode, isolated: String? = nil) {
            model.update(project: .example, state: .init(), mode: mode, separation: 0,
                         showLid: false, selection: nil, isolatedID: isolated)
        }
        update(.move)
        let root = model.root
        let button = try #require(root.findEntity(named: "button"))
        let wire = try #require(root.findEntity(named: "signal"))
        #expect(root.scale.x > 4)
        #expect(root.components[ManipulationComponent.self]?.releaseBehavior == .stay)
        #expect(root.components.has(CollisionComponent.self))
        #expect(!button.components.has(InputTargetComponent.self))
        root.position = [0.05, 0.03, -0.01]
        let pose = root.transform
        update(.operate)
        #expect(root.transform == pose)
        #expect(!root.components.has(ManipulationComponent.self))
        #expect(!root.components.has(CollisionComponent.self))
        #expect(button.components.has(InputTargetComponent.self))
        #expect(!wire.components.has(InputTargetComponent.self))
        update(.inspect)
        #expect(wire.components.has(InputTargetComponent.self))
        #expect(wire.components[CollisionComponent.self]?.shapes.count == 48)
        update(.move, isolated: "button")
        #expect(button.isEnabled)
        #expect(!wire.isEnabled)
        #expect(root.scale.x > pose.scale.x)
        model.reset(actualSize: true)
        #expect(root.scale == Point3(repeating: 1))
        #expect(root.position == .zero)
    }

    @Test func operatingAPanelPreservesTargetsAndUpdatesOutputInPlace() throws {
        var project = HardwareProject.example
        project.product = ProductDesign()
        project.product?.connections = [.init(key: "confirm", output: "screen", text: "OK")]
        var simulator = PicoSimulator()
        try simulator.apply(project)
        let model = SpatialAssembly()
        func render() {
            model.update(project: project, state: simulator.state, mode: .operate, separation: 0,
                         showLid: false, selection: nil, isolatedID: nil)
        }
        render()
        let key = try #require(model.root.findEntity(named: "cap_confirm"))
        let display = try #require(model.root.findEntity(named: "module_screen"))
        #expect(key.components.has(InputTargetComponent.self))
        #expect(!display.components.has(InputTargetComponent.self))
        let initial = key.position
        for (index, down) in [true, false].enumerated() {
            simulator.handle(ControlEvent(deviceID: "vision", controlID: key.name, pressed: down,
                                          projectRevision: simulator.projectRevision, inputSequence: UInt64(index + 1)))
            render()
            #expect((display.findEntity(named: "OK") != nil) == down)
            #expect((key.position.y < initial.y) == down)
            #expect(model.root.findEntity(named: key.name) === key)
        }
    }
}
#endif
