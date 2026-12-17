import simd

/// Procedural, component-local surfaces. Coalesce static details by material
/// so hundreds of breadboard contacts can be rendered with one draw.
public struct PartGeometry: Equatable, Sendable {
    public enum Finish: Int, Sendable { case satin, polished, metal, glass }
    public enum Role: Int, Sendable { case body, buttonCap, lens }
    public let mesh: HardwareMesh
    public let color: UInt32
    public let finish: Finish
    public let role: Role

    public static func component(id: String, size: SIMD3<Float>) -> [PartGeometry] {
        var builder = Builder()
        switch id {
        case "pico": builder.pico(size)
        case "breadboard": builder.breadboard(size)
        case "base": builder.base(size)
        case "lid": builder.lid(size)
        case "button": builder.button()
        case "display":
            builder.add(.roundedBox([30, 3.8, 14], radius: 1), 0x143C40, [0,-0.6,0])
            builder.add(.roundedBox([27, 1.2, 11], radius: 0.6), 0x061426, [0,1.9,0], .polished)
        case "led": builder.led()
        case "resistor": builder.resistor()
        default: builder.add(.box(size), 0x8298AB)
        }
        return builder.parts
    }
}

private typealias Point = SIMD3<Float>
private let silver: UInt32 = 0xC5D0DC, graphite: UInt32 = 0x1D2532, gold: UInt32 = 0xEAAF46

private struct Builder {
    struct Surface: Hashable {
        let color: UInt32
        let finish: PartGeometry.Finish
        let role: PartGeometry.Role
    }
    private var groups: [Surface: HardwareMesh] = [:]
    private var order: [Surface] = []

    var parts: [PartGeometry] {
        order.compactMap { key in
            groups[key].map { PartGeometry(mesh: $0, color: key.color, finish: key.finish, role: key.role) }
        }
    }

    mutating func add(_ shape: HardwareMesh, _ color: UInt32, _ offset: Point = .zero,
                      _ finish: PartGeometry.Finish = .satin,
                      role: PartGeometry.Role = .body, turn: simd_quatf? = nil) {
        let key = Surface(color: color, finish: finish, role: role)
        if groups[key] == nil { order.append(key) }
        groups[key, default: HardwareMesh()].append(shape, at: offset, rotating: turn)
    }

    mutating func base(_ size: Point) {
        add(.roundedBox(size, radius: 4.2), 0x344254, .zero, .metal)
        add(.roundedBox([size.x - 0.3, 0.5, size.z - 0.3], radius: 4), silver, [0,1.1,0], .metal)
        for x: Float in [-1,1] {
            for z: Float in [-1,1] {
                let position = Point(x * (size.x/2-3.3), size.y/2, z * (size.z/2-3.3))
                add(.cylinder(radius: 1.55, height: 0.3), silver, position, .metal)
                add(.cylinder(radius: 0.7, height: 0.05, sides: 6), graphite, position+[0,0.16,0])
            }
        }
    }

    mutating func lid(_ size: Point) {
        let thickness: Float = 1.2
        let acrylic: UInt32 = 0x9AD9FF
        add(.roundedBox([size.x, thickness, size.z], radius: 1.2), acrylic,
            [0,(size.y-thickness)/2,0], .glass)
        for sign: Float in [-1,1] {
            add(.box([size.x - 2*thickness, size.y-thickness, thickness]), acrylic,
                [0,-thickness/2,sign*(size.z-thickness)/2], .glass)
            add(.box([thickness, size.y-thickness, size.z]), acrylic,
                [sign*(size.x-thickness)/2,-thickness/2,0], .glass)
        }
    }

