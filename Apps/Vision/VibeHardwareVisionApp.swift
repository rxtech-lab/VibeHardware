import Combine
import RealityKit
import SwiftUI
import VibeHardwareRenderer

@MainActor @Observable
final class RoomPlacement {
    let root = Entity()
    var assembly: SpatialAssembly?
    var playEnabled = false
    // Forward both edges, even if a quick pinch begins and ends in one frame.
    let input = PassthroughSubject<String?, Never>()

    func finish() {
        playEnabled = false
        assembly?.returnToWindow()
        assembly = nil
    }
}

struct HardwarePressGesture: ViewModifier {
    let enabled: Bool
    let send: (String?) -> Void
    @Environment(\.scenePhase) private var phase
    @GestureState private var pressing = false

    func body(content: Content) -> some View {
        let acceptsInput = enabled && phase == .active
        content
            .gesture(DragGesture(minimumDistance: 0).targetedToAnyEntity()
                .updating($pressing) { _, active, _ in active = true }
                .onChanged { hit in send(hit.entity.name) }
                .onEnded { _ in send(nil) }, isEnabled: acceptsInput)
            // A cancelled gesture resets GestureState without calling onEnded.
            .onChange(of: pressing) { _, active in if !active { send(nil) } }
            .onChange(of: acceptsInput) { _, active in if !active && pressing { send(nil) } }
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
            .modifier(HardwarePressGesture(enabled: room.playEnabled, send: room.input.send))
            .onDisappear { room.finish() }
        }
        .immersionStyle(selection: .constant(.mixed), in: .mixed)
    }
}
