import Foundation
import ModelIO
import simd
import VibeHardwareCore

private extension ProductPart {
    var exportLayer: String { printable ? "Printed" : "Purchased" }
}

/// A primitive in model-local millimetres. Cylinders run along Y.
public struct ModelShape: Sendable {
    public let kind: String
    public let size: Point3
    public let center: Point3
    public let color: UInt32

    public init(kind: String, size: Point3, center: Point3, color: UInt32) {
        self.kind = kind
        self.size = size
        self.center = center
        self.color = color
    }

    fileprivate func unitMesh() throws -> HardwareMesh {
        guard (0..<3).allSatisfy({ (0.01...500).contains(size[$0]) && abs(center[$0]) <= 500 }),
              color <= 0xFFFFFF else {
            throw ProjectIssue("Use shape sizes of 0.01–500 mm, centers within ±500 mm and RGB colors.")
        }
        switch kind {
        case "box": return .box(Point3(repeating: 1))
        case "cylinder": return .cylinder(radius: 0.5, height: 1, sides: 32)
        case "sphere":
            let hemisphere = HardwareMesh.dome(radius: 0.5)
            var sphere = hemisphere
            sphere.append(hemisphere, rotating: simd_quatf(ix: 1, iy: 0, iz: 0, r: 0))
            return sphere
        default: throw ProjectIssue("Use box, sphere or cylinder for each shape.")
        }
    }
}

/// Writes an unanimated assembly. Component transforms remain editable and
/// every wire uses the same sampled path as the viewport.
public enum USDZ {
    /// Produce the actual portable USDZ file in memory so a proposed edit
    /// never needs permission to read or write arbitrary agent-supplied paths.
    public static func generate(name: String, shapes: [ModelShape]) throws -> Data {
        guard !name.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty,
              name.utf8.count <= 128, (1...64).contains(shapes.count) else {
            throw ProjectIssue("Name the model and include 1–64 shapes.")
        }
        var writer = AssemblyWriter()
        let contents = try writer.encode(name: name, shapes: shapes)
        return try ZIPArchive.encode([("Model.usda", contents)])
    }

    static func layers(in project: HardwareProject) -> Set<String> {
        if let product = project.product { return Set(product.parts.map(\.exportLayer)) }
        return Set(project.components.map(\.assembly.layer) + project.wires.map(\.assembly.layer))
    }

    public static func write(_ project: HardwareProject, to url: URL, layer: String? = nil) throws {
        try project.validate()
        var writer = AssemblyWriter()
        let contents = try writer.encode(project, layer: layer)
        try ZIPArchive.write([("Assembly.usda", contents)] + writer.assets, to: url)
    }
}

struct AssemblyWriter {
    private(set) var assets: [(String, Data)] = []
    private var materials: [String: String] = [:]
    private var text = """
    #usda 1.0
    (
        defaultPrim = "Assembly"
        metersPerUnit = 1
        upAxis = "Y"
    )

    def Xform "Assembly"
    {

    """

    mutating func encode(name: String, shapes: [ModelShape]) throws -> Data {
        // Only an identifier derived from the filename can enter the USDA source.
        let id = String(name.map { $0.isASCII && ($0.isLetter || $0.isNumber) ? $0 : "_" })
        try beginPart("Model_" + id, at: .zero, rotation: 0)
        for (index, shape) in shapes.enumerated() {
            let primitive = try shape.unitMesh()
            text += """
            def Xform "Shape\(index)" {
                double3 xformOp:translate = \(vector(shape.center / 1_000))
                float3 xformOp:scale = \(vector(shape.size))
                uniform token[] xformOpOrder = ["xformOp:translate", "xformOp:scale"]

            """
            try mesh(primitive, named: shape.kind, color: shape.color, finish: .satin)
            text += "}\n"
        }
        text += "}\n"
        return finishAssembly()
    }