    mutating func breadboard(_ size: Point) {
        let ivory: UInt32 = 0xE6E7E4, shadow: UInt32 = 0x96A0AC
        let gap: Float = 3.6
        let width = (size.z - gap) / 2
        add(.roundedBox([size.x, size.y-2, size.z], radius: 1.7), shadow, [0,-1,0])
        let contact = HardwareMesh.box([1.02, 0.08, 1.02])
        let rim = HardwareMesh.box([1.36, 0.06, 1.36])
        for side: Float in [-1,1] {
            add(.roundedBox([size.x, 2.4, width], radius: 1.4), ivory, [0,size.y/2-1.2,side*(width+gap)/2])
            let top = size.y/2
            add(.box([size.x-1,0.07,0.39]), shadow, [0,top,side*16.8])
            for rail in 0...1 {
                let z = side * (rail == 0 ? 18.2 : 25.8)
                let ink: UInt32 = rail == 0 ? 0x2268DB : 0xE03741
                add(.box([size.x-9,0.08,0.35]), ink, [0,top,z])
                for end: Float in [-1,1] {
                    add(.box([1.7,0.08,0.34]), ink, [end*42.4,top,z])
                    if rail == 1 { add(.box([0.34,0.08,1.7]), ink, [end*42.4,top,z]) }
                }
            }
            for column in 0..<33 {
                let x = Float(column - 16) * 2.54
                for row in 0..<7 {
                    if row >= 5 && column % 6 == 4 { continue }
                    let z = side * (row < 5 ? 3.81 + Float(row)*2.54 : 20.32 + Float(row-5)*2.54)
                    add(rim, shadow, [x,top,z])
                    add(contact, 0x414651, [x,top+0.02,z])
                }
            }
        }
    }

    mutating func pico(_ size: Point) {
        let green: UInt32 = 0x008355, trace: UInt32 = 0x0FA269
        let white: UInt32 = 0xF4F7E8
        add(.roundedBox(size, radius: 1.5), green)
        let pad = HardwareMesh.cylinder(radius: 0.93, height: 0.10, sides: 16)
        let socket = HardwareMesh.cylinder(radius: 0.48, height: 0.14, sides: 12)
        for side: Float in [-1,1] {
            let z = side * 8.89
            add(.box([50.4,1.4,2.2]), graphite, [0,-1.5,z])
            for pin in 0..<20 {
                let x = (Float(pin)-9.5) * 2.54
                add(.box([0.62,0.8,0.62]), gold, [x,-2.58,z], .metal)
                add(pad, gold, [x,0.8,z], .metal)
                add(socket, graphite, [x,0.8,z])
                add(.box([1.06,0.08,0.87]), gold, [x,0.8,side*10.05], .metal)
                if pin % 5 == 0 { add(.box([1.1,0.08,0.35]), white, [x,0.81,side*7.42]) }
                // Tracks leave the headers, bend diagonally and fan toward the IC.
                let route: [Point] = [[x,0.8,side*8], [x,0.8,side*6.4],
                                      [x*0.9,0.8,side*4.9], [x*0.9,0.8,side*3.4]]
                add(.tube(path: route, radius: 0.075, sides: 6), trace)
            }
            for x: Float in [-23.5,23.5] {
                add(.cylinder(radius: 1.47, height: 0.09), silver, [x,0.8,side*5.7], .metal)
                add(.cylinder(radius: 1.06, height: 0.12), graphite, [x,0.8,side*5.7])
            }
        }

        // Micro USB shell and its recessed tongue at the short edge.
        add(.roundedBox([5.8,2.8,7.6], radius: 0.5), silver, [-23.4,2.2,0], .metal)
        add(.box([0.18,1.95,6.4]), graphite, [-26.3,2.2,0])
        add(.box([0.2,0.49,5.8]), silver, [-26.4,2,0], .metal)
        for z: Float in [-2,2] {
            add(.box([1.8,0.08,0.8]), graphite, [-24,3.6,z])
            add(.box([0.7,0.12,0.8]), silver, [-23.7,3.6,z], .metal)
        }

        add(.roundedBox([7.2,1.2,7.2], radius: 0.35), graphite, [0,1.4,0])
        add(.cylinder(radius: 0.33, height: 0.06), silver, [-2.7,2,-2.7])
        for i in 0..<14 {
            let p = Float(i)*0.46 - 3
            for side: Float in [-1,1] {
                add(.box([0.23,0.26,1]), silver, [p,0.97,side*3.65], .metal)
                add(.box([1,0.26,0.23]), silver, [side*3.65,0.97,p], .metal)
            }
        }
        for x: Float in [-10,9,18] {
            add(.roundedBox([4,1.1,3.6], radius: 0.22), graphite, [x,1.35,-1])
            for side: Float in [-1,1] {
                for i in 0..<4 {
                    add(.box([0.46,0.38,1.4]), silver, [x-1.45+Float(i),1.02,-1+side*1.86], .metal)
                }
            }
        }
        for x: Float in [-18,-15,-11,-9,-6,5,8,10,12,14,17,20] {
            for side: Float in [-1,1] {
                let z = side * 4.8
                add(.box([0.82,0.46,1.55]), silver, [x,1.06,z], .metal)
                add(.box([0.84,0.54,0.93]), 0xCAA875, [x,1.08,z])
            }
        }
        add(.roundedBox([4.4,1.1,3.6], radius: 0.38), silver, [-15.5,1.35,0], .metal)
        add(.cylinder(radius: 1.31, height: 1), white, [-15.5,2.1,0])
        add(.box([1.54,0.64,0.82]), 0xDBFFAC, [-21,1.12,-5.6])
    }

