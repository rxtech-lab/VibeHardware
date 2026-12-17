import simd

extension ProductPart {
    /// Parts that go to the printer have exactly one surface. The same solid
    /// drives the preview, hit testing, USDZ assembly and build-plate meshes.
    public var surfaces: [PartGeometry] {
        func surface(_ mesh: HardwareMesh, _ color: UInt32, at offset: Point3 = .zero,
                     finish: PartGeometry.Finish = .satin, role: PartGeometry.Role = .body) -> PartGeometry {
            var moved = HardwareMesh()
            if offset != .zero { moved.append(mesh,at: offset) }
            return PartGeometry(mesh: offset == .zero ? mesh : moved, color: color, finish: finish, role: role)
        }
        let dark: UInt32 = 0x141923
        let alloy: UInt32 = 0x929DAE
        switch shape {
        case let .tray(d): return [surface(PanelMesh.tray(d), d.caseColor)]
        case let .panel(d): return [surface(PanelMesh.faceplate(d), d.panelColor)]
        case let .cap(rgb,gap): return [surface(PanelMesh.keycap(clearance: gap), rgb)]
        case .keySwitch:
            var stem = HardwareMesh()
            stem.append(.box([4,6.5,1.2]))
            stem.append(.box([1.2,6.5,4]))
            var feet = HardwareMesh()
            for x: Float in [-3,3] { feet.append(.box([0.8,3,0.6]),at: [x,-7.5,0]) }
            return [
                surface(.roundedBox([14,5,14],radius: 1),dark,at: [0,-3.5,0]),
                surface(.roundedBox([16,1,16],radius: 1),0x393F4D,at: [0,-0.5,0]),
                surface(.roundedBox([12,2.5,12],radius: 1.2),dark,at: [0,1.25,0]),
                surface(stem,0xDB7840,at: [0,5.75,0]),
                surface(feet,0xE4A855,finish: .metal)
            ]
        case let .led(rgb):
            var lens = HardwareMesh()
            lens.append(.cylinder(radius: 2.5,height: 3.1,sides: 40),at: [0,0.45,0])
            lens.append(.dome(radius: 2.5,sides: 40),at: [0,2,0])
            var leads = HardwareMesh()
            for x: Float in [-1.27,1.27] { leads.append(.cylinder(radius: 0.3,height: 2.4),at: [x,-3.3,0]) }
            return [
                surface(lens,rgb,finish: .polished,role: .lens),
                surface(.cylinder(radius: 3,height: 1),rgb,at: [0,-1.6,0]),
                surface(leads,alloy,finish: .metal)
            ]
        case .microphone:
            return [
                surface(.cylinder(radius: 5,height: 4.4),alloy,at: [0,-0.3,0],finish: .metal),
                surface(.cylinder(radius: 4.9,height: 0.6),dark,at: [0,2.2,0])
            ]
        case .speaker:
            // Only the rim touches the faceplate. Recess the cone and its centre cap.
            var frame = PanelMesh([Profile.circle(20),Profile.circle(17.6)])
            var cone = frame
            frame.face([0],at: -1,up: false)
            frame.wall(0,from: -1,to: 3)
            frame.face([0,1],at: 3,up: true)
            frame.wall(1,from: 2.6,to: 3,inside: true)
            cone.wall(1,from: 0,to: 2.6,inside: true,scales: (0.25,1))
            cone.flatTop(1,y: 0,scale: 0.25)
            return [
                surface(.cylinder(radius: 6.5,height: 2,sides: 32),alloy,at: [0,-2,0],finish: .metal),
                surface(frame.mesh,0x404957,finish: .metal),
                surface(cone.mesh,dark),
                surface(.dome(radius: 2.1),0x303846,finish: .polished)
            ]
        case .display:
            return [
                surface(.roundedBox([32,4,14],radius: 1),0x12413D,at: [0,-0.8,0]),
                surface(.roundedBox([28,1.6,10],radius: 0.6),0x061426,at: [0,2,0],finish: .polished)
            ]
        case .accessory: return [surface(.box(size), 0x8298AB)]
        case .screw:
            var metal = HardwareMesh()
            metal.append(.cylinder(radius: 1.25,height: 10),at: [0,-1,0])
            metal.append(.cylinder(radius: 2.5,height: 1.7),at: [0,4.85,0])
            metal.append(.cylinder(radius: 2.2,height: 0.28),at: [0,5.84,0])
            return [
                surface(metal,alloy,finish: .metal),
                surface(.cylinder(radius: 1.1,height: 0.03,sides: 6),dark,at: [0,5.985,0])
            ]
        }
    }
}
