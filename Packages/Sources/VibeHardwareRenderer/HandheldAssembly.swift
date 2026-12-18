#if os(visionOS)
import RealityKit
import VibeHardwareCore

/// All positions are in the immersive space's coordinate system, in metres.
public struct HandPose {
    public enum Side { case left, right }
    let wrist: simd_float4x4
    let thumb: Point3
    let index: Point3
    let palm: Point3
    let curl: Float?

    public init(wrist: simd_float4x4, thumb: Point3, index: Point3,
                knuckle: Point3, middle: Point3?, ring: Point3?) {
        self.wrist = wrist
        self.thumb = thumb
        self.index = index
        let origin = wrist.columns.3
        palm = simd_mix(Point3(origin.x, origin.y, origin.z), knuckle, Point3(repeating: 0.65))
        if let middle, let ring {
            curl = max(simd_distance(middle, palm), simd_distance(ring, palm))
        } else { curl = nil }
    }

    var pinch: Float { simd_distance(thumb, index) }
    var midpoint: Point3 { (thumb + index) / 2 }
}

/// A single rigid grip. Only the unoccupied hand can operate a control.
@MainActor
public final class HandheldAssembly {
    public let root = Entity()
    public private(set) var holder: HandPose.Side?
    public private(set) var pressed: String?
    private let scene = CircuitScene()
    private var gripOffset = matrix_identity_float4x4
    private var pinching = false
    private var armed: Set<HandPose.Side> = []
    private var project: HardwareProject?

    public init() { root.addChild(scene.root) }

    public func render(project: HardwareProject, state: HardwareState) {
        let changed = self.project != project
        scene.update(project: project, state: state, selection: nil, separation: 0, showLid: false)
        guard changed else { return }
        self.project = project
        if let box = scene.assemblyBounds() { scene.root.position = -(box.min + box.max) / 2 }
        release()
    }

    public func release() {
        holder = nil
        pressed = nil
        armed.removeAll()
    }

    public func update(_ side: HandPose.Side, pose: HandPose?) {
        guard let pose else {
            armed.remove(side)
            if holder == side { release() } else { pressed = nil }
            return
        }
        if let holder {
            if side != holder {
                pressed = control(at: pose.index)
                return
            }
            // Separate capture and release thresholds suppress fingertip jitter.
            guard pinching ? pose.pinch < 0.043 : (pose.curl ?? .infinity) < 0.072 else {
                release()
                return
            }
            root.setTransformMatrix(pose.wrist * gripOffset, relativeTo: nil)
            return
        }

        // A closed hand moving past the model must not pick it up.
        if pose.pinch > 0.035, (pose.curl ?? .infinity) > 0.062 { armed.insert(side) }
        let pinch = pose.pinch < 0.023
        let grasp = (pose.curl ?? .infinity) < 0.048
        guard pinch || grasp, armed.remove(side) != nil else { return }
        let nearPinch = pinch && touchesPart(pose.midpoint, margin: 0.014)
        let nearPalm = grasp && touchesPart(pose.palm, margin: 0.035)
        guard nearPinch || nearPalm else { return }
        pinching = !nearPalm
        self.holder = side
        // Preserve the exact point of contact, including off-centre pickups.
        gripOffset = pose.wrist.inverse * root.transformMatrix(relativeTo: nil)
    }

    private func touchesPart(_ point: Point3, margin: Float) -> Bool {
        for (id, entity) in scene.components where entity.isEnabled {
            guard let size = scene.sizes[id] else { continue }
            let local = entity.convert(position: point, from: nil)
            let distance = simd_max(simd_abs(local) - size / 2_000, .zero)
            if simd_length(distance) <= margin { return true }
        }
        return false
    }

    private func control(at point: Point3) -> String? {
        var closest: String?
        var distance = Float.infinity
        for (id, entity) in scene.components where entity.isEnabled {
            guard project?.product == nil ? id == "button" : id.hasPrefix("cap_"),
                  let size = scene.sizes[id] else { continue }
            let local = entity.convert(position: point, from: nil)
            let half = size / 2_000
            let slack: Float = id == pressed ? 0.007 : 0.003
            guard abs(local.x) <= half.x + slack, abs(local.z) <= half.z + slack,
                  local.y >= -0.002, local.y <= half.y + slack else { continue }
            let d = simd_length(local - [0, half.y, 0])
            if d < distance { distance = d; closest = id }
        }
        return closest
    }
}
#endif
