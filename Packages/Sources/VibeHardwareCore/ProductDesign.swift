import Foundation

/// Front-panel layout in millimetres, measured from the centre. +Z faces the user.
public struct ProductFeature: Codable, Identifiable, Equatable, Sendable {
    public enum Kind: String, Codable, CaseIterable, Sendable {
        case key, led, microphone, speaker, display

        public var isAudio: Bool { self == .microphone || self == .speaker }

        /// Includes hardware behind the panel, key travel and lens flanges.
        public var footprint: SIMD2<Float> {
            switch self {
            case .key: [18,18]
            case .led: [6,6]
            case .microphone: [10,10]
            case .speaker: [20,20]
            case .display: [32,14]
            }
        }
    }

    public var id: String
    public var kind: Kind
    public var x, z: Float
    public var label: String
    public var color: UInt32

    public init(id: String, kind: Kind, x: Float, z: Float, label: String = "", color: UInt32 = 0x4686DE) {
        self.id = id
        self.kind = kind
        self.x = x
        self.z = z
        self.label = label
        self.color = color
    }
}

public struct ProductDesign: Codable, Equatable, Sendable {
    public var connections: [PanelConnection]?
    public var accessories: [ModelAccessory]?
    public var title = "Voice Pad"
    public var width: Float = 92
    public var depth: Float = 66
    /// From the underside to the top of the faceplate, excluding controls.
    public var height: Float = 19
    public var radius: Float = 7
    public var wall: Float = 2.4
    public var clearance: Float = 0.25
    public var caseColor: UInt32 = 0x263042
    public var panelColor: UInt32 = 0xD7DBE1
    public var features: [ProductFeature] = [
        .init(id: "confirm", kind: .key, x: -20, z: 11, label: "OK", color: 0x1C9976),
        .init(id: "reject", kind: .key, x: 0, z: 11, label: "NO", color: 0xE65942),
        .init(id: "mic", kind: .key, x: 20, z: 11, label: "MIC", color: 0x324461),
        .init(id: "screen", kind: .display, x: -19, z: -13, label: "READY", color: 0x63F4DB),
        .init(id: "led1", kind: .led, x: 6, z: -13, color: 0x0BDC95),
        .init(id: "led2", kind: .led, x: 15, z: -13, color: 0xFFAC0A),
        .init(id: "led3", kind: .led, x: 24, z: -13, color: 0xFE414D),
        .init(id: "audio", kind: .microphone, x: 33, z: -13)
    ]

    public init() {}

    public static let intercom: Self = {
        var design = Self()
        design.title = "Intercom"
        design.features = [
            .init(id: "speaker", kind: .speaker, x: -21, z: -10),
            .init(id: "microphone", kind: .microphone, x: -21, z: 13),
            .init(id: "status", kind: .led, x: 21, z: -13, color: 0x10AD88),
            .init(id: "talk", kind: .key, x: 21, z: 9, label: "TALK", color: 0x1269D9)
        ]
        return design
    }()

    public var audioFeatures: [ProductFeature] { features.filter { $0.kind.isAudio } }

    public func validate() throws {
        try validateConnections()
        guard !title.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty, title.count <= 64,
              !title.contains(where: \.isNewline), caseColor <= 0xFFFFFF, panelColor <= 0xFFFFFF else {
            throw ProjectIssue("Use a single-line title of 1–64 characters and RGB colors.")
        }
        guard (40...200).contains(width), (40...200).contains(depth), (16...60).contains(height),
              (2...10).contains(radius), (1.6...3.2).contains(wall), (0.15...0.5).contains(clearance) else {
            throw ProjectIssue("Use 40–200 mm width and depth, 16–60 mm height, 2–10 mm radius, 1.6–3.2 mm walls and 0.15–0.5 mm clearance.")
        }
        guard features.count <= 32 else { throw ProjectIssue("A panel supports up to 32 controls.") }
        var ids = Set<String>()
        for (index, item) in features.enumerated() {
            guard (1...24).contains(item.id.utf8.count),
                  item.id.utf8.allSatisfy({ (65...90).contains($0) || (97...122).contains($0) || (48...57).contains($0) || $0 == 95 }),
                  ids.insert(item.id.lowercased()).inserted else {
                throw ProjectIssue("Use unique part IDs of 1–24 letters, digits or underscores.")
            }
            guard item.color <= 0xFFFFFF, item.label.count <= 16, item.label.utf8.count <= 128,
                  !item.label.unicodeScalars.contains(where: CharacterSet.controlCharacters.contains) else {
                throw ProjectIssue("Use an RGB color and up to 16 characters on \(item.id).")
            }
            let half = item.kind.footprint / 2
            guard abs(item.x) + half.x <= width / 2 - 8, abs(item.z) + half.y <= depth / 2 - 8 else {
                throw ProjectIssue("Keep \(item.id) and its footprint at least 8 mm from the case edges.")
            }
            for other in features.prefix(index) {
                let gap = half + other.kind.footprint / 2 + SIMD2<Float>(repeating: 1)
                guard abs(item.x - other.x) >= gap.x || abs(item.z - other.z) >= gap.y else {
                    throw ProjectIssue("Leave 1 mm between the footprints of \(item.id) and \(other.id).")
                }
            }
        }
    }

    public var size: Point3 {
        let rise: Float = features.contains { $0.kind == .key } ? 13.5 : (features.contains { $0.kind == .led } ? 4 : 2)
        return [width, height + rise, depth]
    }

