import Foundation
import ModelIO
import simd

// Usage: swift Experiments/ModelIORoundTrip.swift <output.usdz>
guard CommandLine.arguments.count == 2 else {
    print("Supply an output URL ending in .usdz.")
    exit(2)
}
let url = URL(fileURLWithPath: CommandLine.arguments[1])
let asset = MDLAsset()
let root = MDLObject()
root.name = "Assembly"
asset.add(root)
typealias V = SIMD3<Float>
let samples: [(String, String, V, V)] = [
    ("Enclosure", "Base", [102, 3, 64], [0.1, 0.2, 0.3]),
    ("Controller", "Pico", [51, 1.6, 21], [0.0, 0.5, 0.1]),
    ("Electronics", "LED", [5, 12, 5], [0.8, 0.1, 0.1])
]
for (layerName, name, size, color) in samples {
    let layer = MDLObject()
    layer.name = layerName
    root.addChild(layer)
    let mesh = MDLMesh(boxWithExtent: size / 1_000, segments: [1, 1, 1], inwardNormals: false,
                       geometryType: .triangles, allocator: nil)
    mesh.name = name
    let material = MDLMaterial(name: name + "Finish", scatteringFunction: MDLPhysicallyPlausibleScatteringFunction())
    material.setProperty(MDLMaterialProperty(name: "baseColor", semantic: .baseColor, float3: color))
    (mesh.submeshes?.firstObject as? MDLSubmesh)?.material = material
    layer.addChild(mesh)
}

print("USDZ support — import \(MDLAsset.canImportFileExtension("usdz")), export \(MDLAsset.canExportFileExtension("usdz"))")
do {
    try asset.export(to: url)
} catch {
    print("Export failed. \(error as NSError)")
    exit(1)
}

let imported = MDLAsset(url: url)
var passed = true
for (layer, name, size, color) in samples {
    let path = "/Assembly/\(layer)/\(name)"
    guard let mesh = imported.object(atPath: path) as? MDLMesh,
          let submesh = mesh.submeshes?.firstObject as? MDLSubmesh,
          let property = submesh.material?.property(with: .baseColor) else {
        print("Missing path or material at \(path)")
        passed = false
        continue
    }
    let bounds = mesh.boundingBox
    let dimensions = (bounds.maxBounds - bounds.minBounds) * 1_000
    let measured = property.float3Value
    print(path, "mm", dimensions, "RGB", measured)
    passed = passed && simd_distance(dimensions, size) < 0.01 && simd_distance(color, measured) < 0.001
}
exit(passed ? 0 : 1)
