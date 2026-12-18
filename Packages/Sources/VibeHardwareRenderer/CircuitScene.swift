import RealityKit
import VibeHardwareCore

#if os(macOS)
import AppKit
typealias PlatformColor = NSColor
#else
import UIKit
typealias PlatformColor = UIColor
#endif

extension PlatformColor {
    convenience init(rgb: UInt32) {
        self.init(red: CGFloat(rgb >> 16) / 255, green: CGFloat((rgb >> 8) & 255) / 255,
                  blue: CGFloat(rgb & 255) / 255, alpha: 1)
    }
}

extension HardwareMesh {
    @MainActor func resource(named name: String) throws -> MeshResource {
        var descriptor = MeshDescriptor(name: name)
        descriptor.positions = .init(positionsInMetres)
        descriptor.normals = .init(normals)
        descriptor.primitives = .triangles(indices)
        return try MeshResource.generate(from: [descriptor])
    }
}

/// Same graph for a desktop camera or a tracked AR anchor. No device placement
/// is stored in the project and no simulation event replaces a part entity.
@MainActor
public final class CircuitScene {
    public let root = Entity()
    private(set) var components: [String: Entity] = [:]
    private(set) var wires: [String: ModelEntity] = [:]
    private var paths: [String: [Point3]] = [:]
    private(set) var sizes: [String: Point3] = [:]
    private var wireColors: [String: UInt32] = [:]
    private var surfaces: [String: [(ModelEntity, PartGeometry)]] = [:]
    private var placements: [String: ModelPlacement] = [:]
    private var legends: [String: ModelEntity] = [:]
    private var lights: [String: PointLight] = [:]
    private var lit: Set<String> = []
    private var brackets: [String: ModelEntity] = [:]
    private let terminals = [ModelEntity(), ModelEntity()]
    private var project: HardwareProject?
    private var productParts: [ProductPart] = []
    private(set) var framingBounds: (min: Point3, max: Point3)?
    private var visiblePartIDs: Set<String>?
    private var previousSeparation: Float?
    private var selection: String?

    public init() {
        root.name = "Circuit"
        for terminal in terminals {
            terminal.model = ModelComponent(mesh: .generateSphere(radius: 0.0014),
                                            materials: [UnlitMaterial(color: PlatformColor(rgb: 0x23CFFF))])
            terminal.isEnabled = false
            root.addChild(terminal)
        }
    }