    static let plate: Float = 1.6
    // The 5 mm lens has a 6 mm flange. Preserve at least 0.25 mm of
    // nominal bearing surface per side even with a looser fit elsewhere.
    var ledClearance: Float { min(clearance, 0.25) }

    var fasteners: [SIMD2<Float>] {
        let x = width/2 - 5, z = depth/2 - 5
        return [[-x,-z],[x,-z],[-x,z],[x,z]]
    }
}

/// Metadata is cheap to list. Only rendering and manufacturing request tessellation.
public struct ProductPart: Identifiable, Equatable, Sendable {
    public let id: String
    public let name: String
    public let size: Point3
    public let position: Point3
    public let offset: Point3
    public let instruction: String
    public let printable: Bool
    public let printInverted: Bool
    public let legend: String?
    public let legendColor: UInt32
    let shape: Shape

    public var audioKind: ProductFeature.Kind? {
        switch shape {
        case .speaker: .speaker
        case .microphone: .microphone
        default: nil
        }
    }

    enum Shape: Equatable, Sendable {
        case tray(ProductDesign), panel(ProductDesign), cap(UInt32, Float)
        case keySwitch, led(UInt32), display, microphone, speaker, screw, accessory
    }
}

extension ProductDesign {
    public var parts: [ProductPart] {
        var result: [ProductPart] = []
        let plate = Self.plate
        func add(_ id: String, _ name: String, _ shape: ProductPart.Shape, _ size: Point3, _ center: Point3,
                 _ rise: Float, _ instruction: String, print: Bool = false, inverted: Bool = false,
                 legend: String? = nil, ink: UInt32 = 0xFFFFFF) {
            result.append(ProductPart(id: id, name: name, size: size, position: center, offset: [0,rise,0],
                                      instruction: instruction, printable: print, printInverted: inverted,
                                      legend: legend?.isEmpty == true ? nil : legend, legendColor: ink, shape: shape))
        }
        let tray = height - plate
        add("tray", "Lower case", .tray(self), [width,tray,depth], [0,tray/2,0], 0,
            "Print flat with the cavity up. Clear the four 2 mm pilot holes and route the cable through the 10 × 6 mm rear slot.", print: true)
        add("panel", "Faceplate", .panel(self), [width,plate,depth], [0,height-plate/2,0], 31,
            "Print flat. Test the openings and screw alignment, then remove the plate to install the modules.", print: true)
        for feature in features where feature.kind != .key {
            let id = "module_" + feature.id
            let x = feature.x, z = feature.z
            switch feature.kind {
            case .led:
                let fit = clearance > ledClearance ? " The opening is limited to 5.5 mm to retain the 6 mm flange." : ""
                add(id, "5 mm LED · \(feature.id) " + String(format: "#%06X", feature.color), .led(feature.color), [6,9,6], [x,height-0.5,z], 17,
                    "Insert the LED from below. Seat the flange against the faceplate and secure it around the rim." + fit)
            case .microphone:
                add(id, "10 mm microphone · \(feature.id)", .microphone, [10,5,10], [x,tray-2.5,z], 16,
                    "Bond a 10 mm microphone module behind the grille with the acoustic port facing the slots. Keep adhesive off the opening.")
            case .speaker:
                add(id, "20 mm speaker · \(feature.id)", .speaker, [20,6,20], [x,tray-3,z], 16,
                    "Center the 20 mm speaker under the grille with the cone facing the slots. Bond only the outer rim and keep wires clear of the diaphragm.")
            case .display:
                add(id, "Display · \(feature.id)", .display, [32,4+plate,14], [x,tray-2+plate/2,z], 16,
                    "Align a 28 × 10 mm display in the window. Bond the 32 × 14 mm backing to the underside of the plate.",
                    legend: feature.label, ink: feature.color)
            case .key: break
            }
        }
        let keys = features.filter { $0.kind == .key }
        for key in keys {
            add("switch_" + key.id, "Key switch · \(key.id)", .keySwitch, [16,18,16], [key.x,height+1,key.z], 49,
                "Insert a 14 mm square switch from above. Check flange retention and leave space for the terminals below.")
        }
        for (index, p) in fasteners.enumerated() {
            let note = index == 0
                ? "Finish wiring separately and test before closing. Lower the plate onto the case, clear the cable, and start the first screw."
                : "Start the screw in the matching pilot. Tighten evenly in a diagonal pattern without stripping the plastic."
            add("screw_\(index+1)", "M2.5 × 10 mm screw \(index+1)", .screw, [5,12,5], [p.x,height-4,p.y], 52, note)
        }
        for key in keys {
            let color = key.color
            let brightness = Int(color >> 16) * 299 + Int((color >> 8) & 255) * 587 + Int(color & 255) * 114
            add("cap_" + key.id, "Keycap · \(key.label.isEmpty ? key.id : key.label)", .cap(color, clearance),
                [18,7.5,18], [key.x,height+9.75,key.z], 72,
                "Print face down. Test the cross socket on a 4 × 1.2 mm stem and check travel before bonding if needed. Add the legend separately.",
                print: true, inverted: true, legend: key.label, ink: brightness > 160000 ? 0x172233 : 0xFFFFFF)
        }
        for part in accessories ?? [] {
            add(part.id, part.name, .accessory, part.size, part.position, 30, "Fit the imported part at its design position.")
        }
        return result
    }
}
