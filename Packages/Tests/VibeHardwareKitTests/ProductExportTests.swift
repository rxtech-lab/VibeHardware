import Foundation
import ModelIO
import simd
import Testing
import VibeHardwareCore
@testable import VibeHardwareExport

struct ProductExportTests {
    @Test func resizedAndReconfiguredDesignsProduceClosedSolids() throws {
        var resized = ProductDesign()
        resized.width = 101.4
        resized.depth = 69.3
        resized.wall = 3.2
        resized.clearance = 0.5
        resized.features[0].x = -20.75
        var compact = ProductDesign()
        compact.width = 40
        compact.depth = 40
        compact.height = 16
        compact.radius = 2
        compact.wall = 1.6
        compact.clearance = 0.15
        compact.features = []
        var matrix = ProductDesign()
        matrix.features = (0..<32).map { index in
            let x = (Float(index % 8) - 3.5) * 8.5
            let z = (Float(index / 8) - 1.5) * 8.8
            return ProductFeature(id: "lamp\(index)", kind: .led, x: x, z: z)
        }
        for design in [resized, compact, matrix] {
            var project = HardwareProject.example
            project.product = design
            let parts = try Printable.parts(project, profile: PrintProfile())
            #expect(parts.map(\.id) == design.parts.filter(\.printable).map(\.id))
            for part in parts {
                #expect(part.mesh.lower == .zero)
                #expect(part.mesh.upper.min() > 0)
            }
        }
    }

    @Test(arguments: [ProductDesign(), .intercom])
    func exportsTheDesignedSolidsAndPurchasedPartsSeparately(_ product: ProductDesign) throws {
        var project = HardwareProject.example
        project.product = product
        let parts = product.parts
        let printed = parts.filter(\.printable)
        let purchased = parts.filter { !$0.printable }
        #expect(!printed.isEmpty && !purchased.isEmpty)
        #expect(ShoppingList(project).items.map(\.id) == purchased.map(\.id))

        let manager = FileManager.default
        let root = manager.temporaryDirectory.appending(path: UUID().uuidString)
        try manager.createDirectory(at: root, withIntermediateDirectories: false)
        defer { try? manager.removeItem(at: root) }
        let output = try BuildPackage.write(project, in: root, layers: true, profile: PrintProfile())
        let names = try manager.contentsOfDirectory(atPath: output.path)
        #expect(Set(names.filter { $0.hasSuffix(".stl") }) == Set(printed.map { $0.id + ".stl" }))
        #expect(!names.contains("Wiring.csv") && !names.contains("main.vh") && !names.contains("PicoDevice.usdz"))
        let json = try Data(contentsOf: output.appending(path: "project.json"))
        #expect(try JSONDecoder().decode(HardwareProject.self, from: json) == project)
        let guide = try String(contentsOf: output.appending(path: "Assembly.txt"), encoding: .utf8)
        let list = try String(contentsOf: output.appending(path: "ShoppingList.csv"), encoding: .utf8)
        #expect(list == ShoppingList(project).csv)
        for feature in product.audioFeatures {
            let module = try #require(purchased.first { $0.id == "module_" + feature.id })
            #expect(list.contains(module.name))
            #expect(module.instruction.contains("grille"))
        }
        func importedParts(_ file: String) -> Set<String> {
            let asset = MDLAsset(url: output.appending(path: file))
            return Set(asset.childObjects(of: MDLMesh.self).compactMap { $0.parent?.path })
        }
        let solidPaths = Set(printed.map { "/Assembly/Printed/" + $0.id })
        let modulePaths = Set(purchased.map { "/Assembly/Purchased/" + $0.id })
        #expect(importedParts("Product.usdz") == solidPaths.union(modulePaths))
        #expect(importedParts("Printed.usdz") == solidPaths)
        #expect(importedParts("Purchased.usdz") == modulePaths)
        for (index, part) in parts.enumerated() {
            #expect(guide.contains("\(index + 1). \(part.name) [\(part.id)]"))
            #expect(guide.contains(part.instruction))
        }

        // Our ZIP writer stores the XML uncompressed. Check object names and
        // individual build items as well as the actual binary STL dimensions.
        let archive = try Data(contentsOf: output.appending(path: "Print.3mf"))
        let single = root.appending(path: "Selected.stl")
        for id in purchased.map(\.id) + ["missing"] {
            #expect(throws: ProjectIssue.self) { try Printable.exportSTL(project, partID: id, to: single) }
            #expect(!manager.fileExists(atPath: single.path))
        }
        let start = try #require(archive.range(of: Data("<model ".utf8)))
        let end = try #require(archive.range(of: Data("</model>".utf8)))
        let model = archive.subdata(in: start.lowerBound..<end.upperBound)
        #expect(XMLParser(data: model).parse())
        let xml = String(decoding: model, as: UTF8.self)
        #expect(!xml.contains("replica"))
        #expect(xml.components(separatedBy: "<object ").count == printed.count + 1)
        for (index, part) in printed.enumerated() {
            #expect(xml.contains("<object id=\"\(index + 1)\" name=\"\(part.id)\""))
            #expect(xml.contains("<item objectid=\"\(index + 1)\""))
            let data = try Data(contentsOf: output.appending(path: part.id + ".stl"))
            try checkSTL(data, part: part)
            try Printable.exportSTL(project, partID: part.id, to: single)
            #expect(try Data(contentsOf: single) == data)
        }
    }

    private func checkSTL(_ data: Data, part: ProductPart) throws {
        try #require(data.count >= 84)
        func word(_ offset: Int) -> UInt32 {
            data.withUnsafeBytes { UInt32(littleEndian: $0.loadUnaligned(fromByteOffset: offset, as: UInt32.self)) }
        }
        let count = Int(word(80))
        try #require(data.count == 84 + 50 * count)
        #expect(count > 0 && count * 3 == part.surfaces.first?.mesh.indices.count)
        var lower = Point3(repeating: .infinity), upper = Point3(repeating: -.infinity)
        for i in 0..<count {
            for j in 0..<3 {
                let offset = 84 + 50 * i + 12 * (j + 1)
                let point = Point3(Float(bitPattern: word(offset)), Float(bitPattern: word(offset + 4)),
                                   Float(bitPattern: word(offset + 8)))
                lower = simd_min(lower, point)
                upper = simd_max(upper, point)
            }
        }
        #expect(lower == .zero)
        #expect(simd_distance(upper, Point3(part.size.x, part.size.z, part.size.y)) < 0.01)
    }

    @Test func legacyAndProductBuildOptionsRemainIndependent() throws {
        let manager = FileManager.default
        let root = manager.temporaryDirectory.appending(path: UUID().uuidString)
        try manager.createDirectory(at: root, withIntermediateDirectories: false)
        defer { try? manager.removeItem(at: root) }
        var project = HardwareProject.example
        let circuit = try BuildPackage.write(project, in: root, layers: false)
        let originalNames = try manager.contentsOfDirectory(atPath: circuit.path)
        #expect(originalNames.contains("PicoDevice.usdz"))
        #expect(originalNames.contains("Wiring.csv") && originalNames.contains("main.vh"))
        project.product = ProductDesign()
        let product = try BuildPackage.write(project, in: root, layers: false)
        let newNames = try manager.contentsOfDirectory(atPath: product.path)
        #expect(newNames.sorted() == ["Assembly.txt", "Product.usdz", "ShoppingList.csv", "project.json"])
    }
}