    mutating func encode(_ project: HardwareProject, layer: String?) throws -> Data {
        let layers = USDZ.layers(in: project)
        if let layer, !layers.contains(layer) { throw ProjectIssue("Unknown assembly layer \(layer).") }
        for group in layers.sorted() where layer == nil || layer == group {
            guard group != "Materials", validIdentifier(group) else {
                throw ProjectIssue("Invalid assembly layer name \(group).")
            }
            text += "def Xform \"\(group)\" {\n"
            if let product = project.product {
                for part in product.parts where part.exportLayer == group {
                    try writePart(part.id, model: project.models?[part.id], size: part.size,
                                  surfaces: part.surfaces, position: part.position)
                }
            } else {
                for part in project.components where part.assembly.layer == group {
                    try writePart(part.id, model: project.models?[part.id], size: part.size,
                                  surfaces: PartGeometry.component(id: part.id, size: part.size),
                                  position: part.position, rotation: part.rotation)
                }
                for wire in project.wires where wire.assembly.layer == group {
                    try beginPart(wire.id, at: .zero, rotation: 0)
                    let tube = HardwareMesh.tube(path: wire.points(in: project), radius: Wire.radiusMM)
                    try mesh(tube, named: "route", color: wire.color, finish: .satin)
                    text += "}\n"
                }
            }
            text += "}\n"
        }

        return finishAssembly()
    }

    private mutating func finishAssembly() -> Data {
        text += "def Scope \"Materials\" {\n"
        for key in materials.keys.sorted() { text += materials[key, default: ""] }
        text += "}\n}\n"
        return Data(text.utf8)
    }

    private func validIdentifier(_ name: String) -> Bool {
        guard let first = name.first, !first.isNumber else { return false }
        return name.allSatisfy { $0.isASCII && ($0.isLetter || $0.isNumber || $0 == "_") }
    }

    private mutating func writePart(_ id: String, model: USDZModel?, size: Point3,
                                    surfaces: @autoclosure () -> [PartGeometry],
                                    position: Point3, rotation: Float = 0) throws {
        try beginPart(id, at: position, rotation: rotation)
        if let model {
            try embed(model, for: id, size: size)
        } else {
            for (index, surface) in surfaces().enumerated() {
                try mesh(surface.mesh, named: "\(surface.role)\(index)", color: surface.color, finish: surface.finish)
            }
        }
        text += "}\n"
    }

    /// MDLAsset.boundingBox can apply parent translations before child scales.
    /// Transform each mesh's local bounds into stage space in hierarchy order.
    private func sceneBounds(_ asset: MDLAsset) -> MDLAxisAlignedBoundingBox {
        var lower = Point3(repeating: .infinity), upper = -lower
        for case let mesh as MDLMesh in asset.childObjects(of: MDLMesh.self) {
            let bounds = mesh.boundingBox
            let world = MDLTransform.globalTransform(with: mesh, atTime: 0)
            for x in [bounds.minBounds.x, bounds.maxBounds.x] {
                for y in [bounds.minBounds.y, bounds.maxBounds.y] {
                    for z in [bounds.minBounds.z, bounds.maxBounds.z] {
                        let p = world * SIMD4<Float>(x, y, z, 1)
                        let corner = Point3(p.x, p.y, p.z)
                        lower = simd_min(lower, corner)
                        upper = simd_max(upper, corner)
                    }
                }
            }
        }
        if lower.x > upper.x { return asset.boundingBox }
        return MDLAxisAlignedBoundingBox(maxBounds: upper, minBounds: lower)
    }

