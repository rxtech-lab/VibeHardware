import SwiftUI

@main
struct VibeHardwareVisionApp: App {
    @State private var scanner = PairingScanner()
    @State private var hands = HandSession()

    var body: some Scene {
        WindowGroup {
            SpatialWorkspace(hands: hands, scanner: scanner)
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
    }
}
