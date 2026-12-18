import ARKit
import RealityKit
import SwiftUI
import VibeHardwareConnection

/// Match only public markers for nearby Macs. ARKit returns poses, never pixels.
@MainActor @Observable
final class PairingScanner {
    var owner: UUID?
    var comparison: String?
    var payload: String?
    var error: String?
    var names: [String] = []
    var matching = false
    let frame = Entity()
    private var discovery: VisionDiscovery?

    init() {
        let mesh = MeshResource.generateBox(size: [0.18, 0.004, 0.004], cornerRadius: 0.002)
        for i in 0..<4 {
            let edge = ModelEntity(mesh: mesh, materials: [UnlitMaterial(color: .systemMint)])
            edge.orientation = simd_quatf(angle: Float(i) * .pi / 2, axis: [0,0,1])
            edge.position = edge.orientation.act([0, 0.09, 0])
            frame.addChild(edge)
        }
        ManipulationComponent.configureEntity(frame, collisionShapes: [.generateBox(size: [0.19,0.19,0.01])])
        frame.components[ManipulationComponent.self]?.dynamics.scalingBehavior = .none
        frame.components[ManipulationComponent.self]?.releaseBehavior = .stay
    }

    func start() {
        let search = VisionDiscovery()
        discovery = search
        search.browse { [weak self, weak search] names in
            guard let self, let search, self.discovery === search, !self.matching else { return }
            self.names = names
        } failure: { [weak self, weak search] problem in
            guard let self, let search, self.discovery === search else { return }
            self.error = problem
        }
    }

    func stop() {
        discovery?.stop()
        discovery = nil
        names = []
        matching = false
        frame.isEnabled = false
        payload = nil
    }

    func scan(_ candidates: [String]) async {
        guard !candidates.isEmpty, !matching else { return }
        let references = candidates.compactMap { name -> ReferenceImage? in
            guard let cg = VisionMarker.image(name) else { return nil }
            var image = ReferenceImage(cgimage: cg, physicalSize: CGSize(width: 0.075, height: 0.075))
            image.name = name
            return image
        }
        guard !references.isEmpty else { return }
        let session = ARKitSession()
        defer { session.stop() }
        let world = WorldTrackingProvider()
        let images = ImageTrackingProvider(referenceImages: references)
        do {
            try await session.run([world, images])
            try Task.checkCancellation()
            guard let head = try await world.initialPose() else {
                error = "Couldn’t locate the headset. Try scanning again."
                return
            }
            frame.transform = Transform(matrix: head)
            frame.position = frame.convert(position: [0,0,-0.48], to: nil)
            frame.isEnabled = true

            // Recheck alignment as the user moves the frame, even if a
            // stationary reference image produces no further anchor updates.
            while !Task.isCancelled && !matching {
                try await Task.sleep(for: .milliseconds(75))
                guard let device = world.queryDeviceAnchor(atTimestamp: CACurrentMediaTime()), device.isTracked else { continue }
                let eye = frame.convert(position: Transform(matrix: device.originFromAnchorTransform).translation, from: nil)
                let matches = images.allAnchors.compactMap { anchor -> String? in
                    guard anchor.isTracked else { return nil }
                    let point = frame.convert(position: Transform(matrix: anchor.originFromAnchorTransform).translation, from: nil)
                    return VisionMarker.aligned(eye: eye, marker: point) ? anchor.referenceImage.name : nil
                }
                guard matches.count == 1, let name = matches.first, let discovery else { continue }
                matching = true
                frame.isEnabled = false
                discovery.match(name) { [weak self, weak discovery] code, payload in
                    guard let self, let discovery, self.discovery === discovery else { return }
                    self.payload = payload
                    self.comparison = code
                } failure: { [weak self] in self?.error = "The Mac stopped pairing. Scan a new marker." }
            }
        } catch {
            if !Task.isCancelled { self.error = error.localizedDescription }
        }
    }
}

struct ScannerSpace: View {
    let scanner: PairingScanner

    var body: some View {
        RealityView { content in
            scanner.frame.isEnabled = false
            content.add(scanner.frame)
        }
        .onAppear { scanner.start() }
        .task(id: scanner.names) { await scanner.scan(scanner.names) }
        .task {
            try? await Task.sleep(for: .seconds(90))
            if !Task.isCancelled { scanner.error = "No connection. Check local network access and open a fresh marker on your Mac." }
        }
        .onDisappear {
            scanner.stop()
            scanner.owner = nil
        }
    }
}

extension WorldTrackingProvider {
    func initialPose() async throws -> simd_float4x4? {
        for _ in 0..<90 {
            if let device = queryDeviceAnchor(atTimestamp: CACurrentMediaTime()), device.isTracked {
                return device.originFromAnchorTransform
            }
            try await Task.sleep(for: .milliseconds(33))
        }
        return nil
    }
}