    public func update(project: HardwareProject, state: HardwareState, selection: String?,
                       separation: Float, showLid: Bool, visiblePartIDs: Set<String>? = nil) {
        let productChanged = self.project?.product != project.product
        let modelsChanged = self.project?.models != project.models
        let filterChanged = self.visiblePartIDs != visiblePartIDs
        let changed = self.project != project || previousSeparation != separation || filterChanged
        let selectedChanged = self.selection != selection
        defer {
            self.project = project
            self.selection = selection
            self.visiblePartIDs = visiblePartIDs
            previousSeparation = separation
        }
        if productChanged {
            for id in components.keys { remove(id) }
            for entity in wires.values { entity.removeFromParent() }
            wires.removeAll()
            paths.removeAll()
            wireColors.removeAll()
            for terminal in terminals { terminal.isEnabled = false }
            productParts = project.product?.parts ?? []
        }
        if let product = project.product {
            for part in productParts {
                let id = part.id
                if productChanged || (modelsChanged && self.project?.models?[id] != project.models?[id]) {
                    install(part, model: project.models?[id])
                }
                components[id]?.isEnabled = visiblePartIDs?.contains(id) ?? true
                brackets[id]?.isEnabled = id == selection
                if changed || id.hasPrefix("cap_") {
                    position(id, at: part.position + part.offset * min(1, max(0, separation)),
                             depressed: state.pressed.contains(id))
                }
            }
            if changed { updateBounds() }
            for feature in product.features {
                let id = "module_" + feature.id
                switch feature.kind {
                case .led:
                    illuminate(id, color: feature.color, enabled: state.isLit(id))
                case .display:
                    setLegend(state.text(for: id) ?? feature.label, color: feature.color, on: id)
                default: break
                }
            }
            return
        }

        if changed {
            let keep = Set(project.components.map(\.id))
            for id in components.keys where !keep.contains(id) { remove(id) }
            let keepWires = Set(project.wires.map(\.id))
            for id in wires.keys where !keepWires.contains(id) {
                wires.removeValue(forKey: id)?.removeFromParent()
                paths[id] = nil
                wireColors[id] = nil
            }
            for part in project.components {
                let id = part.id
                if components[id] == nil || self.project?.component(id)?.size != part.size ||
                    (modelsChanged && self.project?.models?[id] != project.models?[id]) {
                    install(part, model: project.models?[id])
                }
                position(id, at: part.center(separation: separation), rotation: part.rotation)
                components[id]?.isEnabled = visiblePartIDs?.contains(id) ?? true
            }
            for wire in project.wires {
                updateWire(wire, points: wire.points(in: project, separation: separation))
                wires[wire.id]?.isEnabled = visiblePartIDs?.contains(wire.id) ?? true
            }
        }
        let lidVisible = visiblePartIDs?.contains("lid") ?? showLid
        let lidChanged = components["lid"]?.isEnabled != lidVisible
        components["lid"]?.isEnabled = lidVisible
        if changed || lidChanged {
            // The fixed starter camera only fits the original parts and wire routes.
            let starter = HardwareProject.example
            if placements.isEmpty && visiblePartIDs == nil &&
                project.components == starter.components && project.wires == starter.wires {
                framingBounds = nil
            } else {
                updateBounds()
            }
        }
        if let button = project.component("button") {
            let down = state.pressed.contains(button.id)
            if placements[button.id] != nil {
                position(button.id, at: button.center(separation: separation), rotation: button.rotation, depressed: down)
            }
            for (entity, part) in surfaces[button.id] ?? [] where part.role == .buttonCap {
                entity.position.y = down ? -0.0018 : 0
            }
        }
        illuminate("led", color: 0xFF0501, enabled: state.ledOn)
        setLegend(state.displayText, color: state.displayOn ? 0x59FFD1 : 0x9CAEBF, on: "display")
        if changed || selectedChanged {
            for (id, marker) in brackets { marker.isEnabled = id == selection }
            let path = selection.flatMap { paths[$0] }
            for (terminal, end) in zip(terminals, [path?.first, path?.last]) {
                terminal.isEnabled = end != nil
                if let end { terminal.position = end / 1_000 }
            }
            for wire in project.wires {
                wires[wire.id]?.model?.materials = [Self.material(wire.color, selected: selection == wire.id)]
            }
        }
    }

    private func position(_ id: String, at centre: Point3, rotation: Float = 0, depressed: Bool = false) {
        guard let entity = components[id] else { return }
        let yaw = simd_quatf(angle: rotation, axis: [0,1,0])
        let travel = Point3(0, depressed ? -1.8 : 0, 0)
        let imported = placements[id]
        entity.position = (centre + travel + yaw.act(imported?.offset ?? .zero)) / 1_000
        entity.orientation = imported.map { yaw * $0.rotation } ?? yaw
    }

    private static func rotatedSize(_ size: Point3, by rotation: simd_quatf) -> Point3 {
        let axes = simd_float3x3(rotation)
        return simd_abs(axes[0]) * size.x + simd_abs(axes[1]) * size.y + simd_abs(axes[2]) * size.z
    }

    /// Frame each visible model's fitted, rotated bounds, including any offsets
    /// outside the original enclosure. Selection brackets do not affect the camera.
    private func updateBounds() {
        framingBounds = assemblyBounds()
    }

