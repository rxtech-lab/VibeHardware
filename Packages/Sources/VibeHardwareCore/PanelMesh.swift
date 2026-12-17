import simd

typealias Plan = SIMD2<Float>
typealias Loop = [Plan]

/// Millimetre profiles travel counterclockwise in XZ. Quantize to a 10 µm
/// grid before slicing to avoid microscopic slivers between tangent arcs.
enum Profile {
    static func rounded(_ w: Float, _ d: Float, _ r: Float, at p: Plan = .zero) -> Loop {
        let x = w/2 - r, z = d/2 - r
        if r <= 0 { return [Plan(w/2,d/2),[-w/2,d/2],[-w/2,-d/2],[w/2,-d/2]].map { p + $0 } }
        var loop = Loop()
        for (i, corner) in [Plan(x,z),[-x,z],[-x,-z],[x,-z]].enumerated() {
            for j in 0...8 {
                let angle = Float(i*8+j) * .pi / 16
                loop.append(p + corner + r * Plan(cos(angle), sin(angle)))
            }
        }
        return loop
    }

    static func circle(_ diameter: Float, at p: Plan = .zero) -> Loop {
        (0..<32).map { i in
            let angle = Float(i) * .pi / 16
            return p + (diameter/2) * Plan(cos(angle), sin(angle))
        }
    }
}

/// Split all contours at the same X coordinates. The cap triangulator and
/// sidewalls then share every boundary edge, including at the ends of holes.
struct PanelMesh {
    private(set) var mesh = HardwareMesh()
    private let loops: [Loop]

    init(_ contours: [Loop], cuts: [Float] = []) {
        let profiles = contours.map { $0.map { ($0 * 100).rounded(.toNearestOrAwayFromZero) / 100 } }
        let splits = Set(profiles.flatMap { $0.map(\.x) } + cuts).sorted()
        loops = profiles.map { profile in
            var loop = Loop()
            for i in profile.indices {
                let a = profile[i], b = profile[(i+1) % profile.count]
                guard a != b else { continue }
                loop.append(a)
                let xs = splits.filter { min(a.x,b.x) < $0 && $0 < max(a.x,b.x) }
                for x in a.x < b.x ? xs : xs.reversed() {
                    loop.append([x, a.y + (b.y-a.y) * ((x-a.x)/(b.x-a.x))])
                }
            }
            return loop
        }
    }

    private func xyz(_ p: Plan, _ y: Float) -> Point3 { [p.x,y,p.y] }

    /// Each open strip between X events is a sequence of filled trapezoids,
    /// using even-odd parity. Split their vertical sides at *all* event vertices
    /// so the neighbouring strip (which may start a hole) cannot leave T joints.
    mutating func face(_ indices: [Int], at y: Float, up: Bool, slotBack: Float? = nil) {
        var strips: [Float: [(Plan,Plan)]] = [:]
        var events: [Float: Set<Float>] = [:]
        for i in indices {
            let loop = loops[i]
            for j in loop.indices {
                let a = loop[j], b = loop[(j+1) % loop.count]
                events[a.x, default: []].insert(a.y)
                if a.x == b.x { continue }
                let pair = a.x < b.x ? (a,b) : (b,a)
                strips[pair.0.x, default: []].append(pair)
            }
        }
        for x in strips.keys.sorted() {
            let edges = strips[x]!.sorted { $0.0.y + $0.1.y < $1.0.y + $1.1.y }
            for i in stride(from: 0, to: edges.count, by: 2) {
                let (a,b) = edges[i], (c,d) = edges[i+1]
                if let slotBack, a.x >= -5, b.x <= 5, a.y == slotBack { continue }
                let left = events[a.x]!.filter { $0 >= a.y && $0 <= c.y }.sorted()
                let right = events[b.x]!.filter { $0 >= b.y && $0 <= d.y }.sorted()
                var l = 0, r = 0
                while l + 1 < left.count || r + 1 < right.count {
                    let u = Point3(a.x,y,left[l]), v = Point3(b.x,y,right[r])
                    let advanceLeft = r + 1 == right.count || (l + 1 < left.count && left[l+1] < right[r+1])
                    let tip: Point3
                    if advanceLeft { l += 1; tip = [a.x,y,left[l]] }
                    else { r += 1; tip = [b.x,y,right[r]] }
                    mesh.triangle(up ? v : u, up ? u : v, tip)
                }
            }
        }
    }

    mutating func wall(_ i: Int, from low: Float, to high: Float, inside: Bool = false,
                       slotBack: Float? = nil, scales: (Float,Float) = (1,1)) {
        let loop = loops[i]
        for j in loop.indices {
            let u = loop[j], v = loop[(j+1) % loop.count]
            if let slotBack, u.y == slotBack, v.y == slotBack, abs(u.x) <= 5, abs(v.x) <= 5 { continue }
            let (a,b) = inside ? (v,u) : (u,v)
            let p = xyz(a * scales.0,low), q = xyz(b * scales.0,low)
            let s = xyz(a * scales.1,high), t = xyz(b * scales.1,high)
            mesh.triangle(p,s,t)
            mesh.triangle(p,t,q)
        }
    }

