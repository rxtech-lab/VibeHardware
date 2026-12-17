import Foundation
import RealityKit
import VibeHardwareCore

/// Keep the component and its electrical pins in design coordinates. The imported
/// hierarchy lives under a separate, centered transform so we preserve its own
/// root transform, nested pivots, materials and textures.
@MainActor
struct ModelPlacement {
    let entity: Entity
    let size: Point3
    let offset: Point3
    let rotation: simd_quatf

    init(model: USDZModel, fitting target: Point3) throws {
        let source = try Self.source(model)
        let bounds = source.visualBounds(relativeTo: source)
        let scale = (target / (bounds.extents * 1_000)).min() * model.scale
        guard scale.isFinite, scale > 0 else {
            throw ProjectIssue("Could not fit \(model.name) to this component.")
        }
        size = bounds.extents * (scale * 1_000)
        offset = model.offset
        let angles = model.rotationDegrees * (.pi / 180)
        rotation = simd_quatf(angle: angles.z, axis: [0,0,1])
            * simd_quatf(angle: angles.y, axis: [0,1,0])
            * simd_quatf(angle: angles.x, axis: [1,0,0])
        entity = source.clone(recursive: true)
        entity.scale = Point3(repeating: scale)
        entity.position = -bounds.center * scale
    }

    // A user's import preview, editor and assembly view share decoded meshes.
    // Replacing a file under the same name must still invalidate the model.
    private static let cache: NSCache<NSData, Entity> = {
        let cache = NSCache<NSData, Entity>()
        cache.countLimit = 16
        cache.totalCostLimit = 32 * 1_024 * 1_024
        return cache
    }()

    static func source(_ model: USDZModel) throws -> Entity {
        try model.validate()
        let key = model.data as NSData
        if let cached = cache.object(forKey: key) { return cached }
        let source = Entity()
        source.name = "USDZ"
        do {
            source.addChild(try model.withFile { try Entity.load(contentsOf: $0) })
        } catch {
            throw ProjectIssue("RealityKit couldn’t load \(model.name). Choose a USDZ file with a visible mesh.")
        }
        let bounds = source.visualBounds(relativeTo: source)
        let size = bounds.extents * 1_000
        guard (0..<3).allSatisfy({ bounds.center[$0].isFinite && size[$0].isFinite && size[$0] >= 0 }),
              size.max() > 0 else {
            throw ProjectIssue("No measurable geometry found in \(model.name).")
        }
        cache.setObject(source, forKey: key, cost: model.data.count)
        return source
    }
}

extension CircuitScene {
    public static func validateModel(_ model: USDZModel) throws {
        _ = try ModelPlacement.source(model)
    }

    /// Unscaled imported dimensions in millimetres, before fitting to a part.
    public static func modelSize(_ model: USDZModel) throws -> Point3 {
        let source = try ModelPlacement.source(model)
        return source.visualBounds(relativeTo: source).extents * 1_000
    }
}