    func assemblyBounds() -> (min: Point3, max: Point3)? {
        var low = Point3(repeating: .infinity), high = -low
        for (id, entity) in components where entity.isEnabled {
            guard let size = sizes[id] else { continue }
            let extent = Self.rotatedSize(size, by: entity.orientation) / 2_000
            low = simd_min(low, entity.position - extent)
            high = simd_max(high, entity.position + extent)
        }
        let radius = Point3(repeating: Wire.radiusMM / 1_000)
        for (id, path) in paths where wires[id]?.isEnabled == true {
            for point in path {
                low = simd_min(low, point / 1_000 - radius)
                high = simd_max(high, point / 1_000 + radius)
            }
        }
        return low.y.isFinite ? (low, high) : nil
    }

    private func remove(_ id: String) {
        components.removeValue(forKey: id)?.removeFromParent()
        sizes[id] = nil
        surfaces[id] = nil
        placements[id] = nil
        legends[id] = nil
        lights[id] = nil
        lit.remove(id)
        brackets[id] = nil
    }

    private func install(_ part: ProductPart, model: USDZModel?) {
        _ = install(id: part.id, size: part.size, model: model, geometry: part.surfaces)
        if let legend = part.legend {
            setLegend(legend, color: part.legendColor, on: part.id)
        }
    }

    private func install(_ part: VibeHardwareCore.Component, model: USDZModel?) {
        let entity = install(id: part.id, size: part.size, model: model,
                             geometry: PartGeometry.component(id: part.id, size: part.size))
        if part.id == "pico" && placements[part.id] == nil {
            mark("RP2040", at: [0,2.03,0], width: 5.4, on: entity)
            mark("PICO", at: [9,0.87,2.66], width: 5.8, on: entity)
            mark("BOOTSEL", at: [-15.5,0.87,2.84], width: 6.2, on: entity)
        }
    }

    private func install(id: String, size: Point3, model: USDZModel?, geometry: @autoclosure () -> [PartGeometry]) -> Entity {
        remove(id)
        let entity = Entity()
        entity.name = id
        root.addChild(entity)
        components[id] = entity
        if let model, let placement = try? ModelPlacement(model: model, fitting: size) {
            placements[id] = placement
            entity.addChild(placement.entity)
        } else {
            for surface in geometry() {
                guard let mesh = try? surface.mesh.resource(named: id) else { continue }
                let material = Self.material(surface.color, finish: surface.finish)
                let model = ModelEntity(mesh: mesh, materials: [material])
                model.name = String(describing: surface.role)
                surfaces[id, default: []].append((model, surface))
                entity.addChild(model)
            }
        }
        let visibleSize = placements[id]?.size ?? size
        sizes[id] = visibleSize
        if let marker = selectionMarker(for: visibleSize) {
            brackets[id] = marker
            entity.addChild(marker)
        }
        return entity
    }

    private func illuminate(_ id: String, color: UInt32, enabled: Bool) {
        guard let entity = components[id], enabled != lit.contains(id) else { return }
        if enabled { lit.insert(id) } else { lit.remove(id) }
        for (model, part) in surfaces[id] ?? [] where part.role == .lens {
            model.model?.materials = [Self.material(part.color, finish: part.finish, emission: enabled ? color : nil)]
        }
        // Add spill for the Pico LED and for imported models without a named lens.
        if lights[id] == nil && (id == "led" || placements[id] != nil) {
            let glow = PointLight()
            glow.name = "LED spill"
            glow.light.color = PlatformColor(rgb: color)
            glow.light.attenuationRadius = 0.019
            glow.light.intensity = 22
            glow.position = [0, (sizes[id]?.y ?? 6) / 2_000, 0]
            entity.addChild(glow)
            lights[id] = glow
        }
        lights[id]?.isEnabled = enabled
    }

