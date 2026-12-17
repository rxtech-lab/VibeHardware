import simd

/// Triangle data in millimetres. Y points up. Faces wind counterclockwise from outside.
public struct HardwareMesh: Equatable, Sendable {
    public typealias Point = SIMD3<Float>
    public private(set) var positions: [Point] = []
    public private(set) var normals: [Point] = []
    public private(set) var indices: [UInt32] = []

    public init() {}

    /// Flat-shaded faces for mechanical parts. Print export welds coincident vertices.
    mutating func triangle(_ a: Point, _ b: Point, _ c: Point) {
        let start = UInt32(positions.count)
        let normal = simd_normalize(simd_cross(b-a, c-a))
        positions += [a,b,c]
        normals += [normal,normal,normal]
        indices += [start,start+1,start+2]
    }

    public var positionsInMetres: [Point] { positions.map { $0 / 1_000 } }

    public mutating func append(_ mesh: Self, at offset: Point = .zero, rotating rotation: simd_quatf? = nil) {
        let first = UInt32(positions.count)
        positions.append(contentsOf: mesh.positions.map { (rotation?.act($0) ?? $0) + offset })
        normals.append(contentsOf: mesh.normals.map { rotation?.act($0) ?? $0 })
        indices.append(contentsOf: mesh.indices.map { $0 + first })
    }

    public static func box(_ size: Point) -> Self {
        var mesh = Self()
        for axis in 0..<3 {
            for sign: Float in [-1, 1] {
                var n = Point.zero, u = Point.zero, v = Point.zero
                n[axis] = sign
                u[(axis + 1) % 3] = sign
                v[(axis + 2) % 3] = 1
                let first = UInt32(mesh.positions.count)
                for corner in [n-u-v, n+u-v, n+u+v, n-u+v] {
                    mesh.positions.append(corner * size * 0.5)
                    mesh.normals.append(n)
                }
                mesh.indices += [first, first+1, first+2, first, first+2, first+3]
            }
        }
        return mesh
    }

    /// Box with radiused corners in plan, centred at the origin.
    public static func roundedBox(_ size: Point, radius: Float) -> Self {
        let r = min(radius, min(size.x, size.z) * 0.499)
        guard r > 0 else { return box(size) }
        var points: [Point] = [], normals: [Point] = []
        for index in 0..<4 {
            let centre = Point(index == 0 || index == 3 ? 1 : -1, 0, index < 2 ? 1 : -1)
                * (size * 0.5 - Point(repeating: r))
            for sample in 0...5 {
                let angle = Float(index * 5 + sample) * .pi / 10
                let normal = Point(cos(angle), 0, sin(angle))
                points.append(centre + normal * r)
                normals.append(normal)
            }
        }
        return extrude(points, normals: normals, height: size.y)
    }

    public static func cylinder(radius: Float, height: Float, sides: Int = 24) -> Self {
        let circle = unitCircle(sides)
        return extrude(circle.map { $0 * radius }, normals: circle, height: height)
    }

    private static func unitCircle(_ sides: Int) -> [Point] {
        let count = max(3, sides)
        return (0..<count).map { index in
            let angle = Float(index) * 2 * Float.pi / Float(count)
            return Point(cos(angle), 0, sin(angle))
        }
    }

    private static func extrude(_ points: [Point], normals: [Point], height: Float) -> Self {
        var mesh = Self()
        let top = Point(0, height / 2, 0)
        mesh.positions = points.map { $0 - top } + points.map { $0 + top }
        mesh.normals = normals + normals
        mesh.connectRings(count: points.count, rows: 2)
        mesh.cap(start: 0, count: points.count, centre: -top, normal: [0,-1,0], atEnd: false)
        mesh.cap(start: points.count, count: points.count, centre: top, normal: [0,1,0], atEnd: true)
        return mesh
    }

    public static func dome(radius: Float, sides: Int = 32) -> Self {
        let circle = unitCircle(sides)
        var mesh = Self()
        let rows = 10
        for row in 0..<rows {
            let angle = Float(row) * .pi / Float(2 * rows)
            for direction in circle {
                let normal = direction * cos(angle) + Point(0, sin(angle), 0)
                mesh.positions.append(normal * radius)
                mesh.normals.append(normal)
            }
        }
        mesh.connectRings(count: circle.count, rows: rows)
        let tip = UInt32(mesh.positions.count)
        mesh.positions.append([0,radius,0])
        mesh.normals.append([0,1,0])
        let last = tip - UInt32(circle.count)
        for i in circle.indices {
            mesh.indices += [last + UInt32(i), tip, last + UInt32((i+1) % circle.count)]
        }
        mesh.cap(start: 0, count: circle.count, centre: .zero, normal: [0,-1,0], atEnd: false)
        return mesh
    }

    /// Sweep a circle along an already sampled path. Transport the frame so it
    /// remains continuous even as the wire changes from horizontal to vertical.
    public static func tube(path: [Point], radius: Float, sides: Int = 12) -> Self {
        var points = [Point]()
        for point in path {
            if let last = points.last, simd_distance_squared(last, point) < 0.000001 { continue }
            points.append(point)
        }
        var mesh = Self()
        guard points.count > 1, radius > 0 else { return mesh }
        let circle = unitCircle(sides)
        let start = simd_normalize(points[1] - points[0])
        var tangent = start
        var u = simd_normalize(simd_cross(start, abs(start.y) < 0.9 ? [0,1,0] : [1,0,0]))
        for i in points.indices {
            let delta = points[min(i+1, points.count-1)] - points[max(i-1, 0)]
            if simd_length_squared(delta) > 1e-8 {
                let next = simd_normalize(delta)
                u = simd_normalize(simd_quatf(from: tangent, to: next).act(u))
                tangent = next
            }
            let v = simd_cross(u, tangent)
            for p in circle {
                let normal = u * p.x + v * p.z
                mesh.positions.append(points[i] + normal * radius)
                mesh.normals.append(normal)
            }
        }
        mesh.connectRings(count: circle.count, rows: points.count)
        mesh.cap(start: 0, count: circle.count, centre: points[0], normal: -start, atEnd: false)
        mesh.cap(start: (points.count - 1) * circle.count, count: circle.count,
                 centre: points[points.count - 1], normal: tangent, atEnd: true)
        return mesh
    }

    private mutating func connectRings(count: Int, rows: Int) {
        for row in 0..<(rows-1) {
            let first = UInt32(row * count), stride = UInt32(count)
            for i in 0..<count {
                let a = first + UInt32(i), b = first + UInt32((i+1) % count)
                indices += [a, a + stride, b, b, a + stride, b + stride]
            }
        }
    }

    // Separate vertices give the rim a sharp normal discontinuity.
    private mutating func cap(start: Int, count: Int, centre: Point, normal: Point, atEnd: Bool) {
        let origin = UInt32(positions.count)
        positions.append(centre)
        let ring = positions[start..<(start + count)]
        positions.append(contentsOf: ring)
        normals.append(contentsOf: repeatElement(normal, count: count+1))
        for i in 0..<count {
            let a = origin + 1 + UInt32(i), b = origin + 1 + UInt32((i+1) % count)
            indices += atEnd ? [origin,b,a] : [origin,a,b]
        }
    }
}
