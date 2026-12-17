import simd
import VibeHardwareCore

/// A single millimetre solid. Rendering splits vertices at normal seams, but a
/// printable mesh must share the same vertex indices across adjacent triangles.
struct PrintMesh {
    typealias Triangle = SIMD3<Int>
    var points: [Point3] = []
    var faces: [Triangle] = []

    init() {}

    init(_ source: HardwareMesh) {
        var lookup = [Point3: Int]()
        let vertices = source.positions.map { p in
            if let i = lookup[p] { return i }
            lookup[p] = points.count
            points.append(p)
            return points.count - 1
        }
        for i in stride(from: 0, to: source.indices.count, by: 3) {
            func vertex(_ n: Int) -> Int { vertices[Int(source.indices[n])] }
            faces.append([vertex(i), vertex(i + 1), vertex(i + 2)])
        }
    }

    /// Emit only exposed faces of adjacent rectangular cells, so the base lip,
    /// cable cut and lid walls form closed solids without internal boundaries.
    static func solid(x: [Float], y: [Float], z: [Float],
                      fill: (Int, Int, Int) -> Bool) -> PrintMesh {
        var cells = Set<Triangle>()
        var ordered: [Triangle] = []
        for i in 0..<(x.count - 1) {
            for j in 0..<(y.count - 1) {
                for k in 0..<(z.count - 1) where fill(i, j, k) {
                    let cell = Triangle(i, j, k)
                    cells.insert(cell)
                    ordered.append(cell)
                }
            }
        }
        var mesh = PrintMesh()
        var lookup = [Triangle: Int]()
        func index(_ q: Triangle) -> Int {
            if let i = lookup[q] { return i }
            lookup[q] = mesh.points.count
            mesh.points.append([x[q.x], y[q.y], z[q.z]])
            return mesh.points.count - 1
        }
        for cell in ordered {
            for axis in 0..<3 {
                for sign in [-1, 1] {
                    var adjacent = cell
                    adjacent[axis] += sign
                    if cells.contains(adjacent) { continue }
                    var q = sign > 0 ? adjacent : cell
                    let a = index(q)
                    q[(axis + 1) % 3] += 1
                    let b = index(q)
                    q[(axis + 2) % 3] += 1
                    let c = index(q)
                    q[(axis + 1) % 3] -= 1
                    let d = index(q)
                    mesh.faces += sign > 0 ? [[a,b,c], [a,c,d]] : [[a,d,c], [a,c,b]]
                }
            }
        }
        return mesh
    }

    var lower: Point3 { points.reduce(Point3(repeating: .infinity), simd_min) }
    var upper: Point3 { points.reduce(Point3(repeating: -.infinity), simd_max) }

    /// Convert right-handed Y-up to right-handed Z-up and rest on the print bed.
    mutating func placeOnBed(inverted: Bool) {
        points = points.map { inverted ? Point3($0.x, $0.z, -$0.y) : Point3($0.x, -$0.z, $0.y) }
        let origin = lower
        points = points.map { $0 - origin }
    }

    func validate(name: String) throws {
        func issue(_ message: String) -> ProjectIssue { ProjectIssue("\(name) — \(message)") }
        guard !faces.isEmpty, points.allSatisfy({ $0.x.isFinite && $0.y.isFinite && $0.z.isFinite })
        else { throw issue("The mesh is empty or has non-finite coordinates.") }

        var edges = Set<SIMD2<Int>>()
        var volume: Double = 0
        struct Bounds {
            let triangle: Triangle
            let low, high: Point3
        }
        var bounds = [Bounds]()
        for t in faces {
            let a = points[t.x], b = points[t.y], c = points[t.z]
            let normal = simd_cross(b - a, c - a)
            guard simd_length_squared(normal) > 1e-12 else { throw issue("A triangle has zero area.") }
            volume += Double(simd_dot(a, normal)) / 6
            for j in 0..<3 {
                guard edges.insert([t[j], t[(j + 1) % 3]]).inserted else {
                    throw issue("A face is duplicated or incorrectly oriented.")
                }
            }
            bounds.append(Bounds(triangle: t, low: simd_min(a, simd_min(b,c)), high: simd_max(a, simd_max(b,c))))
        }
        guard edges.allSatisfy({ edges.contains([$0.y, $0.x]) }) else {
            throw issue("The surface has an open edge.")
        }
        guard volume > 0 else { throw issue("The surface faces inward.") }

        // Sweep along the widest axis. Only overlapping bounds need triangle tests.
        let span = upper - lower
        let axis = span.x >= max(span.y, span.z) ? 0 : (span.y > span.z ? 1 : 2)
        bounds.sort { $0.low[axis] < $1.low[axis] }
        for (i, a) in bounds.enumerated() {
            for b in bounds[(i + 1)...] {
                if b.low[axis] > a.high[axis] { break }
                if any(a.high .< b.low) || any(b.high .< a.low) { continue }
                let t = a.triangle, u = b.triangle
                if (0..<3).contains(where: { t[$0] == u.x || t[$0] == u.y || t[$0] == u.z }) { continue }
                if intersects(t, u) { throw issue("The surface intersects itself. Adjust the dimensions or route.") }
            }
        }
    }

    /// Separating-axis test, including in-plane axes for coplanar triangles.
    private func intersects(_ t: Triangle, _ u: Triangle) -> Bool {
        let a = points[t.x], b = points[t.y], c = points[t.z]
        let d = points[u.x], e = points[u.y], f = points[u.z]
        let n = simd_cross(b - a, c - a), m = simd_cross(e - d, f - d)
        func separate(_ axis: Point3) -> Bool {
            let lhs = Point3(0, simd_dot(b - a, axis), simd_dot(c - a, axis))
            let rhs = Point3(simd_dot(d - a, axis), simd_dot(e - a, axis), simd_dot(f - a, axis))
            return lhs.max() < rhs.min() || rhs.max() < lhs.min()
        }
        if separate(n) || separate(m) { return false }
        let left = [b - a, c - b, a - c], right = [e - d, f - e, d - f]
        for edge in left {
            if separate(simd_cross(edge, n)) { return false }
            for other in right where separate(simd_cross(edge, other)) { return false }
        }
        return !right.contains { separate(simd_cross($0, m)) }
    }
}
