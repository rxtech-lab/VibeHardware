#if os(visionOS)
import RealityKit
import Testing
import VibeHardwareCore
import VibeHardwareRenderer

@MainActor
struct HandheldTests {
    private func pose(_ p: Point3, pinch: Bool = false, curl: Bool = false, angle: Float = 0) -> HandPose {
        let wrist = Transform(rotation: simd_quatf(angle: angle, axis: [0,1,0]), translation: p)
        return HandPose(wrist: wrist.matrix, thumb: p + [pinch ? 0.01 : 0.065,0,0], index: p,
                        knuckle: p, middle: p + [0,0,curl ? 0.02 : 0.09], ring: p)
    }

    @Test func curledHandRequiresContactAndPreservesRigidPose() throws {
        let model = HandheldAssembly()
        model.render(project: .example, state: .init())
        let edge = try #require(model.root.findEntity(named: "base")).position(relativeTo: nil) + [0.045,0,0]
        model.update(.left, pose: pose([1,1,1]))
        model.update(.left, pose: pose([1,1,1], curl: true))
        model.update(.left, pose: pose(edge, curl: true))
        #expect(model.holder == nil)
        model.update(.left, pose: pose(edge))
        model.update(.left, pose: pose(edge, curl: true))
        #expect(model.holder == .left)
        let moved: Point3 = [0.2, 0.1, -0.4]
        model.update(.left, pose: pose(moved, curl: true, angle: 1.4))
        #expect(simd_distance(model.root.convert(position: edge, to: nil), moved) < 0.0001)
        #expect(simd_distance(model.root.scale, Point3(repeating: 1)) < 0.0001)
        let placement = model.root.transform
        model.update(.left, pose: pose(moved))
        #expect(model.holder == nil)
        #expect(model.root.transform == placement)
    }

    @Test func oppositeIndexOperatesSwitchAndTrackingLossReleases() throws {
        let model = HandheldAssembly()
        model.render(project: .example, state: .init())
        let base = try #require(model.root.findEntity(named: "base")).position(relativeTo: nil)
        let button = try #require(model.root.findEntity(named: "button")).position(relativeTo: nil)
        model.update(.right, pose: pose(base))
        model.update(.right, pose: pose(base, pinch: true))
        #expect(model.holder == .right)
        model.update(.left, pose: pose(button + [0,0.005,0]))
        #expect(model.pressed == "button")
        model.update(.left, pose: nil)
        #expect(model.pressed == nil)
        #expect(model.holder == .right)
        model.update(.left, pose: pose(button))
        model.update(.right, pose: nil)
        #expect(model.pressed == nil)
        #expect(model.holder == nil)
    }
}
#endif
