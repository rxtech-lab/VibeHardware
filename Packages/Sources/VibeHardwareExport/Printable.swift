import Foundation
import simd
import VibeHardwareCore

/// Dimensions in millimetres. A zero cable opening leaves the lid intact.
public struct PrintProfile: Sendable {
    public var clearance: Float = 0.4
    public var wallThickness: Float = 1.2
    public var wireDiameter: Float = 1.6
    public var cableOpening: Float = 10
    public var flattenWires = false

    public init() {}
}

public enum Printable {
    struct Part {
        let id: String
        let mesh: PrintMesh
    }

    public static func export(_ project: HardwareProject, profile: PrintProfile, to directory: URL) throws {
        let prints = try parts(project, profile: profile)
        try ZIPArchive.write(threeMF(prints, isProduct: project.product != nil), to: directory.appending(path: "Print.3mf"))
        for part in prints {
            let file = directory.appending(path: part.id + ".stl")
            try stl(part.mesh).write(to: file, options: .atomic)
        }
    }

    public static func exportSTL(_ project: HardwareProject, partID: String, to file: URL) throws {
        try project.validate()
        guard let part = project.product?.parts.first(where: { $0.id == partID && $0.printable }) else {
            throw ProjectIssue("Select a printable part from the current design.")
        }
        try stl(printablePart(part).mesh).write(to: file, options: .atomic)
    }

    private static func printablePart(_ part: ProductPart) throws -> Part {
        let surfaces = part.surfaces
        guard surfaces.count == 1, let surface = surfaces.first else {
            throw ProjectIssue("\(part.name) requires a single printable solid.")
        }
        var mesh = PrintMesh(surface.mesh)
        mesh.placeOnBed(inverted: part.printInverted)
        try mesh.validate(name: part.name)
        return Part(id: part.id, mesh: mesh)
    }

    static func parts(_ project: HardwareProject, profile: PrintProfile) throws -> [Part] {
        try project.validate()
        if let product = project.product {
            // All mating dimensions belong to the saved design. Reuse its actual
            // surfaces so an export setting cannot change the fit after preview.
            return try product.parts.filter(\.printable).map(printablePart)
        }
        guard profile.wallThickness >= 0.8, (0...3).contains(profile.clearance) else {
            throw ProjectIssue("Enclosure — use at least 0.8 mm walls and 0–3 mm clearance.")
        }
        guard (0.8...6).contains(profile.wireDiameter) else {
            throw ProjectIssue("Wires — use a replica diameter between 0.8 and 6 mm.")
        }
        guard let base = project.component("base"), let lid = project.component("lid"),
              let pico = project.component("pico"), let board = project.component("breadboard")
        else { throw ProjectIssue("Missing enclosure or board.") }

        let x = lid.size.x / 2, z = lid.size.z / 2
        let wall = profile.wallThickness, roof = lid.size.y - wall
        let a = x - wall - profile.clearance, b = z - wall - profile.clearance
        let lip = min(wall, 1.2)
        guard a - lip >= board.size.x / 2, b - lip >= board.size.z / 2 else {
            throw ProjectIssue("Base — the alignment lip overlaps the breadboard. Reduce the wall or clearance.")
        }
        var parts = [Part]()
        func add(_ id: String, _ solid: PrintMesh) throws {
            var mesh = solid
            mesh.placeOnBed(inverted: id == "lid")
            try mesh.validate(name: id)
            parts.append(Part(id: id, mesh: mesh))
        }
        // The raised rim fits inside the cover with the requested per-side gap.
        try add(base.id, .solid(x: [-x, -a, -a + lip, a - lip, a, x],
                                y: [-base.size.y, 0, lip], z: [-z, -b, -b + lip, b - lip, b, z]) { i,j,k in
            j == 0 || ((1...3).contains(i) && (1...3).contains(k) && !(i == 2 && k == 2))
        })

        var cuts: [Float] = [-z, -z + wall, z - wall, z]
        let opening = profile.cableOpening
        let port = pico.position.z - lid.position.z
        let top = pico.position.y + 4 + profile.clearance
        if opening != 0 {
            guard opening >= 0.8, abs(port) + opening / 2 <= z - wall - 0.8,
                  top >= 0.8, top <= roof - 0.8 else {
                throw ProjectIssue("Lid — the cable opening must leave at least 0.8 mm of material on each side.")
            }
            cuts.insert(contentsOf: [port - opening/2, port + opening/2], at: 2)
        }
        let heights: [Float] = opening == 0 ? [0, roof, lid.size.y] : [0, top, roof, lid.size.y]
        try add(lid.id, .solid(x: [-x, -x + wall, x - wall, x], y: heights, z: cuts) { i,j,k in
            if opening != 0 && i == 0 && j == 0 && k == 2 { return false }
            return i != 1 || j == heights.count - 2 || k == 0 || k == cuts.count - 2
        })

        // Solid size replicas for fit checks. The electrically functional parts
        // must be purchased. Fine surface details belong in the USDZ assembly.
        for part in project.components where part.id != base.id && part.id != lid.id {
            let size = part.size
            switch part.id {
            case "led":
                try add(part.id, PrintMesh(.cylinder(radius: size.x / 2, height: size.y)))
            case "resistor":
                var horizontal = HardwareMesh()
                horizontal.append(.cylinder(radius: size.y / 2, height: size.x),
                                  rotating: simd_quatf(angle: .pi / 2, axis: [0,0,1]))
                try add(part.id, PrintMesh(horizontal))
            default:
                try add(part.id, PrintMesh(.roundedBox(size, radius: 1.2)))
            }
        }
        let radius = profile.wireDiameter / 2
        for wire in project.wires {
            let path = wire.points(in: project)
            var tube = PrintMesh(.tube(path: path, radius: radius))
            guard !tube.faces.isEmpty else { throw ProjectIssue("\(wire.name) — the wire has no usable route.") }
            if profile.flattenWires {
                // Clip the bottom chord of each cross-section. This keeps the
                // designed path intact even where it climbs up from a terminal.
                for i in tube.points.indices {
                    let p = tube.points[i]
                    guard let j = path.indices.min(by: {
                        simd_distance_squared(path[$0], p) < simd_distance_squared(path[$1], p)
                    }) else { continue }
                    let delta = path[min(j + 1, path.count - 1)] - path[max(j - 1, 0)]
                    guard simd_length_squared(delta) > 1e-8 else { continue }
                    let tangent = simd_normalize(delta)
                    let up = Point3(0,1,0) - tangent * tangent.y
                    if simd_length_squared(up) > 1e-6 {
                        let direction = simd_normalize(up)
                        let height = simd_dot(p - path[j], direction)
                        tube.points[i] += direction * max(0, -0.75 * radius - height)
                    }
                }
            }
            try add(wire.id, tube)
        }
        return parts
    }

