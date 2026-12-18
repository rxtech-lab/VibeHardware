import RealityKit
import SwiftUI
import VibeHardwareRenderer

@MainActor @Observable
final class RoomPlacement {
    let root = Entity()
    var assembly: SpatialAssembly?

    func finish() {
        assembly?.returnToWindow()
        assembly = nil
    }
}

@main
struct VibeHardwareVisionApp: App {
    @State private var scanner = PairingScanner()
    @State private var hands = HandSession()
    @State private var room = RoomPlacement()

    var body: some SwiftUI.Scene {
        WindowGroup {
            SpatialWorkspace(hands: hands, scanner: scanner, room: room)
        }
        .windowStyle(.volumetric)
        .defaultSize(width: 0.85, height: 0.7, depth: 0.75, in: .meters)
        ImmersiveSpace(id: "scan-mac") {
            ScannerSpace(scanner: scanner)
        }
        .immersionStyle(selection: .constant(.mixed), in: .mixed)
        ImmersiveSpace(id: "hold-hardware") {
            HandSpace(session: hands)
        }
        .immersionStyle(selection: .constant(.mixed), in: .mixed)
        ImmersiveSpace(id: "room-hardware") {
            RealityView { content in
                content.add(room.root)
            }
            .onDisappear { room.finish() }
        }
        .immersionStyle(selection: .constant(.mixed), in: .mixed)
    }
}
