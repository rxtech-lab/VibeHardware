import Foundation
import ModelIO
import RealityKit
import simd
import Testing
import VibeHardwareCore
@testable import VibeHardwareExport

struct ModelExportTests {
    private let box = ModelShape(kind: "box", size: [12, 2, 8], center: [4, 1, 0], color: 0xED6633)

    @Test func generatesLoadableMillimetrePrimitives() throws {
        let data = try USDZ.generate(name: "3D cap", shapes: [
            box,
            ModelShape(kind: "cylinder", size: [4, 6, 4], center: [0, 5, 0], color: 0x12FE4C),
            ModelShape(kind: "sphere", size: [4, 2, 4], center: [0, 8, 0], color: 0xA0A0A0)
        ])
        let model = USDZModel(name: "3D cap.usdz", data: data)
        try model.validate()
        try model.withFile { url in
            let asset = MDLAsset(url: url)
            let meshes = asset.childObjects(of: MDLMesh.self)
            #expect(Set(meshes.map(\.name)) == ["box", "cylinder", "sphere"])
            #expect(simd_distance(asset.boundingBox.minBounds * 1_000, [-2, 0, -4]) < 0.01)
            #expect(simd_distance(asset.boundingBox.maxBounds * 1_000, [10, 9, 4]) < 0.01)
        }
    }

    @Test func malformedShapesAreRejected() {
        let invalid: [[ModelShape]] = [
            [], Array(repeating: box, count: 65),
            [.init(kind: "capsule", size: box.size, center: .zero, color: 0)],
            [.init(kind: "cylinder", size: [1, 1, .nan], center: .zero, color: 0)],
            [.init(kind: "box", size: [1, -2, 1], center: .zero, color: 0)],
            [.init(kind: "box", size: box.size, center: [0, 501, 0], color: 0)],
            [.init(kind: "box", size: box.size, center: .zero, color: 0xFFFFFFFF)]
        ]
        for shapes in invalid {
            #expect(throws: ProjectIssue.self) { try USDZ.generate(name: "Test", shapes: shapes) }
        }
    }

    @Test func embeddedPackagesRequireMatchingStoredMembers() throws {
        let root = Data("#usda 1.0\n".utf8)
        let archive = try ZIPArchive.encode([("Model.usda", root), ("maps/color.png", Data([42]))])
        let model = USDZModel(name: "Test.usdz", data: archive)
        try model.validate()
        let local = try #require(archive.range(of: Data("maps/color.png".utf8)))
        let central = try #require(archive.range(of: Data("maps/color.png".utf8), options: .backwards))
        try #require(local != central)
        var mismatch = archive
        mismatch[central.lowerBound] = 65
        var oversized = archive
        oversized[central.lowerBound - 46 + 24] = 255
        var traversal = archive
        for range in [local, central] {
            traversal.replaceSubrange(range, with: "../a/color.png".utf8)
        }
        var missing = archive
        missing[missing.count - 22 + 8] = 3
        missing[missing.count - 22 + 10] = 3
        for bytes in [mismatch, oversized, traversal, missing, archive.dropLast()] {
            #expect(throws: ProjectIssue.self) { try USDZModel(name: "Test.usdz", data: bytes).validate() }
        }
    }

    @MainActor @Test func embedsZUpAccessoryWithoutADefaultPrim() throws {
        let source = """
        #usda 1.0
        (
            metersPerUnit = 0.01
            upAxis = "Z"
        )
        def Xform "Pivot" {
            double3 xformOp:translate = (2,3,4)
            uniform token[] xformOpOrder = ["xformOp:translate"]
            def Mesh "Fin" {
                float3 xformOp:scale = (2,2,2)
                uniform token[] xformOpOrder = ["xformOp:scale"]
                point3f[] points = [(0,0,0), (2,0,0), (0,3,4)]
                int[] faceVertexCounts = [3]
                int[] faceVertexIndices = [0,1,2]
            }
        }
        """
        let bytes = try ZIPArchive.encode([("Accessory.usda", Data(source.utf8))])
        let model = USDZModel(name: "Fin.usdz", data: bytes)
        var project = HardwareProject.example
        let position: Point3 = [11, 12, 13]
        let size: Point3 = [4, 8, 6]
        try project.assignModel(model, to: "custom_fin", size: size, position: position)
        let manager = FileManager.default
        let url = manager.temporaryDirectory.appending(path: UUID().uuidString + ".usdz")
        defer { try? manager.removeItem(at: url) }
        try USDZ.write(project, to: url, layer: "Accessories")
        let root = Entity()
        root.addChild(try Entity.load(contentsOf: url))
        let bounds = root.visualBounds(relativeTo: root)
        #expect(simd_distance(bounds.min * 1_000, position - size / 2) < 0.01)
        #expect(simd_distance(bounds.max * 1_000, position + size / 2) < 0.01)
    }

    @Test(arguments: [false, true])
    func assembliesKeepTheCustomModelAndTransform(product: Bool) throws {
        var project = HardwareProject.example
        if product { project.product = ProductDesign() }
        let id = product ? "cap_confirm" : "button"
        let group = product ? "Printed" : "Electronics"
        let file = product ? "Product.usdz" : "PicoDevice.usdz"
        let position = product
            ? try #require(project.product?.parts.first { $0.id == id }?.position)
            : try #require(project.component(id)?.position)
        let bytes = try USDZ.generate(name: "Cap", shapes: [box])
        var model = USDZModel(name: "Cap.usdz", data: bytes)
        model.scale = 0.5
        model.rotationDegrees = [0, 0, 90]
        model.offset = [1, 2, 3]
        try project.assignModel(model, to: id)
        let manager = FileManager.default
        let folder = manager.temporaryDirectory.appending(path: UUID().uuidString)
        try manager.createDirectory(at: folder, withIntermediateDirectories: false)
        defer { try? manager.removeItem(at: folder) }
        let output = try BuildPackage.write(project, in: folder, layers: true)
        #expect(try Data(contentsOf: output.appending(path: "models/\(id).usdz")) == bytes)
        for filename in [file, group + ".usdz"] {
            let asset = MDLAsset(url: output.appending(path: filename))
            let meshes = asset.childObjects(of: MDLMesh.self).filter { $0.path.hasPrefix("/Assembly/\(group)/\(id)/") }
            try #require(meshes.count == 1)
            #expect(meshes[0].name == "box")
            let transform = MDLTransform.globalTransform(with: meshes[0], atTime: 0)
            func world(_ p: SIMD4<Float>) -> Point3 {
                let value = transform * p
                return Point3(value.x, value.y, value.z)
            }
            #expect(simd_distance(world([0, 0, 0, 1]) * 1_000, position + model.offset) < 0.01)
            // Unit box spans 1 mm. The 12 mm source fits the 18 mm keycap at 1.5×.
            #expect(simd_distance(world([1, 0, 0, 0]), [0, product ? 9 : 6, 0]) < 0.01)
        }
    }
}