    private func setLegend(_ label: String, color: UInt32, on id: String) {
        guard let entity = components[id], var size = sizes[id] else { return }
        let text = label.trimmingCharacters(in: .whitespacesAndNewlines)
        guard text != legends[id]?.name else { return }
        legends.removeValue(forKey: id)?.removeFromParent()
        guard !text.isEmpty else { return }
        // The USDZ may be turned on its side to fit. Keep text on top of the
        // rotated model, aligned with the component's own orientation.
        let rotation = placements[id]?.rotation
        if let rotation { size = Self.rotatedSize(size, by: rotation) }
        guard let legend = mark(text, at: [0, size.y / 2 + 0.05, 0], width: size.x * 0.72,
                                height: size.z * 0.28, color: color, on: entity) else { return }
        if let rotation {
            legend.position = rotation.inverse.act(legend.position)
            legend.orientation = rotation.inverse * legend.orientation
        }
        legends[id] = legend
    }

    /// Four short corner marks, leaving the selected part's actual finish visible.
    private func selectionMarker(for size: Point3) -> ModelEntity? {
        var corners = HardwareMesh()
        let length = min(3.4, min(size.x, size.z) * 0.29 + 0.6)
        for x: Float in [-1,1] {
            for z: Float in [-1,1] {
                let p = Point3(x * (size.x/2 + 0.65), size.y/2 + 0.35, z * (size.z/2 + 0.65))
                corners.append(.box([length,0.38,0.38]), at: p - [x*length/2,0,0])
                corners.append(.box([0.38,0.38,length]), at: p - [0,0,z*length/2])
            }
        }
        guard let mesh = try? corners.resource(named: "Selection") else { return nil }
        return ModelEntity(mesh: mesh, materials: [UnlitMaterial(color: PlatformColor(rgb: 0x0079FF))])
    }

    @discardableResult
    private func mark(_ text: String, at centre: Point3, width: Float, height: Float = .infinity,
                      color: UInt32 = 0xEAF4EA, on entity: Entity) -> ModelEntity? {
        let mesh = MeshResource.generateText(text, extrusionDepth: 0.1, font: .boldSystemFont(ofSize: 12))
        let extents = mesh.bounds.extents
        guard extents.x > 0, extents.y > 0 else { return nil }
        let mark = ModelEntity(mesh: mesh, materials: [Self.material(color)])
        let scale = min(width / extents.x, height / extents.y) / 1_000
        mark.scale = Point3(repeating: scale)
        mark.orientation = simd_quatf(angle: -.pi / 2, axis: [1,0,0])
        mark.position = centre / 1_000 - mark.orientation.act(mesh.bounds.center * scale)
        mark.name = text
        entity.addChild(mark)
        return mark
    }

    private func updateWire(_ wire: Wire, points: [Point3]) {
        guard paths[wire.id] != points || wireColors[wire.id] != wire.color else { return }
        paths[wire.id] = points
        wireColors[wire.id] = wire.color
        guard points.count > 1,
              let mesh = try? HardwareMesh.tube(path: points, radius: Wire.radiusMM).resource(named: wire.id) else {
            wires.removeValue(forKey: wire.id)?.removeFromParent()
            return
        }
        let entity = wires[wire.id] ?? ModelEntity()
        entity.name = wire.id
        entity.model = ModelComponent(mesh: mesh, materials: [Self.material(wire.color)])
        if entity.parent == nil { root.addChild(entity) }
        wires[wire.id] = entity
    }

    private static func material(_ rgb: UInt32, finish: PartGeometry.Finish = .satin,
                                 selected: Bool = false, emission: UInt32? = nil) -> PhysicallyBasedMaterial {
        var material = PhysicallyBasedMaterial()
        material.baseColor = .init(tint: PlatformColor(rgb: rgb))
        material.roughness = .init(floatLiteral: finish.roughness)
        material.metallic = .init(floatLiteral: finish.metallic)
        if finish == .glass {
            material.blending = .transparent(opacity: .init(floatLiteral: finish.opacity))
        }
        if emission != nil || selected {
            material.emissiveColor = .init(color: PlatformColor(rgb: emission ?? 0x1681E4))
            material.emissiveIntensity = emission != nil ? 1.9 : 0.32
        } else {
            material.emissiveColor = .init(color: .black)
            material.emissiveIntensity = 0
        }
        return material
    }

