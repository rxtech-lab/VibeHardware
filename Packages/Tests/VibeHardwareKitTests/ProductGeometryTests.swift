import simd
import Testing
import VibeHardwareCore

struct ProductGeometryTests {
    @Test func audioModulesSeatUnderSeparateGrilles() throws {
        var design = ProductDesign()
        design.width = 48
        design.depth = 40
        design.height = 16
        design.wall = 3.2
        design.features = [
            .init(id: "out", kind: .speaker, x: -6, z: 0),
            .init(id: "in", kind: .microphone, x: 10, z: 0)
        ]
        try design.validate()
        let panel = try #require(design.parts.first { $0.id == "panel" })
        let vertices = try #require(panel.surfaces.first?.mesh.positions)
        for feature in design.features {
            let module = try #require(design.parts.first { $0.id == "module_" + feature.id })
            let points = module.surfaces.flatMap { $0.mesh.positions }
            let radius = feature.kind.footprint.x / 2
            #expect(!module.printable)
            #expect(module.audioKind == feature.kind)
            #expect(module.position.x == feature.x && module.position.z == feature.z)
            // The frame and grille share the panel's 0.01 mm grid.
            let outer = try #require(points.map { simd_length(SIMD2($0.x, $0.z)) }.max())
            #expect(abs(outer - radius) < 0.01)
            let top = try #require(points.map(\.y).max())
            let bottom = try #require(points.map(\.y).min())
            #expect(abs(module.position.y + top - (panel.position.y - panel.size.y / 2)) < 0.001)
            #expect(module.position.y + bottom > design.wall)
            let openings = vertices.map { simd_length(SIMD2($0.x - feature.x, $0.z - feature.z)) }
                .filter { $0 < radius }
            let extent = try #require(openings.max())
            #expect(extent > radius * 0.75 && extent < radius - 0.7)
        }
        design.features[1].x -= 0.1
        #expect(throws: ProjectIssue.self) { try design.validate() }
        design.features[1].x = 10
        design.features[0].x -= 0.1
        #expect(throws: ProjectIssue.self) { try design.validate() }
    }

    @Test(arguments: [Float(0.15), 0.25, 0.5])
    func ledFitsThroughPanelButItsFlangeSeatsUnderneath(_ clearance: Float) throws {
        var design = ProductDesign()
        design.clearance = clearance
        design.features = [.init(id: "light", kind: .led, x: 0, z: 0)]
        try design.validate()

        let panel = try #require(design.parts.first { $0.id == "panel" })
        let light = try #require(design.parts.first { $0.id == "module_light" })
        let vertices = try #require(panel.surfaces.first?.mesh.positions)
        let aperture = vertices.map { simd_length(SIMD2($0.x, $0.z)) }.filter { $0 < 4 }
        let inner = try #require(aperture.min())
        let outer = try #require(aperture.max())
        // Allow for the faceted bore and the 0.01 mm mesh grid.
        #expect(abs(inner - (2.5 + min(clearance, 0.25))) < 0.025)
        #expect(outer < light.size.x / 2 - 0.2)

        let flange = try #require(light.surfaces.first { $0.mesh.positions.contains { $0.x == light.size.x / 2 } })
        let flangeTop = try #require(flange.mesh.positions.map(\.y).max())
        let underside = try #require(vertices.map(\.y).min())
        #expect(abs(light.position.y + flangeTop - (panel.position.y + underside)) < 0.001)
    }
}