    mutating func flatTop(_ i: Int, y: Float, scale: Float) {
        let loop = loops[i]
        for j in loop.indices {
            mesh.triangle([0,y,0], xyz(loop[(j+1) % loop.count] * scale,y), xyz(loop[j] * scale,y))
        }
    }

    /// The back slot is open to the top edge so the cable can be laid in
    /// before closing the case. Its side faces continue both wall boundaries.
    mutating func slot(from rear: Float, to inner: Float, low: Float, high: Float) {
        let a = Point3(-5,low,rear), b = Point3(5,low,rear)
        let c = Point3(-5,low,inner), d = Point3(5,low,inner)
        mesh.triangle(a,c,d)
        mesh.triangle(a,d,b)
        let lift = Point3(0,high-low,0)
        mesh.triangle(a,a+lift,c+lift)
        mesh.triangle(a,c+lift,c)
        mesh.triangle(b,d,d+lift)
        mesh.triangle(b,d+lift,b+lift)
    }

    static func faceplate(_ design: ProductDesign) -> HardwareMesh {
        var contours = [Profile.rounded(design.width,design.depth,design.radius)]
        let gap = 2 * design.clearance
        contours += design.fasteners.map { Profile.circle(2.5 + gap, at: $0) }
        for f in design.features {
            let p = Plan(f.x,f.z)
            switch f.kind {
            case .key: contours.append(Profile.rounded(14+gap,14+gap,0,at: p))
            case .led: contours.append(Profile.circle(5 + 2 * design.ledClearance, at: p))
            case .display: contours.append(Profile.rounded(28+gap,10+gap,0.6,at: p))
            case .microphone:
                for i in -1...1 {
                    contours.append(Profile.rounded(1.4,i == 0 ? 8 : 6,0.65,at: p + Plan(Float(i)*2.6,0)))
                }
            case .speaker:
                // A 1 mm web separates the slots. Keep the 20 mm driver's rim solid for bonding.
                let widths: [Float] = [16.4,15.6,13,7.2]
                for i in -3...3 {
                    contours.append(Profile.rounded(widths[abs(i)],1.4,0.65,at: p + Plan(0,Float(i)*2.4)))
                }
            }
        }
        var b = PanelMesh(contours)
        let top = ProductDesign.plate/2
        b.face(Array(contours.indices),at: top,up: true)
        b.face(Array(contours.indices),at: -top,up: false)
        for i in contours.indices { b.wall(i,from: -top,to: top,inside: i != 0) }
        return b.mesh
    }

    static func tray(_ design: ProductDesign) -> HardwareMesh {
        let outer = Profile.rounded(design.width,design.depth,design.radius)
        let x = design.width/2-design.wall, z = design.depth/2-design.wall
        // Leave reinforced corner lands around the screw pilots.
        let bevel = 14.5 - 2 * design.wall
        let inner: Loop = [[x,z-bevel],[x-bevel,z],[-x+bevel,z],[-x,z-bevel],
                           [-x,-z+bevel],[-x+bevel,-z],[x-bevel,-z],[x,-z+bevel]]
        let rings = [outer,inner] + design.fasteners.map { Profile.circle(2,at: $0) }
        var b = PanelMesh(rings,cuts: [-5,5])
        let top = (design.height - ProductDesign.plate)/2
        let floor = -top + design.wall
        let rear = b.loops[0].map(\.y).min()!, back = b.loops[1].map(\.y).min()!
        b.face([0],at: -top,up: false)
        b.face([1],at: floor,up: true)
        b.face(Array(rings.indices),at: top,up: true,slotBack: rear)
        b.wall(0,from: -top,to: top-6)
        b.wall(0,from: top-6,to: top,slotBack: rear)
        b.wall(1,from: floor,to: top-6,inside: true)
        b.wall(1,from: top-6,to: top,inside: true,slotBack: back)
        b.slot(from: rear,to: back,low: top-6,high: top)
        for i in 2..<rings.count {
            b.face([i],at: floor,up: true)
            b.wall(i,from: floor,to: top,inside: true)
        }
        return b.mesh
    }

    static func keycap(clearance: Float) -> HardwareMesh {
        let a = 2 + clearance, b = 0.6 + clearance
        let socket: Loop = [[a,b],[b,b],[b,a],[-b,a],[-b,b],[-a,b],
                            [-a,-b],[-b,-b],[-b,-a],[b,-a],[b,-b],[a,-b]]
        var part = PanelMesh([Profile.rounded(18,18,2.5),Profile.circle(7.4),socket])
        part.face([0,1],at: -0.75,up: false)
        part.wall(0,from: -0.75,to: 3.1,scales: (1,0.87))
        part.wall(0,from: 3.1,to: 3.75,scales: (0.87,0.79))
        part.flatTop(0,y: 3.75,scale: 0.79)
        part.wall(1,from: -3.75,to: -0.75)
        part.face([1,2],at: -3.75,up: false)
        part.wall(2,from: -3.75,to: 0.45,inside: true)
        part.face([2],at: 0.45,up: false)
        return part.mesh
    }
}
