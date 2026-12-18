#if os(visionOS)
import RealityKit
import VibeHardwareCore

/// The same assembly moves between the window and the mixed immersive space.
/// Firmware updates only touch the circuit underneath it.
@MainActor
public final class SpatialAssembly {
    public enum Mode: String, CaseIterable {
        case move = "Move"
        case operate = "Try It"
        case inspect = "Parts"
    }

    public let windowRoot = Entity()
    public let root = Entity()
    private var windowPose: Transform?
    private let scene = CircuitScene()
    private var previous: HardwareProject?
    private var lastMode: Mode?
    private var lastSeparation: Float?
    private var isolated: String?
    private var lid = false
    private var fittedScale: Float = 1
    private var volumeSize: Point3?
    private var localBounds = BoundingBox.empty

    public init() {
        windowRoot.addChild(root)
        root.addChild(scene.root)
    }

    public func enterRoom(_ room: Entity, at pose: Transform) {
        guard windowPose == nil else { return }
        windowPose = root.transform
        room.addChild(root)
        root.transform = pose
    }

    public func returnToWindow() {
        guard let windowPose else { return }
        windowRoot.addChild(root)
        root.transform = windowPose
        self.windowPose = nil
        constrainPosition()
    }

    public func reset(actualSize: Bool = false) {
        let pose = Transform(scale: .init(repeating: actualSize ? 1 : fittedScale),
                             rotation: simd_quatf(angle: .pi / 3, axis: [1,0,0]),
                             translation: .zero)
        // A new design may arrive while the user is positioning it in the room.
        // Fit the window for their return without moving the hardware in space.
        if windowPose != nil { windowPose = pose }
        else { root.transform = pose }
    }

    /// The root is centered on the visible parts.
    /// Keep the rotated assembly inside the volume, centering any oversized axis.
    public func constrainPosition() {
        guard windowPose == nil, let volumeSize, !localBounds.isEmpty else { return }
        var pose = root.transform
        pose.translation = .zero
        let size = localBounds.transformed(by: pose.matrix).extents
        let travel = simd_max(.zero, (volumeSize - size) / 2)
        let position = simd_clamp(root.position, -travel, travel)
        if position != root.position { root.position = position }
    }

    public func update(project: HardwareProject, state: HardwareState, mode: Mode,
                       separation: Float, showLid: Bool, selection: String?, isolatedID: String?,
                       volume: BoundingBox? = nil) {
        // This RealityView fills the centered volume. During layout its converted
        // depth origin can briefly shift even when the window size hasn't changed.
        if let size = volume?.extents, size != volumeSize, size.min() > 0, size.max().isFinite {
            volumeSize = size
            constrainPosition()
        }
        scene.update(project: project, state: state, selection: selection, separation: separation,
                     showLid: showLid, visiblePartIDs: isolatedID.map { [$0] })
        let refit = previous != project || isolated != isolatedID
        let geometryChanged = refit || lastSeparation != separation || lid != showLid
        let refreshTargets = refit || lid != showLid || lastMode != mode
        guard geometryChanged || lastMode != mode else { return }
        defer {
            previous = project
            lastMode = mode
            lastSeparation = separation
            isolated = isolatedID
            lid = showLid
        }

        // On first presentation, RealityKit hasn't yet activated the volume.
        // Use design geometry so bounds also work before the first render.
        guard let bounds = scene.framingBounds ?? scene.assemblyBounds() else { return }
        let extents = bounds.max - bounds.min
        let diameter = simd_length(extents)
        guard diameter.isFinite, diameter > 0 else { return }
        scene.root.position = -(bounds.max + bounds.min) / 2
        localBounds = BoundingBox(min: -extents / 2, max: extents / 2)
        fittedScale = 0.64 / diameter
        if refit { reset() } else { constrainPosition() }

        // During an exploded-view drag, component targets move with their
        // parents. Only the changing wire paths need new shapes.
        if refreshTargets {
            root.components.remove(ManipulationComponent.self)
            clearTarget(root)
            for (id, entity) in scene.components {
                clearTarget(entity)
                let control = project.product == nil ? id == "button" : id.hasPrefix("cap_")
                guard entity.isEnabled, mode == .inspect || (mode == .operate && control),
                      let dimensions = scene.sizes[id] else { continue }
                let size = simd_max(dimensions / 1_000, Point3(repeating: control ? 0.009 : 0.002))
                target(entity, shapes: [.generateBox(size: size)])
            }
        }
        for (id, wire) in scene.wires {
            clearTarget(wire)
            guard mode == .inspect, wire.isEnabled,
                  let route = project.wires.first(where: { $0.id == id }) else { continue }
            // Follow the jumper through the layers, leaving the space beneath it pickable.
            let points = route.points(in: project, separation: separation).map { $0 / 1_000 }
            let segments = zip(points, points.dropFirst()).compactMap { a, b -> ShapeResource? in
                let length = simd_distance(a, b)
                guard length > 0.000001 else { return nil }
                let rotation = simd_quatf(from: [0,1,0], to: (b - a) / length)
                return .generateBox(size: [0.003, length + 0.001, 0.003])
                    .offsetBy(rotation: rotation, translation: (a + b) / 2)
            }
            if !segments.isEmpty { target(wire, shapes: segments) }
        }
        if mode == .move {
            let size = simd_max(extents, Point3(repeating: 0.002))
            ManipulationComponent.configureEntity(root, collisionShapes: [.generateBox(size: size)])
            root.components[ManipulationComponent.self]?.releaseBehavior = .stay
            root.components[ManipulationComponent.self]?.dynamics.inertia = .zero
        }
    }

    private func clearTarget(_ entity: Entity) {
        entity.components.remove(CollisionComponent.self)
        entity.components.remove(InputTargetComponent.self)
        entity.components.remove(HoverEffectComponent.self)
    }

    private func target(_ entity: Entity, shapes: [ShapeResource]) {
        entity.components.set(InputTargetComponent())
        entity.components.set(HoverEffectComponent())
        entity.components.set(CollisionComponent(shapes: shapes, filter: .init(group: [], mask: [])))
    }
}
#endif