    mutating func button() {
        add(.roundedBox([12,4,12], radius: 0.8), graphite, [0,-2,0])
        add(.roundedBox([11.4,0.55,11.4], radius: 0.75), silver, [0,0.22,0], .metal)
        for x: Float in [-4.4,4.4] {
            for z: Float in [-4.4,4.4] {
                add(.cylinder(radius: 0.69, height: 0.48), graphite, [x,0.69,z])
                add(.box([1.2,2,1.5]), silver, [x,-3,z*1.30], .metal)
            }
        }
        add(.cylinder(radius: 4.4, height: 0.6, sides: 40), graphite, [0,0.74,0])
        add(.cylinder(radius: 3.93, height: 3.15, sides: 40), 0x232D41, [0,2.35,0], role: .buttonCap)
        add(.cylinder(radius: 3.55, height: 0.16, sides: 40), 0x344056, [0,3.92,0], role: .buttonCap)
    }

    mutating func led() {
        for x: Float in [-1.27,1.27] {
            add(.cylinder(radius: 0.3, height: 4.4), silver, [x,-3.8,0], .metal)
        }
        let red: UInt32 = 0xA80510
        add(.cylinder(radius: 2.8, height: 0.8, sides: 36), red, [0,-1.47,0], .polished, role: .lens)
        add(.cylinder(radius: 2.5, height: 4.6, sides: 36), red, [0,1.2,0], .polished, role: .lens)
        add(.dome(radius: 2.5, sides: 36), red, [0,3.5,0], .polished, role: .lens)
    }

    mutating func resistor() {
        let axis = simd_quatf(angle: -.pi / 2, axis: [0,0,1])
        let enamel: UInt32 = 0xEDD29E
        add(.cylinder(radius: 1.23, height: 6.6), enamel, turn: axis)
        for side: Float in [-1,1] {
            add(.cylinder(radius: 1.46, height: 1.34), enamel, [side*2.87,0,0], turn: axis)
            let lead: [Point] = [[side*3.4,0,0], [side*4.9,0,0], [side*5.5,-0.4,0], [side*5.5,-2,0]]
            add(.tube(path: lead, radius: 0.24), silver, .zero, .metal)
        }
        let stripes: [UInt32] = [0xE86210,0xE86210,0x522912,gold]
        for (i, stripe) in stripes.enumerated() {
            add(.cylinder(radius: 1.26, height: 0.39), stripe, [[-1.88,-0.95,0,1.8][i],0,0], turn: axis)
        }
    }
}

extension Wire {
    public static let radiusMM: Float = 0.76
}

extension PartGeometry.Finish {
    public var roughness: Float { self == .satin ? 0.52 : 0.21 }
    public var metallic: Float { self == .metal ? 0.69 : 0 }
    public var opacity: Float { self == .glass ? 0.115 : 1 }
}