    private static func stl(_ mesh: PrintMesh) -> Data {
        var data = Data(count: 80)
        func append(_ word: UInt32) {
            withUnsafeBytes(of: word.littleEndian) { data.append(contentsOf: $0) }
        }
        append(UInt32(mesh.faces.count))
        for t in mesh.faces {
            let a = mesh.points[t.x], b = mesh.points[t.y], c = mesh.points[t.z]
            for p in [simd_normalize(simd_cross(b - a, c - a)), a, b, c] {
                append(p.x.bitPattern)
                append(p.y.bitPattern)
                append(p.z.bitPattern)
            }
            data.append(contentsOf: [0, 0])
        }
        return data
    }

    private static func threeMF(_ parts: [Part], isProduct: Bool) -> [(String, Data)] {
        let types = """
        <Types xmlns="http://schemas.openxmlformats.org/package/2006/content-types">
        <Default Extension="rels" ContentType="application/vnd.openxmlformats-package.relationships+xml"/>
        <Default Extension="model" ContentType="application/vnd.ms-package.3dmanufacturing-3dmodel+xml"/>
        </Types>
        """
        let relationships = """
        <Relationships xmlns="http://schemas.openxmlformats.org/package/2006/relationships">
        <Relationship Target="/3D/3dmodel.model" Id="model" Type="http://schemas.microsoft.com/3dmanufacturing/2013/01/3dmodel"/>
        </Relationships>
        """
        let description = isProduct ? "Printed assembly parts" : "Enclosure and nonfunctional electronic size and wire replicas"
        var model = """
        <model unit="millimeter" xml:lang="en-US" xmlns="http://schemas.microsoft.com/3dmanufacturing/core/2015/02">
        <metadata name="Application">VibeHardware</metadata>
        <metadata name="Description">\(description)</metadata>
        <resources>
        """
        var build = "<build>"
        var x: Float = 0, y: Float = 0, depth: Float = 0
        for (i, part) in parts.enumerated() {
            let size = part.mesh.upper
            if x > 0 && x + size.x > 220 {
                x = 0
                y += depth + 4
                depth = 0
            }
            let name = isProduct || ["base", "lid"].contains(part.id) ? part.id : part.id + " replica"
            model += "<object id=\"\(i+1)\" name=\"\(name)\" type=\"model\"><mesh><vertices>"
            for v in part.mesh.points {
                model += "<vertex x=\"\(v.x)\" y=\"\(v.y)\" z=\"\(v.z)\"/>"
            }
            model += "</vertices><triangles>"
            for t in part.mesh.faces {
                model += "<triangle v1=\"\(t.x)\" v2=\"\(t.y)\" v3=\"\(t.z)\"/>"
            }
            model += "</triangles></mesh></object>"
            build += "<item objectid=\"\(i+1)\" transform=\"1 0 0 0 1 0 0 0 1 \(x) \(y) 0\"/>"
            x += size.x + 4
            depth = max(depth, size.y)
        }
        model += "</resources>" + build + "</build></model>"
        return [("[Content_Types].xml", Data(types.utf8)), ("_rels/.rels", Data(relationships.utf8)),
                ("3D/3dmodel.model", Data(model.utf8))]
    }
}
