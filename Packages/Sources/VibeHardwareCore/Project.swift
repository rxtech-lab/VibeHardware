import Foundation
import simd

public typealias Point3 = SIMD3<Float>

public struct AssemblyStep: Equatable, Codable, Sendable {
    public let layer: String
    public let step: Int
    public let instruction: String
    public let offset: Point3
}

public struct PartDefinition: Codable, Equatable, Sendable {
    public let identifier: String
    public let size: Point3
    public let pins: [String: Point3]
    public let priceCents: Int?
}

public struct Component: Codable, Equatable, Identifiable, Sendable {
    public let id: String
    public let name: String
    public let part: PartDefinition
    public var position: Point3
    public var rotation: Float = 0
    public let assembly: AssemblyStep
    public var size: Point3 { part.size }
    public var pins: [String: Point3] { part.pins }
    public var priceCents: Int? { part.priceCents }
    public var instruction: String { assembly.instruction }

    public func center(separation: Float) -> Point3 {
        position + assembly.offset * min(1, max(0, separation))
    }

    public func location(of pin: String, separation: Float = 0) -> Point3? {
        guard let local = pins[pin] else { return nil }
        return center(separation: separation) + simd_quatf(angle: rotation, axis: [0, 1, 0]).act(local)
    }
}

public struct Pin: Codable, Hashable, Sendable {
    public let componentID: String
    public let name: String

    public init(_ componentID: String, _ name: String) {
        self.componentID = componentID
        self.name = name
    }
}

public struct Wire: Codable, Equatable, Identifiable, Sendable {
    public let id: String
    public let name: String
    public let color: UInt32
    public let start: Pin
    public let end: Pin
    /// Cubic Bézier handles relative to their respective terminals, in mm.
    public var handles: [Point3]
    public let gauge: Int
    public let assembly: AssemblyStep

    public func points(in project: HardwareProject, separation: Float = 0) -> [Point3] {
        guard let a = project.location(of: start, separation: separation),
              let d = project.location(of: end, separation: separation), handles.count == 2 else { return [] }
        let rise = assembly.offset * min(1, max(0, separation))
        let b = a + handles[0] + rise
        let c = d + handles[1] + rise
        return (0...48).map { i in
            let t = Float(i) / 48
            let s = 1 - t
            let left = a * (s*s*s) + b * (3*s*s*t)
            let right = c * (3*s*t*t) + d * (t*t*t)
            return left + right
        }
    }

    public func length(in project: HardwareProject) -> Float {
        let path = points(in: project)
        return zip(path, path.dropFirst()).reduce(0) { $0 + simd_distance($1.0, $1.1) }
    }
}

public struct HardwareProject: Codable, Equatable, Sendable {
    public var name: String
    public var components: [Component]
    public var wires: [Wire]
    public var program: String
    /// A mechanical design can be refined independently of the starter electronics.
    public var product: ProductDesign?
    /// Entries use component or product part IDs, or asset_* for unplaced library files.
    public var models: [String: USDZModel]?

    public var displayName: String { product?.title ?? name }

    public func component(_ id: String) -> Component? { components.first { $0.id == id } }
    public func location(of pin: Pin, separation: Float = 0) -> Point3? {
        component(pin.componentID)?.location(of: pin.name, separation: separation)
    }

    public static let example: Self = {
        var pins = [String: Point3]()
        let front = "GP0 GP1 GND3 GP2 GP3 GP4 GP5 GND8 GP6 GP7 GP8 GP9 GND13 GP10 GP11 GP12 GP13 GND18 GP14 GP15"
        let back = "VBUS VSYS GND38 3V3_EN 3V3 ADC_VREF GP28 AGND GP27 GP26 RUN GP22 GND28 GP21 GP20 GP19 GP18 GND23 GP17 GP16"
        for (row, labels) in [front, back].enumerated() {
            for (i, key) in labels.split(separator: " ").enumerated() {
                pins[String(key)] = [(Float(i) - 9.5) * 2.54, 0.8, row == 0 ? 8.89 : -8.89]
            }
        }

        func part(_ id: String, _ name: String, _ size: Point3, _ center: Point3, _ price: Int?,
                  _ layer: String, _ step: Int, _ rise: Float, _ instruction: String,
                  _ pins: [String: Point3] = [:]) -> Component {
            Component(id: id, name: name, part: PartDefinition(identifier: "vh.\(id).1", size: size,
                pins: pins, priceCents: price), position: center, assembly: AssemblyStep(layer: layer, step: step,
                instruction: instruction, offset: [0, rise, 0]))
        }
        let parts = [
            part("pico", "Raspberry Pi Pico", [51, 1.6, 21], [-14, 11, -2], 400, "Controller", 3, 20,
                 "Seat the Pico with its USB connector facing left.", pins),
            part("breadboard", "Breadboard", [91, 8, 55], [0, 4, 0], 300, "Base", 2, 8,
                 "Center the breadboard on the base."),
            part("button", "Push button", [12, 8, 12], [26, 12, 10], 20, "Electronics", 4, 25,
                 "Place the momentary button across two isolated rows.", ["IN": [-6, -3, -3], "GND": [-6, -3, 3]]),
            part("led", "Red LED", [5, 12, 5], [32, 14, -10], 10, "Electronics", 5, 25,
                 "Orient the long lead toward the resistor.", ["A": [-1.27, -5, 0], "K": [1.27, -5, 0]]),
            part("resistor", "330 Ω resistor", [11, 3, 3], [19, 10, -9], 5, "Electronics", 6, 25,
                 "Insert the series resistor beside the LED.", ["1": [-5.5, -1, 0], "2": [5.5, -1, 0]]),
            part("base", "Base plate", [102, 3, 64], [0, -1.5, 0], nil, "Enclosure", 1, -7,
                 "Place the base on a flat surface."),
            part("lid", "Clear cover", [102, 28, 64], [0, 14, 0], nil, "Enclosure", 12, 43,
                 "Check the wires for clearance before fitting the cover.")
        ]
        func wire(_ id: String, _ name: String, _ color: UInt32, _ from: Pin, _ to: Pin,
                  _ first: Point3, _ second: Point3, _ step: Int) -> Wire {
            Wire(id: id, name: name, color: color, start: from, end: to, handles: [first, second], gauge: 22,
                 assembly: AssemblyStep(layer: "Wiring", step: step, instruction:
                    "Connect \(from.componentID) \(from.name) to \(to.componentID) \(to.name).", offset: [0, 10, 0]))
        }
        let wires = [
            wire("signal", "Button signal", 0x1979EF, Pin("pico","GP14"), Pin("button","IN"), [0,14,4], [0,11,2], 7),
            wire("return", "Button ground", 0x303442, Pin("pico","GND18"), Pin("button","GND"), [0,19,15], [0,12,11], 8),
            wire("drive", "LED drive", 0xEA4033, Pin("pico","GP15"), Pin("resistor","1"), [1,17,0], [2,14,1], 9),
            wire("anode", "LED anode", 0xFFAB11, Pin("resistor","2"), Pin("led","A"), [0,8,0], [0,8,0], 10),
            wire("ground", "LED ground", 0x00A581, Pin("led","K"), Pin("pico","GND23"), [5,16,-16], [0,13,-10], 11)
        ]
        return Self(name: "Pico Button Light", components: parts, wires: wires, program: Firmware.hold)
    }()
}