    /// Reference complete nested USDZ packages, preserving textures and material
    /// bindings. Model I/O reports stage units, so fitting also converts to metres.
    private mutating func embed(_ model: USDZModel, for id: String, size: Point3) throws {
        let path = "models/\(id).usdz"
        try model.withFile { url in
            let asset = MDLAsset(url: url)
            let bounds = sceneBounds(asset)
            let center = (bounds.maxBounds + bounds.minBounds) / 2
            let span = bounds.maxBounds - bounds.minBounds
            let zUp = asset.upAxis.z > 0.5
            let extent = zUp ? Point3(span.x, span.z, span.y) : span
            let scale = (size / 1_000 / extent).min() * model.scale
            guard asset.count > 0, scale.isFinite, scale > 0,
                  (0..<3).allSatisfy({ extent[$0] >= 0 && extent[$0].isFinite && center[$0].isFinite }) else {
                throw ProjectIssue("Could not measure \(model.name) for the assembly.")
            }
            text += """
            def Xform "Appearance" {
                double3 xformOp:translate = \(vector(model.offset / 1_000))
                float3 xformOp:rotateXYZ = \(vector(model.rotationDegrees))
                float3 xformOp:scale = \(vector(Point3(repeating: scale)))
                float xformOp:rotateX:up = \(zUp ? -90 : 0)
                double3 xformOp:translate:center = \(vector(-center))
                uniform token[] xformOpOrder = ["xformOp:translate", "xformOp:rotateXYZ", "xformOp:scale", "xformOp:rotateX:up", "xformOp:translate:center"]

            """
            // Explicit root references also work when no defaultPrim was authored.
            for index in 0..<asset.count {
                let root = asset.object(at: index).name
                guard !root.isEmpty, root.allSatisfy({ $0.isLetter || $0.isNumber || $0 == "_" }) else {
                    throw ProjectIssue("Unsupported USD root name in \(model.name).")
                }
                text += "def \"Model\(index)\" (prepend references = @\(path)@</\(root)>) {}\n"
            }
            text += "}\n"
        }
        assets.append((path, model.data))
    }

    private mutating func beginPart(_ id: String, at position: Point3, rotation: Float) throws {
        guard validIdentifier(id) else { throw ProjectIssue("Invalid component identifier \(id).") }
        text += """
        def Xform "\(id)" {
            double3 xformOp:translate = \(vector(position / 1_000))
            float xformOp:rotateY = \(rotation * 180 / .pi)
            uniform token[] xformOpOrder = ["xformOp:translate", "xformOp:rotateY"]

        """
    }

    private func vector(_ v: Point3) -> String { "(\(v.x),\(v.y),\(v.z))" }

    private mutating func mesh(_ data: HardwareMesh, named name: String, color: UInt32,
                               finish: PartGeometry.Finish) throws {
        let points = data.positionsInMetres
        guard !points.isEmpty, !data.indices.isEmpty else { throw ProjectIssue("Empty mesh \(name).") }
        let appearance = material(color, finish)
        let counts = Array(repeating: "3", count: data.indices.count / 3)
        text += """
        def Mesh "\(name)" (
            prepend apiSchemas = ["MaterialBindingAPI"]
        ) {
            rel material:binding = </Assembly/Materials/\(appearance)>
            uniform token subdivisionScheme = "none"
            bool doubleSided = \(finish == .glass)
            int[] faceVertexCounts = [\(counts.joined(separator: ","))]
            int[] faceVertexIndices = [\(data.indices.map(String.init).joined(separator: ","))]
            point3f[] points = [\(points.map(vector).joined(separator: ","))]
            normal3f[] normals = [\(data.normals.map(vector).joined(separator: ","))] (
                interpolation = "vertex"
            )
        }

        """
    }

    private mutating func material(_ rgb: UInt32, _ finish: PartGeometry.Finish) -> String {
        let key = "M\(String(rgb, radix: 16))_\(finish.rawValue)"
        if materials[key] == nil {
            // USD Preview Surface uses linear light, while the part recipes use sRGB.
            func linear(_ shift: Int) -> Float {
                let value = Float((rgb >> shift) & 0xff) / 255
                return value <= 0.04045 ? value / 12.92 : pow((value + 0.055) / 1.055, 2.4)
            }
            let color = Point3(linear(16), linear(8), linear(0))
            materials[key] = """
            def Material "\(key)" {
                token outputs:surface.connect = </Assembly/Materials/\(key)/Surface.outputs:surface>
                def Shader "Surface" {
                    uniform token info:id = "UsdPreviewSurface"
                    color3f inputs:diffuseColor = \(vector(color))
                    float inputs:metallic = \(finish.metallic)
                    float inputs:opacity = \(finish.opacity)
                    float inputs:roughness = \(finish.roughness)
                    token outputs:surface
                }
            }

            """
        }
        return key
    }
}