    #if !os(visionOS)
    public func controlID(at location: CGPoint, in view: ARView) -> String? {
        guard let id = pick(at: location, in: view) else { return nil }
        if project?.product != nil { return id.hasPrefix("cap_") ? id : nil }
        return id == "button" ? id : nil
    }

    public func pick(at location: CGPoint, in view: ARView) -> String? {
        guard let ray = view.ray(through: location) else { return nil }
        let origin = root.convert(position: ray.origin, from: nil) * 1_000
        let direction = simd_normalize(root.convert(direction: ray.direction, from: nil))
        let hit = pick(origin: origin, direction: direction)
        if project?.product != nil { return hit }
        // A 44 pt minimum for the button, without stealing direct hits on
        // neighbouring wires, the LED or resistor.
        if hit == nil || hit == "base" || hit == "breadboard",
           let button = components["button"], button.isEnabled,
           let centre = view.project(button.convert(position: [0,0.003,0], to: nil)),
           hypot(centre.x - location.x, centre.y - location.y) <= 22 { return "button" }
        return hit
    }

    #endif

    /// Ray in millimetres, in the assembly's local coordinate system.
    func pick(origin: Point3, direction: Point3) -> String? {
        var distance = Float.infinity
        var hit: String?
        var throughLid = false
        for (id, entity) in components where entity.isEnabled {
            guard let size = sizes[id] else { continue }
            let rotation = entity.orientation.inverse
            let p = rotation.act(origin - entity.position * 1_000)
            var d = rotation.act(direction)
            for axis in 0..<3 where abs(d[axis]) < 1e-8 { d[axis] = 1e-8 }
            let a = (-size * 0.5 - p) / d, b = (size * 0.5 - p) / d
            let near = simd_min(a,b).max(), far = simd_max(a,b).min()
            if project?.product != nil && placements[id] == nil {
                // Bounding boxes alone intercept taps through the plate windows
                // and open enclosure. Test only the meshes inside hit boxes.
                guard near <= far, far >= 0, near < distance else { continue }
                for (_, surface) in surfaces[id] ?? [] {
                    if let depth = surface.mesh.hit(from: p, direction: d, before: distance) {
                        distance = depth
                        hit = id
                    }
                }
                continue
            }
            if near <= far && near >= 0 && near < distance {
                // Prefer anything visible through the transparent cover.
                if id == "lid" { throughLid = true; continue }
                distance = near
                hit = id
            }
        }
        // Samples follow the same Bézier centreline as the rendered tube.
        for (id, points) in paths where wires[id]?.isEnabled == true {
            for p in points {
                let t = simd_dot(p - origin, direction)
                if t >= 0 && t < distance && simd_distance_squared(origin + t * direction, p) < 2.56 {
                    distance = t
                    hit = id
                }
            }
        }
        return hit ?? (throughLid ? "lid" : nil)
    }
}

private extension HardwareMesh {
    /// Möller–Trumbore intersection in part-local millimetres.
    func hit(from origin: Point3, direction: Point3, before limit: Float) -> Float? {
        var nearest = limit
        for i in stride(from: 0, to: indices.count, by: 3) {
            let a = positions[Int(indices[i])]
            let ab = positions[Int(indices[i + 1])] - a
            let ac = positions[Int(indices[i + 2])] - a
            let h = simd_cross(direction, ac)
            let determinant = simd_dot(ab, h)
            guard abs(determinant) > 1e-8 else { continue }
            let delta = origin - a
            let u = simd_dot(delta, h) / determinant
            guard u >= 0, u <= 1 else { continue }
            let q = simd_cross(delta, ab)
            let v = simd_dot(direction, q) / determinant
            guard v >= 0, u + v <= 1 else { continue }
            let depth = simd_dot(ac, q) / determinant
            if depth >= 0 { nearest = min(nearest, depth) }
        }
        return nearest < limit ? nearest : nil
    }
}
